# Ember & Tide on iPhone and Apple Watch: plan

Status: **being built as a fully native app** (decided 2026-12-29). The code is in [`ios/`](../ios/README.md) on the
branch `feat/ios-native`; every push is compiled and tested on GitHub's macOS runners in an iPhone simulator, against
a real server with a simulated bed. First written 2026-11-07 as a plan for a web-app shell; the parts of that plan
that no longer apply are marked.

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
| First run: server address, sign-in, who is using this phone | done, tested in the simulator |
| Tonight, Rhythm, Sleep | in progress |
| Settings, first-time setup, Tonight's cards, the Simple app | next |
| Apple Health | after the screens |
| Push with buttons (APNs, Notification Service Extension) | done, tested in the simulator through the real push relay; needs the developer account to try on a phone ([`ios/Notifications/SETUP.md`](../ios/Notifications/SETUP.md)) |
| Widgets, Live Activity, Control Center, Siri | after the screens (the command logic is done and tested) |
| Apple Watch app | last |

The older Swift sketches in `web/ios-native/` were written for the web-app shell and were never compiled. They stay
as notes for the native pieces and go away when those are built (the push sketches are gone already).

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

## Architecture (the web-app shell plan; superseded for the app itself, still the outline for the native pieces)

- **App target** (Capacitor): `EmberBridgeViewController` registers three local plugins.
  - `EmberNativePlugin` stores the sign-in for widgets and the watch, starts and ends the flash Live Activity,
    reloads widgets and controls, handles the notification permission, status-bar colour and share sheet.
  - `EmberHealthPlugin` + `HealthSync`:
    - reads HealthKit and sends the same metrics as Android;
    - dedupes per metric and hour (keeps the app with most readings);
    - first sync 7 days, then incremental with a 2-hour overlap;
    - wakes in the background via `HKObserverQuery` + hourly background delivery.
- **Shared code** (`Shared/`): App Group defaults (server, person), Keychain (token), a tiny HTTP client that
  never follows redirects, and the same "view" logic as `wear/WearApi.kt`.
- **Extensions:**
  - Notification Service: decrypts the push and sets title, text and category.
  - Widgets: home/lock widget, Live Activity, Control.
  - watchOS app + widget extension.
- **Apple Health caveats:**
  - HealthKit HRV is SDNN (Health Connect gives RMSSD). The server stores it under `hrv` as is; Autopilot doesn't
    use HRV for decisions yet.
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

## Onboarding, Apple Health and the wearable import (added 2026-11-07)

Apple Health (HealthKit) is the **primary** data path on iPhone; direct Oura is only for what Apple Health doesn't
carry. The pieces are in place so the HealthKit plugin drops in exactly like Health Connect:

- **Same import endpoint and shape.** `POST /api/people/{pid}/wearable` (`metric`, `points`, `unit`, `relative`,
  `align`) and `POST /api/people/{pid}/stages`. The body now takes `platform`: `"android"` (Health Connect), `"ios"`
  (HealthKit; `HealthSync.swift` sends it), `"server"` (Oura cloud). It's recorded in the import log only; the data
  is treated the same, aligned to the bed's heart rate and de-duplicated across devices.
- **HealthKit read types → our metrics** (as `HealthSync.swift` maps them):

  | HealthKit type | Our metric | Notes |
  |---|---|---|
  | `sleepAnalysis` (asleepCore/Deep/REM, awake, inBed) | `/stages` light / deep / rem / awake | iOS 16+ stage values |
  | `heartRate` | `hr` | count/min |
  | `heartRateVariabilitySDNN` | `hrv` | SDNN (Android sends RMSSD): compare per person, not across platforms |
  | `respiratoryRate` | `resp_rate` | |
  | `oxygenSaturation` | `spo2` | ×100 |
  | `restingHeartRate` | `resting_hr` | |
  | `appleSleepingWristTemperature` | `skin_temp` | Series 8+, iOS 16+ |
  | `bodyTemperature`, `basalBodyTemperature` | `body_temp` | |
  | workouts, `stepCount`, `activeEnergyBurned`, `dietaryCaffeine`, `bodyMass` | `exercise_min`, `steps`, `active_kcal`, `caffeine_mg`, `weight_kg` | day context, off by default |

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
- **The setup flow already branches on platform** (`web/src/screens/WearablePicker.tsx` `platform()`):
  `ios-app` (Capacitor reports `ios`) shows each brand's Apple Health step and a "Connect Apple Health" button that
  calls the same `EmberHealth.connect()` as Android; `ios-web` shows "Apple Health: available in the iPhone app" and
  offers Oura's cloud. The brand × platform table is `web/src/wearables.ts` (also in `docs/onboarding.md`).
- **What changes on iOS vs Android:** Health Connect → Apple Health; "From this phone" sources: location (Core
  Location significant-change + region monitoring instead of WorkManager polling), Wi-Fi SSID needs the Access WiFi
  Information entitlement and location permission, next alarm is not readable on iOS (drop it), calendar via
  EventKit (times only), charging/Focus via `UIDevice` battery state and the Focus status API, bedside dial via Core
  Bluetooth iBeacon ranging (only while the app is running or with region monitoring); the Wear OS tile becomes the
  watchOS widget; Quick Settings tile → Control Center control.

### Step by step on the Mac (no Xcode build attempted from Windows)

1. Install Xcode 26+, sign in with the Apple developer account (the owner types the password), clone/copy the repo.
2. `cd web && npm ci && npm i @capacitor/ios@^8.6 && npm run build && npx cap add ios && npx cap sync ios`.
3. Open `web/ios/App/App.xcodeproj`; follow `web/ios-native/README.md` steps 2–10 (signing, capabilities, add the
   Swift files, extensions, watch targets).
4. Build to a real iPhone (HealthKit needs a device), sign in to the server, run the first-time setup: the
   wearable step now shows Apple Health for each brand.
5. Check: Settings → Watch or ring → Sync shows rows arriving with `platform: "ios"` in Studio → Devices → imports;
   add the widget.

## Web app changes needed (not needed any more: the native app does not load the web app)

- **Platform-aware wording:** "Health Connect" → "Apple Health" on iOS (`screens/HealthConnect.tsx`, Settings
  card titles). The Android-only Quick Settings and widget hints get iOS equivalents ("Add the widget", "Add Hot
  flash to Control Center").
- **Android-specific calls must be skipped on iOS:** the back-button handler and `minimizeApp`.
- **Server address in the iOS shell:** the app loads from `capacitor://localhost`, which the server's CORS already
  allows (`app.py`), so nothing to do there.
- **App Transport Security:** plain `http://` home-network addresses need an exception in Info.plist
  (`NSAllowsLocalNetworking`). An HTTPS address (the public tunnel) needs nothing.

## Building without a Mac

| Option | Cost (check current prices) | Code stays off GitHub? | Effort | Notes |
|---|---|---|---|---|
| **Rented cloud Mac** (MacinCloud, Rentamac, MyRemoteMac…) | ~$75–125/month dedicated M2/M4; ~$1/hour pay-as-you-go | yes (copy the repo over) | low: real Xcode over remote desktop | Best first step: wire the targets once, build, upload to TestFlight. Cancel after. |
| **Codemagic** CI | free 500 macOS min/month; then ~$0.10/min | yes: any Git URL / self-hosted Git (verify bare URL in their docs) | medium: needs the Xcode project committed + signing set up via App Store Connect API key | Good for repeat builds after the project exists. |
| **Xcode Cloud** | some hours included with the membership; more is paid | yes with **self-managed GitLab** (e.g. on the home server) | medium | Apple-native TestFlight uploads. Needs the project created in Xcode once. |
| **GitHub Actions macOS runners** | free minutes for public repos, paid for private | **no** | medium | **Chosen** once the repository became public: simulator builds and tests on every push. Signed builds for TestFlight will run there too. |
| **Used Mac mini (M1/M2)** | ~$350–500 one-off | yes | low | Best long-term: also runs the iOS Simulator and watch pairing locally. |

The Xcode project is generated from `ios/project.yml` with XcodeGen on the runner, so nothing needs a Mac at home.
Signing for a real phone needs the developer account's certificate and profile as repository secrets, added by the
owner.

## What the owner has to do (the assistant never types Apple passwords)

1. Join the **Apple Developer Program** ($99/year) with an Apple ID (individual is fine).
2. In App Store Connect, create the app (bundle id `app.embertide`), and create an **App Store Connect API key**
   for CI uploads if Codemagic or Xcode Cloud is used.
3. In the Apple Developer site, create an **APNs key** (.p8) and give it to the push relay
   ([`relay/README.md`](../relay/README.md)); nothing at Firebase
   ([`ios/Notifications/SETUP.md`](../ios/Notifications/SETUP.md)).
4. Pick the build route (table above) and sign in to it.
5. Invite testers in TestFlight (internal testers need App Store Connect access; external testers need a short
   Beta App Review). Install TestFlight on the partner's iPhone and accept the invite.
6. A privacy policy URL is required for HealthKit apps, even in TestFlight external testing. One short page on the
   home server is enough.

## Build order (the web-app shell plan; the native order is the table at the top)

1. **Shell:** `cap add ios`, wire `EmberNativePlugin` and sign-in. Run the web app on an iPhone against the
   server: Tonight, Simple app, Settings. Fix CORS/ATS. (~1 session on a Mac.)
2. **Push:** APNs key for the relay, Notification Service Extension. Test "Turn it off" from a lock-screen notification.
3. **Apple Health:** `HealthSync`, the toggles in Settings, background delivery. Verify Oura sleep stages and heart
   rate arrive and align (the server's alignment and dedupe already handle it).
4. **Widgets, Live Activity, Control, Siri:** the widget extension. Test the flash countdown and buttons from the
   lock screen.
5. **Apple Watch:** watch app + widget, sign-in handoff, Hot flash from the wrist.
6. **TestFlight** to the household; then decide on the App Store (public release) later.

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
