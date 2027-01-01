// The home address (plain http) as a fallback, for when the encrypted address is out of reach because the internet is
// down. Whatever goes there can be read, and on another Wi-Fi somebody else's machine can have the same address, so the
// address first has to show that it is this same server:
// - it answers /healthz with the id this server has, and
// - it proves that it knows this phone's sign-in (POST /api/auth/proof). The id alone says little: anyone can read it at
//   the public address and repeat it. The proof takes the hash of the sign-in to work out, which only the server has,
//   and the server gives it straight to the home network only, so a fake can't pass the question on.
// Servers from before the proof are still taken at their id; one that has said over https that it can prove itself never
// is again.

const SERVER_ID = "et-server-id";
const PROVES = "et-server-proves";
export const store = {
  get: (k: string): string | null => { try { return localStorage.getItem(k); } catch { return null; } },
  set: (k: string, v: string) => { try { localStorage.setItem(k, v); } catch { /* private mode */ } },
  del: (k: string) => { try { localStorage.removeItem(k); } catch { /* private mode */ } },
};

/** fetch that gives up after `ms`, so a Wi-Fi that isn't home can't leave the app waiting. Never sends credentials. */
export function fetchQuick(url: string, ms = 4000, init: RequestInit = {}): Promise<Response> {
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), ms);
  return fetch(url, { ...init, credentials: "omit", signal: ctl.signal }).finally(() => clearTimeout(timer));
}

/** Keep what /healthz at `url` said about the server: its id, and whether it can prove itself. The second only from an
 *  https address, where nobody else can have said it, and for good: a later answer without it changes nothing. */
export function rememberServer(url: string, said: { id?: unknown; proves?: unknown } | null) {
  if (typeof said?.id !== "string" || !said.id) return;
  store.set(SERVER_ID, said.id);
  if (said.proves === true && url.startsWith("https://")) store.set(PROVES, "1");
}
/** Ask the server at this https address, and keep its answer. */
export async function learnServer(url: string): Promise<boolean> {
  const j = await (await fetchQuick(url + "/healthz")).json();
  if (j?.ok !== true || typeof j.id !== "string") return false;
  rememberServer(url, j);
  return true;
}
export const keptServerId = (): string | null => store.get(SERVER_ID);
/** Is there nothing left to learn about this server? */
export const knowsServer = (): boolean => !!store.get(SERVER_ID) && !!store.get(PROVES);
export function forgetServer() { store.del(SERVER_ID); store.del(PROVES); }

const hex = (b: ArrayBuffer | Uint8Array): string => Array.from(new Uint8Array(b), x => x.toString(16).padStart(2, "0")).join("");

/** What to ask with (`key`, the start of the sign-in's hash, which opens nothing) and the only right answer to `nonce`. */
export async function homeProof(token: string, nonce: string): Promise<{ key: string; proof: string }> {
  const bytes = new TextEncoder(), subtle = crypto.subtle;
  const hash = hex(await subtle.digest("SHA-256", bytes.encode(token)));
  const key = await subtle.importKey("raw", bytes.encode(hash), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return { key: hash.slice(0, 16), proof: hex(await subtle.sign("HMAC", key, bytes.encode("ember-tide home " + nonce))) };
}

async function provesItself(lan: string, token: string): Promise<boolean> {
  const nonce = hex(crypto.getRandomValues(new Uint8Array(32)));
  const want = await homeProof(token, nonce);             // throws where the page has no crypto.subtle: then there is no fallback
  const r = await fetchQuick(lan + "/api/auth/proof", 2500, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ nonce, key: want.key }) });
  return r.ok && (await r.json())?.proof === want.proof;
}

// An answer is kept for a minute, for the sign-in it was given for, and asked again after a network change or a failure.
const TTL_MS = 60_000;
let verdict: { who: string; ok: boolean; at: number } | null = null;
let asking: { who: string; answer: Promise<boolean> } | null = null;
let round = 0;
export function forgetHome() { verdict = null; asking = null; round++; }

/** May this request go to the home address, with `token` (the sign-in it carries, "" when signed out)? */
export function homeMayHave(lan: string, token: string, method: string, path: string): Promise<boolean> {
  const id = store.get(SERVER_ID), must = !!store.get(PROVES);
  if (!id) return Promise.resolve(false);                            // nothing to check it against: never fall back
  // signed out there is nothing to prove, so what signs someone in (a password, an invite or reset code) doesn't go there
  if (must && !token && method !== "GET" && path.startsWith("/api/auth/")) return Promise.resolve(false);
  const who = [lan, id, must, token].join(" ");
  if (verdict?.who === who && Date.now() - verdict.at < TTL_MS) return Promise.resolve(verdict.ok);
  if (asking?.who === who) return asking.answer;
  const mine = round;
  const answer = (async () => {
    let ok = false;
    try {
      const j = await (await fetchQuick(lan + "/healthz", 2500)).json();
      ok = j?.ok === true && j.id === id && (!must || !token || await provesItself(lan, token));
    } catch { ok = false; }
    if (mine === round) { verdict = { who, ok, at: Date.now() }; if (asking?.who === who) asking = null; }    // a network change meanwhile: don't keep it
    return ok;
  })();
  asking = { who, answer };
  return answer;
}
