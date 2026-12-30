# Siri, widgets, Control Center and the Lock Screen card: what is wired, what is left

Everything here is built, embedded and tested by `.github/workflows/ios.yml` without a signing team. Three things
need the owner of the Apple developer account; nothing else is open.

## How it fits together

| Piece | Where | Reaches the bed with |
| --- | --- | --- |
| Siri and the Shortcuts app | `App/Shortcuts/SiriIntents.swift` (app target only) | the app's own sign-in, so it can act on the other side and on both, as far as a partner shares |
| Home Screen and Lock Screen widgets | `Widgets/BedWidget.swift` | a device key for this person's own side |
| Control Center, Lock Screen corners, Action button (iOS 18) | `Widgets/BedControls.swift` | the same device key |
| Lock Screen card while a flash runs (Live Activity) | `Widgets/FlashLiveActivity.swift`, started by the app (`Intents/Outside.swift`) | the same device key, for its two buttons |

All of them go through `BedRunner` and `BedCommand` in EmberKit: one place decides what an action sends and says.

## Where the sign-in is

- The app's sign-in stays in the app's own Keychain group (`$(AppIdentifierPrefix)app.embertide`), which the widget
  extension is not entitled to. Nothing changed there.
- For the widgets the app asks the server for a device key (`POST /api/auth/me/device-tokens`, scope `phone`, the
  kind the Android widget uses) and keeps it, with the server's address and whose phone this is, in one Keychain
  item in the group `$(AppIdentifierPrefix)app.embertide.shared`: readable after the first unlock, this device only.
  The server lets that key read the bed and act on this person's own side, nothing else, and drops it at sign-out.
- There is no App Group. Nothing secret is in UserDefaults, a log or a widget's timeline entry. The widget extension
  keeps its last reading (a name, a temperature, a line of words) in its own UserDefaults so a short gap does not
  blank the widget.

## Left for the owner of the Apple developer account

1. **Team id.** `DEVELOPMENT_TEAM` in `ios/project.yml` is empty. With a team set, `$(AppIdentifierPrefix)` becomes
   the team's prefix in both entitlements files and in the `ETSharedKeychainGroup` Info.plist key of both targets;
   no source changes.
2. **Keychain Sharing capability** for the App IDs `app.embertide` and `app.embertide.widgets`, with the group
   `app.embertide.shared` (Xcode adds it to the provisioning profiles when signing is automatic). No App Group needs
   registering.
3. **Ending the Lock Screen card when the app is not running.** The card is started, updated and ended by the app
   (also in the background, when one of its own buttons or a widget button is pressed). A flash that runs out while
   the app is suspended leaves the card saying "Easing back after the flash" until iOS removes it or the app next
   runs. Ending it on time, and starting a card for a flash begun elsewhere (the web app, the watch, Autopilot),
   needs ActivityKit push from the server: an APNs key for the team, a relay that holds it, and the push tokens sent
   to the server (`pushType: .token` in `FlashActivityDesk`, push-to-start tokens from iOS 17.2). None of that exists
   on the server yet.

## Checking it on a Mac

`xcodegen generate` in `ios/`, run the app in a simulator with the launch argument `--et-outside`: a "Bench" button
at the top opens a page that runs every intent and shows what the widgets may know, and its "Gallery" shows every
widget size with made-up readings. `UITests/ShortcutsTests.swift` drives both.
