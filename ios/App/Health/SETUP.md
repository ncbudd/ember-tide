# Apple Health (HealthKit) Integration Setup

Everything self-contained for Apple Health lives in `ios/EmberKit/Sources/EmberKit/Health/` and `ios/App/Health/`.
The steps below list the exact edits required outside those folders to enable HealthKit, background delivery, and the
Settings link in the app.

---

## 1. Entitlements (`ios/App/EmberTide.entitlements`)

Create `ios/App/EmberTide.entitlements` (or merge into an existing entitlements file) with the HealthKit and HealthKit
Background Delivery entitlements:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.developer.healthkit</key>
    <true/>
    <key>com.apple.developer.healthkit.background-delivery</key>
    <true/>
</dict>
</plist>
```

> Note: Ember & Tide is strictly read-only. Do **not** add `com.apple.developer.healthkit.access` unless clinical
> health records are ever added.

---

## 2. `Info.plist` Usage Strings & Background Modes

Add these keys under `targets.EmberTide.info.properties` in `ios/project.yml`:

- **`NSHealthShareUsageDescription`** (read-only; do **not** add `NSHealthUpdateUsageDescription`, since the app never
  writes to Apple Health):
  ```yaml
  NSHealthShareUsageDescription: Ember & Tide reads your watch or ring's sleep stages, heart rate, temperature, and optional daytime activity from Apple Health so Autopilot can tune your bed. Data is sent only to your own Ember & Tide server.
  ```
- **`UIBackgroundModes`** (for the 6-hour `BGAppRefreshTask` backstop):
  ```yaml
  UIBackgroundModes:
    - fetch
  ```
- **`BGTaskSchedulerPermittedIdentifiers`** (matches `HealthSync.backgroundTaskIdentifier`):
  ```yaml
  BGTaskSchedulerPermittedIdentifiers:
    - app.embertide.health-sync
  ```

---

## 3. Exact Additions to `ios/project.yml`

Under `targets.EmberTide`:

```yaml
    entitlements:
      path: App/EmberTide.entitlements
      properties:
        com.apple.developer.healthkit: true
        com.apple.developer.healthkit.background-delivery: true
    info:
      path: App/Info.plist
      properties:
        # ... existing properties ...
        NSHealthShareUsageDescription: Ember & Tide reads your watch or ring's sleep stages, heart rate, temperature, and optional daytime activity from Apple Health so Autopilot can tune your bed. Data is sent only to your own Ember & Tide server.
        UIBackgroundModes:
          - fetch
        BGTaskSchedulerPermittedIdentifiers:
          - app.embertide.health-sync
```

> No source-list changes are needed: `project.yml` already picks up `App` recursively and `EmberKit` via SwiftPM.
> On a Mac or CI runner, re-run `xcodegen generate` in `ios/`.
> For signed builds on a real iPhone, enable **HealthKit** (+ **Background Delivery**) on the `app.embertide` App ID
> in the Apple Developer portal. Simulator UI tests use `-et-health fake` and do not need HealthKit signing.

---

## 4. Starting `HealthSync` in the App (`ios/App/EmberTideApp.swift` & `ios/App/Core/AppModel.swift`)

### In `ios/App/EmberTideApp.swift`

Register the background refresh task once at launch, bind `HealthController.shared` to `model`, and notify it when the
app becomes active:

```swift
@main
struct EmberTideApp: App {
    @State private var model = AppModel.live()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        HealthController.shared.registerBackgroundTask()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active {
                        model.becameActive()
                        HealthController.shared.bind(to: model)
                        HealthController.shared.becameActive()
                    } else if phase == .background {
                        model.becameInactive()
                    }
                }
        }
    }
}
```

### In `ios/App/Core/AppModel.swift` (recommended cleanup on server change / sign-out)

In `changeServer()` and `signOut()`, disconnect/pause background sync if switching away from a server so background
wakes don't send data to a forgotten server:

```swift
// In changeServer():
Task { await HealthController.shared.disconnect(model: self) }
```

---

## 5. Linking `HealthSettingsView` in `ios/App/Settings/SettingsView.swift`

Either push `HealthSettingsView` as a native sub-page (recommended for the Settings tab and expected by
`ios/UITests/HealthTests.swift`):

```swift
NavigationLink {
    HealthSettingsView()
} label: {
    OpenRow(
        title: "Watch or ring",
        detail: "Apple Health"
    )
    .card(palette)
}
.buttonStyle(.plain)
.accessibilityIdentifier("settings-health")
```

Or embed the collapsible `HealthSettingsSection()` directly inside `SettingsView`'s `Screen(title: "Settings")`
(mirroring `<HealthConnect />` in `web/src/settings/SettingsPage.tsx`).

If Settings supports `model.openSetting("health-connect")` or `model.openSetting("watch")` (see `settingJump` in
`AppModel.swift` and `web/src/settings/registry.ts`), route `"watch"`, `"health"`, `"health-connect"`, and `"wearable"`
to `HealthSettingsView()`.
