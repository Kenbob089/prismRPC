// Prism Bridge: Cloudflare Worker (single file, ES module)
//
// Settings:
//   DISCORD_CLIENT_ID      optional, defaults to the Prism app
//   DISCORD_CLIENT_SECRET  secret, required by Discord for confidential apps
//   PRISM_KV               KV namespace binding. Strongly recommended: without it
//                          presence lives in memory and is lost on Worker restarts.
//   COMPANION_KEY          secret, optional. Lets the PC companion read your presence.
//   COMPANION_USER_ID      secret, optional. Your Discord user ID.

const DEFAULT_CLIENT_ID = "1585052465496195116";
const REDIRECT_URI = "prism://OAuthCallback";
const DISCORD_API = "https://discord.com/api/v10";
const ACTIVITY_TYPES = ["Playing", "Listening", "Watching", "Competing"];
const MAX_BODY_BYTES = 16 * 1024;

const memory = new Map();

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Authorization, Content-Type",
};

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", ...CORS },
  });
}

async function readJSON(request) {
  const text = await request.text();
  if (new TextEncoder().encode(text).length > MAX_BODY_BYTES) return null;
  try {
    const value = JSON.parse(text);
    return value && typeof value === "object" && !Array.isArray(value) ? value : null;
  } catch {
    return null;
  }
}

// Returns { user } or { error: Response }. Only a bad token yields 401, so the
// app doesn't sign out when Discord is rate limiting or down.
async function authenticate(request) {
  const match = /^Bearer\s+(\S+)$/i.exec(request.headers.get("Authorization") || "");
  if (!match) return { error: json({ error: "missing_token" }, 401) };
  const res = await fetch(`${DISCORD_API}/users/@me`, {
    headers: { Authorization: `Bearer ${match[1]}` },
  });
  if (res.status === 401) return { error: json({ error: "invalid_token" }, 401) };
  if (!res.ok) return { error: json({ error: "discord_unavailable" }, res.status === 429 ? 429 : 502) };
  return { user: await res.json() };
}

const str = (value, max) => (typeof value === "string" ? value.trim().slice(0, max) : "");
const optionalString = (value, max) => str(value, max) || null;
const positiveInt = (value) => (Number.isInteger(value) && value > 0 ? value : null);

function httpsURL(value) {
  if (typeof value !== "string" || value.length > 512) return null;
  try {
    return new URL(value).protocol === "https:" ? value : null;
  } catch {
    return null;
  }
}

// Builds the full record from the request. Anything omitted is cleared.
export function sanitizePresence(body) {
  const buttons = (Array.isArray(body.buttons) ? body.buttons : [])
    .map((b) => ({ label: str(b?.label, 32), url: httpsURL(b?.url) }))
    .filter((b) => b.label && b.url)
    .slice(0, 2);

  let partyCurrent = positiveInt(body.partyCurrent);
  const partyMax = positiveInt(body.partyMax);
  if (partyCurrent === null || partyMax === null) partyCurrent = null;
  else partyCurrent = Math.min(partyCurrent, partyMax);

  const startTimestamp = positiveInt(body.startTimestamp);
  let endTimestamp = positiveInt(body.endTimestamp);
  if (endTimestamp !== null && startTimestamp !== null && endTimestamp <= startTimestamp) endTimestamp = null;

  return {
    title: str(body.title, 128) || "Prism",
    activityType: ACTIVITY_TYPES.includes(body.activityType) ? body.activityType : "Playing",
    details: str(body.details, 128),
    state: str(body.state, 128),
    largeImage: optionalString(body.largeImage, 512),
    largeImageText: optionalString(body.largeImageText, 128),
    smallImage: optionalString(body.smallImage, 512),
    smallImageText: optionalString(body.smallImageText, 128),
    startTimestamp,
    endTimestamp,
    partyCurrent,
    partyMax: partyCurrent === null ? null : partyMax,
    buttons,
    updatedAt: new Date().toISOString(),
  };
}

const keyFor = (userId) => `presence:${userId}`;

async function save(env, userId, record) {
  if (env.PRISM_KV) await env.PRISM_KV.put(keyFor(userId), JSON.stringify(record));
  else memory.set(keyFor(userId), record);
}

async function load(env, userId) {
  if (env.PRISM_KV) return env.PRISM_KV.get(keyFor(userId), "json");
  return memory.get(keyFor(userId)) ?? null;
}

function sameSecret(a, b) {
  let diff = a.length ^ b.length;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i % b.length);
  return diff === 0;
}

// Read-only access for the PC companion, limited to one user's record.
async function companion(request, env) {
  if (!env.COMPANION_KEY || !env.COMPANION_USER_ID) return json({ error: "companion_not_configured" }, 503);
  const header = request.headers.get("Authorization") || "";
  if (!sameSecret(header, `Bearer ${env.COMPANION_KEY}`)) return json({ error: "invalid_key" }, 401);
  const presence = await load(env, String(env.COMPANION_USER_ID).trim());
  return presence ? json(presence) : json({ error: "no_presence" }, 404);
}

async function exchange(request, env) {
  const body = await readJSON(request);
  const code = str(body?.code, 512);
  if (!code) return json({ error: "missing_code" }, 400);
  if (body.redirect_uri !== REDIRECT_URI) return json({ error: "bad_redirect_uri" }, 400);

  const form = new URLSearchParams({
    client_id: env.DISCORD_CLIENT_ID || DEFAULT_CLIENT_ID,
    grant_type: "authorization_code",
    code,
    redirect_uri: REDIRECT_URI,
  });
  if (env.DISCORD_CLIENT_SECRET) form.set("client_secret", env.DISCORD_CLIENT_SECRET);
  if (typeof body.code_verifier === "string" && body.code_verifier) {
    form.set("code_verifier", body.code_verifier);
  }

  const tokenRes = await fetch(`${DISCORD_API}/oauth2/token`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: form.toString(),
  });
  const token = await tokenRes.json().catch(() => ({}));
  if (!tokenRes.ok || !token.access_token) {
    return json({ error: token.error || "token_exchange_failed" }, 400);
  }

  const userRes = await fetch(`${DISCORD_API}/users/@me`, {
    headers: { Authorization: `Bearer ${token.access_token}` },
  });
  if (!userRes.ok) return json({ error: "user_lookup_failed" }, 502);
  const user = await userRes.json();

  return json({ access_token: token.access_token, username: user.global_name || user.username });
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    const route = `${request.method} ${pathname.replace(/\/+$/, "") || "/"}`;

    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });

    try {
      if (route === "GET /") {
        return json({ status: "ok", service: "prism-bridge", persistent: Boolean(env.PRISM_KV) });
      }
      if (route === "GET /presence/companion") return await companion(request, env);
      if (route === "POST /auth/exchange") return await exchange(request, env);

      if (route === "POST /presence/update") {
        const { user, error } = await authenticate(request);
        if (error) return error;
        const body = await readJSON(request);
        if (!body) return json({ error: "invalid_body" }, 400);
        const presence = sanitizePresence(body);
        await save(env, user.id, presence);
        return json({ ok: true, presence });
      }

      if (route === "GET /presence/latest") {
        const { user, error } = await authenticate(request);
        if (error) return error;
        const presence = await load(env, user.id);
        return presence ? json(presence) : json({ error: "no_presence" }, 404);
      }

      return json({ error: "not_found" }, 404);
    } catch (err) {
      console.error(err);
      return json({ error: "internal_error" }, 500);
    }
  },
};
