// Prism "Stay online": renews a user's Discord status so it outlasts 20 minutes.
// Optional and per user. Each user gets one Durable Object with its own alarm.
import { DurableObject } from "cloudflare:workers";
import { CORNERS } from "./corners.js";

const CLIENT_ID = "1585052465496195116";
const RENEW_MS = 12 * 60 * 1000; // sessions last 20 minutes, leaving room to retry
const RETRY_MS = 2 * 60 * 1000;
const MAX_STAY_S = 7 * 24 * 60 * 60;
const MAX_BODY = 32 * 1024;
const MAX_ROTATION = 10;

const api = (env) => env.DISCORD_API || "https://discord.com/api/v10";

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });

function discord(env, path, token, body) {
  return fetch(`${api(env)}${path}`, {
    method: body ? "POST" : "GET",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: body ? JSON.stringify(body) : undefined,
  });
}

const endSession = (env, token, session) =>
  session ? discord(env, "/users/@me/headless-sessions/delete", token, { token: session }).catch(() => {}) : null;

// With a rotation, which entry is due now. Its timer restarts with each turn.
function activityNow(record) {
  if (!record.rotation) return record.activity;
  const step = record.interval * 1000;
  const turn = Math.floor((Date.now() - record.startedAt) / step);
  const activity = record.rotation[turn % record.rotation.length];
  if (!activity.timestamps) return activity;
  const timestamps = {};
  for (const [key, value] of Object.entries(activity.timestamps)) {
    timestamps[key] = String(Number(value) + turn * step);
  }
  return { ...activity, timestamps };
}

// The next renewal, or the next turn of a rotation if that comes first.
function nextAlarm(record) {
  let at = Math.min(Date.now() + RENEW_MS, record.until * 1000);
  if (record.rotation) {
    const step = record.interval * 1000;
    const turns = Math.floor((Date.now() - record.startedAt) / step) + 1;
    at = Math.min(at, record.startedAt + turns * step);
  }
  return at;
}

export class StayOnline extends DurableObject {
  async start(next) {
    const record = { ...next, startedAt: Date.now(), rev: crypto.randomUUID() };
    await this.ctx.storage.put("record", record);
    await this.ctx.storage.setAlarm(nextAlarm(record));
    // Never delete an earlier session here: it could be the status that was just
    // set under a new token. Anything left over lapses within 20 minutes.
  }

  async stop(token, keepStatus) {
    const old = await this.ctx.storage.get("record");
    await this.wipe();
    if (!old || keepStatus) return false;
    await endSession(this.env, token, old.session);
    return true;
  }

  async wipe() {
    await this.ctx.storage.deleteAlarm();
    await this.ctx.storage.deleteAll();
  }

  async alarm() {
    const record = await this.ctx.storage.get("record");
    if (!record) return;

    if (Date.now() >= record.until * 1000) {
      await this.wipe();
      await endSession(this.env, record.token, record.session);
      return;
    }

    // The activity is re-sent unchanged, so its start time (and timer) carries on.
    const post = (session) =>
      discord(this.env, "/users/@me/headless-sessions", record.token, {
        activities: [activityNow(record)],
        ...(session ? { token: session } : {}),
      });

    let res, reply;
    let created = false;
    try {
      res = await post(record.session);
      if (res.status === 400 || res.status === 404) {
        created = true;
        res = await post(null);
      }
      reply = res.ok ? await res.json() : null;
    } catch {
      await this.ctx.storage.setAlarm(Date.now() + RETRY_MS);
      return;
    }

    // The user may have changed or stopped the status while we were waiting.
    const current = await this.ctx.storage.get("record");
    if (!current || current.rev !== record.rev) {
      // Remove what we posted if it would linger: the status was cleared, or we
      // had to open a new session for what is now an old status.
      if (reply && (!current || (created && reply.token !== current.session))) {
        await endSession(this.env, record.token, reply.token);
      }
      if (current) await this.ctx.storage.setAlarm(Date.now()); // re-send the newer status
      return;
    }

    if (reply) {
      if (reply.token !== record.session) {
        await this.ctx.storage.put("record", { ...record, session: reply.token });
      }
      await this.ctx.storage.setAlarm(nextAlarm(record));
    } else if (res.status === 429 || res.status >= 500) {
      const wait = Number(res.headers.get("Retry-After")) * 1000 || 0;
      await this.ctx.storage.setAlarm(Date.now() + Math.max(wait, RETRY_MS));
    } else {
      await this.wipe(); // token revoked or activity refused: nothing left to do
    }
  }
}

// Accepts only Discord tokens that were issued to Prism.
async function authenticate(request, env) {
  const match = /^Bearer\s+(\S+)$/i.exec(request.headers.get("Authorization") || "");
  if (!match) return { error: json({ error: "missing_token" }, 401) };
  const res = await discord(env, "/oauth2/@me", match[1]);
  if (res.status === 401) return { error: json({ error: "invalid_token" }, 401) };
  if (!res.ok) return { error: json({ error: "discord_unavailable" }, res.status === 429 ? 429 : 502) };
  const info = await res.json();
  if (info.application?.id !== CLIENT_ID || !info.user?.id) return { error: json({ error: "wrong_app" }, 403) };
  return { token: match[1], userId: info.user.id, expires: Date.parse(info.expires) / 1000 };
}

// Discord can't round an image, so hand it an App Store icon with the corners cut.
// Only Apple's image servers are accepted, so this can't be used as a proxy.
async function roundedIcon(path, env) {
  const match = /^\/icon\/(is\d(?:-ssl)?)\/(image\/[A-Za-z0-9._~%\/-]+)$/.exec(path);
  if (!match) return json({ error: "not_found" }, 404);
  if (!env.IMAGES) return json({ error: "unavailable" }, 503);
  try {
    const source = await fetch(`https://${match[1]}.mzstatic.com/${match[2]}`, {
      cf: { cacheTtl: 86400, cacheEverything: true },
    });
    if (!source.ok) return json({ error: "no_icon" }, 502);
    const corners = Uint8Array.from(atob(CORNERS), (c) => c.charCodeAt(0));
    const image = await env.IMAGES.input(source.body)
      .transform({ width: 512, height: 512 })
      .draw(env.IMAGES.input(new Blob([corners]).stream()), { composite: "xor" })
      .output({ format: "image/png" });
    return new Response(image.image(), {
      headers: { "Content-Type": "image/png", "Cache-Control": "public, max-age=604800" },
    });
  } catch (error) {
    console.error(error.message); // includes running out of the free monthly allowance
    return json({ error: "unavailable" }, 503);
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const route = `${request.method} ${url.pathname}`;
    try {
      if (route === "GET /") return json({ status: "ok", service: "prism-bridge", stayOnline: true });
      if (request.method === "GET" && url.pathname.startsWith("/icon/")) return await roundedIcon(url.pathname, env);
      if (url.pathname !== "/stay") return json({ error: "not_found" }, 404);

      const auth = await authenticate(request, env);
      if (auth.error) return auth.error;
      const user = env.STAY.get(env.STAY.idFromName(auth.userId));

      if (request.method === "DELETE") {
        const removed = await user.stop(auth.token, url.searchParams.get("keep") === "1");
        return json({ ok: true, removed });
      }
      if (request.method !== "PUT") return json({ error: "not_found" }, 404);

      const text = await request.text();
      if (text.length > MAX_BODY) return json({ error: "too_large" }, 413);
      let body;
      try {
        body = JSON.parse(text);
      } catch {
        return json({ error: "invalid_body" }, 400);
      }
      const { activity, session } = body ?? {};
      // Prism can post as one of Discord's games, so any application ID is fine.
      // The token has already been checked to be Prism's.
      const valid = (a) => typeof a?.application_id === "string" && /^\d{17,20}$/.test(a.application_id);
      const rotation = body?.rotation;
      const interval = Math.floor(Number(body?.interval));
      if (rotation !== undefined && !(Array.isArray(rotation) && rotation.length > 1 &&
          rotation.length <= MAX_ROTATION && rotation.every(valid) && interval >= 60 && interval <= 86400)) {
        return json({ error: "invalid_body" }, 400);
      }
      if (!valid(activity) || typeof session !== "string" || !session) {
        return json({ error: "invalid_body" }, 400);
      }
      const now = Date.now() / 1000;
      const until = Math.floor(Math.min(Number(body.until) || 0, now + MAX_STAY_S, auth.expires - 300));
      if (!(until > now)) return json({ error: "bad_until" }, 400);

      // A video (Watching with an end time) is removed once it finishes.
      const videoEnd = !rotation && activity.type === 3 ? Math.ceil(Number(activity.timestamps?.end) / 1000) : 0;
      const stop = videoEnd > now ? Math.min(until, videoEnd + 60) : until;

      await user.start({ token: auth.token, session, activity, until: stop, ...(rotation ? { rotation, interval } : {}) });
      return json({ ok: true, until: stop });
    } catch (error) {
      console.error(error.message);
      return json({ error: "internal_error" }, 500);
    }
  },
};
