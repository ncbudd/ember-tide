# Ember & Tide for iPhone and Apple Watch: native pieces

Swift sources for the iOS app, written on Windows and **not compiled yet** (that needs Xcode on a Mac). They mirror
the Android app's native parts one for one, so the shared web app (`web/src`) runs unchanged inside the iPhone shell.
The plan, costs and decisions are in [`docs/IOS-PLAN.md`](../../docs/IOS-PLAN.md). Notifications are no longer here:
they are built in the native app ([`ios/Notifications/SETUP.md`](../../ios/Notifications/SETUP.md)).

| File | Does | Android twin |
|---|---|---|
| `Shared/EmberCore.swift` | server / token (Keychain) / person (App Group), HTTP client without redirects, the "view" widgets and the watch show | `Ember.java`, `wear/WearApi.kt` |
| `Shared/EmberIntents.swift` | App Intents: hot/cold flash, +5, stop, warmer/cooler, power; Siri phrases | widget + tile actions |
| `Shared/FlashActivity.swift` | Live Activity model for a running flash | `FlashNotifier.java` |
| `App/EmberNativePlugin.swift` | `EmberNative` plugin (configure, flash, widgets, notifications, bars, share) + bridge VC | `EmberNativePlugin.java` |
| `App/HealthSync.swift`, `App/EmberHealthPlugin.swift` | Apple Health → `/wearable`, `/stages`; `EmberHealth` plugin | `HealthSync.kt`, `EmberHealthPlugin.kt` |
| `App/WatchHandoff.swift` | sends the sign-in to the watch | `EmberWear.kt` |
| `App/AppDelegateAdditions.swift` | launch setup | `MainActivity` |
| `Widgets/EmberWidgets.swift` | home + lock screen widget, flash Live Activity, Control Center button | `EmberWidget.java`, `FlashTileService` |
| `Watch/EmberWatch.swift` | watch app + Smart Stack/complication widget | `wear/EmberTileService.kt`, complication |

## Wiring it up (on a Mac with Xcode 26+)

1. In `web/`: `npm i @capacitor/ios@^8.6 && npm run build && npx cap add ios && npx cap sync ios`
   (`cap add ios` also works on Windows: it writes the Xcode project with Swift Package Manager, no CocoaPods.)
2. Open `web/ios/App/App.xcodeproj`. App target → Signing: your team; bundle id `app.embertide`; iOS 17.0+
   (interactive widgets); keep iPhone + iPad.
3. Capabilities on the **app**: HealthKit (+ Background Delivery), Background Modes (Background fetch), App Groups `group.app.embertide`, Keychain Sharing `app.embertide.shared`.
4. Add `App/*.swift` and `Shared/*.swift` to the app target. In `Main.storyboard` set the root view controller's
   class to `EmberBridgeViewController`.
5. (Was the Firebase package for notifications: not used any more.)
6. `AppDelegate.swift`: call `EmberAppSetup.launch()` first in `didFinishLaunchingWithOptions`.
7. Info.plist: `NSHealthShareUsageDescription` ("Reads your watch or ring's night data so Autopilot can tell if you're
   too warm or too cold"), `NSSupportsLiveActivities = YES`.
8. (Was the notification extension: see `ios/Notifications/`.)
9. New Target → **Widget Extension** "EmberWidgets" (include Live Activity + Control): replace its files with
   `Widgets/EmberWidgets.swift`; add `Shared/*.swift`; App Groups + Keychain Sharing.
10. New Target → **watchOS App** (+ its widget extension): split `Watch/EmberWatch.swift` into the app part and the
    widget part, uncomment each `@main`, add `Shared/EmberCore.swift` + `Shared/EmberIntents.swift`, set
    `WATCH` in Active Compilation Conditions for both watch targets.
11. Run on a device (HealthKit has no real data in the Simulator), sign in, allow Apple Health, add the widget, try "Hey Siri, hot flash in Ember & Tide".
