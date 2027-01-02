# Ember & Tide

Your heated or cooled bed follows a temperature plan through the night: a little cooler for deep sleep, warmer before you wake. Each side of the bed has its own plan, and the night starts when you actually get in.

- **Runs at home.** No account with anyone, and your sleep data stays with you.
- **One tap at 3 AM.** Warmer, cooler, or a hot or cold flash button that eases back by itself.
- **Works with** Orion, Sleepme, Eight Sleep, BedJet, OOLER and beds in Home Assistant. [The full list](#works-with)

<p align="center"><img src="docs/images/tour.webp" alt="Phone tour: Tonight screen, Hot flash button, and Settings search" width="300"></p>

**Unofficial:** Independent community project, not affiliated with or endorsed by Orion Sleep, Sleepme, Eight Sleep, BedJet, OOLER, or any other maker. For comfort only, not a medical device. [Status and disclaimer](#status-and-disclaimer)

**On this page:** [Which version?](#which-version) · [Try it](#try-it) · [Works with](#works-with) · [Install](#install) · [What it does](#what-it-does) · [Screenshots](#screenshots) · [Help and documentation](#help-and-documentation)

## Which version?

There are two. Most people want the full one.

| | **Ember & Tide** (full) | **Ember & Tide Solo** |
|---|---|---|
| **Runs on** | A computer at home that is always on, or Home Assistant | One Android phone, nothing else |
| **Status** | Used every night by the maintainer | **Experimental:** tested on simulated beds only |
| **For** | Everyone in the house, both sides of the bed | One person per phone |
| **Use it from** | Android, iPhone, any browser, Wear OS watch, bedside dial | That Android phone |
| **Temperature plan, hot and cold flashes, Autopilot** | Yes | Yes |
| **Widgets, voice, extra sensors, Home Assistant entities** | Yes | No |
| **Beds** | [All of these](#works-with) | Orion, Sleepme Dock Pro, Eight Sleep Pod with free-sleep, BedJet 3, OOLER, or a bed in your Home Assistant |
| **Start here** | [Install](#install) | [Solo guide](docs/solo.md) |

- **No computer that is always on?** Take Solo. You can move to the full version later and keep your plan and nights.
- **Use only one of them for a bed**, never both.
- **Two Android apps, two jobs:** the *Ember & Tide* app (`ember-tide-…-android-….apk`) is the remote for your server and does nothing without one. *Ember & Tide Solo* (`ember-tide-solo-android.apk`) does everything itself.

Everything below is about the full version, unless it says Solo.

## Try it

- **In your browser, nothing to install:** [embertide-demo.homepush.dev](https://embertide-demo.homepush.dev) runs a simulated bed with Alex and Sam. Nothing controls a real bed, and changes reset every hour.
- **At home, without a bed:** every install starts with a practice bed, so you can look around before you connect a real one.
- **Beta testers:** Read [TESTING.md](TESTING.md) first for safety notes, the recommended setup path, and how to report problems.

## Works with

| Bed | How it connects | Status |
|---|---|---|
| **Orion Sleep** topper | Local on your home network ([setup](docs/bed-cutover.md)), or Orion's official cloud API with a personal key | Used every night by the maintainer |
| **Sleepme Dock Pro** (ChiliPad) | Sleepme's official developer API | New: not yet tried on a real dock |
| **Eight Sleep Pod** | Any Pod via the [Eight Sleep Home Assistant integration](https://github.com/lukas-clarke/eight_sleep), or locally with [free-sleep](https://github.com/throwaway31265/free-sleep) (Pod 3, 4, and 5) or [Eight+](https://github.com/nexon3223/eight-plus) (Pod 3) | New: not yet tried on a real Pod |
| **BedJet** | Home Assistant (Bluetooth via ESPHome or a community integration) | New: not yet tried on a real BedJet |
| **OOLER** (ChiliPad) | Home Assistant ([OOLER integration](https://github.com/PostLogical/ooler), local Bluetooth) | New: not yet tried on a real OOLER |
| Other beds in Home Assistant | Any `climate` entity, one per side | New |
| **No bed yet** | Built-in simulator runs the whole app | Supported |

Setup for each bed: [Bed drivers](docs/drivers.md).

**Keeping the maker's app?** You can, but Ember & Tide stays in charge: a temperature changed in the maker's app is undone within seconds. Turn off the maker's own schedule (for Orion, its schedule and Orion Intelligence) so the two don't fight. The maker's app is still good for water, firmware updates and its own reports. To hand the bed back, stop Ember & Tide or switch it to the simulator.

## Install

Four steps. You start with a practice bed, so nothing touches your real bed until step 3.

### What you need

- **A computer at home that is always on**, with Docker: a NAS, mini PC, Raspberry Pi 4 or newer (2 GB is enough), or a spare laptop. It can share the machine with other things. **Or** 64-bit Home Assistant OS.
- **Your bed**, from [Works with](#works-with). No bed yet is fine too.
- **Optional extras:** mmWave radar, bed scales, room sensors, Android phone, Wear OS watch, iPhone, or an ESPHome bedside dial ([3D-printable stand](hardware/dial-stand/)).

No always-on computer? See [Which version?](#which-version)

### 1. Install the server

Pick the one that fits.

**A. Home Assistant, no terminal** (easiest if you have it or want voice control; [starting from an empty Raspberry Pi](docs/install.md#easiest-from-an-empty-raspberry-pi-no-terminal))
1. In Home Assistant, go to **Settings → Apps → Install app**, then **⋮ → Repositories → Add**, and add `https://github.com/ncbudd/ember-tide`.
   (Older versions of Home Assistant: **Settings → Add-ons → Add-on Store → ⋮ → Repositories**.)
2. Install **Ember & Tide**, tap **Start**, then **Open Web UI**. More in [addon/DOCS.md](addon/DOCS.md).

**B. One command, on a Raspberry Pi, Linux machine or Mac**
```bash
curl -fsSL https://raw.githubusercontent.com/ncbudd/ember-tide/main/scripts/install.sh | sh
```
It checks Docker (and offers to install it on Linux), sets your time zone, starts the server and prints the link to open. If something is wrong it says what, and how to fix it. [What it does, and doing it by hand](docs/install.md#docker-compose-on-linux-or-a-raspberry-pi).

**C. Something else:** Unraid, Synology, TrueNAS, Proxmox, Portainer, Windows and others are in [docs/install.md](docs/install.md).

### 2. Open it and make your account

Open the link on a phone or computer on your home network. The first screen asks for a one-time setup code: the one-command installer puts it in the link it prints, and with Home Assistant it is on the app's **Log** tab. Then a few short questions (your name, your side, when you sleep), about two minutes.

Wondering which passwords you'll need? [Every password you'll meet](docs/install.md#every-password-youll-meet).

### 3. Connect your bed

In the app: **Studio → Bed hub → Bed connection**. Pick your bed and follow the steps there.

- **Orion:** paste a personal key from `docs.orionsleep.com/api-keys`. To keep everything inside your home instead, see [Orion fully local](docs/bed-cutover.md).
- **Other beds:** [Bed drivers](docs/drivers.md) has the steps for each.

### 4. Put it on your phone and watch

- **Android and Wear OS:** Install the *Ember & Tide* app from the [latest release](https://github.com/Ncbudd/ember-tide/releases/latest) ([docs/android.md](docs/android.md#download-the-app)).
- **iPhone:** Add the web app to your Home Screen (supports notifications on iOS 16.4+).

Then read [Using Ember & Tide](docs/using.md): your first week, and how to do each thing.

**Forgot your password?** Tap **Forgot password?** on the sign-in screen at home. The code is in the server log.

## What it does

The short list. [Using Ember & Tide](docs/using.md) shows how to do each of these.

**Nights**
- **Personal rhythms:** Each person gets their own plan for work nights and days off, starting when you get in bed.
- **Tonight controls:** Make it warmer or cooler, turn off tonight, or start a timed nap.
- **Household changes:** Handles guests, pets on the bed, and away mode.

**Quick controls**
- **Hot and cold flashes:** One tap jumps to 13 °C / 55 °F or 30 °C / 86 °F for 15 minutes and eases back (tunable).
- **Simple 3 AM screen:** Big buttons and dim red colours for half-asleep taps.

**Sensors and Autopilot**
- **Presence:** Uses the bed's sensor plus optional mmWave radar, bed scales, phone, or watch.
- **Leak sensor safety:** Shuts both sides off and alerts the house if water is detected, staying off until cleared.
- **Autopilot:** Learns your normal over a 7-night calibration week, then suggests or acts within limits you set.
- **Sleep history and wearables:** Plain-language night summaries with data from Health Connect, Oura, Withings, WHOOP, Polar, and Garmin.

**Apps**
- **Notifications:** Google push, ntfy, Web Push, or Home Assistant alerts, with quiet hours and tap actions.
- **Phone and watch:** Android app with widget, Hot flash tile, and Wear OS app/tile; iPhone works as a Home Screen web app.
- **Home Assistant and dial:** Home Assistant app (add-on) and entities, voice through Home Assistant ([Talk to your bed](docs/voice.md)), and an ESPHome bedside dial.

## Screenshots

Simulated bed with Alex and Sam.

<p align="center">
  <img src="docs/images/tonight-dark.webp" alt="Tonight screen in dark theme" width="230">
  <img src="docs/images/tonight-light.webp" alt="Tonight screen in light theme" width="230">
  <img src="docs/images/simple.webp" alt="Simple screen for 3 AM" width="230">
</p>

| | |
|---|---|
| ![Rhythm editor](docs/images/rhythm.webp) | ![Sleep screen](docs/images/sleep.webp) |
| **Rhythm.** Bedtime, wake, and phase temperatures. | **Sleep.** Last night in plain words with watch stages. |
| ![Settings page](docs/images/settings.webp) | ![First-run setup](docs/images/welcome.webp) |
| **Settings.** Searchable, grouped, autosaved. | **First-run setup.** One question per screen. |

Studio on a computer or tablet:

![Studio Overview](docs/images/studio-overview.webp)

| | |
|---|---|
| ![Nights explorer](docs/images/studio-nights.webp) | ![Devices](docs/images/studio-devices.webp) |
| **Nights explorer.** Every number and its source. | **Devices.** Add sensors you own; all optional. |
| ![Autopilot](docs/images/studio-autopilot.webp) | ![Insights](docs/images/studio-insights.webp) |
| **Autopilot.** Learns your normal, suggests small changes. | **Insights.** Patterns and optional assistant. |
| ![Notifications](docs/images/studio-notifications.webp) | ![Setup step](docs/images/welcome-step.webp) |
| **Notifications.** Push, ntfy, or Home Assistant. | **Setup.** Pick Ember (cold) or Tide (hot). |

## Privacy and security

- **Runs at home:** No account with anyone is needed; your sleep data stays in one database file on your home server.
- **Accounts and roles:** The owner account is created from home with a one-time setup code; sleepers control their own side and viewers can only look. Everyone can delete their own account in Settings, with their nights if they want.
- **Safe limits:** Temperatures stay inside the bed's own range (10–45 °C on Orion) with rate limits; firmware and low-level hardware commands are blocked.
- **Nothing leaves unless you turn it on:** Data only goes out if you enable push notifications (Google push or ntfy), wearable clouds, or an external AI model.
- **Away from home:** Use HTTPS for remote access, and keep the bed's local network connection inside your home. See [Remote access](docs/remote-access.md) and [SECURITY.md](SECURITY.md).

## Help and documentation

**Something not working?** Start with [Troubleshooting](docs/troubleshooting.md). **Found a bug or have an idea?** [Open an issue](https://github.com/Ncbudd/ember-tide/issues/new/choose) or ask in [Discussions](https://github.com/Ncbudd/ember-tide/discussions).

| Guide | What it covers |
|---|---|
| **[Using Ember & Tide](docs/using.md)** | Start here after installing: your first week, how to do each thing, the dial, watch and Autopilot |
| [Install](docs/install.md) | NAS, PC, Pi, Windows, Mac, and Home Assistant setup, updating, backups |
| [Remote access](docs/remote-access.md) | HTTPS, away from home, iPhone notifications, sign-in portals |
| [Ember & Tide Solo](docs/solo.md) | The experimental phone app that needs no server |
| [Bed drivers](docs/drivers.md) | Setup for each bed and adding new ones |
| [Bed cutover](docs/bed-cutover.md) | Orion local setup, rollback, and firmware updates |
| [Android](docs/android.md) | APK download, Health Connect, widget, tile, Wear OS |
| [Talk to your bed](docs/voice.md) | Siri, Google Assistant, Alexa, Assist, and Apple Shortcuts |
| [Connect an AI app](docs/mcp.md) | Connect Claude, Copilot, Cursor, or any MCP app |
| [Demo mode](docs/demo.md) | Run a resettable simulated copy |
| [Configuration](docs/configuration.md) | Environment variables, data folder, ports |
| [Troubleshooting](docs/troubleshooting.md) | Fixes for bed connection, push, Home Assistant, Health Connect |
| [Privacy](docs/privacy.md) | What the apps handle, where it is kept, and the few things that ever leave your home |
| [Wearables and integrations](docs/integrations.md), [AI models](docs/ai-models.md), [Care](docs/care.md) | Optional extras |
| [All documentation](docs/README.md) | Every page, including the developer ones |

## Status and disclaimer

Early (0.x). Verified on the simulator and Orion's local protocol (firmware 2.6.2). The Orion cloud driver uses Orion's official API (December 2026); reading the bed and sleep stages are checked against a real account, and temperature changes follow documented examples. The Sleepme, Eight Sleep (free-sleep), BedJet, OOLER, and Home Assistant drivers are built from published APIs and tested against recorded messages, not yet run on real hardware. **This is an unofficial community project, not affiliated with, endorsed by, or supported by Orion Longevity Inc., Sleepme, Eight Sleep, BedJet, OOLER, or any maker.** Redirecting a bed to your own server (Orion's DNS record, free-sleep, or a Pod gateway) is outside what the maker supports and may affect your warranty. Use at your own risk, for comfort only—not a medical device. Orion firmware updates are blocked by default ([update on your own terms](docs/bed-cutover.md#updating-the-firmware-on-your-terms)), and the server never updates itself.

## Contributing

Bug reports, ideas, and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first, [open an issue](https://github.com/Ncbudd/ember-tide/issues/new/choose), or ask in [Discussions](https://github.com/Ncbudd/ember-tide/discussions). Follow the [Code of Conduct](CODE_OF_CONDUCT.md), report security issues privately through [SECURITY.md](SECURITY.md), and see [CHANGELOG.md](CHANGELOG.md) for changes.

**Built with AI help:** Claude Code (Claude Opus 5.5) writes most of the code and Gemini reviews and writes some; the maintainer designs, reviews, and tests every change on a real bed, phone, and watch. Contributors: see [Using AI tools](CONTRIBUTING.md#using-ai-tools).

## Credits

Built on community work: tdickman's local MQTT integration for Orion, Orion's official cloud API (and borski's earlier documentation), community firmware notes, [free-sleep](https://github.com/throwaway31265/free-sleep), the [Eight Sleep integration](https://github.com/lukas-clarke/eight_sleep), [Eight+](https://github.com/nexon3223/eight-plus), and the Home Assistant integrations for BedJet and [OOLER](https://github.com/PostLogical/ooler).

## License

[PolyForm Noncommercial 1.0.0](LICENSE): source-available, not "open source" in the OSI sense.

- **Free** for personal and household use, and for noncommercial organisations (charities, schools, public research, hobby groups). Use it, change it, share your changes under the same terms.
- **No commercial use.** A company may not use, sell, bundle, host or ship this code or anything built from it without written permission. That includes bed makers and third-party sellers.
- Shared copies must keep the license and this notice: `Required Notice: Copyright (c) 2026 Ncbudd (https://github.com/Ncbudd/ember-tide)`.

For a commercial licence, open an issue.
