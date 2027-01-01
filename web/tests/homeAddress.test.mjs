// The plain home address stands in for the encrypted one only once it has shown that it is the same server.
// Run with `npm test` in web/.
import assert from "node:assert/strict";
import { createHash, createHmac } from "node:crypto";
import { beforeEach, test } from "node:test";

let kept = {};                                                // this test's own storage: one value per key, as in a browser
Object.defineProperty(globalThis, "localStorage", { configurable: true, value: {
  getItem: k => (Object.hasOwn(kept, k) ? kept[k] : null), setItem: (k, v) => { kept[k] = String(v); }, removeItem: k => { delete kept[k]; },
} });
const { forgetHome, forgetServer, homeMayHave, homeProof, knowsServer, learnServer, rememberServer } = await import("../src/homeAddress.ts");

const LAN = "http://192.168.1.20:8790", HTTPS = "https://sleep.example.com", TOKEN = "the phone's sign-in";
const sha = s => createHash("sha256").update(s).digest("hex");
const proofOf = (token, nonce) => createHmac("sha256", sha(token)).update("ember-tide home " + nonce).digest("hex");
const json = (body, status = 200) => new Response(JSON.stringify(body), { status });

/** What sits at the address. `proof` answers the question; it is undefined on a server from before it existed. */
let asked = [];
const answers = ({ id = "abc", proves, proof }) => {
  globalThis.fetch = async (url, init = {}) => {
    const body = init.body ? JSON.parse(init.body) : undefined;
    asked.push({ url, body, init });
    if (url.endsWith("/healthz")) return json({ ok: true, version: "1", id, ...(proves ? { proves } : {}) });
    if (url.endsWith("/api/auth/proof")) return proof ? proof(body) : json({ detail: "Please sign in." }, 401);
    throw new Error("nothing else may be asked: " + url);
  };
};
const real = { proves: true, proof: ({ nonce, key }) => (key === sha(TOKEN).slice(0, 16) ? json({ proof: proofOf(TOKEN, nonce) }) : json({}, 404)) };
const proofs = () => asked.filter(a => a.url.endsWith("/proof"));
const snapshot = (token = TOKEN) => homeMayHave(LAN, token, "GET", "/api/snapshot");

beforeEach(() => { kept = {}; forgetHome(); asked = []; });

test("the fixed example every app and the server come to (core/tests/test_home_proof.py)", async () => {
  assert.deepEqual(await homeProof("example-sign-in", "00112233445566778899aabbccddeeff"),
    { key: "864c7d48a7a3d561", proof: "9c2911b9aa880052601618c6c9072e4d90981a0ced2d9dddccf978aa62d83e8a" });
});

test("the right proof: the home address is used, and it never got the sign-in to prove it", async () => {
  rememberServer(HTTPS, { id: "abc", proves: true });
  answers(real);
  assert.equal(await snapshot(), true);
  assert.deepEqual(asked.map(a => a.url), [LAN + "/healthz", LAN + "/api/auth/proof"]);
  const q = proofs()[0];
  assert.match(q.body.nonce, /^[0-9a-f]{64}$/);
  assert.deepEqual(Object.keys(q.body).sort(), ["key", "nonce"]);
  assert.equal(q.init.credentials, "omit");
  assert.ok(!JSON.stringify(asked).includes(TOKEN) && !JSON.stringify(asked).includes(sha(TOKEN)));
});

test("the right id alone is not enough: a wrong proof, none at all, or somebody else's", async () => {
  rememberServer(HTTPS, { id: "abc", proves: true });
  const wrong = {
    "no such route": undefined,
    "made up": () => json({ proof: "0".repeat(64) }),
    "only the start is right": ({ nonce }) => json({ proof: proofOf(TOKEN, nonce).slice(0, 63) }),
    "an old answer": () => json({ proof: proofOf(TOKEN, "00".repeat(32)) }),
    "made with the key it was sent": ({ nonce, key }) => json({ proof: createHmac("sha256", key).update("ember-tide home " + nonce).digest("hex") }),
    "right, but with an error": ({ nonce }) => json({ proof: proofOf(TOKEN, nonce) }, 403),
    "empty": () => json({}), "nothing": () => json(null), "a web page": () => new Response("<html>"),
  };
  for (const [what, proof] of Object.entries(wrong)) {
    forgetHome();
    answers({ proves: true, proof });
    assert.equal(await snapshot(), false, what);
  }
});

test("another server's id: not used, and not even asked for a proof", async () => {
  rememberServer(HTTPS, { id: "abc", proves: true });
  answers({ ...real, id: "other" });
  assert.equal(await snapshot(), false);
  assert.equal(proofs().length, 0);
});

test("every question has a new number", async () => {
  rememberServer(HTTPS, { id: "abc", proves: true });
  answers(real);
  await snapshot(); forgetHome(); await snapshot();
  assert.equal(new Set(proofs().map(p => p.body.nonce)).size, 2);
});

test("an older server, which never said it can prove itself, keeps working as before", async () => {
  rememberServer(HTTPS, { id: "abc" });
  answers({});
  assert.equal(await snapshot(), true);
  assert.equal(await homeMayHave(LAN, "", "POST", "/api/auth/login"), true);
  assert.equal(proofs().length, 0);
});

test("once it has said so over https, an answer without it doesn't undo that", async () => {
  rememberServer(HTTPS, { id: "abc", proves: true });
  rememberServer(HTTPS, { id: "abc" });
  rememberServer(LAN, { id: "abc" });
  answers({});
  assert.equal(await snapshot(), false);
});

test("what a plain http address says about proving itself is not taken", () => {
  rememberServer(LAN, { id: "abc", proves: true });
  assert.equal(knowsServer(), false);
});

test("signed out: nothing with a password or a code in it goes to the home address, the rest still does", async () => {
  rememberServer(HTTPS, { id: "abc", proves: true });
  answers(real);
  for (const path of ["login", "setup", "accept", "invite", "forgot", "forgot/confirm"])
    assert.equal(await homeMayHave(LAN, "", "POST", "/api/auth/" + path), false, path);
  assert.equal(asked.length, 0);
  assert.equal(await homeMayHave(LAN, "", "GET", "/api/auth/state"), true);
  assert.equal(await homeMayHave(LAN, "", "POST", "/api/auth/login"), false, "also when the address was just found to be right");
});

test("signed in: a new password goes there once the address has proved itself", async () => {
  rememberServer(HTTPS, { id: "abc", proves: true });
  answers(real);
  assert.equal(await homeMayHave(LAN, TOKEN, "POST", "/api/auth/me/password"), true);
  forgetHome();
  answers({ proves: true });
  assert.equal(await homeMayHave(LAN, TOKEN, "POST", "/api/auth/me/password"), false);
});

test("an answer holds for the sign-in it was given for, not for the next one", async () => {
  rememberServer(HTTPS, { id: "abc", proves: true });
  answers(real);
  const signedOut = snapshot("");                                         // still being asked when the sign-in is there
  assert.equal(await snapshot("another sign-in"), false);
  assert.equal(await signedOut, true);
  assert.equal(await snapshot("another sign-in"), false);
  assert.equal(await snapshot(), true);
  const before = asked.length;
  assert.equal(await snapshot(), true);
  assert.equal(asked.length, before, "kept for a minute");
});

test("learned to insist while an answer on the id alone is still kept: asked again", async () => {
  rememberServer(HTTPS, { id: "abc" });
  answers({});
  assert.equal(await snapshot(), true);
  rememberServer(HTTPS, { id: "abc", proves: true });
  assert.equal(await snapshot(), false);
});

test("a page without crypto.subtle can't check a proof: no home address", async () => {
  rememberServer(HTTPS, { id: "abc", proves: true });
  answers(real);
  const had = Object.getOwnPropertyDescriptor(globalThis, "crypto");
  Object.defineProperty(globalThis, "crypto", { configurable: true, value: { getRandomValues: a => a } });
  try { assert.equal(await snapshot(), false); } finally { Object.defineProperty(globalThis, "crypto", had); }
});

test("people who already have the id learn the rest from the https address", async () => {
  localStorage.setItem("et-server-id", "abc");                                        // as the app kept it until now
  assert.equal(knowsServer(), false);
  answers(real);
  assert.equal(await learnServer(HTTPS), true);
  assert.equal(knowsServer(), true);
});

test("an answer that isn't an Ember & Tide server's is not remembered", async () => {
  globalThis.fetch = async () => json({ ok: false, id: "abc", proves: true });
  assert.equal(await learnServer(HTTPS), false);
  globalThis.fetch = async () => json({ ok: true, proves: true });
  assert.equal(await learnServer(HTTPS), false);
  assert.deepEqual(kept, {});
});

test("another server: everything about the old one is forgotten, and without an id nothing falls back", async () => {
  rememberServer(HTTPS, { id: "abc", proves: true });
  forgetServer();
  assert.deepEqual(kept, {});
  answers(real);
  assert.equal(await snapshot(), false);
  assert.equal(asked.length, 0);
});
