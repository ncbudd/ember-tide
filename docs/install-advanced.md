# Advanced install

Most people do not need this page. Start with [Installing Ember & Tide](install.md).

## Settings in the Compose file

The app is the easiest place to pick a bed. You can set it in `docker-compose.yml` instead, and then it wins over the app. A line that starts with `#` is switched off. To switch, put `# ` in front of the old line, and remove the `# `
(just those two characters; keep the spaces before them) from the lines you want. Then run `docker compose up -d` again:

| I want... | In the file |
|---|---|
| The simulator (the default) | nothing: add no `ET_BED` line |
| The real bed, with a personal key from the maker's web app (easiest) | `ET_BED: orion-cloud` and `ET_ORION_API_KEY` (no broker needed) |
| Advanced: the real bed, fully local | `ET_BED: orion-mqtt` and `ET_MQTT_URL: mqtt://mosquitto:1884`, then `docker compose --profile local-bed up -d` |
| A BedJet or another bed that Home Assistant controls (new, not yet tried on a real unit) | `ET_BED: ha-climate`, `ET_HA_URL`, `ET_HA_TOKEN` and `ET_BED_ENTITIES` ([drivers.md](drivers.md#home-assistant-climate-bedjet-eight-sleep-and-others)) |
| A Sleepme Dock Pro (new, not yet tried on a real unit) | `ET_BED: sleepme` and `ET_SLEEPME_TOKEN` ([drivers.md](drivers.md#sleepme-dock-pro)) |
| An Eight Sleep Pod, any model, with no changes to the Pod (new, not yet tried on a real unit) | `ET_BED: ha-climate` with the Eight Sleep Home Assistant integration's `climate` entities ([drivers.md](drivers.md#any-pod-through-eight-sleeps-cloud-and-home-assistant)) |
| An Eight Sleep Pod running free-sleep (new, not yet tried on a real unit) | `ET_BED: free-sleep` and `ET_FREE_SLEEP_URL` ([drivers.md](drivers.md#pod-3-4-or-5-with-free-sleep-fully-local)) |
| An OOLER through Home Assistant | `ET_BED: ha-climate` with the OOLER's `climate` entities ([drivers.md](drivers.md#ooler-chilipad-through-home-assistant)) |
| A bed of your own | `ET_BED: python:package.module:ClassName` ([drivers.md](drivers.md)) |
| A different web port | change the **left** number in `"8790:8790"`, for example `"8791:8790"` |
| Home Assistant | `ET_HA_MQTT_URL: mqtt://user:pass@<home-assistant-ip>:1883` ([details](install.md#home-assistant-on-another-machine)) |
| Secrets out of the file | put them in a `.env` file and add `env_file: .env`; a line under `environment:` wins over `.env` ([details](configuration.md#environment-variables)) |

Every setting is described in [configuration.md](configuration.md).

For an Orion cloud key, paste it as it is, without quotes. Do not share it.

## Use a broker you already have

Just do not use the `local-bed` profile (or delete the `mosquitto` service), and set `ET_MQTT_URL` to your broker.
The bed needs an anonymous listener on port 1883 limited to reading `orion/+/in` and writing `orion/+/out` (see `deploy/mosquitto/acl-bed`).
Ember & Tide should use a separate login or an unpublished listener that can write `orion/+/in` and read `orion/+/out` (see `deploy/mosquitto/acl-app` and `deploy/mosquitto/broker.conf`).

## Without Docker (Linux, Raspberry Pi)

For a machine where you would rather not run Docker. You need Python 3.12 or newer, Node 20 or newer (only to build the web app once),
and `git`. The published Docker image is multi-arch (`linux/amd64` and `linux/arm64`), so a 64-bit Raspberry Pi (Pi 4 or 5 with the
64-bit OS) runs the Docker route too; the steps below work on any Linux, including a Pi. On a Pi, building the web app takes a few minutes.

Before step 1, get the tools. On Ubuntu and Debian the Python virtual-environment module is a separate package, so `python3 -m venv`
fails with "ensurepip is not available" until you run `sudo apt install python3.12-venv` (use the version your system has, and `python3-pip` if you
want `pip` in the environment). Ubuntu's own `nodejs` package is usually older than Node 20; get a current LTS release from
[nodejs.org](https://nodejs.org/en/download), with [nvm](https://github.com/nvm-sh/nvm) or from your distribution's Node repository, and check
`python3 --version` (3.12 or newer) and `node --version` (20 or newer) before you continue. The commands that start with `sudo` need an account that can use it;
without one, skip step 1's service user and the systemd steps and use "Try it in the foreground" below.

1. **Make a service user and folders:**

   ```bash
   sudo useradd --system --home /var/lib/embertide --create-home --shell /usr/sbin/nologin embertide
   sudo mkdir -p /opt/embertide && sudo chown "$USER" /opt/embertide
   git clone https://github.com/Ncbudd/ember-tide.git /opt/embertide/src
   ```

2. **Install the server** in its own virtual environment:

   ```bash
   python3 -m venv /opt/embertide/venv            # python3 must be 3.12 or newer: python3 --version
   /opt/embertide/venv/bin/pip install /opt/embertide/src/core      # the same as `pip install ./core` from the project folder
   ```

3. **Build the web app** (this makes `web/dist`, which the server serves on the same port):

   ```bash
   cd /opt/embertide/src/web && npm ci && npm run build
   ```

4. **Set up the service.** Copy [embertide.service](embertide.service) to `/etc/systemd/system/`. It uses the machine's time zone. Its paths match the
   steps above. The settings it uses:
   `ET_WEB_DIR` (the built web app), `ET_DATA_DIR` (the database folder, owned by the service user), and `ET_PORT`. Everything else is
   in [configuration.md](configuration.md); secrets can go in `/etc/embertide.env` (`chmod 600`, owner root).

   ```bash
   sudo chown -R embertide:embertide /var/lib/embertide
   sudo systemctl daemon-reload && sudo systemctl enable --now embertide
   journalctl -u embertide -f          # logs
   ```

   Check that it runs: `curl http://localhost:8790/healthz` should answer `{"ok":true,"version":"...","proves":true,"id":"..."}`.

   **Try it in the foreground (no service user, no systemd).** Handy for a first look. It uses the built-in simulator and a throwaway data folder,
   so no bed is needed; stop it with Ctrl+C:

   ```bash
   mkdir -p ~/embertide-data
   ET_WEB_DIR=/opt/embertide/src/web/dist ET_DATA_DIR=$HOME/embertide-data ET_PORT=8790 ET_TZ=Etc/UTC      /opt/embertide/venv/bin/python -m embertide
   ```

   Use your own time zone for `ET_TZ` (for example `Europe/London`). Without `ET_WEB_DIR` pointing at the built `web/dist`, the API runs but `/` has no web app.

5. Open `http://<machine>:8790` and continue with [first-run setup](install.md#first-run-setup-in-the-app). Then [point the bed at your server](install.md#point-the-bed-at-your-server).
   A fully local Orion bed needs an MQTT broker on port 1883 (install Mosquitto from your distribution and use `deploy/mosquitto/` as the model)
   and the DNS step from [bed-cutover.md](bed-cutover.md).

The first screen asks for a setup code. Without Docker, `python -m embertide setup-code` shows it. Run it in the same folder and
environment the server runs in, with the Python and `ET_DATA_DIR` the server uses. With the service from step 4:

```bash
sudo -u embertide ET_DATA_DIR=/var/lib/embertide /opt/embertide/venv/bin/python -m embertide setup-code
```

If you started it in the foreground:

```bash
ET_DATA_DIR=$HOME/embertide-data /opt/embertide/venv/bin/python -m embertide setup-code
```

Locked out of the owner account? On the sign-in screen, tap Forgot password? (from your home network) and enter the code it writes to the server log. As a fallback, run `/opt/embertide/venv/bin/python -m embertide reset-password <username>` with the same `ET_DATA_DIR` set; it prints a one-time link.

To update: `git pull`, `pip install` the core again, rebuild the web app, `sudo systemctl restart embertide`. Back up `/var/lib/embertide`.

## Plain Docker and running from source

### Plain `docker run`

Without Compose, this runs only the app (the simulator):

```bash
docker run -d --name ember-tide --restart unless-stopped \
  -p 8790:8790 \
  -v ember-tide-data:/data \
  -e TZ=Europe/London \
  ghcr.io/ncbudd/ember-tide:latest
```

For a real bed against a broker you already run, add `-e ET_BED=orion-mqtt -e ET_MQTT_URL=mqtt://192.168.1.10:1883`. A named volume (above) or a folder
(`-v /srv/ember-tide:/data`) both work; the database is `/data/embertide.db`. The container runs as uid and gid 1000, not root. A fresh named volume just works; a folder that an older
(root) image already wrote to needs a one-time `chown -R 1000:1000 /srv/ember-tide` (see [troubleshooting](troubleshooting.md#the-data-folder-cannot-be-written-synology-unraid-nas)). The image listens on `0.0.0.0:8790`, keeps its data in `/data`, and has a health check on `/healthz`.

### Build the image yourself

If you would rather not use the published image (or you changed the code), build it from the project folder and use it in place of the published one:

```bash
docker build -t ember-tide .
```

In `docker-compose.yml`, comment out the `image:` line and uncomment `build: .` (or replace `image:` with `image: ember-tide`), then run `docker compose up -d --build`.
On the pasted-in platforms, use `image: ember-tide` and the full project path as in the [table of full paths](install.md#the-shared-steps).

### From source (for development)

You need Python 3.12 and [uv](https://docs.astral.sh/uv/), plus Node 20 or newer for the web app.

```bash
# server and tests
cd core
uv venv
uv pip install -e ".[dev]"
uv run pytest -q

# web app (the server serves web/dist if it exists)
cd ../web
npm ci
npm run build

# run it: simulator, sign-in off, throwaway data folder
cd ../core
ET_AUTH=off ET_TZ=Europe/London ET_DATA_DIR=./data-dev uv run python -m embertide
```

Open `http://localhost:8790`. While working on the interface, run `npm run dev` in `web/` instead; it proxies the API to port 8790 and reloads on save.
`ET_AUTH=off` removes sign-in and is for local testing only. Set `ET_WEB_DIR` if you keep the built web app somewhere else. On Windows, use
`.venv\Scripts\python.exe -m embertide` and set variables with `$env:NAME = "value"`. Type checks and build: `cd web && npx tsc --noEmit -p . && npm run build`.
