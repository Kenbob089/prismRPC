// Prism "Stay online": renews a user's Discord status so it outlasts 20 minutes.
// Optional and per user. Each user gets one Durable Object with its own alarm.
import { DurableObject } from "cloudflare:workers";
import { CORNERS } from "./corners.js";

const CLIENT_ID = "1585052465496195116";
const RENEW_MS = 12 * 60 * 1000; // sessions last 20 minutes, leaving room to retry
const RETRY_MS = 2 * 60 * 1000;
const LAPSE_MS = 19 * 60 * 1000; // a session left this long may have expired by itself
const AUTH_MS = 10 * 60 * 1000;
const MAX_STAY_S = 7 * 24 * 60 * 60;
const MAX_BODY = 32 * 1024;
const MAX_ROTATION = 10;
const MAX_IMAGE = 5 * 1024 * 1024;
const MAX_STORED = 1.9 * 1024 * 1024; // a stored value can be 2 MB at most
const LIFE_MS = 20 * 60 * 1000; // how long Discord keeps a session
const AFTER_MS = 15 * 1000;
const EVENTS = 12;
const SITE_MS = 10 * 60 * 1000; // how long a website shows after Safari last mentioned it
const SITE_GAP_MS = 5 * 1000; // quick page changes are gathered into one update
const LEAVE_MS = 20 * 1000; // how long a website stays after its page is left
const KEEP = { user: 50, icon: 100 }; // pictures kept per person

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

// True once the session is gone. Discord answers 400 or 404 if it already was.
async function endSession(env, token, session) {
  if (!session) return true;
  try {
    const res = await discord(env, "/users/@me/headless-sessions/delete", token, { token: session });
    return res.ok || res.status === 400 || res.status === 404;
  } catch {
    return false;
  }
}

// A local-time clock counts from midnight, so it starts over each day.
function rolled(activity) {
  const start = Number(activity.timestamps?.start);
  const days = Math.floor((Date.now() - start) / 86400000);
  if (!(days > 0)) return activity;
  return { ...activity, timestamps: { ...activity.timestamps, start: String(start + days * 86400000) } };
}

// With a rotation, which entry is due now. Its timer restarts with each turn.
function activityNow(record) {
  if (record.site && Date.now() < record.site.until) return record.site.activity;
  if (!record.rotation) return record.clock ? rolled(record.activity) : record.activity;
  const step = record.interval * 1000;
  const turn = Math.floor((Date.now() - record.startedAt) / step);
  const index = turn % record.rotation.length;
  const activity = record.rotation[index];
  if (record.clocks?.[index]) return rolled(activity);
  if (!activity.timestamps) return activity;
  const timestamps = {};
  for (const [key, value] of Object.entries(activity.timestamps)) {
    timestamps[key] = String(Number(value) + turn * step);
  }
  return { ...activity, timestamps };
}

// The parts Discord always takes.
function plain({ name, platform, details, state, timestamps }) {
  return { name, type: 0, application_id: CLIENT_ID, platform, details, state, timestamps };
}

// A website's status: Safari large, the site's own icon small, and its name below.
// A hidden site (no name) is plain Safari.
function visit(icon, name, at, started) {
  const favicon = name && "https://t2.gstatic.com/faviconV2?client=SOCIAL&type=FAVICON&fallback_opts=TYPE,SIZE,URL" +
    `&url=https://${name}&size=128`;
  const activity = {
    name: "Safari", type: 0, application_id: CLIENT_ID, platform: "ios", ...(name ? { details: name } : {}),
    timestamps: { start: String(started) },
    assets: {
      ...(icon ? { large_image: icon, large_text: "Safari" } : {}),
      ...(name ? { small_image: favicon, small_text: name } : {}),
    },
  };
  return { name, activity, until: at + SITE_MS };
}

// The next renewal, or the next turn of a rotation if that comes first.
function nextAlarm(record) {
  let at = Math.min(Date.now() + RENEW_MS, record.until * 1000);
  // Until an update is seen to extend a session's life, also check just after it
  // would expire, so that if it did the status is back within seconds.
  const expiry = (record.createdAt ?? 0) + LIFE_MS + AFTER_MS;
  if (!record.extends && expiry > Date.now()) at = Math.min(at, expiry);
  // Back to the usual status once a website has lapsed.
  if (record.site && record.site.until > Date.now()) at = Math.min(at, record.site.until);
  if (record.rotation) {
    const step = record.interval * 1000;
    const turns = Math.floor((Date.now() - record.startedAt) / step) + 1;
    at = Math.min(at, record.startedAt + turns * step);
  }
  return at;
}

export class StayOnline extends DurableObject {
  async start(next) {
    const now = Date.now();
    const old = await this.ctx.storage.get("record");
    const same = old?.session === next.session;
    const record = {
      ...next,
      startedAt: now,
      postedAt: now,
      createdAt: same ? old.createdAt ?? now : now,
      made: same ? old.made ?? false : false,
      extends: old?.extends ?? false,
      rev: crypto.randomUUID(),
    };
    // A website on screen stays through a renewal of the same status.
    if (same && old.site && now < old.site.until) record.site = old.site;
    await this.ctx.storage.put("record", record);
    await this.ctx.storage.setAlarm(record.site ? now + SITE_GAP_MS : nextAlarm(record));
    await this.note("Started");
    // Prism deletes its own old sessions. Only one opened here, which Prism has
    // never heard of, is this object's to take down.
    if (old?.made && !same) await this.end(next.token, old.session);
    return this.key();
  }

  // Proof, given to the Prism that started a status, that it may stop it.
  async key() {
    let key = await this.ctx.storage.get("key");
    if (!key) {
      key = crypto.randomUUID();
      await this.ctx.storage.put("key", key);
    }
    return key;
  }

  async holds(key) {
    return Boolean(key) && key === (await this.ctx.storage.get("key"));
  }

  // What Prism last sent, and a sign-in to show websites with, while the user
  // has website detection on. No Stay online needed.
  async watch(next) {
    const now = Date.now();
    const old = await this.ctx.storage.get("watch");
    const same = Boolean(old) && ((next.session && old.session === next.session) ||
      JSON.stringify(old.activity) === JSON.stringify(next.activity));
    await this.ctx.storage.put("watch", { ...next, at: now });
    const record = await this.ctx.storage.get("record");
    if (!same) {
      // A different status means the user has moved on, so the browsing clock restarts.
      await this.ctx.storage.delete("seen");
      if (record?.own) await this.discard(record);
    } else if (record?.site && now < record.site.until) {
      // Prism has just re-sent its own status over the website, so send that again.
      if (record.own) {
        await this.ctx.storage.put("record", { ...record, activity: next.activity, session: next.session,
          postedAt: now, base: now + LIFE_MS, rev: crypto.randomUUID() });
      }
      await this.ctx.storage.setAlarm(now + SITE_GAP_MS);
    }
    return this.key();
  }

  async unwatch() {
    await this.ctx.storage.delete(["watch", "seen"]);
    const record = await this.ctx.storage.get("record");
    if (record?.own) await this.discard(record);
    else if (record?.site) await this.leave(record);
  }

  // Ends a status that only existed to show a website.
  async discard(record) {
    await this.wipe();
    if (record.session) await this.end(record.token, record.session);
  }

  // Back to whatever was showing before the website.
  async leave(record) {
    const next = { ...record, rev: crypto.randomUUID() };
    if (record.own) next.site = { ...record.site, until: 0 };
    else delete next.site;
    await this.ctx.storage.put("record", next);
    await this.ctx.storage.setAlarm(Date.now());
  }

  // The page showing this website was left. Another report soon after cancels this.
  async away(key, host) {
    if (!(await this.holds(key))) return 403;
    const name = host?.toLowerCase().replace(/^www\./, "") ?? null;
    const record = await this.ctx.storage.get("record");
    const now = Date.now();
    const until = now + LEAVE_MS;
    if (!record?.site || record.site.name !== name || record.site.until <= until) return 200;
    await this.ctx.storage.put("record", { ...record, site: { ...record.site, until } });
    const seen = await this.ctx.storage.get("seen");
    if (seen) await this.ctx.storage.put("seen", { ...seen, at: now });
    const due = await this.ctx.storage.getAlarm();
    if (!due || until < due) await this.ctx.storage.setAlarm(until);
    return 200;
  }

  // The website Safari says is open: a name, "" for a hidden one, or null to
  // leave at once. It takes over for a while.
  async site(key, host) {
    if (!(await this.holds(key))) return 403;
    const now = Date.now();
    const watch = await this.ctx.storage.get("watch");
    if (!watch || watch.expires * 1000 <= now) return 403;
    let record = await this.ctx.storage.get("record");
    if (host === null) {
      if (record?.site) await this.leave(record);
      return 200;
    }
    const name = host.toLowerCase().replace(/^www\./, "") || null;
    // The clock carries on from site to site, and starts again after a break.
    const seen = await this.ctx.storage.get("seen");
    const since = seen && now - seen.at < SITE_MS ? seen.since : now;
    await this.ctx.storage.put("seen", { at: now, since });
    const fresh = !record;
    if (fresh) {
      const live = Boolean(watch.session) && now - watch.at < LIFE_MS;
      record = {
        own: true, token: watch.token,
        session: live ? watch.session : null, activity: live ? watch.activity : null,
        until: Math.floor(Math.min(watch.expires, now / 1000 + MAX_STAY_S)),
        startedAt: now, postedAt: live ? watch.at : 0, createdAt: live ? watch.at : now,
        base: live ? watch.at + LIFE_MS : 0, made: false, extends: false, rev: crypto.randomUUID(),
      };
    }
    // A video that is still playing stays.
    if (record.activity?.type === 3 && Number(record.activity.timestamps?.end) > now) return 200;
    const old = record.site;
    const same = Boolean(old) && old.name === name && now < old.until;
    const next = { ...record, site: visit(watch.icon, name, now, since) };
    // A new site needs sending, and anything already being sent is out of date.
    if (!same) next.rev = crypto.randomUUID();
    await this.ctx.storage.put("record", next);
    // Never later than what was already due, so a renewal isn't pushed back.
    const due = fresh ? null : await this.ctx.storage.getAlarm();
    const wanted = same ? next.site.until : Math.max(now, record.postedAt + SITE_GAP_MS);
    if (!due || wanted < due) await this.ctx.storage.setAlarm(wanted);
    return 200;
  }

  // Deletes a session, and keeps trying for a while if Discord won't.
  async end(token, session) {
    if (await endSession(this.env, token, session)) return;
    const doomed = (await this.ctx.storage.get("doomed")) ?? [];
    await this.ctx.storage.put("doomed", [...doomed, { token, session, tries: 0 }].slice(-5));
    await this.note("Discord wouldn't delete the status yet; trying again");
    if (!(await this.ctx.storage.getAlarm())) await this.ctx.storage.setAlarm(Date.now() + RETRY_MS);
  }

  async retryDoomed() {
    const doomed = (await this.ctx.storage.get("doomed")) ?? [];
    const left = [];
    for (const item of doomed) {
      if (!(await endSession(this.env, item.token, item.session)) && item.tries < 5) {
        left.push({ ...item, tries: item.tries + 1 });
      }
    }
    if (left.length) await this.ctx.storage.put("doomed", left);
    else await this.ctx.storage.delete("doomed");
    return left.length > 0;
  }

  async stop(token, keepStatus) {
    const old = await this.ctx.storage.get("record");
    await this.wipe();
    if (old) await this.note("Stopped by Prism");
    if (!old || keepStatus) return { removed: false, sessions: [] };
    await this.end(token, old.session);
    return { removed: true, sessions: old.session ? [old.session] : [] };
  }

  // Forgets the status and its token, keeping only the history.
  async wipe() {
    await this.ctx.storage.deleteAlarm();
    await this.ctx.storage.delete(["record", "auth"]);
  }

  async note(text) {
    const events = (await this.ctx.storage.get("events")) ?? [];
    await this.ctx.storage.put("events", [...events, { at: Date.now(), text }].slice(-EVENTS));
  }

  async report() {
    const record = await this.ctx.storage.get("record");
    const events = (await this.ctx.storage.get("events")) ?? [];
    const keeping = Boolean(record) && !record.own;
    return { active: keeping, until: keeping ? record.until : null, events };
  }

  async alarm() {
    const waiting = await this.retryDoomed();
    const record = await this.ctx.storage.get("record");
    if (!record) {
      if (waiting) await this.ctx.storage.setAlarm(Date.now() + RETRY_MS);
      return;
    }

    if (Date.now() >= record.until * 1000) {
      await this.wipe();
      await this.note("Time was up, so the status was removed");
      await this.end(record.token, record.session);
      return;
    }

    // With the website gone, put back what was there, or take the status down.
    if (record.own && !(record.site && Date.now() < record.site.until)) {
      if (record.activity && record.session && Date.now() < record.base) {
        await this.wipe();
        try {
          await discord(this.env, "/users/@me/headless-sessions", record.token,
            { activities: [record.activity], token: record.session });
        } catch {
          await this.end(record.token, record.session);
        }
      } else {
        await this.discard(record);
      }
      return;
    }

    // The activity is re-sent unchanged, so its start time (and timer) carries on.
    const post = (session, activity = activityNow(record)) =>
      discord(this.env, "/users/@me/headless-sessions", record.token, {
        activities: [activity],
        ...(session ? { token: session } : {}),
      });

    // Prism deletes this session when its status is replaced or cleared. So if it
    // is gone while it can't have expired, that was deliberate: don't bring it back.
    // Until an update has been seen to extend a session's life, one older than
    // that might simply have expired.
    const now = Date.now();
    const lapsed = !record.session || now - record.postedAt >= LAPSE_MS ||
      (!record.extends && now - record.createdAt >= LAPSE_MS);

    let res, reply;
    let created = !record.session;
    try {
      res = await post(record.session);
      // One part of one status in a rotation may be refused; send the rest of it.
      if (res.status === 400 && (await res.clone().text()).includes('"activities"')) {
        res = await post(record.session, plain(activityNow(record)));
      }
      if (record.session && (res.status === 400 || res.status === 404)) {
        if (!lapsed) return await this.drop(record, "Prism had removed the status, so it stayed removed");
        created = true;
        res = await post(null);
      }
      reply = res.ok ? await res.json() : null;
    } catch {
      await this.ctx.storage.setAlarm(Date.now() + RETRY_MS);
      await this.note("Couldn't reach Discord; trying again");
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
      // Discord may hand back a different ID for the same session. That is fine.
      // A visit to the same site may have been noted while Discord answered.
      const next = {
        ...current,
        session: reply.token,
        postedAt: now,
        createdAt: created ? now : record.createdAt,
        made: record.made || created,
        extends: record.extends || (!created && now - record.createdAt >= LIFE_MS),
      };
      await this.ctx.storage.put("record", next);
      await this.ctx.storage.setAlarm(nextAlarm(next));
      await this.note(created ? "Renewed in a new session" : "Renewed");
    } else if (res.status === 429 || res.status >= 500) {
      const wait = Number(res.headers.get("Retry-After")) * 1000 || 0;
      await this.ctx.storage.setAlarm(Date.now() + Math.max(wait, RETRY_MS));
      await this.note(`Discord was busy (${res.status}); trying again`);
    } else {
      await this.wipe(); // token revoked or activity refused: nothing left to do
      await this.note(`Discord refused (${res.status}), so Stay online stopped`);
    }
  }

  // Forgets a status, unless a newer one arrived in the meantime.
  async drop(record, why) {
    const current = await this.ctx.storage.get("record");
    if (current?.rev !== record.rev) return;
    await this.wipe();
    await this.note(why);
  }

  // Who a token belongs to, so Discord isn't asked on every request. Shared
  // servers are easily rate limited, and a missed "stop" leaves an old status up.
  async recall() {
    const known = await this.ctx.storage.get("auth");
    return known && known.checked + AUTH_MS > Date.now() ? known : null;
  }

  async remember(userId, expires) {
    await this.ctx.storage.put("auth", { userId, expires, checked: Date.now() });
  }
}

// Discord can only show pictures that have a web link, so this stores the ones
// people upload (and the dark app icons their device makes). One object per person.
export class ImageStore extends DurableObject {
  async put(kind, id, type, bytes) {
    await this.ctx.storage.put(`${kind}:${id}`, { type, bytes, at: Date.now() });
    const all = await this.ctx.storage.list({ prefix: `${kind}:` });
    const extra = [...all].sort((a, b) => b[1].at - a[1].at).slice(KEEP[kind]).map(([key]) => key);
    if (extra.length) await this.ctx.storage.delete(extra);
  }

  async get(kind, id) {
    return (await this.ctx.storage.get(`${kind}:${id}`)) ?? null;
  }
}

const hex = async (data) =>
  [...new Uint8Array(await crypto.subtle.digest("SHA-256", data))]
    .slice(0, 16).map((b) => b.toString(16).padStart(2, "0")).join("");

const starts = (bytes, ...sign) => sign.every((v, i) => bytes[i] === v);
const kindOf = (b) =>
  starts(b, 0x89, 0x50, 0x4e, 0x47) ? "image/png"
    : starts(b, 0xff, 0xd8, 0xff) ? "image/jpeg"
      : starts(b, 0x47, 0x49, 0x46) ? "image/gif" : null;
const extensions = { "image/png": "png", "image/jpeg": "jpg", "image/gif": "gif" };

// Crops to a 1024 px square and compresses. Returns null if it couldn't.
async function compress(bytes, env, format) {
  if (!env.IMAGES) return null;
  try {
    const result = await env.IMAGES.input(new Response(bytes).body)
      .transform({ width: 1024, height: 1024, fit: "cover" })
      .output({ format, quality: 85 });
    const small = await result.response().arrayBuffer();
    return small.byteLength && small.byteLength <= MAX_STORED ? small : null;
  } catch (error) {
    console.error(`compress: ${error.message}`);
    return null;
  }
}

// Links name a hash of the user's ID, never the ID itself.
async function serveImage(path, env) {
  const match = /^\/img\/([0-9a-f]{32})\/(user|icon)\/([0-9a-f]{32})\.(png|jpg|gif)$/.exec(path);
  if (!match) return json({ error: "not_found" }, 404);
  const [, owner, kind, id] = match;
  const image = await env.UPLOADS.get(env.UPLOADS.idFromName(owner)).get(kind, id);
  if (!image) return json({ error: "not_found" }, 404);
  return new Response(image.bytes, {
    headers: {
      "Content-Type": image.type,
      "Cache-Control": "public, max-age=86400",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

async function storeImage(request, url, env, userId) {
  const kind = url.searchParams.get("kind") === "icon" ? "icon" : "user";
  if (Number(request.headers.get("Content-Length")) > MAX_IMAGE) return json({ error: "too_large" }, 413);
  let bytes = await request.arrayBuffer();
  if (bytes.byteLength > MAX_IMAGE) return json({ error: "too_large" }, 413);
  let type = kindOf(new Uint8Array(bytes.slice(0, 4)));
  if (!type) return json({ error: "not_an_image" }, 415);

  // Photos are made smaller. Dark icons arrive ready, and animations are kept
  // as they are when they fit.
  const asIs = bytes.byteLength <= MAX_STORED && (kind === "icon" || type === "image/gif");
  if (!asIs) {
    const format = type === "image/png" && kind === "icon" ? "image/png" : "image/jpeg";
    const small = await compress(bytes, env, format);
    if (small) {
      bytes = small;
      type = format;
    } else if (bytes.byteLength > MAX_STORED) {
      return json({ error: "too_large" }, 413);
    }
  }
  const owner = await hex(new TextEncoder().encode(`prism:${userId}`));
  const id = await hex(bytes);
  await env.UPLOADS.get(env.UPLOADS.idFromName(owner)).put(kind, id, type, bytes);
  return json({ path: `/img/${owner}/${kind}/${id}.${extensions[type]}` });
}

// Safari's extension has no Discord sign-in: the code copied from Prism is its proof.
async function site(request, env) {
  const cors = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "POST",
    "Access-Control-Allow-Headers": "Content-Type, X-Prism-Key",
  };
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  const reply = (status) => {
    const response = json(status === 200 ? { ok: true } : { error: "refused" }, status);
    for (const [name, value] of Object.entries(cors)) response.headers.set(name, value);
    return response;
  };
  if (request.method !== "POST") return reply(404);
  const [userId, key] = (request.headers.get("X-Prism-Key") || "").split(".");
  if (!/^\d{1,24}$/.test(userId || "") || !key) return reply(403);
  const text = await request.text();
  let body;
  try {
    body = text.length <= 500 ? JSON.parse(text) : undefined;
  } catch {
    body = undefined;
  }
  // A site's name only (no paths, searches or sign-in details).
  const named = (host) =>
    typeof host === "string" && host.length <= 100 && /^[a-z0-9-]+(\.[a-z0-9-]+)+$/i.test(host);
  const user = env.STAY.get(env.STAY.idFromName(userId));
  if (body && "left" in body) {
    if (body.left !== null && !named(body.left)) return reply(400);
    return reply(await user.away(key, body.left));
  }
  const host = body?.host;
  if (host === null) return reply(await user.site(key, body.hidden === true ? "" : null));
  if (!named(host)) return reply(400);
  return reply(await user.site(key, host));
}

// Lets the connect page say whether its link is real, changing nothing.
async function checkKey(request, env) {
  const [userId, key] = (request.headers.get("X-Prism-Key") || "").split(".");
  const valid = /^\d{1,24}$/.test(userId || "") && Boolean(key) &&
    (await env.STAY.get(env.STAY.idFromName(userId)).holds(key));
  return json(valid ? { ok: true } : { error: "refused" }, valid ? 200 : 403);
}

const page = (title, body, script = "") => {
  const nonce = crypto.randomUUID().replaceAll("-", "");
  return new Response(`<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>${title}</title>
<style>:root{color-scheme:light dark}body{font:-apple-system-body;font-family:system-ui;margin:0;padding:32px 20px;line-height:1.5}</style>
</head><body>${body}${script ? `<script nonce="${nonce}">${script}</script>` : ""}</body></html>`, {
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
      "Referrer-Policy": "no-referrer",
      "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; connect-src 'self'; " +
        `script-src 'nonce-${nonce}'; frame-ancestors 'none'`,
    },
  });
};

// Prism's "Connect Safari" opens this; the extension reads the code after the #,
// which browsers don't send with the page. Without a real code it says so.
const connectPage = () => page("Prism",
  `<h2>Prism</h2>
<p id="prism">This link isn't valid, or you don't have access. To connect Safari, open Prism and tap Connect Safari. If you already connected, you can close this page.</p>`,
  `(async () => {
  const code = location.hash.slice(1);
  if (!/^\\d{1,24}\\.[0-9a-f-]{36}$/.test(code)) return;
  const check = await fetch("/site/check", { headers: { "X-Prism-Key": code } });
  const note = document.getElementById("prism");
  if (check.ok && !note.dataset.done) {
    note.textContent = "Not connected yet. In the iOS Settings app, open Apps, Safari, Extensions, turn on Prism Websites and allow it on all websites. Then reload this page.";
  }
})().catch(() => {});`);

const statusPage = () => page("Prism server",
  `<h2>Prism server</h2><p>\u{1F7E2} Online</p><p>There's nothing to do here. Use the Prism app.</p>`);

const validActivity = (a) => typeof a?.application_id === "string" && /^\d{17,20}$/.test(a.application_id);

// Prism turns website detection on (and keeps it current), or off.
async function watch(request, env) {
  if (request.method !== "PUT" && request.method !== "DELETE") return json({ error: "not_found" }, 404);
  const who = await authenticate(request, env);
  if (who.error) return who.error;
  const user = env.STAY.get(env.STAY.idFromName(who.userId));
  if (request.method === "DELETE") {
    await user.unwatch();
    return json({ ok: true });
  }
  const text = await request.text();
  if (text.length > MAX_BODY) return json({ error: "too_large" }, 413);
  let body;
  try {
    body = JSON.parse(text) ?? {};
  } catch {
    return json({ error: "invalid_body" }, 400);
  }
  const activity = validActivity(body.activity) ? body.activity : null;
  const session = activity && typeof body.session === "string" && body.session ? body.session : null;
  const icon = typeof body.icon === "string" && body.icon.startsWith("https://") && body.icon.length <= 300
    ? body.icon : undefined;
  const key = await user.watch({ token: who.token, expires: who.expires, activity, session, icon });
  return json({ ok: true, key: `${who.userId}.${key}` });
}

// Accepts only Discord tokens that were issued to Prism.
async function authenticate(request, env) {
  const match = /^Bearer\s+(\S+)$/i.exec(request.headers.get("Authorization") || "");
  if (!match) return { error: json({ error: "missing_token" }, 401) };
  const token = match[1];
  // Stored under a hash of the token, never the token itself.
  const cache = env.STAY.get(env.STAY.idFromName(`auth:${await hex(new TextEncoder().encode(token))}`));
  const known = await cache.recall();
  if (known) return { token, userId: known.userId, expires: known.expires };
  const res = await discord(env, "/oauth2/@me", token);
  if (res.status === 401) return { error: json({ error: "invalid_token" }, 401) };
  if (!res.ok) return { error: json({ error: "discord_unavailable" }, res.status === 429 ? 429 : 502) };
  const info = await res.json();
  if (info.application?.id !== CLIENT_ID || !info.user?.id) return { error: json({ error: "wrong_app" }, 403) };
  const expires = Date.parse(info.expires) / 1000;
  await cache.remember(info.user.id, expires);
  return { token, userId: info.user.id, expires };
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
      if (route === "GET /") {
        return request.headers.get("Accept")?.includes("text/html") ? statusPage()
          : json({ status: "ok", service: "prism-bridge", stayOnline: true });
      }
      if (request.method === "GET" && url.pathname.startsWith("/icon/")) return await roundedIcon(url.pathname, env);
      if ((request.method === "GET" || request.method === "HEAD") && url.pathname.startsWith("/img/")) {
        return await serveImage(url.pathname, env);
      }
      if (url.pathname === "/img" && request.method === "PUT") {
        const who = await authenticate(request, env);
        return who.error ?? (await storeImage(request, url, env, who.userId));
      }
      if (route === "GET /connect") return connectPage();
      if (route === "GET /site/check") return await checkKey(request, env);
      if (url.pathname === "/site") return await site(request, env);
      if (route === "GET /site/key") {
        const who = await authenticate(request, env);
        if (who.error) return who.error;
        const key = await env.STAY.get(env.STAY.idFromName(who.userId)).key();
        return json({ key: `${who.userId}.${key}` });
      }
      if (url.pathname === "/watch") return await watch(request, env);
      if (url.pathname !== "/stay") return json({ error: "not_found" }, 404);

      // Stopping with the key from starting needs no help from Discord, which
      // often turns this server away for asking too much.
      if (request.method === "DELETE") {
        const [userId, key] = (request.headers.get("X-Prism-Key") || "").split(".");
        const token = /^Bearer\s+(\S+)$/i.exec(request.headers.get("Authorization") || "")?.[1];
        const keep = url.searchParams.get("keep") === "1";
        if (token && /^\d+$/.test(userId || "")) {
          const stub = env.STAY.get(env.STAY.idFromName(userId));
          if (await stub.holds(key)) return json({ ok: true, ...(await stub.stop(token, keep)) });
        }
      }

      const auth = await authenticate(request, env);
      if (auth.error) return auth.error;
      const user = env.STAY.get(env.STAY.idFromName(auth.userId));

      if (request.method === "GET") return json(await user.report());

      if (request.method === "DELETE") {
        const stopped = await user.stop(auth.token, url.searchParams.get("keep") === "1");
        return json({ ok: true, ...stopped });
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
      const rotation = body?.rotation;
      const interval = Math.floor(Number(body?.interval));
      if (rotation !== undefined && !(Array.isArray(rotation) && rotation.length > 1 &&
          rotation.length <= MAX_ROTATION && rotation.every(validActivity) && interval >= 60 && interval <= 86400)) {
        return json({ error: "invalid_body" }, 400);
      }
      if (!validActivity(activity) || typeof session !== "string" || !session) {
        return json({ error: "invalid_body" }, 400);
      }
      const now = Date.now() / 1000;
      const until = Math.floor(Math.min(Number(body.until) || 0, now + MAX_STAY_S, auth.expires - 300));
      if (!(until > now)) return json({ error: "bad_until" }, 400);

      // A video (Watching with an end time) is removed once it finishes.
      const videoEnd = !rotation && activity.type === 3 ? Math.ceil(Number(activity.timestamps?.end) / 1000) : 0;
      const stop = videoEnd > now ? Math.min(until, videoEnd + 60) : until;

      const clock = body.clock === true;
      const clocks = Array.isArray(body.clocks) ? body.clocks.slice(0, MAX_ROTATION) : undefined;
      const key = await user.start({ token: auth.token, session, activity, until: stop, clock, ...(rotation ? { rotation, interval, clocks } : {}) });
      return json({ ok: true, until: stop, key: `${auth.userId}.${key}` });
    } catch (error) {
      console.error(error.message);
      return json({ error: "internal_error" }, 500);
    }
  },
};
