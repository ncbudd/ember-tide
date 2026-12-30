import XCTest

/// The Simple app (Home, Schedule, Me) and the black night screen (with optional red tint), driven in the simulator
/// against the server's simulated bed. Assumes the household starts with "Left" (p1, this phone) and "Right" (p2).
final class SimpleTests: XCTestCase {
    private static var connected = false

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        clean()
    }

    override func tearDown() {
        clean()
        super.tearDown()
    }

    override class func tearDown() {
        Bed.sim(time: "22:20", left: true, right: true)
        super.tearDown()
    }

    private func clean() {
        Bed.sim(speed: 1)
        Bed.post("/api/guest/both/stop")
        for person in ["p1", "p2"] {
            Bed.post("/api/people/\(person)/flash/stop")
            Bed.post("/api/people/\(person)/adjust/clear")
            Bed.post("/api/people/\(person)/away", ["away": false])
            Bed.post("/api/people/\(person)/tonight", ["action": "resume"])
        }
        _ = Bed.patch("/api/people/p1/settings", [
            "app_mode": "full",
            "appearance": "system",
            "units": "F",
            "clock": "auto",
            "color": "",
            "simple_default": false,
            "simple_at_night": true,
            "simple_red": false,
        ])
        _ = Bed.put("/api/people/p1/profile", ["name": "Left"])
    }

    // MARK: Putting the bed where a test needs it

    private static let newYork: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }()

    /// Jump forward to this time on the next work night (Mon–Thu evening / Tue–Fri morning).
    private func jump(_ time: String, left: Bool, right: Bool, speed: Double = 1) {
        let hm = time.split(separator: ":").compactMap { Int($0) }
        if !left && !right && hm[0] >= 4 && ["p1", "p2"].contains(where: { present($0) }) {
            go(to: hm[0] - 4, hm[1], left: false, right: false, speed: 1)
            Thread.sleep(forTimeInterval: 2)
        }
        go(to: hm[0], hm[1], left: left, right: right, speed: speed)
    }

    private func go(to hour: Int, _ minute: Int, left: Bool, right: Bool, speed: Double) {
        let cal = Self.newYork
        let now = Date(timeIntervalSince1970: (Bed.get("/api/snapshot") as? [String: Any])?["now"] as? Double ?? 0)
        let work = hour < 12 ? 3...6 : 2...5
        var day = cal.startOfDay(for: now)
        var at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        while at <= now || !work.contains(cal.component(.weekday, from: at)) {
            day = cal.date(byAdding: .day, value: 1, to: day)!
            at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        jumpDate(at, left: left, right: right, speed: speed)
    }

    /// Jump to the immediately following morning (hour:minute after the current evening), keeping last night's data.
    private func advanceToNextMorning(hour: Int, minute: Int) {
        let cal = Self.newYork
        let now = Date(timeIntervalSince1970: (Bed.get("/api/snapshot") as? [String: Any])?["now"] as? Double ?? 0)
        var day = cal.startOfDay(for: now)
        var at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        if at <= now {
            day = cal.date(byAdding: .day, value: 1, to: day)!
            at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        jumpDate(at, left: false, right: false, speed: 1)
    }

    private func jumpDate(_ at: Date, left: Bool, right: Bool, speed: Double) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = Self.newYork.timeZone
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        Bed.post("/api/sim", ["jump_to": f.string(from: at), "speed": speed, "presence": ["left": left, "right": right]])
    }

    private func side(_ id: String) -> [String: Any] {
        let snap = Bed.get("/api/snapshot") as? [String: Any]
        return (snap?["people"] as? [[String: Any]])?.first { $0["id"] as? String == id } ?? [:]
    }
    private func night(_ id: String) -> [String: Any] { side(id)["night"] as? [String: Any] ?? [:] }
    private func present(_ id: String) -> Bool { (side(id)["presence"] as? [String: Any])?["present"] as? Bool == true }

    private func surelyPresent(_ id: String) -> Bool {
        let fusion = (side(id)["presence"] as? [String: Any])?["fusion"] as? [String: Any]
        let scale = (fusion?["votes"] as? [[String: Any]])?.first { ($0["signal"] as? String)?.hasPrefix("weight:") == true }
        return present(id) && scale?["value"] as? Double == 1
    }

    private func until(_ what: String, within: TimeInterval = 30, _ ready: () -> Bool,
                       file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(within)
        while Date() < end {
            if ready() { return }
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTFail("the bed never got to: \(what)", file: file, line: line)
    }

    private func asleep(from time: String) {
        jump(time, left: true, right: true, speed: 30)
        until("both seen in bed") { ["p1", "p2"].allSatisfy(surelyPresent) }
        for person in ["p1", "p2"] { Bed.post("/api/people/\(person)/tonight", ["action": "start_now"]) }
        Bed.sim(speed: 1)
        until("the night running") { ["p1", "p2"].allSatisfy { night($0)["state"] as? String == "rhythm" } }
    }

    // MARK: Driving the app

    private func ensureConnected(file: StaticString = #filePath, line: UInt = #line) {
        guard !Self.connected else { return }
        _ = Bed.patch("/api/people/p1/settings", ["app_mode": "full", "simple_default": false, "simple_at_night": false])
        let first = freshApp()
        connect(first, file: file, line: line)
        first.terminate()
        Self.connected = true
    }

    private func openSimple(_ arguments: [String] = [], file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        ensureConnected(file: file, line: line)
        _ = Bed.patch("/api/people/p1/settings", ["app_mode": "simple"])
        let app = XCUIApplication()
        app.launchArguments += arguments
        app.launch()
        let home = any(app, "simple-temp")
        let guest = any(app, "guest-card")
        let ready = home.waitForExistence(timeout: 25) || guest.waitForExistence(timeout: 5)
        XCTAssertTrue(ready, "Simple Home", file: file, line: line)
        return app
    }

    private func openFull(_ arguments: [String] = [], expectNightScreen: Bool = false,
                          file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        ensureConnected(file: file, line: line)
        _ = Bed.patch("/api/people/p1/settings", ["app_mode": "full"])
        let app = XCUIApplication()
        app.launchArguments += arguments
        app.launch()
        let targetId = expectNightScreen ? "night-temp" : "tonight-clock"
        XCTAssertTrue(any(app, targetId).waitForExistence(timeout: 30), expectNightScreen ? "Night screen" : "Tonight", file: file, line: line)
        return app
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func says(_ app: XCUIApplication, _ id: String, _ format: String, timeout: TimeInterval = 20,
                      file: StaticString = #filePath, line: UInt = #line) {
        let el = any(app, id)
        XCTAssertTrue(el.waitForExistence(timeout: timeout), "\(id) on the screen", file: file, line: line)
        waitFor(el, format, timeout: timeout, file: file, line: line)
    }

    private func toast(_ app: XCUIApplication, _ format: String, file: StaticString = #filePath, line: UInt = #line) {
        let match = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'toast' AND \(format)")).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 20), "a toast with \(format)", file: file, line: line)
    }

    private func gone(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: 15), "\(what) gone", file: file, line: line)
    }

    /// Tap something, scrolling to it and settling first if needed.
    private func tap(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(element) on the screen", file: file, line: line)
        for _ in 0..<6 where !element.isHittable {
            app.swipeUp(velocity: .slow)
            settle(element)
        }
        settle(element)
        element.tap()
    }

    // MARK: Simple Home

    func testSimpleHomeDaytimeTurnOnAndOff() {
        jump("14:00", left: false, right: false)
        let app = openSimple()
        says(app, "simple-name", "label == 'Left'")
        says(app, "simple-clock", "label BEGINSWITH '2:0'")
        says(app, "simple-temp", "label == 'Off'")
        says(app, "simple-line", "label == 'Starts at 9:30 PM'")
        says(app, "simple-power", "label == 'Turn on now'")
        shot("s01-simple-day", app)

        // Turn on now -> manual session until bedtime
        tap(app.buttons["simple-power"], in: app)
        says(app, "simple-temp", "label == '68°'")
        says(app, "simple-line", "label == 'On until bedtime'")
        says(app, "simple-power", "label == 'Turn off'")
        shot("s02-simple-manual-on", app)

        // Warmer / Cooler while on by hand
        app.buttons["warmer"].tap()
        says(app, "simple-temp", "label == '69°'")
        app.buttons["cooler"].tap()
        says(app, "simple-temp", "label == '68°'")

        // Turn off returns to daytime idle
        tap(app.buttons["simple-power"], in: app)
        says(app, "simple-temp", "label == 'Off'")
        says(app, "simple-power", "label == 'Turn on now'")

        // Nudging Warmer directly from idle turns the side on
        app.buttons["warmer"].tap()
        says(app, "simple-temp", "label != 'Off'")
        tap(app.buttons["simple-power"], in: app)
        says(app, "simple-temp", "label == 'Off'")
    }

    func testSimpleHomeInBedFlashesAdjustAndOffTonight() {
        asleep(from: "22:20")
        let app = openSimple()
        says(app, "simple-temp", "label == '68°'")
        says(app, "simple-power", "label == 'Off tonight'")
        shot("s03-simple-in-bed", app)

        // Hot flash -> extend -> stop
        app.buttons["hot-flash"].tap()
        says(app, "simple-line", "label BEGINSWITH 'Cooling you off ·'")
        XCTAssertTrue(app.buttons["flash-extend"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["flash-extend"].label, "5 more minutes")
        XCTAssertEqual(app.buttons["flash-stop"].label, "That's enough")
        XCTAssertFalse(app.buttons["warmer"].isEnabled)
        shot("s04-simple-hot-flash", app)

        app.buttons["flash-extend"].tap()
        says(app, "simple-line", "label MATCHES 'Cooling you off · (19|20):[0-9]{2} left'")
        app.buttons["flash-stop"].tap()
        says(app, "simple-line", "label == 'Easing back to your temperature'")

        // Cold flash -> stop
        app.buttons["cold-flash"].tap()
        says(app, "simple-line", "label BEGINSWITH 'Warming you up ·'")
        shot("s05-simple-cold-flash", app)
        app.buttons["flash-stop"].tap()
        XCTAssertTrue(app.buttons["hot-flash"].waitForExistence(timeout: 15))

        // Warmer -> "warmer than usual" + "Back to my usual"
        Bed.sim(speed: 60)
        until("eased back") { night("p1")["flash"] is NSNull || night("p1")["flash"] == nil }
        Bed.sim(speed: 1)
        app.buttons["warmer"].tap()
        says(app, "simple-temp", "label == '69°'")
        says(app, "simple-line", "label CONTAINS 'warmer than usual'")
        XCTAssertTrue(app.buttons["simple-back-usual"].waitForExistence(timeout: 10))
        shot("s06-simple-changed", app)

        tap(app.buttons["simple-back-usual"], in: app)
        says(app, "simple-temp", "label == '68°'")
        gone(app.buttons["simple-back-usual"], "Back to my usual")

        // Off tonight -> Turn back on
        tap(app.buttons["simple-power"], in: app)
        says(app, "simple-temp", "label == 'Off'")
        says(app, "simple-line", "label == 'Off for tonight'")
        says(app, "simple-power", "label == 'Turn back on'")
        shot("s07-simple-off-tonight", app)

        tap(app.buttons["simple-power"], in: app)
        says(app, "simple-temp", "label != 'Off'")
    }

    func testSimpleHomeAwayAndBack() {
        jump("21:45", left: false, right: false)
        let app = openSimple()
        says(app, "simple-temp", "label == '68°'")

        tap(app.buttons["simple-away"], in: app)
        toast(app, "label == \"You're marked away. Your side stays off until you're back.\"")
        says(app, "simple-temp", "label == 'Away'")
        says(app, "simple-line", "label == \"See you when you're back\"")
        says(app, "away-text", "label BEGINSWITH \"You're away. Your side stays off\"")
        shot("s08-simple-away", app)

        tap(app.buttons["away-back"], in: app)
        says(app, "simple-temp", "label == '68°'")
        gone(any(app, "away-note"), "away note")
    }

    func testSimpleHomeGuestMode() {
        jump("21:45", left: false, right: false)
        Bed.post("/api/guest/left/start", ["temp_c": 21.0, "morning_off_min": 40])
        defer { Bed.post("/api/guest/left/stop") }

        let app = openSimple()
        says(app, "guest-heading", "label == 'LEFT SIDE · GUEST' OR label == 'Left side · guest'")
        says(app, "guest-temp", "label == '70°'")
        says(app, "guest-line", "label == 'Turns off 40 min after they get up in the morning'")
        shot("s09-simple-guest", app)

        app.buttons["guest-warmer"].tap()
        says(app, "guest-temp", "label == '71°'")
        app.buttons["guest-cooler"].tap()
        says(app, "guest-temp", "label == '70°'")

        app.buttons["guest-power"].tap()
        says(app, "guest-temp", "label == 'Off'")
        says(app, "guest-line", "label == 'Was 70° · turn it on any time'")
        shot("s10-simple-guest-off", app)

        app.buttons["guest-power"].tap()
        says(app, "guest-temp", "label == '70°'")

        tap(app.buttons["guest-end"], in: app)
        XCTAssertTrue(any(app, "simple-temp").waitForExistence(timeout: 15))
    }

    func testSimpleHomeLeakHold() {
        jump("14:00", left: false, right: false)
        var sensor: [String: Any] = [
            "id": "simpleleak", "name": "Water sensor", "driver": "sim", "kind": "leak", "role": "leak",
            "params": ["kind": "leak", "wet": true],
        ]
        Bed.post("/api/sources", sensor)
        defer {
            sensor["params"] = ["kind": "leak", "wet": false]
            Bed.put("/api/sources/simpleleak", sensor)
            Thread.sleep(forTimeInterval: 2)
            Bed.post("/api/leak/clear")
            Bed.delete("/api/sources/simpleleak")
        }

        let app = openSimple()
        says(app, "leak-text", "label CONTAINS 'still reading wet'")
        XCTAssertFalse(app.buttons["hot-flash"].isEnabled)
        XCTAssertFalse(app.buttons["warmer"].isEnabled)
        XCTAssertFalse(app.buttons["simple-power"].isEnabled)
        shot("s11-simple-leak", app)

        sensor["params"] = ["kind": "leak", "wet": false]
        Bed.put("/api/sources/simpleleak", sensor)
        says(app, "leak-text", "label CONTAINS 'make sure everything is dry'")
        tap(app.buttons["leak-clear"], in: app)
        gone(any(app, "leak-note"), "leak banner")
        waitFor(app.buttons["hot-flash"], "enabled == true")
    }

    func testSimpleHomeMorningCheckIn() {
        asleep(from: "22:20")
        Bed.sim(speed: 300)
        Thread.sleep(forTimeInterval: 8)
        Bed.sim(speed: 1)
        advanceToNextMorning(hour: 7, minute: 30)

        let app = openSimple()
        let checkin = any(app, "simple-checkin")
        XCTAssertTrue(checkin.waitForExistence(timeout: 20), "morning check-in card")
        shot("s12-simple-morning-checkin", app)

        tap(app.buttons["simple-rate-right"], in: app)
        says(app, "simple-thanks", "label == 'Thanks. That helps get your nights right.'")
        shot("s13-simple-morning-thanks", app)
    }

    // MARK: Simple Schedule

    func testSimpleScheduleEditAndSave() {
        let original = Bed.get("/api/people/p1/rhythms") as? [[String: Any]] ?? []
        defer {
            for r in original {
                if let id = r["id"] as? String {
                    Bed.put("/api/people/p1/rhythms/\(id)", r)
                }
            }
        }

        jump("14:00", left: false, right: false)
        let app = openSimple()
        app.tabBars.buttons["Schedule"].tap()
        says(app, "screen-title", "label == 'Your schedule'")
        XCTAssertTrue(any(app, "sched-card-weeknights").waitForExistence(timeout: 15))
        says(app, "sched-coolest-weeknights", "label == 'Coolest part of the night 63°'")
        shot("s14-simple-schedule", app)

        tap(app.buttons["sched-warmer-weeknights"], in: app)
        says(app, "sched-coolest-weeknights", "label == 'Coolest part of the night 64°'")
        says(app, "sched-status-weeknights", "label == 'Saved'", timeout: 15)

        tap(app.buttons["sched-cooler-weeknights"], in: app)
        says(app, "sched-coolest-weeknights", "label == 'Coolest part of the night 63°'")
        says(app, "sched-status-weeknights", "label == 'Saved'", timeout: 15)
    }

    // MARK: Simple Me & Switching to Full App

    func testSimpleMeSettingsAndSwitchToFullApp() {
        jump("14:00", left: false, right: false)
        let app = openSimple()
        app.tabBars.buttons["Me"].tap()
        says(app, "screen-title", "label == 'Me'")
        XCTAssertTrue(app.textFields["simple-me-name"].waitForExistence(timeout: 10))
        shot("s15-simple-me", app)

        // Pick a colour swatch
        tap(app.buttons["simple-color-violet"], in: app)
        waitFor(app.buttons["simple-color-violet"], "selected == true")

        // Switch look to Light
        tap(app.buttons["Light"], in: app)
        waitFor(app.buttons["Light"], "selected == true")
        shot("s16-simple-me-light", app)

        // Switch temperature units to °C and back to °F
        tap(app.buttons["°C"], in: app)
        waitFor(app.buttons["°C"], "selected == true")
        tap(app.buttons["°F"], in: app)
        waitFor(app.buttons["°F"], "selected == true")

        // Switch back to the full app
        tap(app.buttons["simple-switch-full"], in: app)
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.tabBars.buttons["Rhythm"].exists)
        shot("s17-switched-to-full", app)
    }

    // MARK: Black Night Screen & Red Tint

    func testNightScreenBlackAndRedTint() {
        // Daytime: open manually from Tonight's "Night screen" button
        jump("14:00", left: false, right: false)
        let app = openFull()
        let nightBtn = app.buttons["night-screen-button"]
        XCTAssertTrue(nightBtn.waitForExistence(timeout: 15))
        nightBtn.tap()

        says(app, "night-temp", "label == 'Off'")
        says(app, "night-status", "label == 'Your side is off'")
        says(app, "night-hint", "label == '+ or − turns it on'")
        says(app, "night-exit", "label == 'Show chart'")
        XCTAssertEqual(any(app, "night-tint").value as? String, "black")
        shot("s18-night-day", app)

        // + turns it on by hand from off
        app.buttons["night-warmer"].tap()
        says(app, "night-temp", "label != 'Off'")
        says(app, "night-status", "label == 'Turned on by hand'")
        app.buttons["night-undo"].tap()
        says(app, "night-temp", "label == 'Off'")

        // Exit back to Tonight
        app.buttons["night-exit"].tap()
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 15))
        app.terminate()

        // In bed at night: opens straight into the night screen when simple_at_night is on
        asleep(from: "22:20")
        let nightApp = openFull(expectNightScreen: true)
        says(nightApp, "night-temp", "label == '68°'")
        says(nightApp, "night-status", "label == 'Fall asleep'")
        says(nightApp, "night-top-who", "label CONTAINS 'Right'")
        says(nightApp, "night-exit", "label == 'Exit night screen'")
        shot("s19-night-in-bed", nightApp)

        // Hot flash on the night screen
        nightApp.buttons["night-hot-flash"].tap()
        says(nightApp, "night-status", "label BEGINSWITH 'Hot flash ·'")
        XCTAssertTrue(nightApp.buttons["night-flash-extend"].waitForExistence(timeout: 10))
        XCTAssertFalse(nightApp.buttons["night-warmer"].isEnabled)
        shot("s20-night-flash", nightApp)
        nightApp.buttons["night-flash-stop"].tap()
        says(nightApp, "night-status", "label BEGINSWITH 'Easing back to'")

        // Warmer + Undo change
        Bed.sim(speed: 60)
        until("eased back") { night("p1")["flash"] is NSNull || night("p1")["flash"] == nil }
        Bed.sim(speed: 1)
        nightApp.buttons["night-warmer"].tap()
        says(nightApp, "night-temp", "label == '69°'")
        says(nightApp, "night-status", "label == '+1° until the next phase'")
        XCTAssertTrue(nightApp.buttons["night-undo"].waitForExistence(timeout: 10))
        shot("s21-night-changed", nightApp)
        nightApp.buttons["night-undo"].tap()
        says(nightApp, "night-temp", "label == '68°'")

        // Off tonight stays on the night screen (sticky), then Turn my side back on
        nightApp.buttons["night-power"].tap()
        says(nightApp, "night-temp", "label == 'Off'")
        says(nightApp, "night-status", "label == 'Off for tonight'")
        says(nightApp, "night-hint", "label == '+ or − turns it back on'")
        says(nightApp, "night-power", "label == 'Turn my side back on'")
        shot("s22-night-off", nightApp)
        nightApp.buttons["night-power"].tap()
        says(nightApp, "night-temp", "label == '68°'")

        // Optional red tint on the black night screen
        _ = Bed.patch("/api/people/p1/settings", ["simple_red": true])
        waitFor(any(nightApp, "night-tint"), "value == 'red'")
        shot("s23-night-red", nightApp)

        // Exit night screen returns to Tonight
        nightApp.buttons["night-exit"].tap()
        XCTAssertTrue(nightApp.staticTexts["tonight-clock"].waitForExistence(timeout: 15))
    }

    // MARK: Large text

    func testSimpleLargeText() {
        let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        asleep(from: "22:20")
        let app = openSimple(large)
        says(app, "simple-temp", "label == '68°'")
        shot("s24-simple-large-home", app)

        app.tabBars.buttons["Schedule"].tap()
        says(app, "screen-title", "label == 'Your schedule'")
        XCTAssertTrue(any(app, "sched-card-weeknights").waitForExistence(timeout: 15))
        shot("s25-simple-large-schedule", app)

        app.tabBars.buttons["Me"].tap()
        says(app, "screen-title", "label == 'Me'")
        shot("s26-simple-large-me", app)
    }
}
