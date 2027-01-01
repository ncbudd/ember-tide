# Ember & Tide for iPhone

A native SwiftUI app for the phone screens (Tonight, Rhythm, Sleep, Settings, first-time setup), talking to the same
server as the web and Android apps. Studio stays a web page.

## Layout

| Path | What |
| --- | --- |
| `project.yml` | The Xcode project, as an [XcodeGen](https://github.com/yonaskolb/XcodeGen) file. The `.xcodeproj` is generated (`xcodegen generate` in `ios/`) and never committed. Sources are picked up by folder. |
| `EmberKit/` | Swift package with everything that has no screen: the server's data (`Models.swift`), the connection (`APIClient`, `LiveConnection`), what the phone remembers (`Session`), and the wording of temperatures, times and states (`Format.swift`, `Wording.swift`). Has its own tests (`swift test`). |
| `App/Core/` | `AppModel` (what every screen shares, which tab is up, `openSetting`), `Theme` (colours, button styles), `Kit` and `KitMore` (rows, switches, steppers, sheets, `Fold` sections, `Tip`, the work-days picker, `SettingLink`). |
| `App/Shell/` | Which screen is up, the tabs, the banners. |
| `App/<Area>/` | One folder per area: `FirstRun`, `Tonight`, `Rhythm`, `Sleep`, `Settings`, `Simple`, `Health`. |
| `App/Shortcuts/` | Siri and Shortcuts (`SiriIntents.swift`: the intents and the phrases Siri knows), the page in Settings, what keeps the widgets and the Lock Screen card in step with the app (`OutsideDesk.swift`), and a test bench and widget gallery that exist only in debug builds started with `--et-outside`. |
| `App/Notifications/` | Notifications on this phone: the page "On this phone", the step of the welcome, the connection with iOS (`PushDesk.swift`) and where a tapped notification leads. |
| `Notifications/` | The notification extension (`EmberTideNotifications`): decrypts each message on the phone before iOS shows it. What a message says, looks like and does is decided in `EmberKit/Sources/EmberKit/Push/`. `SETUP.md` tells how it fits together and lists what is left for the owner of the Apple developer account. |
| `Intents/` | What the app and its widget extension both compile: the button intents of the widgets, Control Center and the Lock Screen card, and where the widgets' key is kept. `SETUP.md` lists what is left for the owner of the Apple developer account. |
| `Widgets/` | The widget extension (`EmberTideWidgets`): Home Screen and Lock Screen widgets, Control Center buttons (iOS 18), the Lock Screen card while a flash runs. `Widgets/Views/` is also compiled into the app, for the gallery. The logic of all of it is in `EmberKit/Sources/EmberKit/Shortcuts/`. |
| `UITests/` | Tests that drive the app in the simulator against a real server with the simulated bed, and keep screenshots. |
| `Watch/` | The Apple Watch app (`EmberTideWatch`, carried inside the iPhone app): the Wear OS app's four pages, drawn from `EmberKit/Sources/EmberKit/Watch/`, which holds its rules, words and requests. The phone signs it in (`App/Core/WatchLink.swift`, `Watch/PhoneLink.swift`). `SETUP.md` lists what is left for the owner of the Apple developer account. |
| `SUBMIT.md`, `STORE.md` | The way into the App Store: the steps only the owner of the Apple developer account can take, and the texts for the store page. `PrivacyInfo.xcprivacy` is the privacy manifest all five parts of the app carry. |
| `App/Assets.xcassets`, `Watch/Assets.xcassets` | The app icon: `web/public/icon.svg` drawn at 1024 points without its rounded corners (iOS and watchOS cut their own shape), and a grey version for the tinted Home Screen. |
| `WatchWidgets/` | The watch's widget extension: the Smart Stack widget with its two buttons, and the watch-face complications. `WatchWidgets/Shared/` is also compiled into the watch app, for its test gallery. |
| `WatchUITests/` | Tests that drive the watch app in watch simulators (the smallest and the largest) against a server that asks for a sign-in, and keep screenshots. Their classes start with `Watch`. |

## Building and testing

The workflow runs when a branch named `ios/…` with changes in `ios/` is pushed, every Monday on `main`, and by hand.

There is nothing to install on Windows or Linux: `.github/workflows/ios.yml` builds the app on a macOS runner, starts
this repository's server five times (one open, one that asks for a sign-in, one with two weeks of nights behind
it for the Sleep tab, one that nobody has set up yet, one in demo mode), runs `swift test` and the UI tests in the
iPhone simulator, and uploads the screenshots and logs. The UI tests run as four jobs, each with its own
servers: parts 1 to 3 the classes named in the workflow's `PART_1`, `PART_2` and `PART_3` (artifacts `ios-simulator`,
`ios-simulator-2` and `ios-simulator-3`), part 4 every other class (`ios-simulator-4`). The servers' clocks start at
noon of the day the run began (`ios/scripts/serve.py`) and the tests use that one day throughout (`TestServer.day`), so
a run gives the same result at any hour.

A UI test waits for the state itself (on the server, or on the screen), never for a time: the runners can be half as
fast from one run to the next. What is gone again after a moment stays longer when the test asks for it (`-et-curve-stay 12`
for the values over Tonight's curve; debug builds only). Now and then the simulator drops a tap, in Apple's own Settings too.
Where a test taps once more it first makes sure that nothing came of the first tap, and it leaves a picture called
`…lost-tap…`, so that it can be seen how often that happens.
A test that fails is run once more in the same job. If it passes then, the job is green, and the run shows a warning
with the test's name and what went wrong the first time (`scripts/second-tries.py`; also in the artifact as
`second-tries.txt`): look at it, a mistake of the app that only happens sometimes looks the same.

`NotificationsTests` has real notifications: the server encrypts a message and sends it through the real push relay, run
by `scripts/push-relay.mjs`, which hands it to the simulator where Apple would take it. `scripts/serve.py` adds one
route to the test server that sends any message (`POST /api/notify/me/push/say`), so that no test waits for a night to
go wrong. `scripts/push-vectors.py` writes the messages the unit tests decrypt, with the server's own code: run it again
when `webpush.py` or the message in `notify.py` changes.

The watch app has a job of its own in the same workflow (`watch`, artifact `ios-watch`): `swift test`, then the
watch's UI tests in the smallest and the largest watch simulator of the newest watchOS on the runner and in one of
the oldest, about 50 minutes in all. `[only:Watch]` at the end of a commit message runs that job alone,
`[only:WatchSideTests]` one of its classes; a marker that names only iPhone tests skips it.

On a Mac: `brew install xcodegen`, then in `ios/`: `xcodegen generate && open EmberTide.xcodeproj`. For the UI tests,
start a server first: `cd core && ET_AUTH=off python -m embertide`. All but `FirstRunFlowTests` expect both people to
have been through the welcome (`{"welcomed": true}` to `PATCH /api/people/p1/settings` and p2's).

## Rules for the code

- **The web app is the specification.** A screen does what its counterpart in `web/src/` does, with the same words.
  Wording that exists in `web/src/format.ts` lives in EmberKit (`Fmt`), never retyped in a view.
- **Native, not a copy.** Use what iOS gives: `NavigationStack`, sheets, `Toggle`, `DatePicker`, context menus, swipe
  actions, haptics. Keep the app's own colours (`palette` from the environment) and its building blocks from
  `App/Core/Kit.swift` and `Theme.swift`.
- **Text follows the phone's text size.** Use text styles (`.body`, `.subheadline`, `.footnote`, `.title3` …), never
  `.system(size:)` (a large number may use `@ScaledMetric`). Layouts must hold at the largest sizes: let text wrap.
- **Touch targets are at least 44 points**, primary actions 52 or more, and reachable with the right thumb.
- **Every control a test or VoiceOver needs has an `accessibilityIdentifier`** (kebab-case, e.g. `hot-flash`) and a
  spoken label when its text is not enough (icons, steppers).
- **Light and dark both matter.** Take colours only from `palette`; never `.white`, `.black` or system greys.
- **The server decides.** Views show the snapshot and send what the person did (`model.act`, `model.saveSettings`
  with only the changed keys); they do not predict the server's answer. Decode leniently: every field a view can live
  without is optional in `Models.swift`.
- **No third-party packages** without a reason written down here.
- **Tests come with the screen.** Each area has `UITests/<Area>Tests.swift`: put the bed where the test needs it
  (`Bed.sim(time:left:right:)`, `Bed.post`), drive the app, assert on what is shown, and take a `shot("NN-name", app)`
  of every distinct state in the order seen. A test leaves the bed as it found it or sets it up itself in `setUp`.
