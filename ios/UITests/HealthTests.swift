import Network
import XCTest

/// Apple Health on the "Watch or ring" page. The simulator has no health data, so the app gets made-up data
/// (`-et-health fake`, see FakeHealth.swift) and sends it to the test server, where these tests look for it. This phone
/// is "Right" (p2) here: the other tests that share this server look at Left's nights.
final class HealthTests: XCTestCase {
    private var relay: HealthRelay?
    /// The server replaces what it has for the same second, and every test wants to see its data arrive: each one's
    /// nights lie five seconds before the last one's.
    private static var round = 0
    private var woke = 0.0

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        Bed.keepTonightAtNight()
        Self.round += 1
        woke = Self.morning.timeIntervalSince1970 - Double(Self.round * 5)
    }

    override func tearDown() {
        relay?.stop()
        relay = nil
        super.tearDown()
    }

    // MARK: Sharing

    func testANightArrivesOnceAndWhole() throws {
        var app = open()
        XCTAssertTrue(app.buttons["settings-watch"].label.contains("Not connected"), app.buttons["settings-watch"].label)
        page(app)
        says(app, "health-intro", "Connect Apple Health so your nights and Autopilot can use your watch or ring: sleep stages and heart rate most of all.")
        shot("health-01-before", app)
        app.buttons["health-connect"].tap()
        says(app, "health-summary", Self.first)
        XCTAssertTrue(app.staticTexts["Synced just now · also in the background"].exists)
        shot("health-02-synced", app)
        app.buttons["health-summary"].tap()
        says(app, "health-sources", "Read from Apple Health: skin temperature from Apple Watch 3 · heart rate from Apple Watch 292 · sleep stages from Apple Watch 3"
             + " · sleep stages from A sleep app 1 · breathing rate from Apple Watch 48 · blood oxygen from Apple Watch 24"
             + " · resting heart rate from Apple Watch 3 · body temperature from Withings 1")
        shot("health-03-details", app)

        // what the page may say about a kind: only what arrived
        fold(app, "health.night", open: true)
        reveal(app, "health-hr")
        XCTAssertTrue(app.switches["health-hr"].label.contains("Last reading 8:59 AM"), app.switches["health-hr"].label)
        reveal(app, "health-hrv")
        XCTAssertEqual(app.switches["health-hrv"].value as? String, "0")
        XCTAssertFalse(app.switches["health-hrv"].isEnabled)
        shot("health-04-kinds", app)

        // on the server: every kind but that one, and one night from one device although three were watching
        let there = try arrived()
        XCTAssertEqual(Set(there.keys), ["temp_dev", "hr", "resp_rate", "spo2", "resting_hr", "body_temp"])
        XCTAssertEqual(there["hr"]?["device"] as? String, "Apple Watch")
        XCTAssertEqual(there["hr"]?["stored"] as? Int, 292)
        XCTAssertEqual(there["body_temp"]?["device"] as? String, "Withings")
        let night = try stages()
        XCTAssertEqual(night["label"] as? String, "Apple Watch · Apple Health")
        let pieces = try XCTUnwrap(night["segments"] as? [[String: Any]])
        XCTAssertEqual(pieces.count, 13)
        XCTAssertEqual(pieces.first?["start"] as? Double, woke - 8 * 3600)
        XCTAssertEqual(pieces.last?["end"] as? Double, woke)
        for (a, b) in zip(pieces, pieces.dropFirst()) { XCTAssertEqual(a["end"] as? Double, b["start"] as? Double) }

        // the app is closed and opened again, and the watch has handed over one more reading from the night
        let before = try XCTUnwrap(there["body_temp"]?["ts"] as? Double)
        app.terminate()
        app = open(again: true, ["-et-health-late", "1"])
        XCTAssertTrue(app.buttons["settings-watch"].label.contains("Synced "), app.buttons["settings-watch"].label)
        page(app)
        app.buttons["health-sync"].tap()
        says(app, "health-summary", "Added 1 heart rate.")
        XCTAssertEqual(try arrived()["hr"]?["received"] as? Int, 1, "and nothing else with it")
        XCTAssertEqual(try arrived()["body_temp"]?["ts"] as? Double, before)
        let last = try arrived()["hr"]?["ts"] as? Double
        app.buttons["health-sync"].tap()
        says(app, "health-summary", "Nothing new since the last sync.")
        XCTAssertEqual(try arrived()["hr"]?["ts"] as? Double, last)

        // and the week again, when somebody asks for it
        reveal(app, "health-again")
        app.buttons["health-again"].tap()
        says(app, "health-summary", "Added 3 sleep nights. 372 readings were already here.")
        XCTAssertEqual(try arrived()["hr"]?["received"] as? Int, 293)
        XCTAssertEqual(try arrived()["hr"]?["stored"] as? Int, 0, "the server had them all")
    }

    func testEverySwitch() throws {
        let app = open()
        page(app)
        fold(app, "health.night", open: true)
        // switched off before connecting: not asked for, not sent
        flip(app, "health-spo2", to: "0")
        reveal(app, "health-connect", up: true)
        app.buttons["health-connect"].tap()
        says(app, "health-summary", Self.first.replacingOccurrences(of: "24 blood oxygen, ", with: ""))
        fold(app, "health.night", open: false)
        fold(app, "health.day", open: true)
        for kind in ["exercise", "caffeine", "steps", "active_kcal", "weight"] { flip(app, "health-\(kind)", to: "1") }
        XCTAssertTrue(app.switches["health-exercise"].label.contains(" 6:44 PM"), app.switches["health-exercise"].label)
        shot("health-05-day", app)
        let there = try arrived()
        for (metric, device, stored) in [("exercise_min", "Apple Watch", 1), ("caffeine_mg", "Apple Health", 1), ("steps", "Apple Health", 20),
                                         ("active_kcal", "Apple Health", 20), ("weight_kg", "Withings", 1)] {
            XCTAssertEqual(there[metric]?["device"] as? String, device, metric)
            XCTAssertEqual(there[metric]?["stored"] as? Int, stored, metric)
        }
        // switched off again: nothing of it is read any more
        flip(app, "health-weight", to: "0")
        reveal(app, "health-message", up: true)
        says(app, "health-message", "Weight: Ember & Tide has stopped reading it. To take the permission back as well, open the Health app, tap your picture, then Apps.")
        shot("health-06-off", app)
    }

    func testNothingAllowedLooksLikeNothingYet() {
        let app = open(data: "silent")
        page(app)
        app.buttons["health-connect"].tap()
        says(app, "health-summary", "Nothing new since the last sync.")
        says(app, "health-hint", "Apple doesn't tell apps what you allowed. If something you use stays at \"Nothing yet\", open the Health app, tap your picture, then Apps, and look at Ember & Tide.")
        fold(app, "health.night", open: true)
        reveal(app, "health-hr")
        XCTAssertTrue(app.switches["health-hr"].label.contains("Nothing yet"), app.switches["health-hr"].label)
        shot("health-07-nothing", app)
    }

    func testTheSheetDoesNotOpen() {
        let app = open(data: "broken")
        page(app)
        app.buttons["health-connect"].tap()
        says(app, "health-message", "The sheet didn't open.")
        XCTAssertTrue(app.buttons["health-connect"].isEnabled)
        XCTAssertFalse(app.buttons["health-sync"].exists)
        shot("health-08-no-sheet", app)
    }

    func testNoAppleHealthHere() {
        let app = open(data: "missing")
        XCTAssertTrue(app.buttons["settings-watch"].label.contains("Not on this phone"), app.buttons["settings-watch"].label)
        page(app)
        says(app, "health-unavailable", "Apple Health isn't available on this device.")
        XCTAssertFalse(app.buttons["health-connect"].exists)
        XCTAssertFalse(app.buttons["fold-health.night"].exists)
        XCTAssertTrue(app.buttons["fold-settings.oura"].exists)
        shot("health-09-missing", app)
    }

    // MARK: Trouble, and going away

    func testTheServerIsAwayAndComesBack() throws {
        let app = try openThroughRelay { what in
            what.hasPrefix("POST ") && (what.hasSuffix("/wearable") || what.hasSuffix("/stages")) ? (500, #"{"detail":"no"}"#) : nil
        }
        page(app)
        app.buttons["health-connect"].tap()
        says(app, "health-trouble", "Couldn't reach your server. The rest goes with the next sync.")
        XCTAssertTrue(app.staticTexts["Not synced yet · also in the background"].exists)
        XCTAssertFalse(app.buttons["health-summary"].exists)
        shot("health-10-away", app)
        relay?.rule = { _ in nil }
        waitFor(app.buttons["health-sync"], "isEnabled == true", timeout: 30)
        app.buttons["health-sync"].tap()
        says(app, "health-summary", Self.first)
        XCTAssertTrue(el(app, "health-trouble").waitForNonExistence(timeout: 5))
        XCTAssertEqual(try arrived()["hr"]?["stored"] as? Int, 292)
    }

    func testWhatTheServerSaysAboutTheNights() throws {
        let nights = #"[{"date":"2026-12-28","text":"Heart rate covers 40% of the night and there are no sleep stages yet. It's picked up on a later sync once it reaches Health Connect.","stages":[],"hr":{},"live":null},"#
            + #"{"date":"2026-12-27","text":"Sleep stages and heart rate from your watch or ring for the whole night.","stages":["Apple Watch · Apple Health"],"hr":{"Apple Watch":0.9},"live":null}]"#
        let app = try openThroughRelay { $0.contains("/wearable/nights") ? (200, nights) : nil }
        page(app)
        app.buttons["health-connect"].tap()
        says(app, "health-summary", Self.first)
        XCTAssertTrue(app.buttons["fold-health.nights"].label.contains("1 of 2 with sleep stages"), app.buttons["fold-health.nights"].label)
        fold(app, "health.nights", open: true)
        says(app, "health-night-2026-12-28", "Mon, Dec 28 · Heart rate covers 40% of the night and there are no sleep stages yet. It's picked up on a later sync once it reaches Apple Health.")
        shot("health-11-nights", app)
    }

    func testDisconnect() {
        let app = open()
        page(app)
        app.buttons["health-connect"].tap()
        says(app, "health-summary", Self.first)
        reveal(app, "health-disconnect")
        app.buttons["health-disconnect"].tap()
        reveal(app, "health-connect", up: true)
        says(app, "health-message", "Ember & Tide has stopped reading Apple Health. To take the permission back as well, open the Health app, tap your picture, then Apps.")
        XCTAssertFalse(app.buttons["health-sync"].exists)
        XCTAssertFalse(app.buttons["health-disconnect"].exists)
        shot("health-12-disconnected", app)
    }

    // MARK: Whose readings

    /// The owner looks at the other side of the bed for a while. This phone's Apple Health stays their own: it stays
    /// connected and goes on for their side, and nothing can be connected or sent for the other one.
    func testTheOtherSideOfTheBedChangesNothing() throws {
        var app = try openSignedIn()
        let relay = try XCTUnwrap(self.relay)
        XCTAssertEqual(Set(relay.sent), ["POST /api/people/p1/wearable", "POST /api/people/p1/stages"])
        relay.forget()

        show(app, "Right")
        reveal(app, "settings-watch")
        XCTAssertTrue(app.buttons["settings-watch"].label.contains("Not on this phone"), app.buttons["settings-watch"].label)
        page(app)
        says(app, "health-blocked", "You are looking at the other side of the bed. This phone's Apple Health is shared only with your own side.")
        nothingToTap(app)
        shot("health-60-other-side", app)

        // hours later the app is opened again on that side, and the watch has handed over one more reading
        app.terminate()
        app = XCUIApplication()
        app.launchArguments += arguments("fake", later: 3 * 3600) + ["-et-health-late", "1"]
        app.launch()
        app = settings(app)
        for _ in 0..<40 where relay.sent.isEmpty { Thread.sleep(forTimeInterval: 1) }
        Thread.sleep(forTimeInterval: 3)
        XCTAssertEqual(relay.sent, ["POST /api/people/p1/wearable"], "for their own side, by itself")
        XCTAssertEqual((relay.posts("/wearable").first?["points"] as? [Any])?.count, 1)
        page(app)
        says(app, "health-blocked", "You are looking at the other side of the bed. This phone's Apple Health is shared only with your own side.")

        show(app, "Left")
        page(app)
        says(app, "health-summary", "Added 1 heart rate.")
        XCTAssertTrue(app.buttons["health-sync"].exists, "still connected")
        XCTAssertFalse(el(app, "health-blocked").exists)
        XCTAssertFalse(el(app, "health-message").exists)
        shot("health-61-own-side-again", app)
    }

    /// Signed out: nothing leaves the phone, also when there is something new. Signed in again as the same person it
    /// goes on where it was.
    func testSignedOutAndInAgain() throws {
        var app = try openSignedIn()
        let relay = try XCTUnwrap(self.relay)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10))
        app.buttons["sign-out"].tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 20))
        relay.forget()

        app.terminate()
        app = XCUIApplication()
        app.launchArguments += arguments("fake", later: 3 * 3600) + ["-et-health-late", "1"]
        app.launch()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 30))
        XCUIDevice.shared.press(.home)
        app.activate()
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(relay.sent, [])

        signIn(app)
        app = settings(app)
        page(app)
        says(app, "health-summary", "Added 1 heart rate.")
        XCTAssertTrue(app.buttons["health-sync"].exists, "still connected")
        XCTAssertFalse(el(app, "health-message").exists)
        XCTAssertEqual(relay.sent, ["POST /api/people/p1/wearable"], "and nothing went twice")
    }

    /// With sign-in off the phone really is handed over: the next person connects it themselves.
    func testAnotherPersonConnectsItAgain() {
        let app = open()
        page(app)
        app.buttons["health-connect"].tap()
        says(app, "health-summary", Self.first)
        show(app, "Left")
        page(app)
        says(app, "health-message", "Apple Health was shared for someone else, or with another server. Connect it again to share it here.")
        XCTAssertTrue(app.buttons["health-connect"].exists)
        XCTAssertFalse(app.buttons["health-sync"].exists)
    }

    /// The public demo gets nothing, also not from a phone that shares its Apple Health with a server of its own; and
    /// back on that one everything is as it was.
    func testNothingGoesToTheDemo() throws {
        let demo = ProcessInfo.processInfo.environment["ET_TEST_DEMO_SERVER"] ?? ""
        let relay = try HealthRelay(to: demo.isEmpty ? "127.0.0.1:8794" : demo)
        self.relay = relay
        let place = ["--et-demo", "127.0.0.1:\(relay.port)"]
        var app = open(place)
        page(app)
        app.buttons["health-connect"].tap()
        says(app, "health-summary", Self.first)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10))
        changeServer(app)

        app.buttons["server-demo"].tap()
        let who = app.buttons["who-p2"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is looking")
        who.tap()
        leaveTheNight(app)
        app = settings(app)
        XCTAssertTrue(app.buttons["settings-watch"].label.contains("Not on this phone"), app.buttons["settings-watch"].label)
        page(app)
        says(app, "health-blocked", "This is the demo. Your own readings don't belong here, so nothing is read from Apple Health.")
        nothingToTap(app)
        shot("health-62-demo", app)

        // opened again in the demo, hours later and with something new
        app.terminate()
        app = XCUIApplication()
        app.launchArguments += arguments("fake", later: 3 * 3600) + ["-et-health-late", "1"] + place
        app.launch()
        leaveTheNight(app)
        app = settings(app)
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(relay.sent, [])
        XCTAssertFalse(relay.posts("/live/ticket").isEmpty, "the relay hears what the app sends there")

        changeServer(app)
        connect(app, person: "p2")
        app = settings(app)
        page(app)
        says(app, "health-summary", "Added 1 heart rate.")
        XCTAssertTrue(app.buttons["health-sync"].exists, "still connected")
        XCTAssertFalse(el(app, "health-message").exists)
        XCTAssertEqual(relay.sent, [])
    }

    /// None of what acts on this phone's Apple Health is on the page.
    private func nothingToTap(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for id in ["health-connect", "health-sync", "health-allow", "health-again", "health-disconnect", "health-summary", "health-message",
                   "fold-health.nights", "fold-health.night", "fold-health.day"] {
            XCTAssertFalse(el(app, id).exists, id, file: file, line: line)
        }
    }

    /// The app on the page, signed in as the owner, whose own side is the left one, with Apple Health just connected.
    /// What it sends of that is answered here: other tests look at that server's nights.
    private func openSignedIn(file: StaticString = #filePath, line: UInt = #line) throws -> XCUIApplication {
        try XCTSkipIf(TestServer.password.isEmpty, "no sign-in server in this run")
        let r = try HealthRelay(to: TestServer.signInAddress)
        r.rule = { HealthRelay.isHealth($0) ? (200, #"{"ok":true,"stored":1}"#) : nil }
        relay = r
        var app = XCUIApplication()
        app.launchArguments += ["--et-reset"] + arguments("fake")
        app.launch()
        typeServer(app, "127.0.0.1:\(r.port)", file: file, line: line)
        signIn(app, file: file, line: line)
        app = settings(app, file: file, line: line)
        page(app, file: file, line: line)
        app.buttons["health-connect"].tap()
        XCTAssertTrue(el(app, "health-summary").waitForExistence(timeout: 60), "synced", file: file, line: line)
        waitFor(app.buttons["health-sync"], "isEnabled == true", timeout: 30, file: file, line: line)
        return app
    }

    private func signIn(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let user = app.textFields["username"]
        XCTAssertTrue(user.waitForExistence(timeout: 20), "the sign-in form", file: file, line: line)
        user.tap()
        user.typeText(TestServer.username)
        let field = app.secureTextFields["password"]
        field.tap()
        field.typeText(TestServer.password)
        app.buttons["sign-in"].tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 25), "signed in", file: file, line: line)
        // iOS offers to keep the password, over the app
        for other in [XCUIApplication(bundleIdentifier: "com.apple.springboard"), app] {
            let later = other.buttons["Not Now"].firstMatch
            if later.waitForExistence(timeout: 4) {
                later.tap()
                _ = later.waitForNonExistence(timeout: 5)
                break
            }
        }
    }

    /// From a page of Settings: "Showing the app as" somebody, and back on the Settings tab.
    private func show(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10), "Settings", file: file, line: line)
        reveal(app, "settings-you", up: true, file: file, line: line)
        app.buttons["settings-you"].tap()
        reveal(app, "set-phone-owner", file: file, line: line)
        let owner = app.buttons["set-phone-owner"].firstMatch
        owner.tap()
        let item = app.buttons[name].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "\(name) in the menu", file: file, line: line)
        settle(item)
        item.tap()
        menuClosed(item, page: owner, file: file, line: line)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10), "Settings", file: file, line: line)
    }

    private func changeServer(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let change = app.buttons["change-server"]
        for _ in 0..<12 where !change.isHittable { app.swipeUp() }
        change.tap()
        XCTAssertTrue(app.textFields["server-address"].waitForExistence(timeout: 20), "the first screen", file: file, line: line)
    }

    /// The demo keeps the real time of day: at night its people are in bed, and the night screen comes up by itself.
    private func leaveTheNight(_ app: XCUIApplication) {
        let tonight = app.staticTexts["tonight-state"], leave = app.buttons["night-exit"]
        for _ in 0..<60 where !tonight.exists && !leave.exists { Thread.sleep(forTimeInterval: 0.5) }
        if leave.exists { leave.tap() }
    }

    // MARK: How it looks

    func testDark() {
        _ = Bed.patch("/api/people/p2/settings", ["appearance": "dark"])
        addTeardownBlock { _ = Bed.patch("/api/people/p2/settings", ["appearance": "system"]) }
        let app = open()
        page(app)
        shot("health-20-dark-before", app)
        app.buttons["health-connect"].tap()
        says(app, "health-summary", Self.first)
        app.buttons["health-summary"].tap()
        shot("health-21-dark-synced", app)
        fold(app, "health.night", open: true)
        reveal(app, "health-resp_rate")
        shot("health-22-dark-kinds", app)
        reveal(app, "health-disconnect")
        shot("health-23-dark-end", app)
    }

    func testLargeText() {
        let app = open(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        page(app)
        shot("health-30-large-before", app)
        reveal(app, "health-connect")
        app.buttons["health-connect"].tap()
        reveal(app, "health-summary")
        says(app, "health-summary", Self.first)
        reveal(app, "health-sync", up: true)
        shot("health-31-large-synced", app)
        fold(app, "health.night", open: true)
        reveal(app, "health-hr")
        shot("health-32-large-kinds", app)
        reveal(app, "health-disconnect")
        shot("health-33-large-end", app)
    }

    // MARK: Apple's own sheet

    /// The real thing up to where the simulator has nothing to read: Apple's sheet opens for the kinds that are on.
    func testApplesSheet() throws {
        let app = open(data: nil)
        page(app)
        app.buttons["health-connect"].tap()
        allowAll(app, "health-40-sheet")
        says(app, "health-summary", "Nothing new since the last sync.", timeout: 60)
        shot("health-41-after-sheet", app)
    }

    /// The made-up data goes through the simulator's own Apple Health (see WrittenHealth.swift), and what the app then
    /// sends is compared number by number: the queries, the units, the hours and the marks are the real ones. At the
    /// end somebody sleeps on for twenty minutes, and nobody taps anything.
    func testThroughTheSimulatorsAppleHealth() throws {
        woke -= 86400 + 90                       // a day earlier: the past by the simulator's own clock as well
        var app = try openThroughRelay(data: "written") { _ in nil }
        page(app)
        fold(app, "health.day", open: true)
        for kind in ["exercise", "caffeine", "steps", "active_kcal", "weight"] { flip(app, "health-\(kind)", to: "1") }
        reveal(app, "health-connect", up: true)
        app.buttons["health-connect"].tap()
        allowAll(app, "health-50-sheet")
        says(app, "health-summary", "Added 292 heart rate, 3 sleep nights, 48 breathing, 24 blood oxygen, 3 resting heart rate, 1 body temperature, 1 workout,"
             + " 1 caffeine entry, 20 hours of steps, 20 hours of active calories, 1 weigh-in.", timeout: 120)
        shot("health-51-real", app)

        let relay = try XCTUnwrap(self.relay)
        var sent: [String: [[Double]]] = [:]
        for body in relay.posts("/wearable") {
            let metric = body["metric"] as? String ?? ""
            XCTAssertNil(sent[metric], "\(metric) went twice")
            sent[metric] = body["points"] as? [[Double]]
            XCTAssertEqual(body["device"] as? String, metric == "steps" || metric == "active_kcal" ? "Apple Health" : "Ember & Tide")
        }
        let hour = 3600.0, ups = [woke - 2 * 86400, woke - 86400, woke]
        func nightly(_ count: Int, _ step: Double, _ value: (Int) -> Double) -> [[Double]] {
            ups.flatMap { up in (0..<count).map { [up - 8 * hour + Double($0) * step, value($0)] } }
        }
        let inBed = nightly(96, 300) { 52 + Double(($0 * 7) % 9) }
        let after: [[Double]] = (1...4).map { [woke + Double($0) * 1800, 70 + Double($0)] }
        XCTAssertEqual(sent["hr"], inBed + after)
        XCTAssertEqual(sent["resp_rate"], nightly(16, 1800) { 13.5 + Double($0 % 4) / 2 })
        XCTAssertEqual(sent["spo2"], nightly(8, hour) { 95 + Double($0 % 3) })
        XCTAssertEqual(sent["resting_hr"], [[ups[0] - 7 * hour, 53], [ups[1] - 7 * hour, 52], [ups[2] - 7 * hour, 51]])
        XCTAssertEqual(sent["body_temp"], [[woke + 1800, 36.7]])
        XCTAssertEqual(sent["exercise_min"], [[woke - 12.25 * hour, 45]])
        XCTAssertEqual(sent["caffeine_mg"], [[woke + hour, 95]])
        XCTAssertEqual(sent["weight_kg"], [[woke + 2160, 72.4]])
        let whole = (woke / hour).rounded() * hour
        let up = (0..<30).filter { $0 < 13 || $0 > 22 }
        let steps: [[Double]] = up.map { [whole - Double(29 - $0) * hour, 400 + Double($0 * 10)] }
        let energy: [[Double]] = up.map { [whole - Double(29 - $0) * hour, 40 + Double($0)] }
        XCTAssertEqual(sent["steps"], steps)
        XCTAssertEqual(sent["active_kcal"], energy)
        XCTAssertNil(sent["hrv"])
        let minutes: [Double] = [0, 12, 45, 95, 130, 150, 215, 250, 290, 330, 336, 400, 450, 480]
        let nights = relay.posts("/stages").compactMap { $0["segments"] as? [[String: Any]] }
        XCTAssertEqual(nights.count, 3)
        for (night, up) in zip(nights, ups) {
            XCTAssertEqual(night.compactMap { $0["stage"] as? String },
                           ["awake", "light", "deep", "light", "rem", "light", "deep", "light", "rem", "awake", "light", "rem", "light"])
            let edges: [Double] = minutes.map { up - 8 * hour + $0 * 60 }
            XCTAssertEqual(night.compactMap { $0["start"] as? Double }, Array(edges.dropLast()))
            XCTAssertEqual(night.compactMap { $0["end"] as? Double }, Array(edges.dropFirst()))
        }

        // the app is started again; a little later there is more of the last night
        app.terminate()
        relay.forget()
        app = open(again: true, data: "written", ["-et-health-late", "1"])
        for _ in 0..<60 where relay.posts("/stages").isEmpty { Thread.sleep(forTimeInterval: 1) }
        let more = try XCTUnwrap(relay.posts("/stages").first?["segments"] as? [[String: Any]], "sent without a tap")
        XCTAssertEqual(more.count, 13)
        XCTAssertEqual(more.last?["end"] as? Double, woke + 1200)
        XCTAssertEqual(relay.posts("/stages").count, 1)
        XCTAssertEqual(relay.posts("/wearable").count, 0, "everything else had been sent")
    }

    private func allowAll(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Turn On All'")).firstMatch
        // Apple Health of a simulator that has just started can take too long and give up. The app says so and leaves
        // its button, so press it again, as a person would.
        let late = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Apple Health didn'")).firstMatch
        let end = Date(timeIntervalSinceNow: 120)
        while !all.waitForExistence(timeout: 5), Date() < end {
            guard late.exists, app.buttons["health-connect"].isHittable else { continue }
            shot("\(name)-late", app)
            app.buttons["health-connect"].tap()
        }
        XCTAssertTrue(all.exists, "Apple's sheet", file: file, line: line)
        settle(all)
        all.tap()
        let allow = app.buttons["Allow"].firstMatch
        waitFor(allow, "isEnabled == true", timeout: 10, file: file, line: line)
        shot(name, app)
        allow.tap()
    }

    // MARK: Helpers

    /// The first sync of the made-up data.
    private static let first = "Added 3 nights of skin temperature, 292 heart rate, 3 sleep nights, 48 breathing, 24 blood oxygen, 3 resting heart rate, 1 body temperature."

    /// 7:00 in New York on the day of the tests: when the last night ended.
    private static let morning: Date = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/New_York")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: "\(TestServer.day) 07:00")!
    }()

    /// `later`: the app believes it is so many seconds later than the server says.
    private func arguments(_ data: String?, later: Double = 0) -> [String] {
        guard let data else { return [] }
        let now = later + ((Bed.get("/api/snapshot") as? [String: Any])?["now"] as? Double ?? 0)
        XCTAssertGreaterThan(now, woke + 3 * 3600, "the server's clock")
        return ["-et-health", data, "-et-health-woke", "\(Int(woke))", "-et-health-now", "\(Int(now))"]
    }

    /// The app on its Settings tab, as Right. `again`: the app as it was left, not a new one.
    private func open(again: Bool = false, data: String? = "fake", _ more: [String] = [], file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += (again ? [] : ["--et-reset"]) + arguments(data) + more
        app.launch()
        if !again { connect(app, person: "p2", file: file, line: line) }
        return settings(app, file: file, line: line)
    }

    private func openThroughRelay(data: String = "fake", _ rule: @escaping (String) -> (Int, String)?, file: StaticString = #filePath, line: UInt = #line) throws -> XCUIApplication {
        let r = try HealthRelay(to: TestServer.address)
        r.rule = rule
        relay = r
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset"] + arguments(data)
        app.launch()
        typeServer(app, "127.0.0.1:\(r.port)", file: file, line: line)
        let who = app.buttons["who-p2"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone", file: file, line: line)
        who.tap()
        return settings(app, file: file, line: line)
    }

    private func settings(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 30), "Tonight", file: file, line: line)
        openTab(app, "Settings", file: file, line: line)
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 15), "Settings", file: file, line: line)
        reveal(app, "settings-watch", file: file, line: line)
        return app
    }

    private func page(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        reveal(app, "settings-watch", file: file, line: line)
        app.buttons["settings-watch"].tap()
        XCTAssertTrue(app.buttons["fold-settings.oura"].waitForExistence(timeout: 15), "the page", file: file, line: line)
        settle(app.buttons["fold-settings.oura"])
    }

    /// The server's note of the newest delivery of each metric from an iPhone (the last ones are at the end).
    private func arrived() throws -> [String: [String: Any]] {
        let all = try XCTUnwrap(Bed.get("/api/people/p2/imports") as? [[String: Any]])
        var out: [String: [String: Any]] = [:]
        for x in all where x["platform"] as? String == "ios" { out[x["metric"] as? String ?? ""] = x }
        return out
    }

    /// Last night's stages as the server has them from Apple Health.
    private func stages() throws -> [String: Any] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/New_York")
        f.dateFormat = "yyyy-MM-dd"
        let evening = f.string(from: Date(timeIntervalSince1970: woke - 12 * 3600))
        let all = try XCTUnwrap(Bed.get("/api/people/p2/stages?date=\(evening)") as? [[String: Any]])
        return try XCTUnwrap(all.first { $0["id"] as? String == "apple-health" }, "\(all)")
    }

    private func el(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func says(_ app: XCUIApplication, _ id: String, _ text: String, timeout: TimeInterval = 40, file: StaticString = #filePath, line: UInt = #line) {
        let e = el(app, id)
        let right = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@", text), object: e)
        if XCTWaiter().wait(for: [right], timeout: timeout) != .completed {
            XCTFail("\(id) should say \"\(text)\" but \(e.exists ? "says \"\(e.label)\"" : "is not there")", file: file, line: line)
        }
    }

    private func fold(_ app: XCUIApplication, _ id: String, open: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let f = app.buttons["fold-\(id)"]
        reveal(app, "fold-\(id)", file: file, line: line)
        if f.value as? String != (open ? "open" : "closed") { f.tap() }
        waitFor(f, "value == '\(open ? "open" : "closed")'", timeout: 5, file: file, line: line)
        settle(f)
    }

    private func flip(_ app: XCUIApplication, _ id: String, to value: String, file: StaticString = #filePath, line: UInt = #line) {
        reveal(app, id, file: file, line: line)
        let s = app.switches[id]
        waitFor(s, "isEnabled == true", timeout: 40, file: file, line: line)
        XCTAssertNotEqual(s.value as? String, value, id, file: file, line: line)
        let knob = s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
        knob.tap()
        // The simulator loses a tap now and then: the switch doesn't even twitch. Once more then, with a picture of it.
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '\(value)' OR isEnabled == false"), object: s)
        if XCTWaiter().wait(for: [moved], timeout: 15) != .completed {
            shot("health-lost-tap-\(id)", app)
            knob.tap()
        }
        waitFor(s, "value == '\(value)' AND isEnabled == true", timeout: 40, file: file, line: line)
    }

    /// Bring something on the screen, clear of the title and of the tabs. `up`: it is above, and may not exist until
    /// the page has been scrolled there.
    private func reveal(_ app: XCUIApplication, _ id: String, up: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let e = el(app, id)
        let height = app.windows.firstMatch.frame.height
        if !up { XCTAssertTrue(e.waitForExistence(timeout: 20), "\(id) exists", file: file, line: line) }
        for _ in 0..<24 {
            let there = e.exists
            if there { settle(e) }
            let f = there ? e.frame : .zero
            if there, f.minY > height * 0.1, f.maxY < height * 0.86 || (f.height > height * 0.5 && f.midY < height * 0.7) { return }
            let down = there ? f.midY > height * 0.5 : !up
            let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: down ? 0.7 : 0.35))
            let b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: down ? 0.42 : 0.63))
            a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTFail("\(id) could not be brought on the screen: \(e.exists ? "\(e.frame)" : "it is not there")", file: file, line: line)
    }
}

/// Between the app and the server: passes everything on, or answers itself what a test wants the app to see.
private final class HealthRelay: @unchecked Sendable {
    private let queue = DispatchQueue(label: "health-relay")
    private let listener: NWListener
    private let host: NWEndpoint.Host
    private let to: NWEndpoint.Port
    private var answers: (String) -> (Int, String)? = { _ in nil }

    var rule: (String) -> (Int, String)? {
        get { queue.sync { answers } }
        set { queue.sync { answers = newValue } }
    }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    /// The requests, in the order they came.
    private var requests: [(id: Int, what: String, body: Data)] = []
    private var count = 0

    /// Does a request bring something out of Apple Health?
    static func isHealth(_ what: String) -> Bool { what.hasPrefix("POST ") && (what.hasSuffix("/wearable") || what.hasSuffix("/stages")) }
    /// Those that do.
    var sent: [String] { queue.sync { requests.map(\.what).filter(Self.isHealth) } }
    /// The bodies of those that send something to a path with this end.
    func posts(_ end: String) -> [[String: Any]] {
        queue.sync { requests.filter { $0.what.hasPrefix("POST ") && $0.what.hasSuffix(end) } }
            .compactMap { try? JSONSerialization.jsonObject(with: $0.body) as? [String: Any] }
    }
    func forget() { queue.sync { requests = [] } }

    init(to address: String) throws {
        let parts = address.split(separator: ":")
        host = NWEndpoint.Host(String(parts[0]))
        to = try XCTUnwrap(NWEndpoint.Port(String(parts[1])))
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return c.cancel() }
            c.start(queue: self.queue)
            self.read(c, Data())
        }
        listener.start(queue: queue)
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success, "relay listening")
    }

    func stop() { listener.cancel() }

    private func read(_ c: NWConnection, _ before: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return c.cancel() }
            let bytes = before + (data ?? Data())
            guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
                if done || error != nil || bytes.first == 0x16 { c.cancel() } else { self.read(c, bytes) }
                return
            }
            var head = String(decoding: bytes[..<end.lowerBound], as: UTF8.self)
            let what = head.split(separator: " ", maxSplits: 2).prefix(2).joined(separator: " ")
            head = head.replacingOccurrences(of: "\r\nConnection: keep-alive", with: "\r\nConnection: close", options: .caseInsensitive)
            self.count += 1
            let id = self.count
            if let (status, body) = self.answers(what) {
                // all of it has to be here first: closed under the app's hands, the answer would be lost with the rest
                let length = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                    .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
                if bytes.endIndex - end.upperBound < length, !done, error == nil { return self.read(c, bytes) }
                self.requests.append((id, what, Data(bytes[end.upperBound...])))
                let text = "HTTP/1.1 \(status) Answer\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                c.send(content: Data(text.utf8), completion: .contentProcessed { _ in c.cancel() })
            } else {
                let server = NWConnection(host: self.host, port: self.to, using: .tcp)
                server.start(queue: self.queue)
                server.send(content: Data(head.utf8) + bytes[end.lowerBound...], completion: .contentProcessed { _ in })
                self.requests.append((id, what, Data(bytes[end.upperBound...])))
                self.pipe(c, server) { [weak self] data in
                    if let i = self?.requests.firstIndex(where: { $0.id == id }) { self?.requests[i].body.append(data) }
                }
            }
        }
    }

    private func pipe(_ client: NWConnection, _ server: NWConnection, _ heard: @escaping (Data) -> Void) {
        func forward(_ from: NWConnection, _ to: NWConnection) {
            from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
                if from === client, let data { heard(data) }
                // one after the other, and closed only once the last of it is on its way: closing at once loses it
                to.send(content: data, completion: .contentProcessed { _ in
                    if done || error != nil {
                        from.cancel()
                        to.cancel()
                    } else {
                        forward(from, to)
                    }
                })
            }
        }
        forward(client, server)
        forward(server, client)
    }
}
