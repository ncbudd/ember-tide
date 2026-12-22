# Ember & Tide

Ember & Tide is a local-first temperature controller for heated and cooled beds. Each side of the bed follows its own temperature rhythm through the night, starting when you get into bed, with hot and cold flashes, Autopilot, sleep history and Home Assistant entities.

This app (Home Assistant called these add-ons until 2026) runs the Ember & Tide server, web app and Studio directly on your Home Assistant OS box, so you do not need a separate always-on computer.

## Install and first start

1. In Home Assistant, open **Settings, Apps, Install app** (older versions: **Settings, Add-ons, Add-on Store**).
2. Open the three-dot menu (top right), choose **Repositories**, then **Add**, and paste `https://github.com/ncbudd/ember-tide`.
3. Close the dialog (refresh the page if needed), find **Ember & Tide**, and click **Install**.
4. Click **Start**. It starts with the built-in simulator so you can look around before connecting a real bed.
5. Open the **Log** tab and find the one-time **setup code**.
6. Go back to the **Info** tab, click **Open Web UI**, and enter the setup code to create the owner account.

## Choosing your bed

**In Ember & Tide itself (easiest):** leave **Bed** on `sim` here, then in Ember & Tide open **Studio, Bed hub, Bed connection**, pick your bed and paste its key. It checks the bed before it switches. (Needs version 0.1.48 or newer.)

**Or here:** open the **Configuration** tab, pick **Bed**, fill in the matching option below, click **Save** and restart. A bed set here wins over the choice in the app. Your household, rhythms and settings stay when you switch beds.

- **`sim` (default):** Built-in simulator, a pretend bed to try everything on. Nothing extra to fill in.
- **`orion-cloud`:** Orion Sleep topper through Orion's official cloud API. No broker or network changes needed. Sign in at https://docs.orionsleep.com/api-keys with your Orion app account, create an API key (starts with `os_`), and paste it into **`orion_api_key`**.
- **`orion-mqtt`:** Orion Sleep topper in fully local mode. Set **`mqtt_url`** to the address of the bed's dedicated broker. **Important:** Orion local mode needs its own separate anonymous MQTT broker on port 1883. Do **not** point the bed at Home Assistant's Mosquitto broker add-on. See [Keep two brokers](https://github.com/ncbudd/ember-tide/blob/main/docs/install.md#home-assistant) and [Bed cutover](https://github.com/ncbudd/ember-tide/blob/main/docs/bed-cutover.md).
- **`sleepme`:** Sleepme Dock Pro (ChiliPad). Create a developer token in your Sleepme account and paste it into **`sleepme_token`**.
- **`ha-climate`:** Any bed Home Assistant already controls as `climate` entities (BedJet, OOLER, or an Eight Sleep Pod through the Eight Sleep integration). Fill in **`bed_entities`** with `left=climate.<left>,right=climate.<right>`, or a single `climate.<bed>` for one side. The add-on connects to Home Assistant's API automatically; no long-lived token is needed.
- **`free-sleep`:** An Eight Sleep Pod (Pod 3, 4 or 5) running free-sleep locally. Set **`free_sleep_url`** to the Pod's address, such as `http://192.168.1.60:3000`.

For advanced `ET_*` settings (such as `ET_BED_KIND=thermostat` or `ET_TRUST_PROXY=on`), add `ET_NAME=value` lines to **`extra_env`**. `ET_DATA_DIR` and `ET_PORT` are managed by the add-on and cannot be overridden. See [configuration.md](https://github.com/ncbudd/ember-tide/blob/main/docs/configuration.md) for all variables.

## Home Assistant entities

Leave **`home_assistant_mqtt`** turned on (the default) to publish each side as a thermostat, flash buttons, phase and in-bed sensors, and per-phase temperature controls.

Install the **Mosquitto broker** app and the **MQTT** integration in Home Assistant, then restart Ember & Tide. The add-on gets the broker address and login from Supervisor automatically, so entities such as `climate.embertide_alex` appear within seconds without manual MQTT setup.

## Phone app and remote access

On your home network, open Ember & Tide at:

`http://<home-assistant-address>:8790`

(for example `http://homeassistant.local:8790` or `http://192.168.1.10:8790`). The add-on does not use Ingress because the web app and phone app expect the server at the root of its own address.

For away-from-home access and iPhone Home Screen notifications, put HTTPS in front of port 8790 (for example Tailscale Serve or a reverse proxy) and set **`public_url`** to your `https://` address. See [HTTPS: phones away from home and iPhone notifications](https://github.com/ncbudd/ember-tide/blob/main/docs/install.md#d-https-phones-away-from-home-and-iphone-notifications).

## Forgot your password?

On the sign-in screen (from your home network), tap **Forgot password?**, enter your username, and request a reset code. Open Ember & Tide in Home Assistant (**Settings, Apps**) and look in its **Log** tab for the one-time code, then enter it on the sign-in screen within 30 minutes to set a new password.

## Backups and restore

Home Assistant backups automatically include Ember & Tide's data folder (`/data`). Before a backup runs, the add-on writes a consistent snapshot of the SQLite database to `embertide-backup.db` (live `-wal` and `-shm` files are excluded).

To restore from that snapshot if needed:

1. Stop the Ember & Tide add-on.
2. In the restored data folder, remove any `embertide.db-wal` and `embertide.db-shm` files, and rename `embertide-backup.db` to `embertide.db`.
3. Start the add-on again.

## Updates

Updates arrive through Home Assistant's normal add-on update button. The app's built-in GitHub update check is turned off inside the add-on.

## Supported hardware

This add-on supports 64-bit systems (`amd64` and `aarch64`), such as Raspberry Pi 4 and 5 running 64-bit Home Assistant OS, mini PCs and x86 VMs. 32-bit Raspberry Pi (`armv7`) is not supported.
