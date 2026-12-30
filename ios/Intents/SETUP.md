# Wiring Siri, Shortcuts, Widgets, Control Center, and Live Activities

Everything inside `ios/EmberKit/Sources/EmberKit/Shortcuts/`, `ios/Intents/`, and `ios/Widgets/` is self-contained.
To enable the extension target, App Group sharing, Live Activities, and in-app hooks, apply the changes below outside
those folders.

---

## 1. `ios/project.yml`

1. Include `Intents` in the `EmberTide` app target's `sources`, embed `EmberTideWidgets`, add the entitlements and
   `Info.plist` keys (`NSSupportsLiveActivities`, `ETKeychainAccessGroup`):

```yaml
targets:
  EmberTide:
    type: application
    platform: iOS
    sources:
      - path: App
      - path: Intents
    dependencies:
      - package: EmberKit
      - target: EmberTideWidgets
        embed: true
    entitlements:
      path: App/EmberTide.entitlements
      properties:
        com.apple.security.application-groups:
          - group.app.embertide
        keychain-access-groups:
          - $(AppIdentifierPrefix)app.embertide.shared
    info:
      path: App/Info.plist
      properties:
        # ... keep all existing keys ...
        NSSupportsLiveActivities: true
        ETKeychainAccessGroup: $(AppIdentifierPrefix)app.embertide.shared
```

2. Add the `EmberTideWidgets` extension target:

```yaml
  EmberTideWidgets:
    type: app-extension
    platform: iOS
    sources:
      - path: Widgets
      - path: Intents
    dependencies:
      - package: EmberKit
    entitlements:
      path: Widgets/EmberTideWidgets.entitlements
      properties:
        com.apple.security.application-groups:
          - group.app.embertide
        keychain-access-groups:
          - $(AppIdentifierPrefix)app.embertide.shared
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: app.embertide.widgets
        PRODUCT_NAME: EmberTideWidgets
        TARGETED_DEVICE_FAMILY: "1,2"
        GENERATE_INFOPLIST_FILE: YES
        SKIP_INSTALL: YES
    info:
      path: Widgets/Info.plist
      properties:
        CFBundleDisplayName: Ember & Tide
        CFBundleShortVersionString: $(MARKETING_VERSION)
        CFBundleVersion: $(CURRENT_PROJECT_VERSION)
        NSExtension:
          NSExtensionPointIdentifier: com.apple.widgetkit-extension
        NSAppTransportSecurity:
          NSAllowsArbitraryLoads: true
          NSAllowsLocalNetworking: true
        NSLocalNetworkUsageDescription: Ember & Tide connects to your own server on your home network.
        ETKeychainAccessGroup: $(AppIdentifierPrefix)app.embertide.shared
```

> **Note on unsigned CI simulator builds (`DEVELOPMENT_TEAM: ""`):**
> `SharedSession.resolvedKeychainAccessGroup()` automatically ignores empty or unexpanded `$(AppIdentifierPrefix)…`
> strings and passes `accessGroup: nil`, so `KeychainStore` still works on the macOS simulator runner without a signing
> team. On signed device builds, Xcode expands `$(AppIdentifierPrefix)` to `<TEAM_ID>.` in both targets so they share
> the exact Keychain access group.

Then regenerate the Xcode project:

```bash
cd ios && xcodegen generate
```

---

## 2. Mirroring `SharedSession` and reloading widgets from `AppModel`

In `ios/App/Core/AppModel.swift`:

1. Import `WidgetKit` (and `ActivityKit`).
2. Add a helper on `AppModel`:

```swift
private let sharedSession = SharedSession.shared()

private func syncSharedSession() {
    sharedSession.sync(
        from: session,
        authEnabled: auth?.enabled,
        accountPerson: auth?.me?.person
    )
    BedIntentExecutor.reloadWidgetsAndControls()
}
```

3. Call `syncSharedSession()` in:
   - `chooseServer(_:)` — right after saving `session.server` and `session.serverId`
   - `probeOnce()` — after updating `auth` and `meId` (when `state.me != nil`)
   - `setMe(_:)` — after updating `session.person`
   - `signIn(username:password:)` — after saving `session.token`
   - `answerSecureOffer(_:)` — after `switchToSecureAddress` succeeds
   - `signOut()` — call `sharedSession.markSignedOut()`, `BedIntentExecutor.reloadWidgetsAndControls()`, and
     `Task { await BedLiveActivityCoordinator.endAll() }`
   - `changeServer()` — call `sharedSession.clear()`, `BedIntentExecutor.reloadWidgetsAndControls()`, and
     `Task { await BedLiveActivityCoordinator.endAll() }`
4. Call `WidgetCenter.shared.reloadAllTimelines()` (or `BedIntentExecutor.reloadWidgetsAndControls()`) in:
   - `act(_:_:)` and `show(_:)` after updating `snapshot`
   - `saveSettings(_:for:)` after updating `snapshot` (so unit/clock/color changes reach widgets right away)
   - `becameInactive()` so widgets are fresh as soon as the person leaves the app

> **Optional limited device key (`POST /api/auth/me/device-tokens`):**
> Android mints a `"phone"`-scoped device key (`et_d_…`) for its own-side widget and tile. On iOS, `SharedSession`
> currently shares the app's own session token via the shared Keychain so Siri intents with `side: .otherSide` / `.both`
> and guest-side controls (`/api/guest/{zone}/set`) work seamlessly (`device_allowed` on the server restricts `"phone"`
> device keys to `/api/people/{own_person}/…`). If you later want a separate own-side-only device key for widgets,
> store it in the shared Keychain alongside the session and fall back to the session for partner/guest intents.

---

## 3. Starting, updating, and ending the Live Activity

In `ios/App/Core/AppModel.swift`:

Whenever `snapshot` updates (in `live.onSnapshot`, `act`, `show`, and `saveSettings`), compute `BedStatus` for `me`
and sync the Live Activity:

```swift
private func syncLiveActivity() {
    guard let snap = snapshot, let me else { return }
    let status = BedStatus(snapshot: snap, person: me)
    sharedSession.saveCachedStatus(status)
    Task {
        await BedLiveActivityCoordinator.sync(
            with: status,
            allowStart: active,
            includeNightInProgress: true
        )
    }
}
```

- When a flash starts or a night is running while the app is foregrounded, `BedLiveActivityCoordinator.sync` requests a
  new `Activity<BedActivityAttributes>` (or updates the existing one).
- When a flash is extended/stopped or the side is turned off from a widget, Siri, Control Center, or the Live Activity's
  own `+N min` / `Stop` buttons, `BedIntentExecutor` updates or ends the Live Activity immediately in the background.
- On `signOut()` and `changeServer()`, call `await BedLiveActivityCoordinator.endAll()`.

---

## 4. Handling `OpenNightScreenIntent` in the app

In `ios/App/EmberTideApp.swift` (or `RootView.swift` / `TonightView.swift`):

1. Listen for `.emberOpenNightScreen` (`NotificationCenter.default.publisher(for: .emberOpenNightScreen)`).
2. On `scenePhase == .active` (and on `.onReceive`), check `SharedSession.shared().takePendingScreen() == "simple"`:
   switch `model.tab = .tonight` and open the Simple night screen once that view is wired into `TonightView`.

---

## 5. Linking `SiriShortcutsGuideView` in Settings

1. In `ios/App/Settings/SettingsCatalog.swift`, add a section under the `"app"` (or `"devices"`) group:

```swift
Section(id: "shortcuts", group: "app", title: "Siri & Shortcuts",
        keywords: "siri voice shortcuts action button spotlight widgets",
        intro: "Control your bed by voice, from Spotlight, or with the Action button.")
```

2. In `ios/App/Settings/SettingsPages.swift`, handle `case "shortcuts": SiriShortcutsGuideView()` in `page(_:)` (or
   render it directly inside the navigation destination, since `SiriShortcutsGuideView` already provides its own
   `ScrollView` and `.navigationTitle("Siri & Shortcuts")`).

3. In `ios/App/EmberTideApp.swift`, call `EmberTideShortcuts.updateAppShortcutParameters()` on launch so Siri refreshes
   localized app-shortcut phrases.

---

## 6. Updating Live Activities via push from the server later

`BedLiveActivityCoordinator.sync` already requests activities with `pushType: .token`. To let the Ember & Tide server
update (or start) the Live Activity when the app is closed — for instance when a bedside dial starts a flash, or when a
phase changes overnight:

1. **Per-activity update token (updates & ends):**
   Observe `for await tokenData in activity.pushTokenUpdates` in the app whenever an `Activity<BedActivityAttributes>`
   is created or restored on launch, hex-encode `tokenData`, and send it to a new server endpoint (e.g.
   `POST /api/notify/me/live-activity` with `{"token": "<hex>", "person": me.id}`).
2. **iOS 17.2+ push-to-start token (starts a Live Activity when the app is closed):**
   Observe `Activity<BedActivityAttributes>.pushToStartTokenUpdates`, hex-encode it, and register it with the server so
   a flash started on a bedside dial or watch can appear on the Lock Screen automatically.
3. **Server APNs payload (`apns-push-type: liveactivity`, `apns-topic: app.embertide.push-type.liveactivity`):**
   Send JSON whose `aps.content-state` matches `BedActivityAttributes.ContentState` keys (`mode`, `isHotFlash`,
   `tempText`, `measuredText`, `stateText`, `detailText`, `flashStartDate`, `flashEndDate`, `extendLabel`,
   `phaseName`, `bedOnline`, `updatedAt` — note `JSONEncoder` defaults to Apple reference-date seconds unless you
   specify a custom coding strategy; if adding server pushes, align the `Date` encoding to Unix seconds or ISO-8601 on
   both ends). For ending a flash or night, send `"event": "end"` with `"dismissal-date"`.
