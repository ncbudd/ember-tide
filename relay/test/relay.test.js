import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { VERSION, buildApns, buildMessage, classify, classifyApns, handle, ipBucket, signatureOk, timestampOk } from "../src/index.js";

const NOW = 1800000000;
const TOKEN = "t".repeat(150);
const TEST_SALT = "test-ip-salt-at-least-16";
const kvStore = () => { const m = new Map(); return { m, get: async (k) => m.get(k) ?? null, put: async (k, v) => { m.set(k, v); } }; };
const hmacHex = async (key, body) => {
  const k = await crypto.subtle.importKey("raw", new TextEncoder().encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return [...new Uint8Array(await crypto.subtle.sign("HMAC", k, body))].map((b) => b.toString(16).padStart(2, "0")).join("");
};
// a throwaway key generated for this test run, built in pieces so leak scanners don't mistake it for a real one
const pem = (label, b64) => ["-----BEGIN ", label, "-----\n", b64, "\n-----END ", label, "-----\n"].join("");
async function serviceAccount() {
  const kp = await crypto.subtle.generateKey({ name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" }, true, ["sign", "verify"]);
  const der = Buffer.from(await crypto.subtle.exportKey("pkcs8", kp.privateKey)).toString("base64");
  return JSON.stringify({ type: "service_account", project_id: "demo", client_email: "p@demo.iam", private_key: pem("PRIVATE KEY", der) });
}
async function setup(extraEnv = {}) {
  const env = { RELAY_KV: kvStore(), FCM_SERVICE_ACCOUNT: await serviceAccount(), IP_SALT: TEST_SALT, ...extraEnv };
  const reg = await (await handle(new Request("https://r/v1/register", { method: "POST", headers: { "CF-Connecting-IP": "1.2.3.4" }, body: "{}" }), env, NOW)).json();
  return { env, reg };
}
const PHONE = "ab".repeat(32);
// Apple's key, made for this run; `verify` is the half Apple would hold
async function apple() {
  const kp = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = Buffer.from(await crypto.subtle.exportKey("pkcs8", kp.privateKey)).toString("base64");
  return { verify: kp.publicKey, env: { APNS_KEY: pem("PRIVATE KEY", der), APNS_KEY_ID: `K${Math.random().toString(36).slice(2, 11)}`, APNS_TEAM_ID: "TEAM123456" } };
}
const mockApns = (status = 200, reason = null) => {
  const seen = [];
  globalThis.fetch = async (url, init) => { seen.push({ url: String(url), h: init.headers, body: JSON.parse(init.body) }); return new Response(reason ? JSON.stringify({ reason }) : "", { status }); };
  return seen;
};
async function post(env, reg, over = {}, opts = {}) {
  const raw = new TextEncoder().encode(JSON.stringify({ install_id: reg.install_id, ts: NOW, tokens: [TOKEN], data: { e: "c2VjcmV0" }, urgent: true, ...over }));
  const sig = opts.sig ?? (await hmacHex(opts.key ?? reg.install_key, raw));
  return handle(new Request("https://r/v1/send", { method: "POST", headers: { "X-Signature": sig }, body: raw }), env, NOW);
}
const mockFcm = (status = 200, text = "{}") => {
  const seen = [];
  globalThis.fetch = async (url, init) => {
    seen.push({ url: String(url), init });
    if (String(url).includes("oauth2")) return new Response(JSON.stringify({ access_token: "ya29.x", expires_in: 3600 }));
    return new Response(text, { status });
  };
  return seen;
};

test("message builder matches the shared fixture (the Python side reads the same file)", () => {
  for (const c of JSON.parse(readFileSync(new URL("./fixtures/message.json", import.meta.url)))) {
    const i = c.input;
    assert.deepEqual(buildMessage(i.token, i.e, i.urgent), c.expected, c.name);
  }
});

test("signature: right key passes; wrong key, tampered body, junk fail", async () => {
  const body = new TextEncoder().encode('{"a":1}');
  const sig = await hmacHex("k", body);
  assert.equal(await signatureOk("k", body, sig), true);
  assert.equal(await signatureOk("other", body, sig), false);
  assert.equal(await signatureOk("k", new TextEncoder().encode('{"a":2}'), sig), false);
  assert.equal(await signatureOk("k", body, "zz"), false);
  assert.equal(await signatureOk("k", body, null), false);
});

test("timestamp window is 5 minutes either side", () => {
  assert.ok(timestampOk(NOW - 299, NOW) && timestampOk(NOW + 300, NOW));
  assert.ok(!timestampOk(NOW - 301, NOW) && !timestampOk(NOW + 301, NOW) && !timestampOk("x", NOW));
});

test("ipBucket: keeps IPv4 whole and normalises IPv6 to /64 prefix", () => {
  assert.equal(ipBucket("1.2.3.4"), "1.2.3.4");
  assert.equal(ipBucket(""), "unknown");
  assert.equal(ipBucket(null), "unknown");
  const want = "2001:0db8:85a3:0001/64";
  assert.equal(ipBucket("2001:0db8:85a3:0001:0000:8a2e:0370:7334"), want);
  assert.equal(ipBucket("2001:DB8:85A3:1::8a2e:370:7334"), want);
  assert.equal(ipBucket("2001:db8:85a3:1::"), want);
  assert.notEqual(ipBucket("2001:db8:85a3:2::1"), want);
  assert.equal(ipBucket("::1"), "0000:0000:0000:0000/64");
  assert.equal(ipBucket("::"), "0000:0000:0000:0000/64");
  assert.equal(ipBucket("fe80::1%eth0"), "fe80:0000:0000:0000/64");
  assert.equal(ipBucket("2001:db8:1:2::192.0.2.1"), "2001:0db8:0001:0002/64");
});

test("register gives id and key, stores them, and limits to 5 per address per day", async () => {
  const env = { RELAY_KV: kvStore(), IP_SALT: TEST_SALT };
  const go = () => handle(new Request("https://r/v1/register", { method: "POST", headers: { "CF-Connecting-IP": "9.9.9.9" }, body: "{}" }), env, NOW);
  const first = await (await go()).json();
  assert.ok(first.install_id && first.install_key);
  assert.ok(env.RELAY_KV.m.has(`i:${first.install_id}`));
  assert.ok(![...env.RELAY_KV.m.values()].some((v) => v.includes("9.9.9.9")));   // the address is only stored hashed
  for (let i = 0; i < 4; i++) assert.equal((await go()).status, 200);
  assert.equal((await go()).status, 429);
});

test("register: IPv6 addresses in the same /64 share the daily limit", async () => {
  const env = { RELAY_KV: kvStore(), IP_SALT: TEST_SALT };
  const go = (ip) => handle(new Request("https://r/v1/register", { method: "POST", headers: { "CF-Connecting-IP": ip }, body: "{}" }), env, NOW);
  for (let i = 1; i <= 5; i++) assert.equal((await go(`2001:db8:10:20::${i}`)).status, 200);
  assert.equal((await go("2001:0db8:0010:0020:abcd::99")).status, 429);
  assert.equal((await go("2001:db8:10:21::1")).status, 200);
});

test("register: refuses to run without IP_SALT", async () => {
  for (const salt of [undefined, ""]) {
    const env = { RELAY_KV: kvStore(), ...(salt !== undefined ? { IP_SALT: salt } : {}) };
    const r = await handle(new Request("https://r/v1/register", { method: "POST", headers: { "CF-Connecting-IP": "1.2.3.4" }, body: "{}" }), env, NOW);
    assert.equal(r.status, 500);
    assert.deepEqual(await r.json(), { error: "relay is not configured (IP_SALT)" });
    assert.equal(env.RELAY_KV.m.size, 0);
  }
  const okEnv = { RELAY_KV: kvStore(), IP_SALT: "a".repeat(16) };
  assert.equal((await handle(new Request("https://r/v1/register", { method: "POST", headers: { "CF-Connecting-IP": "1.2.3.4" }, body: "{}" }), okEnv, NOW)).status, 200);
});

test("send: ok path builds the Firebase message and answers with token suffixes only", async () => {
  const { env, reg } = await setup();
  const seen = mockFcm();
  const r = await post(env, reg);
  assert.deepEqual(await r.json(), { results: [{ token_suffix: TOKEN.slice(-8), status: "ok" }] });
  const msg = JSON.parse(seen[1].init.body);
  assert.deepEqual(msg, buildMessage(TOKEN, "c2VjcmV0", true));
  assert.ok(seen[1].url.endsWith("/v1/projects/demo/messages:send") && seen[1].init.headers.authorization === "Bearer ya29.x");
});

test("send: wrong signature, unknown install, stale timestamp are refused", async () => {
  const { env, reg } = await setup();
  mockFcm();
  assert.equal((await post(env, reg, {}, { key: "wrong" })).status, 401);
  assert.equal((await post(env, { ...reg, install_id: "unknown-install-id" })).status, 401);
  assert.equal((await post(env, reg, { ts: NOW - 400 })).status, 400);
});

test("send: size and token limits", async () => {
  const { env, reg } = await setup();
  mockFcm();
  assert.equal((await post(env, reg, { tokens: Array(11).fill(TOKEN) })).status, 400);
  assert.equal((await post(env, reg, { tokens: [] })).status, 400);
  assert.equal((await post(env, reg, { tokens: ["short"] })).status, 400);
  assert.equal((await post(env, reg, { data: { e: "A".repeat(9000) } })).status, 413);
  assert.equal((await post(env, reg, { tokens: Array(10).fill(TOKEN) })).status, 200);
});

test("send: 500 messages a day per install", async () => {
  const { env, reg } = await setup();
  mockFcm();
  env.RELAY_KV.m.set(`s:${reg.install_id}:${Math.floor(NOW / 86400)}`, "500");
  assert.equal((await post(env, reg)).status, 429);
});

test("gone and error results", async () => {
  assert.equal(classify(404, "UNREGISTERED"), "gone");
  assert.equal(classify(400, "UNREGISTERED"), "gone");
  assert.equal(classify(400, "INVALID_ARGUMENT The registration token is not a valid FCM registration token"), "gone");
  assert.equal(classify(400, "INVALID_ARGUMENT bad payload"), "error");
  assert.equal(classify(403, "SENDER_ID_MISMATCH"), "gone");
  assert.equal(classify(500, "oops"), "error");
  const { env, reg } = await setup();
  mockFcm(404, '{"error":{"details":[{"errorCode":"UNREGISTERED"}]}}');
  assert.equal((await (await post(env, reg)).json()).results[0].status, "gone");
});

test("iPhone: straight to Apple, signed in, with neutral words and the encrypted message", async () => {
  const a = await apple();
  const { env, reg } = await setup(a.env);
  const seen = mockApns();
  const r = await post(env, reg, { service: "apns", tokens: [PHONE] });
  assert.deepEqual(await r.json(), { results: [{ token_suffix: PHONE.slice(-8), status: "ok" }] });
  assert.equal(seen.length, 1);                                       // nothing goes to Google
  assert.equal(seen[0].url, `https://api.push.apple.com/3/device/${PHONE}`);
  const { authorization, ...rest } = seen[0].h;
  assert.deepEqual(rest, { "apns-topic": "app.embertide", "apns-push-type": "alert", "apns-priority": "10", "apns-expiration": String(NOW + 21600), "content-type": "application/json" });
  assert.deepEqual(seen[0].body, { aps: { alert: { title: "Ember & Tide", body: "New message" }, "mutable-content": 1, sound: "default" }, e: "c2VjcmV0" });
  const [head, claim, sig] = authorization.replace(/^bearer /, "").split(".");
  const part = (x) => JSON.parse(Buffer.from(x, "base64url"));
  assert.deepEqual([part(head), part(claim)], [{ alg: "ES256", kid: a.env.APNS_KEY_ID }, { iss: "TEAM123456", iat: NOW }]);
  assert.ok(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, a.verify, Buffer.from(sig, "base64url"), new TextEncoder().encode(`${head}.${claim}`)));
});

test("iPhone: an update of a message makes no sound; a development build goes to Apple's sandbox; another app id", async () => {
  const { env, reg } = await setup({ ...(await apple()).env, APNS_TOPIC: "org.example.bed" });
  const seen = mockApns();
  await post(env, reg, { service: "apns", tokens: [PHONE], urgent: false, sandbox: true });
  assert.equal(seen[0].url, `https://api.sandbox.push.apple.com/3/device/${PHONE}`);
  assert.equal(seen[0].h["apns-priority"], "5");
  assert.equal(seen[0].h["apns-topic"], "org.example.bed");
  assert.equal("sound" in seen[0].body.aps, false);
});

test("iPhone: one sign-in with Apple is used for 40 minutes, wherever the relay runs, then renewed", async () => {
  const { env, reg } = await setup((await apple()).env);
  const seen = mockApns();
  const at = async (now, e = env) => {
    const raw = new TextEncoder().encode(JSON.stringify({ install_id: reg.install_id, ts: now, tokens: [PHONE], data: { e: "AAAA" }, urgent: true, service: "apns" }));
    await handle(new Request("https://r/v1/send", { method: "POST", headers: { "X-Signature": await hmacHex(reg.install_key, raw) }, body: raw }), e, now);
    return seen.at(-1).h.authorization;
  };
  const first = await at(NOW);
  assert.equal(await at(NOW + 2399), first);
  // another place the relay runs in: its own memory is cold, the saved sign-in is there
  const other = await import("../src/index.js?cold");
  const raw = new TextEncoder().encode(JSON.stringify({ install_id: reg.install_id, ts: NOW + 60, tokens: [PHONE], data: { e: "AAAA" }, urgent: true, service: "apns" }));
  await other.handle(new Request("https://r/v1/send", { method: "POST", headers: { "X-Signature": await hmacHex(reg.install_key, raw) }, body: raw }), env, NOW + 60);
  assert.equal(seen.at(-1).h.authorization, first);
  assert.notEqual(await at(NOW + 2400), first);
});

test("iPhone: what Apple answers", async () => {
  assert.equal(classifyApns(410, '{"reason":"Unregistered"}'), "gone");
  assert.equal(classifyApns(400, '{"reason":"BadDeviceToken"}'), "gone");
  assert.equal(classifyApns(400, '{"reason":"DeviceTokenNotForTopic"}'), "error");     // the relay's own setup, not the phone
  assert.equal(classifyApns(429, '{"reason":"TooManyRequests"}'), "error");
  const { env, reg } = await setup((await apple()).env);
  let seen = mockApns(403, "ExpiredProviderToken");
  assert.equal((await (await post(env, reg, { service: "apns", tokens: [PHONE] })).json()).results[0].status, "error");
  const old = seen[0].h.authorization;
  seen = mockApns();
  await post(env, reg, { service: "apns", tokens: [PHONE] });
  assert.notEqual(seen[0].h.authorization, old);                      // signed in afresh
  globalThis.fetch = async () => { throw new Error("network"); };
  assert.equal((await (await post(env, reg, { service: "apns", tokens: [PHONE] })).json()).results[0].status, "error");
});

test("iPhone: a relay without Apple's key says so, and Android is untouched; the two kinds of token don't mix", async () => {
  const { env, reg } = await setup();
  const seen = mockFcm();
  const r = await post(env, reg, { service: "apns", tokens: [PHONE] });
  assert.equal(r.status, 503);
  assert.deepEqual(await r.json(), { error: "this relay can't send to iPhones yet" });
  assert.equal(seen.length, 0);
  assert.equal((await post(env, reg)).status, 200);
  assert.equal((await post(env, reg, { tokens: [PHONE] })).status, 400);
  assert.equal((await post(env, reg, { service: "apns" })).status, 400);
  assert.equal((await post(env, reg, { service: "apns", tokens: [PHONE.toUpperCase()] })).status, 400);
});

test("iPhone: the longest message a server sends fits in Apple's 4 KB", () => {
  // notify.py keeps what it encrypts to 2800 bytes; encryption adds 103, base64url a third
  const e = "A".repeat(Math.ceil((2800 + 103) * 4 / 3));
  assert.ok(new TextEncoder().encode(JSON.stringify(buildApns(e, true))).length <= 4096);
});

test("rate limit bindings: REGISTER_LIMIT and SEND_LIMIT enforced when present, skipped when absent", async () => {
  const regKeys = [];
  const env = {
    RELAY_KV: kvStore(),
    FCM_SERVICE_ACCOUNT: await serviceAccount(),
    IP_SALT: TEST_SALT,
    REGISTER_LIMIT: { limit: async ({ key }) => { regKeys.push(key); return { success: regKeys.length <= 3 }; } },
  };
  const goReg = () => handle(new Request("https://r/v1/register", { method: "POST", headers: { "CF-Connecting-IP": "2001:db8:1:2::5" }, body: "{}" }), env, NOW);
  let reg;
  for (let i = 0; i < 3; i++) {
    const r = await goReg();
    assert.equal(r.status, 200);
    reg = await r.json();
  }
  assert.equal((await goReg()).status, 429);
  assert.deepEqual(regKeys, Array(4).fill("2001:0db8:0001:0002/64"));

  const sendKeys = [];
  env.SEND_LIMIT = { limit: async ({ key }) => { sendKeys.push(key); return { success: sendKeys.length <= 1 }; } };
  mockFcm();
  assert.equal((await post(env, reg)).status, 200);
  assert.equal((await post(env, reg)).status, 429);
  assert.deepEqual(sendKeys, [reg.install_id, reg.install_id]);
});

test("global daily caps: register 500 and send 200000 in KV", async () => {
  const d = Math.floor(NOW / 86400);
  const { env, reg } = await setup();
  mockFcm();
  env.RELAY_KV.m.set(`g:r:${d}`, "500");
  const rReg = await handle(new Request("https://r/v1/register", { method: "POST", headers: { "CF-Connecting-IP": "5.6.7.8" }, body: "{}" }), env, NOW);
  assert.equal(rReg.status, 429);
  assert.equal(typeof (await rReg.json()).error, "string");

  env.RELAY_KV.m.set(`g:s:${d}`, "200000");
  const rSend = await post(env, reg);
  assert.equal(rSend.status, 429);
  assert.equal(typeof (await rSend.json()).error, "string");
});

test("body size: rejects oversized content-length before reading and checks byte length if header lies", async () => {
  const { env, reg } = await setup();
  mockFcm();
  const regUnread = {
    url: "https://r/v1/register",
    method: "POST",
    headers: new Headers({ "CF-Connecting-IP": "5.6.7.8", "content-length": "9000" }),
    arrayBuffer: async () => { throw new Error("should not read body"); },
  };
  assert.equal((await handle(regUnread, env, NOW)).status, 413);

  const sendUnread = {
    url: "https://r/v1/send",
    method: "POST",
    headers: new Headers({ "content-length": "9000" }),
    arrayBuffer: async () => { throw new Error("should not read body"); },
  };
  assert.equal((await handle(sendUnread, env, NOW)).status, 413);

  const big = new Uint8Array(9000).fill(32);
  const regLie = {
    url: "https://r/v1/register",
    method: "POST",
    headers: new Headers({ "CF-Connecting-IP": "5.6.7.8", "content-length": "10" }),
    arrayBuffer: async () => big.buffer,
  };
  assert.equal((await handle(regLie, env, NOW)).status, 413);

  const sendLie = {
    url: "https://r/v1/send",
    method: "POST",
    headers: new Headers({ "content-length": "10", "X-Signature": await hmacHex(reg.install_key, big) }),
    arrayBuffer: async () => big.buffer,
  };
  assert.equal((await handle(sendLie, env, NOW)).status, 413);
});

test("send: deduplicates tokens and counts unique tokens toward daily quota", async () => {
  const { env, reg } = await setup();
  const seen = mockFcm();
  const tokA = "a".repeat(150);
  const tokB = "b".repeat(150);
  const r = await post(env, reg, { tokens: [tokA, tokA, tokB] });
  assert.equal(r.status, 200);
  const j = await r.json();
  assert.equal(j.results.length, 2);
  assert.equal(seen.filter((s) => s.url.includes("messages:send")).length, 2);
  const d = Math.floor(NOW / 86400);
  assert.equal(env.RELAY_KV.m.get(`s:${reg.install_id}:${d}`), "2");
  assert.equal(env.RELAY_KV.m.get(`g:s:${d}`), "2");
  env.RELAY_KV.m.set(`s:${reg.install_id}:${d}`, "499");
  assert.equal((await post(env, reg, { tokens: [tokA, tokB] })).status, 429);
  assert.equal((await post(env, reg, { tokens: [tokA] })).status, 200);
});

test("body size: rejects non-numeric content-length and aborts oversized chunked streams", async () => {
  const { env } = await setup();
  const badCl = {
    url: "https://r/v1/register",
    method: "POST",
    headers: new Headers({ "CF-Connecting-IP": "5.6.7.8", "content-length": "not-a-number" }),
    arrayBuffer: async () => { throw new Error("should not read body"); },
  };
  assert.equal((await handle(badCl, env, NOW)).status, 413);

  let canceled = false;
  let pulls = 0;
  const stream = new ReadableStream({
    pull(controller) {
      pulls++;
      controller.enqueue(new Uint8Array(4096).fill(65));
    },
    cancel() { canceled = true; },
  });
  const chunked = new Request("https://r/v1/register", { method: "POST", headers: { "CF-Connecting-IP": "5.6.7.8" }, body: stream, duplex: "half" });
  assert.equal((await handle(chunked, env, NOW)).status, 413);
  assert.equal(canceled, true);
  assert.ok(pulls <= 4);
});

test("health", async () => {
  const j = await (await handle(new Request("https://r/v1/health"), {}, NOW)).json();
  assert.equal(j.ok, true);
  assert.equal(j.version, VERSION);
});
