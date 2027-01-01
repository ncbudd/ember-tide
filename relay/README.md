# Ember & Tide push relay

A small Cloudflare Worker that forwards phone pushes to Firebase Cloud Messaging (Android) for servers that have no
Firebase key of their own, and to Apple (APNs, iPhone) for every server: only whoever signs the iPhone app can hold
Apple's sending key. It holds one Firebase service-account key and one Apple key; servers register once and sign every
request with a key of their own.

Pushes are end-to-end encrypted by each server for the one phone they are for before they reach the relay, so the
relay only forwards ciphertext. It never logs request bodies, tokens or payloads (counts and error codes only) and
stores a hash of the registering address, not the address.

## Endpoints (JSON)

| | |
|---|---|
| `GET /v1/health` | `{ok, version}` |
| `POST /v1/register` | `{}` returns `{install_id, install_key}`. Limited to 5 per address (`/64` for IPv6) per day, 3 per minute, and 500 per day globally. |
| `POST /v1/send` | Body `{install_id, ts, tokens[1..10], data: {e}, urgent}`, for iPhones also `service: "apns"` and `sandbox` (true for a development build of the app), header `X-Signature` = hex HMAC-SHA256 of the raw body with the install key. Returns `{results: [{token_suffix, status: ok\|gone\|error}]}`. |

`/v1/send` refuses a wrong signature or unknown install (401), a timestamp more than 5 minutes off (400), a body over 8 KB
(413), more than 10 tokens (400), and rate limits over 30 requests a minute per install, 500 messages a day per install,
or 200,000 a day across all installs (429). `gone` means Firebase or Apple says the phone's registration no longer exists, so
the server drops that device. A relay without Apple's key answers iPhone sends with 503 and keeps serving Android.

The Firebase message is built by `buildMessage` in `src/index.js`, which must match `build_message` in
`core/embertide/fcm.py`; both test suites check the shared `test/fixtures/message.json`.

## Deploy (maintainer)

1. `npx wrangler login`
2. `npx wrangler kv namespace create RELAY_KV`, and paste the id it prints into `wrangler.toml`.
3. `npx wrangler secret put FCM_SERVICE_ACCOUNT` and paste the whole Firebase service-account JSON (the project the
   app's `google-services.json` belongs to).
4. Required: `npx wrangler secret put IP_SALT` with any long random text, used when hashing addresses.
5. For iPhones, once the app is in Apple's developer program: make a key with "Apple Push Notifications service" on
   Apple's developer site, then `npx wrangler secret put APNS_KEY` (the whole `.p8` file), `APNS_KEY_ID` (the key's id)
   and `APNS_TEAM_ID` (the team's id). `APNS_TOPIC` is the app's bundle id, `app.embertide` unless set.
6. `npx wrangler deploy` (it also sets up the custom domain from `routes` in `wrangler.toml`).

Check it: `curl https://embertide.homepush.dev/v1/health`.

Hosting your own relay: change `routes` to your own domain (or remove it to use the workers.dev address) and set
`ET_PUSH_RELAY_URL` on your server to that address.

## Rotating

- **Firebase key:** create a new key in the Firebase console, run `wrangler secret put FCM_SERVICE_ACCOUNT` again, then
  delete the old key. No server changes needed.
- **Apple key:** make a second key, run `wrangler secret put` for `APNS_KEY` and `APNS_KEY_ID`, then revoke the old one.
- **One install:** delete its `i:<install_id>` entry in the KV namespace; that server re-registers by itself on its
  next push.

## Limits and notes

- Daily counters (per-address, per-install, and global caps of 500 registrations and 200,000 sends per day) live in KV with a 2-day expiry. KV is not atomic, so limits are fair-use, not exact.
- Short-window rate limits (`REGISTER_LIMIT` 3/min per address, `SEND_LIMIT` 30/min per install) use Workers Rate Limiting bindings and are skipped if the bindings are missing (for example in local tests or older wrangler setups).
- The Workers free plan allows 100,000 requests a day and limited KV writes; each push is one request and one KV write.
- Apple wants HTTP/2, which a deployed Worker's `fetch` speaks and `wrangler dev` on a computer may not
  ([workerd #4841](https://github.com/cloudflare/workerd/issues/4841)): try iPhone pushes on the deployed Worker.
- The sign-in with Apple (a token made from the key) is used for 40 minutes and shared through KV, because Apple turns
  away a sender that makes new ones more often than every 20 minutes. Apple's refusals are logged by reason, never with a token.
- Tests: `node --test "relay/test/*.test.js"` (no dependencies; Node 20 or newer).
