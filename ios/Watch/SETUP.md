# The Apple Watch app: what is wired, what is left

The watch app, its Smart Stack widget and its complications are built and tested by the `watch` job of
`.github/workflows/ios.yml` in watch simulators, without a signing team. The iPhone app carries the watch app inside
it, so the three iPhone parts of that workflow build it as well. A real watch needs the owner of the Apple developer
account for the steps at the end; nothing else is open.

## How it fits together

| Piece | Where | What it does |
| --- | --- | --- |
| Rules, words and requests | `EmberKit/Sources/EmberKit/Watch/` | Everything that decides: what a page says, what a tap sends, what the widget shows. Tested with `swift test`. |
| The watch app | `Watch/` | Draws the four pages (your side, flashes, the other side, settings), turns the crown and taps into calls on `WatchBed`. |
| Smart Stack widget and complications | `WatchWidgets/` | The Wear OS tile and complication. The widget's two buttons run `WatchPressIntent`. |
| The phone's end of the sign-in | `App/Core/WatchLink.swift` | Asks the server for a watch key and hands it to the watch. |
| The watch's end | `Watch/PhoneLink.swift` | Keeps what the phone handed over; forgets it when the phone signs out. |

The pages, their words and every request are the Wear OS app's (`web/android/wear`). The watch talks to the server
itself, over the phone's connection or its own Wi-Fi or mobile data; it does not need the phone app to be running.

## Where the sign-in is

- The watch has no sign-in screen and never sees the phone's sign-in. When someone is signed in on the phone and a
  watch with the app is paired, the phone asks the server for a watch key (`POST /api/auth/me/device-tokens`, scope
  `watch`). The server lets that key read the bed and act on that person's own side, nothing else, and drops it when
  the phone signs out. It can also be revoked on its own, in Settings on the web.
- The phone sends the watch the server's address, that key and whose watch it is with WatchConnectivity
  (`updateApplicationContext`: the latest message wins and waits until the watch can take it). Signing out on the
  phone, or moving it to another server, sends the same message empty.
- The phone keeps its copy of the key in the app's own Keychain group (`$(AppIdentifierPrefix)app.embertide`). The
  watch keeps what it was handed in one Keychain item in the group `$(AppIdentifierPrefix)app.embertide.watch.shared`,
  which only the watch app and its widget extension are entitled to: readable after the first unlock, this watch
  only. Nothing secret is in UserDefaults, a log or a widget's timeline entry.
- A server without sign-in (`ET_AUTH=off`) has no accounts and so no watch keys: the watch says "Sign in on your
  phone", as the Wear OS watch does.

## Left for the owner of the Apple developer account

1. **Team id.** `DEVELOPMENT_TEAM` in `ios/project.yml` is empty. With a team set, `$(AppIdentifierPrefix)` becomes
   the team's prefix in the entitlements files and in the `ETSharedKeychainGroup` Info.plist key of the watch app and
   its widget extension; no source changes.
2. **App IDs.** Three new ones next to the iPhone app's: `app.embertide.watchkitapp` (the watch app),
   `app.embertide.watchkitapp.widgets` (its widget extension) and, only for running the UI tests on a real watch,
   `app.embertide.watchkitapp.uitests`. The first two need the **Keychain Sharing** capability with the group
   `app.embertide.watch.shared` (Xcode adds it to the provisioning profiles when signing is automatic). The watch app
   needs no HealthKit, no App Group and no push capability.
3. **An app icon.** Neither the iPhone app nor the watch app has an icon yet (there is no asset catalog): on a watch
   the app shows a blank circle until it has one, and an upload to App Store Connect asks for it.
4. **Installing it.** Run the `EmberTide` scheme on an iPhone that has a watch paired: Xcode installs the watch app
   with it (or it appears in the Watch app on the phone under "Available Apps"). Then open Ember & Tide on the phone
   once while signed in: the watch signs itself in within a few seconds. Add the widget from the Smart Stack's
   "+" and the complication from a watch face's editor ("Ember & Tide" and "Bed temperature").

## What no simulator shows

Checked on the runner: every page and state in the smallest and the largest watch, the crown, the widget's views and
its buttons (drawn in the app, with `--et-watch-test --et-watch-gallery`), the Keychain item surviving a restart, and
the phone's end with a stand-in for the watch. Not checked anywhere, because it needs a real watch paired with a real
phone:

- the message really crossing from the phone to the watch (the runner's phone and watch simulators are not paired),
  including while the watch app is closed;
- the widget in the real Smart Stack and the complications on a real watch face: how often watchOS lets them ask the
  server (the timeline asks every 10 minutes while a night runs and every 30 otherwise, and counts a running flash
  down by itself in between), and their look in each face's tint;
- the widget's buttons outside the app: watchOS runs them from watchOS 11 on; on watchOS 10 the widget shows no
  buttons and a tap opens the app;
- the Keychain group shared between the watch app and its widget extension with a real team prefix;
- haptics, the always-on (dimmed) display, and reaching a server on the home network through the phone when the
  watch itself is not on Wi-Fi;
- watchOS 10: the runner's oldest watch simulator is newer.

## Heart rate

The Wear OS watch can send live heart rate for "is it me in bed?". The Apple Watch app does not: it has no HealthKit
access at all. Heart rate measured by an Apple Watch reaches the server through Apple Health on the iPhone
(Settings → Watch or ring in the iPhone app), which is for the night's record, not live.

## Checking it on a Mac

`xcodegen generate` in `ios/`, then run the `EmberTideWatch` scheme in a watch simulator. With the launch argument
`--et-watch-test` and the environment variables `ET_WATCH_SERVER` (`http://192.168.1.20:8790`), `ET_WATCH_TOKEN` (a
watch key) and `ET_WATCH_PERSON` (`p1`) the app starts as if the phone had handed those over; adding
`--et-watch-gallery` shows the widget and the complications instead. `WatchUITests/` drives all of it.
