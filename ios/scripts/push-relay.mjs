// Apple's push service for the iPhone tests: `node push-relay.mjs <port>`, next to the test servers.
//
// The relay in it is the real one (relay/src/index.js), with a key made here and its storage in memory. Only Apple is
// played: what would go to api.push.apple.com is handed to the simulator that is running, with `xcrun simctl push`.
// The tests ask it what it got (`GET /pushes`, newest last). A phone whose token begins with "dead" is one Apple no
// longer knows.
import { generateKeyPairSync } from "node:crypto";
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import relay from "../../relay/src/index.js";

const app = "app.embertide";
const kept = new Map();
const env = {
  RELAY_KV: { get: async (k) => kept.get(k) ?? null, put: async (k, v) => void kept.set(k, v) },
  IP_SALT: "test", APNS_KEY_ID: "TESTKEYID1", APNS_TEAM_ID: "TESTTEAMID", APNS_TOPIC: app,
  APNS_KEY: generateKeyPairSync("ec", { namedCurve: "P-256" }).privateKey.export({ type: "pkcs8", format: "pem" }),
};
const pushes = [];

function simulator(payload) {
  return new Promise((done) => {
    const p = spawn("xcrun", ["simctl", "push", process.env.PUSH_DEVICE || "booted", app, "-"]);
    let said = "";
    p.stdout.on("data", (d) => (said += d));
    p.stderr.on("data", (d) => (said += d));
    p.on("error", (e) => done({ code: -1, said: String(e) }));
    p.on("close", (code) => done({ code, said: said.trim() }));
    p.stdin.on("error", () => {});
    p.stdin.end(payload);
  });
}

globalThis.fetch = async (url, init) => {
  const to = /^https:\/\/api\.(sandbox\.)?push\.apple\.com\/3\/device\/([0-9a-f]+)$/.exec(String(url));
  if (!to || init.method !== "POST") return new Response("", { status: 404 });
  const push = { token: to[2], sandbox: !!to[1], headers: { ...init.headers, authorization: undefined }, payload: JSON.parse(init.body), bytes: Buffer.byteLength(init.body) };
  pushes.push(push);
  const no = (status, reason) => new Response(JSON.stringify({ reason }), { status });
  if (!/^bearer [\w-]+\.[\w-]+\.[\w-]+$/.test(init.headers.authorization)) return no(403, "InvalidProviderToken");
  if (push.bytes > 4096) return no(413, "PayloadTooLarge");
  if (push.token.startsWith("dead")) return no(410, "Unregistered");
  // Apple takes a push at once and delivers it when it can. The first one to a simulator that has just started can
  // take longer than the server waits for an answer, so after a few seconds it counts as taken; the tests wait for
  // each to arrive anyway.
  const from = Date.now();
  const given = simulator(init.body).then((r) => {
    push.simulator = r;
    console.log(`push: ${push.bytes} bytes, ${Date.now() - from} ms, simctl ${r.code} ${r.said}`);
    return r;
  });
  const r = await Promise.race([given, new Promise((done) => setTimeout(done, 5000, { code: 0 }))]);
  return r.code === 0 ? new Response("", { status: 200 }) : no(500, "InternalServerError");
};

const port = Number(process.argv[2] || 8788);
createServer((req, res) => {
  const parts = [];
  req.on("data", (d) => parts.push(d));
  req.on("end", async () => {
    let r;
    if (req.url === "/pushes") r = Response.json(pushes);
    else {
      const body = ["GET", "HEAD"].includes(req.method) ? undefined : Buffer.concat(parts);
      r = await relay.fetch(new Request(`http://127.0.0.1:${port}${req.url}`, { method: req.method, headers: req.headers, body }), env);
    }
    res.writeHead(r.status, { "content-type": r.headers.get("content-type") || "application/json" });
    res.end(Buffer.from(await r.arrayBuffer()));
  });
}).listen(port, "127.0.0.1", () => console.log(`push relay on ${port}`));
