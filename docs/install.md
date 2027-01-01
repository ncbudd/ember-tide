# Installing Ember & Tide

Pick your computer in the table below and follow that one section. You do not need to be an expert.
New words are in the [glossary](#glossary).

## Before you start

Ember & Tide is one small program (the **server**) that runs at home on a computer that is always on. You need:

- [ ] **A computer that stays on.** A Raspberry Pi 4 or newer (2 GB), a NAS, a mini PC or a spare laptop is plenty.
- [ ] **About 10 minutes** for the server, and another 10 for the bed.
- [ ] **A bed you can connect**, later. You can look around first with the built-in **simulator**.

Most methods use **Docker**, a free tool that runs the server for you. Nothing updates by itself, and nothing needs an account with anyone.

## Which way should I install?

| I have... | Go to |
|---|---|
| **Nothing yet**, or a Raspberry Pi I can start fresh (also for Alexa, Google or Siri) | [Easiest: from an empty Raspberry Pi, no terminal](#easiest-from-an-empty-raspberry-pi-no-terminal) |
| A **Raspberry Pi**, a mini PC or any **Linux** machine | [Docker Compose on Linux or a Raspberry Pi](#docker-compose-on-linux-or-a-raspberry-pi) |
| **Home Assistant OS** (a Pi or a VM running only Home Assistant) | [Home Assistant app](#home-assistant-app) |
| **Unraid** | [Unraid](#unraid) |
| **Synology** (DSM 7.2 or newer) | [Synology](#synology) |
| **TrueNAS SCALE** | [TrueNAS SCALE](#truenas-scale) |
| **Portainer** | [Portainer](#portainer) |
| **CasaOS**, **Umbrel**, **Cosmos**, **Runtipi** or similar | [CasaOS, Umbrel and similar](#casaos-umbrel-and-similar) |
| **Proxmox** | [Proxmox](#proxmox) |
| A **Windows** PC or a **Mac** | [Windows and Mac](#windows-and-mac) |
| **Only an Android phone**, no computer | [Ember & Tide Solo](solo.md), a separate app that needs no server (experimental) |
| No bed, just curious | [Try it without a bed](#try-it-without-a-bed) |
| I would rather not use Docker, or I write code | [Advanced install](install-advanced.md) |

Every method ends the same way: [After installing](#after-installing).

## Easiest: from an empty Raspberry Pi, no terminal

One Raspberry Pi 4 or 5 (2 GB or more) runs Home Assistant and Ember & Tide together. No screen or keyboard on the Pi, no terminal, no Docker, no
scripts. About half an hour, most of it waiting.

1. **Put Home Assistant on the card.** Follow Home Assistant's own [Raspberry Pi guide](https://www.home-assistant.io/installation/raspberrypi/): their installer
   runs on your Mac or PC and writes the memory card (32 GB). Put the card in the Pi, connect it to your router with a cable if you can, and switch it on.
2. **Open** `http://homeassistant.local:8123` on your computer after a few minutes and make your Home Assistant account.
3. **Add Ember & Tide:** the three steps in [Home Assistant app](#home-assistant-app).
4. **Connect your bed** in the app: [Point the bed at your server](#point-the-bed-at-your-server).
5. **Voice, if you want it:** [Talk to your bed](voice.md). Home Assistant Link (paid, with a free trial) connects Alexa and Google without any scripts; Siri is free.

## Docker Compose on Linux or a Raspberry Pi

Works on Raspberry Pi OS (64-bit), Debian, Ubuntu, Fedora and most others. Use the one command. Do it by hand only if you want to.

### One command

Open a terminal on that machine (from a Mac or PC, first type `ssh <user>@<its address>`), then run:

```bash
curl -fsSL https://raw.githubusercontent.com/ncbudd/ember-tide/main/scripts/install.sh | sh
```

It does these things for you:

1. Checks Docker, and offers to install it.
2. Makes the folder `~/ember-tide` and fills in your time zone (it asks if the machine does not know it).
3. Starts the server and waits until it answers. If port 8790 is taken, it uses the next free one.
4. Prints a link with the setup code in it. Open that link, then go to [After installing](#after-installing).

It is a plain script you can [read first](../scripts/install.sh). Running it again is safe: it keeps your Compose file and your data.

Later, in `~/ember-tide`:

| Command | What it does |
|---|---|
| `sh install.sh doctor` | Says what is wrong, in plain words, and how to fix it |
| `sh install.sh update` | Gets the newest version |
| `sh install.sh code` | Shows the setup link again |
| `sh install.sh backup` | Saves your data and keys in `backups/` |
| `sh install.sh local-broker` | Starts the broker for a fully local Orion bed |

If one of these says `Unknown word`, run the one install command again. It gets the newest script and keeps your data and settings.

### By hand

1. **Install Docker**, if it is not there. If `docker compose version` prints a version number, skip to step 2.

   ```bash
   curl -fsSL https://get.docker.com | sh
   sudo usermod -aG docker $USER
   ```

   Log out and back in. Then `docker compose version` should print a version.

2. **Get the project** into a folder you will keep:

   ```bash
   cd ~
   git clone https://github.com/Ncbudd/ember-tide.git
   cd ember-tide
   ```

   No `git`? Run `sudo apt install git`, or download the [ZIP](https://github.com/ncbudd/ember-tide/archive/refs/heads/main.zip) and unpack it.

3. **Copy the Compose file.** Compose is a text file that tells Docker which programs to start.

   ```bash
   cp docker-compose.example.yml docker-compose.yml
   nano docker-compose.yml
   ```

4. **Set your time zone.** On the `TZ:` line, change `Etc/UTC` to your zone, for example `America/New_York` or `Europe/London`
   ([list of names](https://en.wikipedia.org/wiki/List_of_tz_database_time_zones)). Bedtimes use it. In `nano`, save with `Ctrl+O`, Enter, then `Ctrl+X`.

5. **Start it:**

   ```bash
   docker compose up -d
   docker compose ps -a
   ```

   After a minute or two, `ember-tide` says **healthy**. `data-init` says Exited: that is normal.

6. **Open it.** Find the address with `hostname -I`, then open `http://<server-ip>:8790`. You should see the welcome screen.
   Go to [After installing](#after-installing).

To read the log: `docker compose logs -f embertide` (`Ctrl+C` stops watching). Your data is in the `data` folder next to the Compose file.

## Home Assistant app

Home Assistant calls these **apps** now; until 2026 they were **add-ons**. On **Home Assistant OS** (64-bit, `amd64` or `aarch64`), Ember & Tide runs right inside it, with no separate server:

1. In Home Assistant, open **Settings, Apps, Install app**, open the three-dot menu (top right), choose **Repositories**, then **Add**, and paste `https://github.com/ncbudd/ember-tide`.
   (Older versions: **Settings, Add-ons, Add-on Store**, the three-dot menu, **Repositories**.)
2. Find **Ember & Tide**, click **Install**, then **Start**.
3. Open the **Log** tab for the one-time setup code, then click **Open Web UI** (on the **Info** tab) to create the owner account.

With the **Mosquitto broker** app and **MQTT** integration installed, it connects to Home Assistant automatically (restart Ember & Tide after installing Mosquitto). See [addon/DOCS.md](../addon/DOCS.md) for bed options, phone access, backups and 32-bit Pi notes.

Go on with [Point the bed at your server](#point-the-bed-at-your-server).

## NAS and container tools

Unraid, Synology, TrueNAS SCALE, Portainer and CasaOS all run the same Compose file. Read the shared steps once, then your tool's section.

### The shared steps

1. **Put the project in a folder you keep** on that machine (with `git clone`, or by unpacking the
   [ZIP](https://github.com/ncbudd/ember-tide/archive/refs/heads/main.zip)). It holds `docker-compose.example.yml` and the folder `deploy`.
2. **Give your tool the Compose file** (`docker-compose.example.yml`). The ready-made image is downloaded for you; nothing is built.
3. **Set your time zone.** On the `TZ:` line, change `Etc/UTC` to your zone, for example `America/New_York` or `Europe/London`.
4. **Start it.** The first time takes a minute or two. `ember-tide` should be running. `data-init` shows Exited: that is normal.
5. **Open** `http://<server-ip>:8790`. You should see the welcome screen. Go to [After installing](#after-installing).

**Full paths.** Some tools keep your pasted Compose text somewhere of their own, so `./data` would point to the wrong place.
Then use full paths. With `/srv/embertide` as the example folder:

| In the Compose file | Change it to |
|---|---|
| `./data:/data` | `/srv/embertide/data:/data` |
| `./deploy/mosquitto:/mosquitto/config:ro` | `/srv/embertide/ember-tide/deploy/mosquitto:/mosquitto/config:ro` |

**Good to know for all of them**

- The web port is **8790**. If it is taken, change only the **left** number in `"8790:8790"`, for example `"8791:8790"`.
- The broker for a fully local Orion bed does not start by default. These tools have no profile option, so to use it, delete the line
  `profiles: ["local-bed"]` in the `mosquitto` service and start the stack again.
- If the app cannot write its data folder, see [permissions](troubleshooting.md#the-data-folder-cannot-be-written-synology-unraid-nas).

### Unraid

Uses the **Compose Manager** plugin. Check the Docker tab first: nothing else should use host port **8790** (or **1883** for a fully local bed).

1. In **Apps** (Community Applications), install **Compose Manager**. A **Compose** section appears under the Docker tab.
2. Open the **Terminal** (the `>_` icon) and run:

   ```bash
   mkdir -p /mnt/user/appdata/embertide
   cd /mnt/user/appdata/embertide
   git clone https://github.com/Ncbudd/ember-tide.git
   mkdir -p data
   ```

   No `git`? Download the ZIP on another computer, copy it to `\\<server-name>\appdata`, and unpack it so that `Dockerfile` and `deploy` are in
   `/mnt/user/appdata/embertide/ember-tide`.
3. Under **Compose**, click **Add New Stack** and name it `embertide`. Click its gear, **Edit Stack**, **Compose File**.
4. Paste the Compose file (`cat ember-tide/docker-compose.example.yml` shows it). Set `TZ`, and use these paths:
   - `/mnt/user/appdata/embertide/data:/data`
   - `/mnt/user/appdata/embertide/ember-tide/deploy/mosquitto:/mosquitto/config:ro`

   Click **Save Changes**.
5. Click **Compose Up**. Then open `http://<unraid-ip>:8790`.

Only on Unraid:

- If the data folder cannot be written, run `chown -R 1000:1000 /mnt/user/appdata/embertide/data` once. Or add `user: "99:100"` under `embertide:`
  and delete the `data-init` service together with the `depends_on:` lines that name it.
- The broker uses the normal bridge network. You do not need host networking.
- Logs: click the container's icon, **Logs**. Update: **Compose Pull**, then **Compose Up**. Back up `/mnt/user/appdata/embertide/data`.

### Synology

Needs **DSM 7.2 or newer** with **Container Manager** (from Package Center).

1. In **File Station**, open the shared folder `docker` (create it in Control Panel, Shared Folder, if needed) and make the folder `embertide` in it.
2. On your computer, download the [ZIP](https://github.com/ncbudd/ember-tide/archive/refs/heads/main.zip) and unpack it. Upload what is **inside**
   `ember-tide-main` into `docker/embertide`, so that `docker-compose.example.yml` and `deploy` sit directly in it.
3. Copy `docker-compose.example.yml` to `docker-compose.yml`. Right-click it, **Open with Text Editor**, set `TZ`, save.
4. **Container Manager**, **Project**, **Create**. Name `embertide`, path `/volume1/docker/embertide`, **Use existing docker-compose.yml**. Click
   **Next**, skip the web portal page, **Next**, **Done**.
5. Wait until the project says **Running**, then open `http://<nas-ip>:8790` (the address you use for DSM, with `:8790`).

Only on Synology:

- If the NAS firewall is on (Control Panel, Security, Firewall), allow TCP 8790 (and 1883 for a fully local bed) from your home network.
- After changing the Compose file: Project, `embertide`, **Action**, **Build**. Logs: **Container**, `ember-tide`, **Log**.
- Update: upload the new project files over the folder, then **Action**, **Pull**, then **Build**. Add `/volume1/docker/embertide/data` to Hyper Backup.

### TrueNAS SCALE

The Apps screens differ between versions. Use your version's "custom app from YAML".

1. Make a dataset, for example `apps/embertide`, and note its path, such as `/mnt/tank/apps/embertide`.
2. In **System, Shell** (or SSH):

   ```bash
   cd /mnt/tank/apps/embertide
   git clone https://github.com/Ncbudd/ember-tide.git
   mkdir -p data
   ```

3. In **Apps**, choose **Discover Apps**, then **Custom App** (on 25.04 and later: **Install via YAML**).
4. Paste the Compose file, set `TZ`, and use full dataset paths, for example `/mnt/tank/apps/embertide/data:/data`. Save, then open `http://<truenas-ip>:8790`.

If your version does not accept Compose YAML, use a small Debian VM and the [Linux steps](#docker-compose-on-linux-or-a-raspberry-pi).
Update: pull the image again and restart the app.

### Portainer

1. On the Docker host's terminal:

   ```bash
   sudo mkdir -p /srv/embertide && cd /srv/embertide
   sudo git clone https://github.com/Ncbudd/ember-tide.git
   sudo mkdir -p data
   ```

2. In Portainer: **Stacks**, **Add stack**, name `embertide`, **Web editor**. Paste the Compose file.
3. Set `TZ` and use the full paths from the table above. Click **Deploy the stack**.
4. Open `http://<host-ip>:8790`. Logs: **Containers**, `ember-tide`, **Logs**. Update: open the stack, **Update the stack** with **Re-pull image** on.

### CasaOS, Umbrel and similar

- **CasaOS:** get the project as in the [Portainer](#portainer) step 1, using the CasaOS terminal. Then **App Store**, **Custom Install**, **Import**,
  and paste the Compose file with full paths. Open `http://<casaos-ip>:8790`.
- **Cosmos, Runtipi, Yacht and similar:** the same way. Project folder on the host, pasted file with full paths.
- **Umbrel:** it has no simple way to add a Compose file. Run Ember & Tide on another machine with the [Linux steps](#docker-compose-on-linux-or-a-raspberry-pi).

## Proxmox

Make a small Debian machine just for this. Either kind works:

- **A VM** (simplest): Debian 12, 1 CPU core, 1 GB of RAM, 8 GB of disk, with SSH. Skip to step 2.
- **An LXC container** (lighter): Debian 12, 1 core, 1 GB of RAM, 8 GB of disk, **Unprivileged container** ticked.

1. **For an LXC only:** select the container, **Options, Features, Edit**, tick **Nesting** (and **keyctl** if offered). Then start it
   ([why](troubleshooting.md#docker-will-not-start-in-a-proxmox-lxc)).
2. Open its console (or SSH in) as root and run:

   ```bash
   apt update && apt install -y curl
   curl -fsSL https://raw.githubusercontent.com/ncbudd/ember-tide/main/scripts/install.sh | sh
   ```

3. Answer yes when it offers to install Docker. Open the link it prints, then go to [After installing](#after-installing).

## Windows and Mac

Good for **trying it out**. For a real bed, the computer must stay on, awake and connected. A small always-on machine is better.

1. **Install Docker Desktop** from docker.com, open it, and wait until it says it is running. (On Windows, accept WSL 2 if it asks.)
2. **On a Mac** you can now run [the one command](#one-command) in Terminal and skip the rest.
3. **Get the project:** download the [ZIP](https://github.com/ncbudd/ember-tide/archive/refs/heads/main.zip) and unpack it. Open the folder that holds
   `docker-compose.example.yml` (Windows may put it one level down). On Windows, right-click empty space in it, **Open in Terminal**.
4. **Copy the Compose file:**

   ```bash
   cp docker-compose.example.yml docker-compose.yml        # Windows PowerShell: copy docker-compose.example.yml docker-compose.yml
   ```

5. **Set your time zone:** open it (`notepad docker-compose.yml` on Windows, `open -e docker-compose.yml` on a Mac) and change `Etc/UTC` on the `TZ:` line.
6. **Start it:** `docker compose up -d`
7. **Open** `http://localhost:8790` on that computer. From a phone, use the computer's address: `ipconfig` on Windows (the **IPv4 Address** under
   **Wi-Fi** or **Ethernet**, not `vEthernet`), or System Settings, Network on a Mac.

**Windows:** click **Allow** if the firewall asks, and set your network to **Private** (Settings, Network). Other devices still cannot open it?
See [the fix](troubleshooting.md#other-devices-cannot-reach-the-app-on-windows).

**Mac:** allow incoming connections if asked, and stop the Mac from sleeping if it runs the bed.

## After installing

### First-run setup in the app

1. On a device at home, open `http://<server-ip>:8790` (or the link the installer printed).
2. Make the **owner** account with the one-time **setup code**, a username and a password. This works only from your home network.

   Where is the code? The installer's link already has it. In Home Assistant, it is in the app's **Log** tab. Otherwise run
   `docker compose exec embertide python -m embertide setup-code` in the folder with your Compose file, or read the server log.
3. Answer the short setup questions. You can skip any of them and change them later. **Settings, Run first-time setup again** brings it back.
4. Invite the other sleeper: **Studio, Settings → People and access** makes a one-time link.
5. Add things you own (radar, scales, room sensors, calendar, bedside dial) in **Studio, Devices & calibration**, whenever you like.

The first seven nights are a **calibration week**: Autopilot watches, then starts suggesting small changes.

Locked out later? Tap **Forgot password?** on the sign-in screen (at home) and enter the code it writes to the server log. Or run
`docker exec -it ember-tide python -m embertide reset-password <username>` on the server.

Deleting the only account (**Settings, Account, Delete account**) brings the server back to this first screen. It then writes a new
setup code to its log; the old one stays useless.

### Point the bed at your server

Open **Studio, Bed hub, Bed connection**, pick your bed, paste its key or address, and press **Connect**. There is no file to edit.
Ember & Tide checks the bed first and tells you what is wrong if it cannot reach it. Practice nights stop counting from then on.

- **Orion topper, with your own key (easiest):** sign in at https://docs.orionsleep.com/api-keys with the same account as your Orion phone app,
  make a key and copy it. It starts with `os_` and is shown only once. Keep it private. Using the Orion app too?
  [Read this](drivers.md#using-the-orion-app-as-well).
- **Orion topper, fully local (advanced):** works without the internet. It needs the [local broker](#the-local-broker) and one DNS record in your router.
  Follow [Connecting the bed locally](bed-cutover.md), which also shows how to **go back**.
- **Other beds:** see [Bed drivers](drivers.md).

A bed set in the server's own settings (`ET_BED`) wins over the choice in the app.

#### The local broker

Only a fully local Orion bed needs it. With the one command, run `sh install.sh local-broker`. By hand, run `docker compose --profile local-bed up -d`,
or put `COMPOSE_PROFILES=local-bed` in a `.env` file next to the Compose file. The bed can only use port **1883**, so that port must be free on
this machine. Never forward it on your router. [How the broker works](bed-cutover.md#how-the-broker-works).

### Give the server a fixed address

The bed and your bookmarks need the server's address to stay the same. In your router, reserve the server's current address. This is called a
**DHCP reservation** (or "fixed IP" or "static lease"). Do the same for the bed's hub. This address is the `<server-ip>` in this guide.

Where to look, in plain words:

- **UniFi:** Client Devices, click the device, Settings, tick **Fixed IP Address**, pick the address, Apply.
- **eero:** the eero app, Settings, Network Settings, **Reservations & port forwards**, Add a reservation.
- **TP-Link Deco:** the Deco app, More, Advanced, **Address Reservation**.
- **Google Wifi or Nest Wifi:** the Google Home app, Wi-Fi, Settings, Advanced networking, **DHCP IP reservations**.
- **ASUS:** router page, LAN, **DHCP Server**, Manually Assigned IP around the DHCP list.
- **Anything else:** in the router's page, look for "DHCP reservation", "static lease" or "address binding" under LAN or DHCP.

To find the address: on a Synology, Control Panel, Network (or the address in the browser bar when you open DSM); on Linux, `hostname -I`; on Windows, `ipconfig`; on a Mac, System Settings, Network.

## Updating and backups

**Nothing updates by itself.** Back up first, then update.

With the one command, in `~/ember-tide`:

```bash
sh install.sh backup
sh install.sh update
```

`backup` saves a safe copy of your data and keys in `backups/<date and time>/`, and prints how to put it back.
`update` gets the newest version and starts it.

**Installed by hand on Linux or a Mac?** Run the same from your project folder as `sh scripts/install.sh backup` and `sh scripts/install.sh update`.
Or run `docker compose pull` and then `docker compose up -d`. Run `git pull` too if you want the new example files.

**NAS, container tools, Windows:** stop the app and copy the `data` folder. Then update as your section says. On a pasted stack, use **Update stack**
or **Compose Up** with "re-pull image" on.

**Home Assistant app:** update it in Home Assistant. See [addon/DOCS.md](../addon/DOCS.md) for backups.

If you pinned a version such as `:0.1.59` in the Compose file, change the number first. Read [CHANGELOG.md](../CHANGELOG.md) before you update.
Going back to an older version works unless the newer one added data the older one cannot read.

**What is in the data folder** (`./data`, or `/data` inside the container):

| File | What |
|---|---|
| `embertide.db` (plus `embertide.db-wal` and `-shm` while running) | all settings, rhythms, nights, accounts, devices |
| `vapid-private.pem` | the Web Push key. If lost, phones have to turn notifications on again |
| `cloud-secret.key` | made on first start; encrypts the stored passwords, tokens and keys. Back it up with the database: if lost, those have to be entered again |
| `fcm-service-account.json` | only if you set up Google push (your own file) |

**Restoring by hand:** stop the app. Keep the current database first: copy `data/embertide.db` to `data/embertide.db.before-restore` (and
`embertide.db-wal`, if it is there, to `embertide.db.before-restore-wal`). Then delete `embertide.db-wal` and `embertide.db-shm` from `data`,
copy your backup's files over it, give them back to the folder's owner (on Linux, `sudo chown -R 1000:1000 data`), and start the app. Phones stay signed in. Keep one copy on another computer. It holds
sleep data, so keep it private.

## Every password you'll meet

Most people need **two** they remember (Home Assistant's and Ember & Tide's). The rest are typed once or not at all.

| Password or code | When you need it | Remember it? |
|---|---|---|
| **Ember & Tide account** | You make it on the first screen; one per person | **Yes** |
| **Home Assistant account** | Only if you use Home Assistant | **Yes** |
| Setup code | Once, to make the first account. The installer's link already has it; in Home Assistant it is in the app's **Log** tab | No, it stops working |
| Your bed's key (Orion, Sleepme) | Once, pasted in **Studio, Bed hub** | No. Lost it? Make a new one |
| Your computer's own password | On a Linux machine, when the installer asks for `sudo` | It's the one you already use |
| Home Assistant long-lived token | Only if Home Assistant runs on **another** machine and you want its sensors or bed in Ember & Tide | No, paste it once |
| MQTT user and password | Only if Home Assistant runs on **another** machine. As a Home Assistant app it connects by itself | No, paste it once |
| Home Assistant Link account | Only for Alexa or Google | Yes, if you use it |

## Home Assistant on another machine

If Ember & Tide runs somewhere else (any Docker section above), connect the two over MQTT. Home Assistant stays as it is. You get a thermostat,
flash buttons, the current phase, the next change, an in-bed sensor and each phase's temperature, with no custom integration.

1. In Home Assistant, install and start the **Mosquitto broker** app (Settings, Apps) and add the **MQTT** integration.
2. Make a Home Assistant user for Ember & Tide (Settings, People, Users, Add user).
3. In Ember & Tide, open **Studio, Integrations, Home Assistant** and enter Home Assistant's address and that login. Or set
   `ET_HA_MQTT_URL: mqtt://user:password@192.168.1.5:1883` in the Compose file.
4. Entities such as `climate.embertide_<name>` appear within seconds. **Publish again** and **Remove from Home Assistant** are on the same page.

For voice control, expose those entities to your assistant. [Talk to your bed](voice.md) has the steps. The bedside dial also goes through Home
Assistant; **Studio, Integrations** (Dials) shows its configuration.

### Keep two brokers

The bed's broker (this project's Mosquitto, anonymous, only the two `orion/...` topics) and Home Assistant's add-on broker (with logins) are separate
on purpose. The bed cannot log in, and you do not want an anonymous listener on the broker that holds your Home Assistant logins. So do not point the bed at the Home
Assistant add-on, and do not put Home Assistant's login on the bed's broker. If you already run Mosquitto elsewhere and want it to serve the bed, add an anonymous listener
on port 1883 limited to reading `orion/+/in` and writing `orion/+/out`, and give Ember & Tide its own login or unpublished
listener that can write `orion/+/in` and read `orion/+/out`, as in `deploy/mosquitto/broker.conf`, `acl-bed` and `acl-app`.

If both brokers would sit on one machine and both want port 1883, give the Home Assistant one another host port; the bed can only use 1883.

## Try it without a bed

With no bed set (the default), the server runs a pretend bed with pretend sleepers.

1. Install with any method above, open `http://<server-ip>:8790` and make your account.
2. Open **Studio, Simulator**. You can jump to bedtime, speed up the clock and put people in or out of bed.

When you are ready for the real bed, [point the bed at your server](#point-the-bed-at-your-server).

## More

| For | Read |
|---|---|
| Use away from home, HTTPS, iPhone notifications, your own sign-in portal | [Remote access](remote-access.md) |
| Without Docker, plain `docker run`, building from source, settings in the Compose file | [Advanced install](install-advanced.md) |
| Every setting | [Configuration](configuration.md) |
| Something is wrong | [Troubleshooting](troubleshooting.md) |
| The Android app | [Android](android.md) |

## Glossary

- **Hub** (or bed hub): the control unit of the Orion topper. It is the thing that connects to your network.
- **Server**: the Ember & Tide program on your always-on computer. The app and Studio are its web pages.
- **MQTT**: a very small message system that devices use to talk. The bed sends its readings and receives commands this way.
- **Broker**: the post office for MQTT messages. The hub and Ember & Tide both talk to it. Ours is Mosquitto, started by the Compose file.
- **DNS override** (or local DNS record): a line in your router or DNS server that makes a name, here the maker's server name, point at a computer in your home instead.
- **Compose**: a text file that tells Docker which programs to start and how they are set up.
- **Container, image**: a container is a program running in Docker; an image is the packaged program it starts from.
- **Appdata, volume**: the folder on the server where a container keeps what it must not lose. For us it is the `data` folder (the database).
- **Reservation (DHCP reservation)**: a router setting that always gives the same address to the same device.
