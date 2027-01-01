# Security

## Reporting a vulnerability

Please report privately through GitHub's private vulnerability reporting: open the **Security** tab of this
repository and choose **Report a vulnerability**
(`https://github.com/Ncbudd/ember-tide/security/advisories/new`). Don't post exploits publicly. Expect an
acknowledgement within a week; this is a small hobby project, so fixes are best-effort.

## Supported versions

Only the latest release (and `main`) gets fixes. The project is early (0.x).

## What is checked automatically

Every change runs Semgrep, CodeQL, dependency review, gitleaks and Trivy, plus a weekly OpenSSF Scorecard. Released
server images are scanned, signed with Sigstore cosign, and carry an SBOM and build provenance attestation. Publishing
a release waits for the maintainer's approval.

## Security model in brief

- **Accounts:** the first visit from the home network creates the **owner** using a one-time setup code printed in the
  server log (directly on the local address, never through a tunnel or proxy). Roles are **owner** (everything), **sleeper** (their own
  side; the partner's side only as far as the partner shares it) and **viewer** (read only). Scripts and Home
  Assistant use per-purpose API keys (`Authorization: Bearer et_...`) created by the owner.
- **Deleting an account** (Settings → Account, with the password) ends every session, device key, AI-app key, invite and push
  registration of that account at once. With "Also delete my nights" on, everything stored about the person goes in the same step and
  the database file is rewritten, so nothing stays behind in its free space. Backups and copies outside the server (Home Assistant's
  history, a health app, a wearable's own cloud) are not reached. After the last account is gone the server needs a new
  setup code from its log, from the home network, like the first time.
- **Phone extras and the watch** use limited device keys (`et_d_...`) each person makes for themselves: the snapshot
  and a fixed list of own-side actions, tied to the phone's session (signing out ends them), revocable in Settings.
  The live feed opens with a single-use 30-second ticket, so no session goes in a URL.
- **The home address as a backup.** An app that uses the `https://` address falls back to the plain `http://` home address
  when the internet is down. Before it sends the sign-in there, that address has to prove that it is the same server: the app
  sends a random number, and the answer (`POST /api/auth/proof`) takes the server's stored hash of that sign-in to work out.
  The server answers only direct requests from the home network, never through a tunnel or proxy, so a fake address on
  another Wi-Fi can't pass the question on. Signed out, the app sends no password to the home address in this way. Your proxy
  must add a forwarding header (`X-Forwarded-For`; Caddy, Cloudflare Tunnel and Tailscale do, and so does the nginx
  example in [remote-access.md](docs/remote-access.md)): without one its visitors look like they are at home.
- **Run it behind HTTPS.** Put it behind a tunnel or reverse proxy that terminates TLS (Cloudflare Tunnel, Caddy,
  nginx, Tailscale), set `ET_PUBLIC_URL`, and set `ET_TRUST_PROXY=on` so limits count the visitor's address
  (headers are believed only from a private or loopback peer, Cloudflare's `CF-Connecting-IP` first, otherwise the
  right-most outside hop of `X-Forwarded-For`).
  Don't port-forward the plain HTTP port to the internet.
- **`ET_AUTH=off`** disables sign-in. With sign-in off, any web page a home device opens can control the bed (DNS rebinding), so use it only on a trusted isolated network, never on a reachable address.
- **The MQTT broker splits the bed and the app by port.** The Orion bed's local protocol speaks plain MQTT on
  port 1883 with no login. The bundled broker (`deploy/mosquitto/broker.conf`) limits port 1883 so clients can
  only act as the bed (read `orion/+/in`, write `orion/+/out`), and keeps Ember & Tide on unpublished port 1884
  (write `orion/+/in`, read `orion/+/out`). Never forward port 1883 or publish port 1884; put the bed on its own
  IoT VLAN or guest network that can reach only the server, and set `ET_ORION_SERIAL` to pin your bed's serial.
- **Writes are bounded.** Every command goes through one engine with temperature limits and rate limits; firmware,
  Wi-Fi and low-level pump/valve commands are refused.
- **Secrets stay out of the repo.** Firebase config (`google-services.json`), the service-account key, VAPID keys
  and `.env` files are git-ignored. `scripts/publish_check.py` scans for common leaks.
