# Ember & Tide on iPhone and Apple Watch: plan

Status: **built as a fully native app**, in [`ios/`](../ios/README.md), and tested on GitHub's macOS runners in iPhone
and watch simulators against a real server with a simulated bed. Not in the App Store yet: what is left needs the
owner of an Apple developer account and a real iPhone ([`ios/SUBMIT.md`](../ios/SUBMIT.md)). This page keeps the
decisions and the reasons; how things are built is in `ios/README.md`.

## Decision in short

- **Fully native:** SwiftUI for iOS 17 and later, no web view and no third-party packages. Same screens, same words
  and the same server API as the web and Android apps.
- **One shared Swift package (`ios/EmberKit`)** holds everything that is not a screen: the server client, the live
  connection, the models, the wording, and what a command does to the bed. The app, the widgets, Siri and the watch
  app all use it, so they cannot disagree. It has its own unit tests, including more than 3,700 wording cases generated from
  the web app's own formatting code.
- **Built without owning a Mac:** GitHub Actions macOS runners (free for a public repository) compile, run the unit
  tests and drive the app in a simulator with screenshots (`.github/workflows/ios.yml`).
- **Apple Health** (HealthKit) supplies the watch or ring data, sent to the same `/wearable` and `/stages` routes
  as Android's Health Connect.
- **Commands are explicit, never toggles:** "Off tonight", "Turn off" and "Turn on" from Siri, a widget, Control
  Center or the watch mean exactly that however often they are sent (`EmberKit/BedCommand.swift`).
- **Distribution through TestFlight** needs the paid Apple Developer Program ($99 a year); so do push
  notifications. Until then the app runs in the simulator only.

- **Left out on purpose** (the Android app has them for launchers and phones with keys): `embertide://do?q=…` links,
  launcher commands and single-key shortcuts. Siri, Shortcuts, the widgets and Control Center do the same natively, and a
  link that can change the bed is one more way in. Solo, the app with the server inside, is Android only.

### Where it stands

| Part | State |
|---|---|
| Server client, live connection, sign-in, models, wording (`EmberKit`) | done, unit tested |
| First run, first-time setup, Tonight with its cards, Rhythm, Sleep, Settings, the Simple app | done, tested in the simulator |
| Apple Health, reading and writing | done, tested with the simulator's Apple Health |
| Widgets, Lock Screen card, Control Center, Siri | done, tested in the simulator ([setup](../ios/Intents/SETUP.md)) |
| Notifications with buttons | done, tested in the simulator through the real push relay ([setup](../ios/Notifications/SETUP.md)) |
| Apple Watch app, Smart Stack widget, complications | done, tested in watch simulators ([setup](../ios/Watch/SETUP.md)) |
| A release build for the App Store | built and looked over on every full run; signing and uploading never tried |
| "From this phone" (location, calendar, charging, steps as the Android app reports them) | left out of the first version: each needs a permission of its own, and the bed works without |
| Ending the Lock Screen card from the server | not built (needs ActivityKit push) |

## What it does (feature map)

| Feature | iPhone / Watch | Android today |
|---|---|---|
| The app (Tonight, Rhythm, Sleep, Settings, Simple app) | native SwiftUI | Capacitor Android |
| Watch or ring data | **Apple Health** (HealthKit): Apple Watch, Oura, Withings… → same `/wearable` + `/stages` | Health Connect |
| Push with buttons ("Turn it off", "Wait an hour") | Apple's own push (APNs) through the Ember & Tide push relay, no Firebase; decrypted in a Notification Service Extension, buttons via notification categories | FCM / UnifiedPush |
| Running flash on the lock screen | **Live Activity** + Dynamic Island: countdown, "+5 min", "Stop" | ongoing notification |
| Home / lock-screen widget | WidgetKit: temp, state, Hot flash + power buttons (iOS 17 interactive) | resizable widget |
| One-tap hot flash anywhere | **Control Center control** (iOS 18) | Quick Settings tile |
| Voice | **Siri / Shortcuts** App Intents: "Hot flash in Ember & Tide", "Make Ember & Tide cooler" | (HA voice) |
| Watch | watch app (temp, Hot flash, +5/Stop, power) + Smart Stack / complication widget with a Hot flash button (interactive on watchOS 11+) | Wear OS tile + complication |
| Watch sign-in | phone hands it over (WatchConnectivity) | Wear Data Layer |
| Token storage | Keychain (shared access group for extensions) | app-private prefs |

## Apple Health: what to know

- **What it gives and what it does not:**
  - HealthKit's HRV is SDNN, Health Connect's is RMSSD: two numbers that can't be compared, so the app doesn't read it.
  - Apple Watch skin temperature is "sleeping wrist temperature" (iOS 16+), one value per night, not a stream: fine
    for baselines, too coarse for minute-by-minute Autopilot.
  - HealthKit never reveals whether read permission was granted. "Connected" means "asked"; no data simply means
    nothing was shared.
- **Oura → Apple Health:** the Oura app writes sleep (with stages) and heart rate to Apple Health. Sources
  disagree on HRV and temperature (likely not written). So the partner's Oura data reaches us via Apple Health for
  sleep stages and heart rate. Oura's own cloud API (OAuth) is now built (`core/embertide/oura.py`, 2026-11) as the
  server-side fallback: it works from the iPhone web app today and fills in what Apple Health doesn't carry
  (temperature deviation, readiness). Duplicates between the two paths are dropped on import.

## Notifications

Built; how it fits together and what the owner of the developer account has to do is in
[`ios/Notifications/SETUP.md`](../ios/Notifications/SETUP.md).

- **No Firebase and nothing of Google's in the iPhone app.** The app registers the address Apple gives the phone with the
  person's server (`kind: apns`). The server hands the encrypted message to the push relay, and the relay gives it to
  Apple. Only whoever signs the app can hold Apple's sending key, so every server goes through the relay; there is no
  "own key" path as on Android ([notifications.md](notifications.md#iphones)).
- **A visible notification, always.** iOS holds back or drops silent pushes. Each push shows by itself as "Ember & Tide:
  New message", and the extension replaces that with the decrypted words before it appears.
- **Buttons come with the message.** iOS wants a set of buttons to be known beforehand, by name. The app makes the known
  sets known when it starts; the extension adds any other set (a pet's name is in some of them) when it comes.
- **Not done:** push updates for the Lock Screen card (`apns-push-type: liveactivity`), so that a flash started from the
  dial or the watch shows on the iPhone. The app starts and ends the card itself.

## Apple Health: how it is read and written

Apple Health is the **primary** data path on iPhone; direct Oura is only for what Apple Health doesn't carry. It uses the
same routes as Health Connect (`POST /api/people/{pid}/wearable` and `/stages`, with `platform: "ios"`), and which kinds
there are is `EmberKit/Sources/EmberKit/Health/`.

- **Entitlements:** HealthKit + HealthKit Background Delivery; `NSHealthShareUsageDescription` for reading, and
  `NSHealthUpdateUsageDescription` for writing the person's own nights back (below). The app asks for permission to
  write only for the kinds the person switches on, when they switch them on.
- **Writing nights to Apple Health (off until switched on):** sleep (`sleepAnalysis`: in bed, core, deep, REM, awake;
  one "asleep" sample for a source without stages), heart rate and breathing rate, each from the source the person
  picks among those the server offers (`GET /api/people/{pid}/health-export`). Every sample carries a sync identifier
  (person, night, kind, moment), a rising sync version, the night's time zone and the app's own mark; before a night is
  written, what the app itself wrote of that kind inside the night's span is deleted, so nothing is ever there twice.
  Only samples with the app's source and mark are deleted, and the reader never reads the app's own samples back.
  Apple Health keeps one set of samples for the app, whoever they were written for: once the phone is another
  person's, or works with another server, nothing is written next to what it wrote before and nothing is deleted on
  its own; the page says so and offers Remove in place of the switches.
  Apple's sheet settles reading and writing of a kind together, and in the simulator Apple Health forgot the half a
  sheet did not name (a sheet for reading heart rate took back the permission to write it). So every request names
  both: what the app reads, and the kinds switched on for writing (`HealthAsk`). And because Apple Health answers
  "denied" for writing a kind it only ever asked about reading, a kind counts as refused only when Apple's sheet would
  not be shown for it again (`statusForAuthorizationRequest`).
  The decisions are `EmberKit/Health/HealthWrite*.swift` (shared with the Android app's `HealthWrite.kt`, same test
  cases); the HealthKit calls are `App/Health/HealthWriter.swift`.
- **Background delivery:** `enableBackgroundDelivery(for:frequency: .hourly)` on sleep analysis and heart rate, plus
  an `HKObserverQuery` per type that calls the same sync as the button, and a `BGAppRefreshTask` as a backstop.
  Delivery is best-effort (iOS decides); the morning sync on app open covers the rest.
- **The web app on the Home Screen** keeps its own notifications (`web_push.py`); a person with both gets every message
  twice. The server can't tell whether the two are on one phone, so the app doesn't remove the web app's by itself:
  Settings → On this phone says so and offers "Turn off there".

## Building without a Mac

GitHub Actions macOS runners, free for a public repository. The Xcode project is generated from `ios/project.yml` with
XcodeGen on the runner, so nothing needs a Mac at home. The signed build for TestFlight and the App Store runs there too
(`.github/workflows/ios-release.yml`), with an App Store Connect key its owner keeps in the repository's secrets.

## Risks

- **No Mac on hand:** everything is compiled and tested on hosted runners. What that cannot show is a real phone:
  push delivery, Apple Health with real data, the watch, and battery use need a signed build on a device.
- **iOS background limits:**
  - HealthKit background delivery is best-effort (hourly at most for most types).
  - Widgets refresh on iOS's schedule (about every 15 min, more after a button press).
  - Live Activities last up to 8 hours, which is plenty for a flash.
- **Data gaps:** Oura through Apple Health has no HRV or temperature, so the partner's Autopilot relies on bed
  data plus heart rate and sleep stages.
- **TestFlight builds expire after 90 days:** rebuild at least quarterly, or ship to the App Store.
- **Interactive watch widgets need watchOS 11+,** and Control Center controls need iOS 18+. Older systems show the
  info without buttons, and Siri still works.
