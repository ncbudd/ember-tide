# HTTPS: phones away from home and iPhone notifications

Do this after [installing](install.md). You do not need it to use Ember & Tide at home.

At home, plain `http://` is fine. Opening the app in Safari or any browser at `http://<server-ip>:8790` works, and Add to Home Screen
may work as a shortcut (it then opens like a website, without notifications). You need HTTPS for browser and iPhone **notifications**
(they only work on secure addresses) and to use the app **away from home**. **Never port-forward the web port to the internet.**

**Simplest recipe for most people: Tailscale.** It is a private network between your own devices, with no public address. Install it on the server and on your phone,
then open the server's Tailscale address. That reaches the app away from home over `http://`. For notifications you also need `https://`, which Tailscale may
provide with its **Serve** feature (see Tailscale's own guide for `tailscale serve`). Then set `ET_PUBLIC_URL` to the `https://` address it shows. The options below are for people who already run a web server or a domain.

If you reach it through an `https://` address (Tailscale Serve, a reverse proxy or a tunnel), set two things on the server (in the `environment:` part of the Compose file, then `docker compose up -d`). Plain `http://` over a VPN needs neither:

- `ET_PUBLIC_URL: https://sleep.example.com`, which is how phones reach it. Notification buttons call back to this address.
- `ET_TRUST_PROXY: "on"`, so sign-in limits see the visitor's real address.

The live view uses a WebSocket (`/api/live`), so a proxy must pass upgrade headers. Easiest options, from simplest:

- **A private VPN such as Tailscale or WireGuard** (see above). No public address at all; `http://` over the VPN works for everything except browser notifications.
- **Caddy** (gets its own certificate, handles WebSockets):

  ```caddyfile
  sleep.example.com {
      reverse_proxy 192.168.1.10:8790
  }
  ```

- **nginx:**

  ```nginx
  server {
      listen 443 ssl http2;
      server_name sleep.example.com;
      ssl_certificate     /etc/ssl/sleep.example.com/fullchain.pem;
      ssl_certificate_key /etc/ssl/sleep.example.com/privkey.pem;

      location / {
          proxy_pass http://192.168.1.10:8790;
          proxy_http_version 1.1;
          proxy_set_header Host $host;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Forwarded-Proto $scheme;
          proxy_set_header Upgrade $http_upgrade;       # WebSocket for the live view
          proxy_set_header Connection "upgrade";
          proxy_read_timeout 3600s;
      }
  }
  ```

- **Cloudflare Tunnel** (or Tailscale Funnel): install `cloudflared` on the server, create a tunnel, add a public hostname such as
  `sleep.example.com` with the service `http://192.168.1.10:8790`, set the two variables above (plus `ET_PROXY_CLOUDFLARE: "on"` for Cloudflare), and restart the container. You can add
  Cloudflare Access as a second lock; the app has its own sign-in either way.

**iPhone.** The iPhone uses the web app as a Home Screen app (a native app is planned, see [the plan](IOS-PLAN.md)):

1. Serve the app over HTTPS and set `ET_PUBLIC_URL`.
2. In Safari, open the address, sign in, then Share, **Add to Home Screen**.
3. Open Ember & Tide **from its Home Screen icon**, then More, Settings, Notifications, and turn notifications on for this phone.

This needs iOS 16.4 or newer. Not possible from a web app on iPhone: Apple Health, background location and Bluetooth scanning for the bedside dial.
Use the bed's own sensors, a cloud wearable account (Oura, Withings, WHOOP, Polar, Garmin) or a calendar feed instead. For Android, see [android.md](android.md).

**Host it on its own address.** Give Ember & Tide its own (sub)domain or its own port (`sleep.example.com`, or
`https://home.example.com:8790`). Serving it under a path such as `https://example.com/embertide` is not supported: the web app
and its API assume they live at the root.

**Which proxy may be believed.** With `ET_TRUST_PROXY: "on"`, forwarding headers are believed from any private or loopback
address by default. To narrow that to your actual proxy, list it in `ET_TRUSTED_PROXIES`, for example
`ET_TRUSTED_PROXIES: "172.18.0.0/16"` (your Docker network) or `"127.0.0.1, 192.168.1.5"`. Several entries are separated by commas.

**Sign in through your own login portal (optional).** If Authelia, Authentik, Cloudflare Access or Tailscale Serve already signs
people in, Ember & Tide can trust the username they pass along instead of asking for a second password. Off by default.

```yaml
      ET_TRUST_PROXY: "on"
      ET_TRUSTED_PROXIES: "172.18.0.0/16"     # required: only your proxy may name users
      ET_AUTH_HEADER: "Remote-User"
```

Both `ET_TRUST_PROXY: "on"` and `ET_TRUSTED_PROXIES` are required here (the server will refuse to start with forward-auth
if `ET_TRUSTED_PROXIES` is empty). The header is believed only when the connection comes from a listed proxy, and it only ever signs in an **existing** account
with that username (not case-sensitive); someone with no account gets a plain "ask the owner to add you" message, and nothing
is created automatically. Create the accounts first (owner setup, then People in Studio). The password sign-in still works
as a fallback. Make sure your proxy removes any copy of the header the visitor sends and sets its own; the ones below do that.

| Proxy | Header to use |
|---|---|
| Authelia (forward auth) | `ET_AUTH_HEADER: Remote-User` (also sends `Remote-Email`, `Remote-Name`, `Remote-Groups`); copy them with `authResponseHeaders` / `auth_request_set`. |
| Authentik (proxy outpost) | `ET_AUTH_HEADER: X-Authentik-Username` (and `X-Authentik-Email`). |
| Cloudflare Access | Email only: `ET_AUTH_HEADER_EMAIL: Cf-Access-Authenticated-User-Email` (plus `ET_PROXY_CLOUDFLARE: "on"` and `ET_TRUSTED_PROXIES`). The account's username must be that email address. |
| Tailscale Serve | `ET_AUTH_HEADER_EMAIL: Tailscale-User-Login` (a login such as `alex@example.com`); only present on tailnet traffic that `tailscale serve` proxies to `127.0.0.1`, so set `ET_TRUSTED_PROXIES: "127.0.0.1"` and keep the web port on loopback only: with Docker, publish it as `"127.0.0.1:8790:8790"` (do not set `ET_HOST` inside the container); without Docker, `ET_HOST: 127.0.0.1`. |

Usernames in Ember & Tide are plain words; if yours differ from what the portal calls people, make the account name match
(or use a portal that can send the name you want). The app itself (phones with the Android app, dials, watches) keeps using
its own sign-in and keys.
