# Ember & Tide Solo: just your phone, no server (experimental)

An Android app that runs your nights by itself. Install it, pick your bed, say when you sleep. Nothing else to set up at home.

> **Experimental.** It has been tested against simulated beds only, night after night, and not yet on a real one by us. Keep
> your bed's own app or remote at hand, try it first on a night when you can easily switch it off, and
> [tell us how it went](https://github.com/Ncbudd/ember-tide/issues/new/choose). Unofficial: not affiliated with any of the makers below.

It is a separate app with its own icon. It sits next to the normal Ember & Tide app and never replaces or changes it. Don't let
both look after the same bed: if you already run a server, you don't need this one.

## Get it

1. On an Android phone (Android 8 or newer), open the [releases page](https://github.com/Ncbudd/ember-tide/releases?q=solo) and take the
   newest **Ember & Tide Solo**.
2. Download `ember-tide-solo-android.apk` and open it. Android asks once whether this source may install apps.
3. Tap **Set up my bed**, or **Look around with a practice bed** first.

**Updates** come in the app. When a newer version is out, it says so on the Tonight screen and in Settings → Your bed. Tap **Update**:
the app downloads and checks it, and Android asks you to confirm. The first time, Android also wants you to allow this app to install
updates: tap **Settings** there and turn it on. Your plan and nights stay. (Version 0.1.0 can't do this yet: install the newest one over it once.)

On iPhone, use [a server](install.md) for now.

## Which beds, and what each needs

| Bed | You need | If the phone is off or empty |
|---|---|---|
| **Orion** topper | Your Orion account (sign in on Orion's own page) or an Orion key | The bed follows your plan for about a week: Orion has it |
| **Sleepme Dock Pro** (ChiliPad) | A token from your Sleepme account | Nothing moves the bed |
| **Eight Sleep Pod** with [free-sleep](https://github.com/throwaway31265/free-sleep) on it | The phone on your home Wi-Fi | The Pod follows your plan |
| **BedJet 3** (the older V2 isn't supported over Bluetooth) | Bluetooth, the phone near the bed | Nothing moves the bed |
| **OOLER** | Bluetooth, the phone near the bed | The OOLER follows your plan |
| **Any other bed in your Home Assistant** | The phone on your home Wi-Fi | Nothing moves the bed |

- **The app works in the background.** Lock the phone, turn its screen off or use other apps: your night goes on. Tap **Allow** when it
  asks to keep working at night, or Android may pause it.
- **"Nothing moves the bed"** means it stays at its last temperature until the phone is back. With those beds, leave the phone on its
  charger at night.
- **BedJet and OOLER talk to one phone at a time.** Close their own app. To let a new phone in, hold the OOLER's power button for
  about 5 seconds; it then has a minute. On Android 11 or older, Location has to be on for the phone to find them.
- **An Orion and a phone that stays off for more than a week:** Orion holds about seven nights of your plan. After that it has
  only your usual week from this app, without Autopilot's changes, and on days where your alarm in Orion's app is off the bed stays on
  until you turn it off. Turning the phone on again brings everything back.
- **Signing in with Orion** has not been tried on a real account by us yet. If Orion's page doesn't bring you back to the app, tap
  **Use an Orion key instead**: you make the key on Orion's website and paste it once.
- **An Eight Sleep Pod** needs free-sleep 3.0.1 or newer. A side in away mode follows no plan, so turn away mode off in free-sleep
  first. free-sleep turns a side off by itself 12 hours after it was turned on.
- **An Orion bed that you run locally** (with `orion-mqtt`) isn't on Orion's service, so this app can't reach it.
- **An Eight Sleep Pod with its original software** works only through its Home Assistant integration.
- After the phone restarts, the app carries on by itself once you have unlocked the phone the first time.

## What it does

Your own temperatures through the night, other times at the weekend, hot and cold flashes, warmer and cooler, off for tonight, the
night screen, your sleep history, and Autopilot. With an Orion, or a Sleep Tracker on a Sleepme dock, your night starts when
you get into bed. Other beds start at your bedtime, or when you put the phone on its charger.

One person per phone: your side, or the whole bed if you sleep alone. Two people on one Orion bed can each use their own phone
with their own Orion account.

**At a glance**

| | Orion | Sleepme | Pod with free-sleep | BedJet 3 | OOLER | Home Assistant |
|---|---|---|---|---|---|---|
| Your nights, flashes, warmer and cooler | Yes | Yes | Yes | Yes | Yes | Yes |
| Carries on with the phone off | About a week | No | Yes | No | Yes | No |
| Starts when you get into bed | Yes | With a Sleep Tracker | No | No | No | No |
| Sleep history | Sleep, heart rate | When you were in bed, with a Sleep Tracker | No | No | No | No |
| Changes from away from home | Yes | Yes | No, home Wi-Fi | No, near the bed | No, near the bed | No, home Wi-Fi |
| Autopilot | Learns from your sleep | Learns from your sleep with a Sleep Tracker, else from what you press | From what you press | From what you press | From what you press | From what you press |

**Beds that can't tell when you're in them** (a Pod with free-sleep, BedJet, OOLER, Home Assistant, and a Sleepme dock without a Sleep Tracker)
have no sleep history, and Autopilot goes only by what you press and how you say the night felt. In the app, **Settings → Your bed → What works with your bed** lists what
yours can and can't do.

**Only with a server:** both sides in one app, the watch app, widgets and messages, bedside dials, radar and scales, Home
Assistant entities, the assistant, and using it away from home for beds that need your Wi-Fi.

## Move to a server later

Your plan, settings, nights and what Autopilot learned come along.

1. [Install Ember & Tide](install.md) on a computer at home that is always on, open its page and make your account.
2. There, tap **I'm moving from my phone**. It shows a code, good for 20 minutes.
3. On the phone: **Settings → Your bed → Move to a server**. It finds the server on your Wi-Fi; type the code.

The phone keeps moving your bed until the server really can, so no night is missed. If something is still needed (an Orion key instead
of the sign-in, or Home Assistant for a BedJet or OOLER, because a server can't use your phone's Bluetooth), it says what. While a
night is running it gets everything ready and moves in the morning.

If the phone looked after one side, the server leaves the other side as it is until someone sets it up or uses it.

## Stop using it

**Settings → Your bed → Give the bed back to Orion** (or **Stop using this bed**) puts the bed's own schedule back as it was. Do this
before you uninstall the app: an Orion, a Pod or an OOLER goes on following the plan it has.

## Privacy

Everything stays on the phone. It talks only to your bed (or its maker's service, or your Home Assistant). Besides that it loads its lettering
from Google Fonts, and once a day, or when you tap **Check for update**, it asks GitHub whether a newer version is out, without sending anything about you. Keys and sign-ins are stored encrypted on the phone and are not in its backups.
Nobody else can open it: the page inside the app answers only to the app itself.
