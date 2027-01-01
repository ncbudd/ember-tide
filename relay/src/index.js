// Ember & Tide push relay: a Cloudflare Worker that forwards already-encrypted phone pushes to Firebase (Android) and
// to Apple (iPhone).
//
// Servers without their own Firebase key sign a request with a per-install key; we check it, then send each token its
// message. iPhones always come this way: only whoever signs the iPhone app can hold Apple's sending key. The payload is end-to-end encrypted by the server for each phone, so this code only ever handles
// ciphertext. Nothing here logs request bodies, tokens or payloads: only counts and error codes.

export const VERSION = "1.2.0";
const MAX_BODY = 8 * 1024;
const MAX_TOKENS = 10;
const MAX_SKEW = 5 * 60;            // seconds either side of now
const REGISTER_PER_DAY = 5;         // per client address (/64 for IPv6)
const REGISTER_GLOBAL_PER_DAY = 500;
const SEND_PER_DAY = 500;           // per install
const SEND_GLOBAL_PER_DAY = 200000;
const TOKEN_RE = /^[A-Za-z0-9_:-]{100,400}$/;
const APNS_TOKEN_RE = /^[0-9a-f]{64,200}$/;
const APNS_JWT_AGE = 40 * 60;       // seconds one sign-in with Apple is used: Apple wants a new one every 20 to 60 minutes
const TTL = 21600;                  // a message that waited 6 hours for the phone is dropped
const B64U_RE = /^[A-Za-z0-9_-]{1,6000}$/;
const SCOPE = "https://www.googleapis.com/auth/firebase.messaging";

const enc = new TextEncoder();
const json = (obj, status = 200) => new Response(JSON.stringify(obj), { status, headers: { "content-type": "application/json" } });
const b64u = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const hex = (bytes) => [...new Uint8Array(bytes)].map((b) => b.toString(16).padStart(2, "0")).join("");
const unhex = (s) => (/^([0-9a-f]{2})+$/i.test(s) ? Uint8Array.from(s.match(/../g), (h) => parseInt(h, 16)) : null);
const randomB64u = (n) => b64u(crypto.getRandomValues(new Uint8Array(n)));
const day = (now) => Math.floor(now / 86400);

// The FCM v1 message. Must stay identical to build_message() in core/embertide/fcm.py (a shared fixture checks both).
export function buildMessage(token, e, urgent) {
  return { message: { token, data: { e }, android: { priority: urgent ? "high" : "normal", ttl: `${TTL}s` } } };
}

// What an iPhone gets. iOS doesn't reliably wake an app for a silent push, so this is an alert with neutral words: the
// app's notification extension decrypts `e` and puts the real title, text and buttons in before anything is shown.
// Not urgent (an update of a message already shown): no sound.
export function buildApns(e, urgent) {
  return { aps: { alert: { title: "Ember & Tide", body: "New message" }, "mutable-content": 1, ...(urgent ? { sound: "default" } : {}) }, e };
}

// Constant-time check of the hex HMAC-SHA256 of the raw body (subtle.verify compares in constant time).
export async function signatureOk(keyB64u, rawBody, sigHex) {
  const sig = unhex(sigHex || "");
  if (!sig || sig.length !== 32) return false;
  const key = await crypto.subtle.importKey("raw", enc.encode(keyB64u), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  return crypto.subtle.verify("HMAC", key, sig, rawBody);
}

export function timestampOk(ts, nowSec) {
  return Number.isFinite(ts) && Math.abs(nowSec - ts) <= MAX_SKEW;
}

// A KV counter with a 2-day expiry (KV is not atomic: this is a fair-use limit, not a hard guarantee).
async function bump(kv, key, limit, delta = 1) {
  const n = parseInt((await kv.get(key)) || "0", 10);
  if (n + delta > limit) return false;
  await kv.put(key, String(n + delta), { expirationTtl: 2 * 86400 });
  return true;
}

function parseIp4(s) {
  const parts = s.split(".");
  if (parts.length !== 4) return null;
  const nums = parts.map((p) => (/^\d{1,3}$/.test(p) ? Number(p) : -1));
  if (nums.some((n) => n < 0 || n > 255)) return null;
  return [((nums[0] << 8) | nums[1]).toString(16), ((nums[2] << 8) | nums[3]).toString(16)];
}

// Bucket IPv6 by its /64 prefix (first four hextets, normalised) so address rotation inside one /64 shares a limit.
export function ipBucket(ip) {
  const s = String(ip || "unknown").trim().split("%")[0];
  if (!s) return "unknown";
  if (!s.includes(":")) return s;
  const halves = s.split("::");
  if (halves.length > 2) return s.toLowerCase();
  const expandSide = (side) => {
    if (!side) return [];
    const parts = side.split(":");
    const last = parts[parts.length - 1];
    if (last.includes(".")) {
      const v4 = parseIp4(last);
      if (!v4) return null;
      parts.splice(parts.length - 1, 1, ...v4);
    }
    return parts;
  };
  const head = expandSide(halves[0]);
  const tail = halves.length === 2 ? expandSide(halves[1]) : [];
  if (!head || !tail) return s.toLowerCase();
  const missing = halves.length === 2 ? 8 - (head.length + tail.length) : 0;
  if (missing < (halves.length === 2 ? 1 : 0) || head.length + tail.length + missing !== 8) return s.toLowerCase();
  const full = [...head, ...Array(missing).fill("0"), ...tail];
  if (full.some((h) => !/^[0-9a-f]{1,4}$/i.test(h))) return s.toLowerCase();
  return full.slice(0, 4).map((h) => h.toLowerCase().padStart(4, "0")).join(":") + "/64";
}

async function readBody(request) {
  const cl = request.headers.get("content-length");
  if (cl !== null && cl !== "") {
    if (!/^\d+$/.test(cl.trim()) || Number(cl) > MAX_BODY) return null;
  }
  if (request.body && typeof request.body.getReader === "function") {
    const reader = request.body.getReader();
    const chunks = [];
    let total = 0;
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > MAX_BODY) {
        await reader.cancel().catch(() => {});
        return null;
      }
      chunks.push(value);
    }
    const out = new Uint8Array(total);
    let off = 0;
    for (const c of chunks) {
      out.set(c, off);
      off += c.byteLength;
    }
    return out.buffer;
  }
  const raw = await request.arrayBuffer();
  if (raw.byteLength > MAX_BODY) return null;
  return raw;
}

async function hitLimit(binding, key) {
  if (!binding) return false;
  const { success } = await binding.limit({ key });
  return !success;
}

async function hashIp(ip, env) {
  return hex(await crypto.subtle.digest("SHA-256", enc.encode(`${env.IP_SALT}|${ip}`))).slice(0, 32);
}

async function register(request, env, now) {
  if (typeof env.IP_SALT !== "string" || !env.IP_SALT) return json({ error: "relay is not configured (IP_SALT)" }, 500);
  if (!(await readBody(request))) return json({ error: "body too large" }, 413);
  const bucket = ipBucket(request.headers.get("CF-Connecting-IP") || "unknown");
  if (await hitLimit(env.REGISTER_LIMIT, bucket)) return json({ error: "too many registrations, slow down" }, 429);
  const ipHash = await hashIp(bucket, env);
  const d = day(now);
  if (!(await bump(env.RELAY_KV, `r:${ipHash}:${d}`, REGISTER_PER_DAY))) return json({ error: "too many registrations today" }, 429);
  // Global daily cap in KV is fair-use, not exact (KV counters are not atomic).
  if (!(await bump(env.RELAY_KV, `g:r:${d}`, REGISTER_GLOBAL_PER_DAY))) return json({ error: "daily registration limit reached" }, 429);
  const install_id = randomB64u(16);
  const install_key = randomB64u(32);
  await env.RELAY_KV.put(`i:${install_id}`, JSON.stringify({ key: install_key, created: now, ip_hash: ipHash }));
  return json({ install_id, install_key });
}

// ---- Firebase access token: sign a service-account JWT with RS256 (WebCrypto), cache it until it expires ----
let cached = null; // { token, exp, for }

function pemToDer(pem) {
  const body = pem.replace(/-----[A-Z ]+-----/g, "").replace(/\s+/g, "");
  return Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
}

const serviceAccount = (env) => { try { return JSON.parse(env.FCM_SERVICE_ACCOUNT); } catch { return null; } };

async function accessToken(sa, now) {
  if (cached && cached.for === sa.client_email && cached.exp > now + 60) return cached.token;
  const head = b64u(enc.encode(JSON.stringify({ alg: "RS256", typ: "JWT" })));
  const tokenUri = sa.token_uri || "https://oauth2.googleapis.com/token";
  const claim = b64u(enc.encode(JSON.stringify({ iss: sa.client_email, scope: SCOPE, aud: tokenUri, iat: now, exp: now + 3600 })));
  const key = await crypto.subtle.importKey("pkcs8", pemToDer(sa.private_key), { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, enc.encode(`${head}.${claim}`));
  const r = await fetch(tokenUri, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: `${head}.${claim}.${b64u(sig)}` }),
  });
  if (!r.ok) throw new Error(`token ${r.status}`);
  const j = await r.json();
  cached = { token: j.access_token, exp: now + Number(j.expires_in || 3600), for: sa.client_email };
  return cached.token;
}

// Same decisions as Fcm.send in core/embertide/fcm.py: "gone" means the phone's registration will never work again.
export function classify(status, text) {
  if (status >= 200 && status < 300) return "ok";
  if (status === 404 || (status === 400 && text.includes("UNREGISTERED")) || text.includes("registration-token-not-registered")) return "gone";
  if ((status === 400 && text.includes("INVALID_ARGUMENT") && text.includes("registration token")) || (status === 403 && text.includes("SENDER_ID_MISMATCH"))) return "gone";
  return "error";
}

// ---- Apple: sign in with a short ES256 token (WebCrypto), shared through KV. Apple turns away a sender whose tokens
// change more often than every 20 minutes, and a Worker runs in many places at once, each with its own memory. ----
let apnsCached = null; // { token, iat, for }

async function apnsToken(env, now) {
  const who = `${env.APNS_TEAM_ID}.${env.APNS_KEY_ID}`;
  const good = (c) => c && c.for === who && now - c.iat < APNS_JWT_AGE && c.iat - now < 60;
  if (good(apnsCached)) return apnsCached.token;
  const saved = JSON.parse((await env.RELAY_KV.get("apns:jwt")) || "null");
  if (good(saved)) { apnsCached = saved; return saved.token; }
  const head = b64u(enc.encode(JSON.stringify({ alg: "ES256", kid: env.APNS_KEY_ID })));
  const claim = b64u(enc.encode(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: now })));
  const key = await crypto.subtle.importKey("pkcs8", pemToDer(env.APNS_KEY), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, enc.encode(`${head}.${claim}`));
  apnsCached = { token: `${head}.${claim}.${b64u(sig)}`, iat: now, for: who };
  await env.RELAY_KV.put("apns:jwt", JSON.stringify(apnsCached), { expirationTtl: 3600 });
  return apnsCached.token;
}

// "gone": this phone's token will never work again. A token refused for its app (DeviceTokenNotForTopic) is not that: it
// means this relay is set up for another app, and dropping everyone's phones over it would be worse.
export function classifyApns(status, text) {
  if (status === 200) return "ok";
  if (status === 410 || (status === 400 && text.includes("BadDeviceToken"))) return "gone";
  return "error";
}

async function sendOneApns(env, token, e, urgent, sandbox, now) {
  try {
    const r = await fetch(`https://${sandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com"}/3/device/${token}`, {
      method: "POST",
      headers: {
        authorization: `bearer ${await apnsToken(env, now)}`, "apns-topic": env.APNS_TOPIC || "app.embertide", "apns-push-type": "alert",
        "apns-priority": urgent ? "10" : "5", "apns-expiration": String(now + TTL), "content-type": "application/json",
      },
      body: JSON.stringify(buildApns(e, urgent)),
    });
    const text = r.ok ? "" : await r.text();
    if (text.includes("ExpiredProviderToken")) {                       // sign in afresh next time
      apnsCached = null;
      await env.RELAY_KV.put("apns:jwt", "null", { expirationTtl: 60 });
    }
    if (!r.ok) console.log(`apns: ${r.status} ${(/"reason"\s*:\s*"(\w{1,60})"/.exec(text) || [])[1] || ""}`);   // Apple's reason, never the token
    return classifyApns(r.status, text);
  } catch {
    return "error";
  }
}

async function sendOne(sa, token, e, urgent, now) {
  try {
    const at = await accessToken(sa, now);
    const r = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: "POST",
      headers: { authorization: `Bearer ${at}`, "content-type": "application/json" },
      body: JSON.stringify(buildMessage(token, e, urgent)),
    });
    if (r.status === 401) cached = null;
    return classify(r.status, r.ok ? "" : await r.text());
  } catch {
    return "error";
  }
}

async function send(request, env, now) {
  const raw = await readBody(request);
  if (!raw) return json({ error: "body too large" }, 413);
  let body;
  try { body = JSON.parse(new TextDecoder().decode(raw)); } catch { return json({ error: "bad request" }, 400); }
  if (!body || typeof body.install_id !== "string" || !/^[A-Za-z0-9_-]{10,40}$/.test(body.install_id)) return json({ error: "bad request" }, 400);
  // Same answer for "unknown install" and "wrong signature", so nobody can probe which ids exist.
  const rec = JSON.parse((await env.RELAY_KV.get(`i:${body.install_id}`)) || "null");
  if (!rec || !(await signatureOk(rec.key, raw, request.headers.get("X-Signature")))) return json({ error: "unauthorized" }, 401);
  if (!timestampOk(body.ts, now)) return json({ error: "clock is off or request is old" }, 400);
  const tokens = body.tokens, apple = body.service === "apns", tokenRe = apple ? APNS_TOKEN_RE : TOKEN_RE;
  if (!Array.isArray(tokens) || tokens.length < 1 || tokens.length > MAX_TOKENS || !tokens.every((t) => typeof t === "string" && tokenRe.test(t))) return json({ error: "1 to 10 push tokens needed" }, 400);
  const uniqueTokens = [...new Set(tokens)];
  const e = body.data && body.data.e;
  if (typeof e !== "string" || !B64U_RE.test(e)) return json({ error: "bad payload" }, 400);
  if (await hitLimit(env.SEND_LIMIT, body.install_id)) return json({ error: "too many requests, slow down" }, 429);
  const d = day(now);
  if (!(await bump(env.RELAY_KV, `s:${body.install_id}:${d}`, SEND_PER_DAY, uniqueTokens.length))) return json({ error: "daily limit reached" }, 429);
  // Global daily cap in KV is fair-use, not exact (KV counters are not atomic).
  if (!(await bump(env.RELAY_KV, `g:s:${d}`, SEND_GLOBAL_PER_DAY, uniqueTokens.length))) return json({ error: "daily limit reached" }, 429);

  let sa;
  if (apple ? !(env.APNS_KEY && env.APNS_KEY_ID && env.APNS_TEAM_ID) : !(sa = serviceAccount(env)))
    return json({ error: apple ? "this relay can't send to iPhones yet" : "relay isn't set up" }, 503);
  const results = [];
  for (const t of uniqueTokens)
    results.push({ token_suffix: t.slice(-8), status: await (apple ? sendOneApns(env, t, e, !!body.urgent, !!body.sandbox, now) : sendOne(sa, t, e, !!body.urgent, now)) });
  console.log(`send: ${results.length} tokens, ${results.filter((x) => x.status === "ok").length} ok`);   // counts only
  return json({ results });
}

export async function handle(request, env, now = Math.floor(Date.now() / 1000)) {
  const { pathname } = new URL(request.url);
  if (pathname === "/v1/health" && request.method === "GET") return json({ ok: true, version: VERSION });
  if (request.method !== "POST") return json({ error: "not found" }, 404);
  if (pathname === "/v1/register") return register(request, env, now);
  if (pathname === "/v1/send") return send(request, env, now);
  return json({ error: "not found" }, 404);
}

export default { fetch: (request, env) => handle(request, env).catch(() => json({ error: "server error" }, 500)) };
