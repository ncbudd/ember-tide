import XCTest

/// The Simple app (Home, Schedule, Me) and the black night screen, driven in the simulator against the server's
/// simulated bed. This phone is "Left" (p1); the partner is "Right" (p2). The other tests keep "Night screen once I'm
/// in bed" off (see Support); the tests here switch it on where they look at it, and every one of them leaves the
/// server as it found it.
final class SimpleTests: XCTestCase {
    /// The app on this simulator has already been pointed at the test server by an earlier test here.
    private static var connected = false
    /// This phone's person's rhythms as they were before the first test here.
    private static var rhythms: [[String: Any]] = []

    private static let me = "/api/people/p1"
    private var relay: NetRelay?
    private static let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        if Self.rhythms.isEmpty { Self.rhythms = Bed.get("\(Self.me)/rhythms") as? [[String: Any]] ?? [] }
        clean()
        link()
    }

    override func tearDown() {
        relay?.stop()
        relay = nil
        clean()
        if (testRun?.failureCount ?? 0) > 0 { Self.connected = false }     // the next one starts from the first screen
        super.tearDown()
    }

    /// An empty bed for the tests after these, and the clock stays where it is (see TonightCardsTests).
    override class func tearDown() {
        Bed.sim(left: false, right: false)
        super.tearDown()
    }

    /// Everything a test here may have left behind.
    private func clean() {
        Bed.sim(speed: 1)
        // a leak a test did not get to clear itself: nothing below is allowed while it holds
        let sources = (Bed.get("/api/sources") as? [String: Any])?["sources"] as? [[String: Any]] ?? []
        if sources.contains(where: { $0["id"] as? String == Self.leak["id"] as? String }) { dry() }
        Bed.post("/api/guest/both/stop")
        for person in ["p1", "p2"] {
            Bed.post("/api/people/\(person)/flash/stop")
            Bed.post("/api/people/\(person)/adjust/clear")
            Bed.post("/api/people/\(person)/away", ["away": false])
            Bed.post("/api/people/\(person)/tonight", ["action": "resume"])
        }
        _ = Bed.patch("\(Self.me)/settings", ["app_mode": "full", "simple_default": false, "simple_at_night": false, "simple_red": false,
                                              "appearance": "system", "units": "F", "clock": "auto", "color": ""])
        if side("p1")["name"] as? String != "Left" { Bed.put("\(Self.me)/profile", ["name": "Left"]) }
        let rhythms = Bed.get("\(Self.me)/rhythms") as? [[String: Any]] ?? []
        if !(rhythms as NSArray).isEqual(Self.rhythms as NSArray) {
            for r in Self.rhythms { Bed.put("\(Self.me)/rhythms/\(r["id"] as? String ?? "")", r) }
        }
    }

    /// A water sensor of the test's own, reading wet.
    private static let leak: [String: Any] = ["id": "simpleleak", "name": "Water sensor", "driver": "sim", "kind": "leak", "role": "leak",
                                              "params": ["kind": "leak", "wet": true]]

    /// The sensor dry, the hold cleared, and the sensor gone again.
    private func dry() {
        var sensor = Self.leak
        sensor["params"] = ["kind": "leak", "wet": false]
        Bed.put("/api/sources/simpleleak", sensor)
        Thread.sleep(forTimeInterval: 2)
        Bed.post("/api/leak/clear")
        Bed.delete("/api/sources/simpleleak")
    }

    // MARK: The server

    private func side(_ id: String) -> [String: Any] {
        let snap = Bed.get("/api/snapshot") as? [String: Any]
        return (snap?["people"] as? [[String: Any]])?.first { $0["id"] as? String == id } ?? [:]
    }
    private func night(_ id: String) -> [String: Any] { side(id)["night"] as? [String: Any] ?? [:] }
    private func setting(_ key: String) -> Any? { (side("p1")["settings"] as? [String: Any])?[key] }
    private func present(_ id: String) -> Bool { (side(id)["presence"] as? [String: Any])?["present"] as? Bool == true }
    private var now: Double { (Bed.get("/api/snapshot") as? [String: Any])?["now"] as? Double ?? 0 }
    private func save(_ settings: [String: Any]) { _ = Bed.patch("\(Self.me)/settings", settings) }

    private func rhythm(_ id: String) -> [String: Any] {
        (Bed.get("\(Self.me)/rhythms") as? [[String: Any]])?.first { $0["id"] as? String == id } ?? [:]
    }
    private func schedule(_ id: String, _ key: String) -> String? { (rhythm(id)["schedule"] as? [String: Any])?[key] as? String }
    /// A phase's temperature in the rhythm, in °C.
    private func phase(_ id: String, _ phase: String) -> Double {
        let all = rhythm(id)["phases"] as? [[String: Any]]
        return all?.first { $0["id"] as? String == phase }?["temp_c"] as? Double ?? 0
    }

    /// In bed, and the bed's scale says so too (see TonightTests).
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

    // MARK: Putting the bed where a test needs it

    private static let newYork: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }()

    /// To this time on the next work night, always forward (see TonightTests); `anyDay` is the very next time it is
    /// this late, so a morning belongs to the night before it.
    private func jump(_ time: String, left: Bool, right: Bool, speed: Double = 1, anyDay: Bool = false) {
        let hm = time.split(separator: ":").compactMap { Int($0) }
        if !anyDay && !left && !right && hm[0] >= 4 && ["p1", "p2"].contains(where: { present($0) }) {
            // the radar keeps seeing someone for a while after they left: up a few hours earlier
            go(to: hm[0] - 4, hm[1], left: false, right: false, speed: 1, anyDay: anyDay)
            Thread.sleep(forTimeInterval: 2)
        }
        go(to: hm[0], hm[1], left: left, right: right, speed: speed, anyDay: anyDay)
    }

    private func go(to hour: Int, _ minute: Int, left: Bool, right: Bool, speed: Double, anyDay: Bool) {
        let cal = Self.newYork
        let from = Date(timeIntervalSince1970: now)
        let work = hour < 12 ? 3...6 : 2...5                   // Tuesday to Friday morning, Monday to Thursday evening
        var day = cal.startOfDay(for: from)
        var at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        while at <= from || !(anyDay || work.contains(cal.component(.weekday, from: at))) {
            day = cal.date(byAdding: .day, value: 1, to: day)!
            at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = cal.timeZone
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        Bed.post("/api/sim", ["jump_to": f.string(from: at), "speed": speed, "presence": ["left": left, "right": right]])
    }

    /// Both in bed with the night running, from `time` on.
    private func asleep(from time: String) {
        jump(time, left: true, right: true, speed: 30)
        until("both seen in bed") { ["p1", "p2"].allSatisfy(surelyPresent) }
        for person in ["p1", "p2"] { Bed.post("/api/people/\(person)/tonight", ["action": "start_now"]) }
        Bed.sim(speed: 1)
        until("the night running") { ["p1", "p2"].allSatisfy { night($0)["state"] as? String == "rhythm" } }
    }

    /// Past the few minutes of easing back after a flash.
    private func easedBack() {
        Bed.sim(speed: 60)
        until("eased back", within: 40) { night("p1")["flash"] == nil || night("p1")["flash"] is NSNull }
        Bed.sim(speed: 1)
    }

    // MARK: Driving the app

    /// Only the first test here types the server's address (in the full app, by day's rules: no night screen).
    private func link(file: StaticString = #filePath, line: UInt = #line) {
        guard !Self.connected else { return }
        let first = freshApp()
        connect(first, file: file, line: line)
        first.terminate()
        Self.connected = true
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += arguments
        app.launch()
        return app
    }

    /// The app for someone whose app style is "simple".
    private func simple(_ arguments: [String] = [], file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        link(file: file, line: line)
        save(["app_mode": "simple"])
        let app = launch(arguments)
        XCTAssertTrue(app.tabBars.buttons["Schedule"].waitForExistence(timeout: 30), "the Simple app", file: file, line: line)
        return app
    }

    /// The full app, on Tonight.
    private func full(_ arguments: [String] = [], file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        link(file: file, line: line)
        let app = launch(arguments)
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 30), "Tonight", file: file, line: line)
        return app
    }

    /// The full app, which opens on the night screen.
    private func onNightScreen(_ arguments: [String] = [], file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        link(file: file, line: line)
        let app = launch(arguments)
        XCTAssertTrue(app.buttons["night-exit"].waitForExistence(timeout: 30), "the night screen", file: file, line: line)
        return app
    }

    /// The Simple app with this test between it and the server.
    private func simpleThroughRelay(file: StaticString = #filePath, line: UInt = #line) throws -> (XCUIApplication, NetRelay) {
        let relay = try NetRelay(to: TestServer.address)
        self.relay = relay
        Self.connected = false
        save(["app_mode": "simple"])
        let app = freshApp()
        typeServer(app, "http://127.0.0.1:\(relay.port)", file: file, line: line)
        let who = app.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone", file: file, line: line)
        who.tap()
        XCTAssertTrue(app.tabBars.buttons["Schedule"].waitForExistence(timeout: 30), "the Simple app", file: file, line: line)
        return (app, relay)
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Wait for something to be there and to read like this.
    private func says(_ app: XCUIApplication, _ id: String, _ format: String, timeout: TimeInterval = 20,
                      file: StaticString = #filePath, line: UInt = #line) {
        let text = any(app, id)
        XCTAssertTrue(text.waitForExistence(timeout: timeout), "\(id) on the screen", file: file, line: line)
        waitFor(text, format, timeout: timeout, file: file, line: line)
    }

    /// A toast that reads like this comes up. One look for both: it is gone again after a moment.
    private func toast(_ app: XCUIApplication, _ format: String, file: StaticString = #filePath, line: UInt = #line) {
        let match = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'toast' AND \(format)")).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 20), "a toast with \(format)", file: file, line: line)
    }

    private func gone(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: 15), "\(what) gone", file: file, line: line)
    }

    /// Bring something into sight, clear of the tabs that float over the lower edge.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(element) on the screen", file: file, line: line)
        let tabs = app.tabBars.firstMatch
        for _ in 0..<10 {
            let covered = tabs.exists && tabs.isHittable && element.frame.maxY > tabs.frame.minY
            if element.isHittable && !covered { return }
            app.swipeUp(velocity: .slow)
            settle(element)
        }
    }

    /// Tap something, scrolling to it first when it is further down.
    private func tap(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        reveal(element, in: app, file: file, line: line)
        element.tap()
    }

    private func tab(_ name: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.tabBars.buttons[name]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "the tab \(name)", file: file, line: line)
        button.tap()
        waitFor(button, "selected == true", file: file, line: line)
    }

    /// The full app's four tabs are not there (or not in reach).
    private func noTabs(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let rhythm = app.tabBars.buttons["Rhythm"]
        let end = Date().addingTimeInterval(10)
        while Date() < end {
            if !rhythm.exists || !rhythm.isHittable { return }
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTFail("the tabs are still there", file: file, line: line)
    }

    private func tabsBack(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let rhythm = app.tabBars.buttons["Rhythm"]
        XCTAssertTrue(rhythm.waitForExistence(timeout: 10), "the tabs", file: file, line: line)
        waitFor(rhythm, "isHittable == true", file: file, line: line)
    }

    /// Pick a time on the wheel that is up, and close it.
    private func pick(_ hour: String, _ minute: String, _ half: String? = nil, _ app: XCUIApplication,
                      file: StaticString = #filePath, line: UInt = #line) {
        let wheels = app.pickerWheels
        XCTAssertTrue(wheels.firstMatch.waitForExistence(timeout: 10), "the wheel", file: file, line: line)
        wheels.element(boundBy: 0).adjust(toPickerWheelValue: hour)
        wheels.element(boundBy: 1).adjust(toPickerWheelValue: minute)
        if let half { wheels.element(boundBy: 2).adjust(toPickerWheelValue: half) }
        Thread.sleep(forTimeInterval: 1)                                  // the wheels have come to rest
        app.buttons["sheet-done"].tap()
        gone(app.buttons["sheet-done"], "the wheel", file: file, line: line)
    }

    // MARK: Home

    func testHomeByDayOnByHandAndOff() {
        jump("14:00", left: false, right: false)
        let app = simple()
        says(app, "simple-name", "label == 'Left'")
        says(app, "simple-clock", "label BEGINSWITH '2:0'")
        says(app, "simple-temp", "label == 'Off'")
        says(app, "simple-line", "label == 'Starts at 9:30 PM'")
        // its own three tabs, and none of the full app's
        XCTAssertTrue(app.tabBars.buttons["Home"].isSelected)
        XCTAssertTrue(app.tabBars.buttons["Me"].exists)
        XCTAssertFalse(app.tabBars.buttons["Rhythm"].exists)
        XCTAssertFalse(app.tabBars.buttons["Settings"].exists)
        XCTAssertFalse(app.staticTexts["tonight-clock"].exists)
        XCTAssertEqual(app.buttons["simple-power"].label, "Turn on now")
        XCTAssertEqual(app.buttons["simple-away"].label, "Away for a few days")
        XCTAssertEqual(app.buttons["simple-hot-flash"].label, "Hot flash")
        XCTAssertEqual(app.buttons["simple-cold-flash"].label, "Cold flash")
        XCTAssertFalse(app.buttons["simple-usual"].exists)
        shot("s01-home-day", app)

        // on by hand, at the first temperature of the night
        app.buttons["simple-power"].tap()
        says(app, "simple-temp", "label == '68°'")
        says(app, "simple-line", "label == 'On until bedtime'")
        waitFor(app.buttons["simple-power"], "label == 'Turn off'")
        XCTAssertEqual((night("p1")["override"] as? [String: Any])?["manual"] as? Bool, true)
        shot("s02-home-on-by-hand", app)
        app.buttons["simple-warmer"].tap()
        says(app, "simple-temp", "label == '69°'")
        app.buttons["simple-cooler"].tap()
        app.buttons["simple-cooler"].tap()
        says(app, "simple-temp", "label == '67°'")
        XCTAssertFalse(app.buttons["simple-usual"].exists, "by hand there is no usual to go back to")
        app.buttons["simple-power"].tap()
        says(app, "simple-temp", "label == 'Off'")
        says(app, "simple-line", "label == 'Starts at 9:30 PM'")
        XCTAssertTrue(night("p1")["override"] == nil || night("p1")["override"] is NSNull)

        // the plus turns it on too, from where the bed was left
        app.buttons["simple-warmer"].tap()
        says(app, "simple-temp", "label MATCHES '[0-9]+°'")
        says(app, "simple-line", "label == 'On until bedtime'")
        app.buttons["simple-power"].tap()
        says(app, "simple-temp", "label == 'Off'")
    }

    func testHomeInBedFlashesAndTheTemperature() {
        asleep(from: "22:20")
        let app = simple()
        says(app, "simple-temp", "label MATCHES '6[5-8]°'")
        says(app, "simple-line", "label MATCHES '(Cooling|Warming) to 6[5-8]°' OR label == 'Holding your temperature'")
        XCTAssertEqual(app.buttons["simple-power"].label, "Off tonight")
        shot("s03-home-in-bed", app)

        // a hot flash, longer, and enough
        app.buttons["simple-hot-flash"].tap()
        says(app, "simple-line", "label MATCHES 'Cooling you off · 1[45]:[0-9]{2} left'")
        says(app, "simple-temp", "label == '55°'")
        let first = any(app, "simple-line").label
        waitFor(any(app, "simple-line"), "label != '\(first)'")                       // it counts down
        XCTAssertEqual(app.buttons["simple-flash-extend"].label, "5 more minutes")
        XCTAssertEqual(app.buttons["simple-flash-stop"].label, "That's enough")
        XCTAssertFalse(app.buttons["simple-hot-flash"].exists, "their place is taken")
        XCTAssertFalse(app.buttons["simple-warmer"].isEnabled)
        XCTAssertFalse(app.buttons["simple-cooler"].isEnabled)
        shot("s04-home-hot-flash", app)
        app.buttons["simple-flash-extend"].tap()
        says(app, "simple-line", "label MATCHES 'Cooling you off · (19|20):[0-9]{2} left'")
        app.buttons["simple-flash-stop"].tap()
        says(app, "simple-line", "label BEGINSWITH 'Easing back to your temperature'")
        XCTAssertTrue(app.buttons["simple-hot-flash"].waitForExistence(timeout: 10))
        shot("s05-home-easing-back", app)
        easedBack()

        // the other one
        app.buttons["simple-cold-flash"].tap()
        says(app, "simple-line", "label MATCHES 'Warming you up · 1[45]:[0-9]{2} left'")
        says(app, "simple-temp", "label == '86°'")
        shot("s06-home-cold-flash", app)
        app.buttons["simple-flash-stop"].tap()
        XCTAssertTrue(app.buttons["simple-cold-flash"].waitForExistence(timeout: 10))
        easedBack()

        // warmer, cooler, and back to the usual
        waitFor(app.buttons["simple-warmer"], "isEnabled == true")
        app.buttons["simple-warmer"].tap()
        says(app, "simple-line", "label ENDSWITH ' · warmer than usual'")
        XCTAssertEqual((night("p1")["override"] as? [String: Any])?["delta_c"] as? Double ?? 0, 0.56, accuracy: 0.01)
        XCTAssertEqual(app.buttons["simple-usual"].label, "Back to my usual")
        shot("s07-home-warmer", app)
        app.buttons["simple-cooler"].tap()
        app.buttons["simple-cooler"].tap()
        says(app, "simple-line", "label ENDSWITH ' · cooler than usual'")
        tap(app.buttons["simple-usual"], in: app)
        gone(app.buttons["simple-usual"], "the way back")
        says(app, "simple-line", "NOT (label CONTAINS 'than usual')")
        XCTAssertTrue(night("p1")["override"] == nil || night("p1")["override"] is NSNull)

        // off for tonight, and on again
        tap(app.buttons["simple-power"], in: app)
        says(app, "simple-temp", "label == 'Off'")
        says(app, "simple-line", "label == 'Off for tonight'")
        waitFor(app.buttons["simple-power"], "label == 'Turn back on'")
        XCTAssertEqual(night("p1")["skip"] as? Bool, true)
        shot("s08-home-off-tonight", app)
        app.buttons["simple-power"].tap()
        says(app, "simple-temp", "label != 'Off'")
        waitFor(app.buttons["simple-power"], "label == 'Off tonight'")
    }

    func testHomeAwayAndBack() {
        jump("21:45", left: false, right: false)
        let app = simple()
        says(app, "simple-temp", "label == '68°'")
        says(app, "simple-line", "label IN {'Cooling down for bed', 'Warming up for bed', 'Ready for bed'}")
        shot("s09-home-getting-ready", app)
        tap(app.buttons["simple-away"], in: app)
        toast(app, "label == \"You're marked away. Your side stays off until you're back.\"")
        says(app, "simple-temp", "label == 'Away'")
        says(app, "simple-line", "label == \"See you when you're back\"")
        says(app, "away-text", "label BEGINSWITH \"You're away. Your side stays off and Autopilot's learning waits.\"")
        gone(app.buttons["simple-away"], "the way to go away")
        XCTAssertEqual(night("p1")["state"] as? String, "away")
        shot("s10-home-away", app)
        tap(app.buttons["away-back"], in: app)
        says(app, "simple-temp", "label == '68°'")
        gone(any(app, "away-note"), "the note")
        XCTAssertTrue(app.buttons["simple-away"].waitForExistence(timeout: 10))
        XCTAssertTrue(night("p1")["away"] == nil || night("p1")["away"] is NSNull)
    }

    func testHomeLentToAGuest() {
        jump("14:00", left: false, right: false)
        Bed.post("/api/guest/left/start", ["temp_c": 21.0, "morning_off_min": 40])
        let app = simple()
        says(app, "guest-title", "label ==[c] 'Left side · guest'")
        says(app, "guest-temp", "label == '70°'")
        says(app, "guest-line", "label == 'Turns off 40 min after they get up in the morning'")
        XCTAssertFalse(any(app, "simple-temp").exists, "only the guest's card")
        XCTAssertFalse(app.buttons["simple-hot-flash"].exists)
        shot("s11-home-guest", app)
        app.buttons["guest-warmer"].tap()
        says(app, "guest-temp", "label == '71°'")
        app.buttons["guest-power"].tap()
        says(app, "guest-temp", "label == 'Off'")
        says(app, "guest-line", "label == 'Was 71° · turn it on any time'")
        tap(app.buttons["guest-end"], in: app)
        gone(any(app, "guest-card"), "the guest")
        says(app, "simple-temp", "label == 'Off'")
        XCTAssertTrue(night("p1")["guest"] == nil || night("p1")["guest"] is NSNull)
    }

    func testHomeALeakHoldsEverything() {
        jump("14:00", left: false, right: false)
        var sensor = Self.leak
        Bed.post("/api/sources", sensor)
        defer { dry() }
        let app = simple()
        says(app, "leak-text", "label BEGINSWITH 'Water sensor reported water at 2:0' AND label CONTAINS 'still reading wet'")
        // nothing may turn the side back on
        XCTAssertFalse(app.buttons["simple-hot-flash"].isEnabled)
        XCTAssertFalse(app.buttons["simple-cold-flash"].isEnabled)
        XCTAssertFalse(app.buttons["simple-warmer"].isEnabled)
        XCTAssertFalse(app.buttons["simple-cooler"].isEnabled)
        XCTAssertEqual(app.buttons["simple-power"].label, "Turn on now")
        XCTAssertFalse(app.buttons["simple-power"].isEnabled)
        XCTAssertTrue(app.buttons["simple-away"].isEnabled, "going away turns nothing on")
        shot("s12-home-leak", app)
        sensor["params"] = ["kind": "leak", "wet": false]
        Bed.put("/api/sources/simpleleak", sensor)
        says(app, "leak-text", "label CONTAINS 'make sure everything is dry'")
        tap(app.buttons["leak-clear"], in: app)
        gone(any(app, "leak-note"), "the leak")
        waitFor(app.buttons["simple-hot-flash"], "isEnabled == true")
        XCTAssertTrue(app.buttons["simple-power"].isEnabled)
    }

    func testHomeTheMorningAfterAsksHowYouSlept() {
        asleep(from: "22:20")
        let start = now
        Bed.sim(speed: 300)
        until("an hour in bed", within: 40) { now > start + 3600 }
        Bed.sim(speed: 1)
        jump("8:00", left: false, right: false, anyDay: true)
        until("the night over") { night("p1")["state"] as? String == "done" }
        func last() -> [String: Any] { (Bed.get("\(Self.me)/nights?count=2") as? [[String: Any]])?.first ?? [:] }
        until("the night in the books") { last()["in_progress"] as? Bool == false && last()["has_data"] as? Bool == true }
        XCTAssertTrue(last()["feedback"] == nil || last()["feedback"] is NSNull)

        let app = simple()
        says(app, "simple-temp", "label == 'Off'")
        says(app, "simple-line", "label == 'All done · see you tonight'")
        XCTAssertTrue(app.buttons["simple-rate-right"].waitForExistence(timeout: 20), "the question")
        XCTAssertTrue(app.staticTexts["How did you sleep?"].exists)
        XCTAssertEqual(app.buttons["simple-rate-cold"].label, "Too cold")
        XCTAssertEqual(app.buttons["simple-rate-right"].label, "Just right")
        XCTAssertEqual(app.buttons["simple-rate-warm"].label, "Too warm")
        reveal(app.buttons["simple-rate-right"], in: app)
        shot("s13-home-morning", app)
        app.buttons["simple-rate-right"].tap()
        says(app, "simple-thanks", "label == 'Thanks. That helps get your nights right.'")
        gone(app.buttons["simple-rate-right"], "the question")
        until("the answer on the server") { (last()["feedback"] as? [String: Any])?["temp"] as? String == "right" }
        shot("s14-home-morning-thanks", app)

        // answered: it is not asked again
        app.terminate()
        let again = simple()
        says(again, "simple-line", "label == 'All done · see you tonight'")
        XCTAssertFalse(again.buttons["simple-rate-right"].waitForExistence(timeout: 6))
    }

    /// In bed for ten minutes and then gone for the night: nothing to ask about.
    func testHomeAfterAFewMinutesInBedAsksNothing() {
        asleep(from: "22:20")
        let start = now
        Bed.sim(speed: 60)
        until("ten minutes in bed") { now > start + 600 }
        Bed.sim(speed: 1)
        jump("8:00", left: false, right: false, anyDay: true)
        until("the night over") { night("p1")["state"] as? String == "done" }
        func last() -> [String: Any] { (Bed.get("\(Self.me)/nights?count=2") as? [[String: Any]])?.first ?? [:] }
        until("the night in the books") { last()["in_progress"] as? Bool == false && last()["has_data"] as? Bool == true }
        let minutes = last()["in_bed_min"] as? Double ?? 0
        XCTAssertTrue(minutes > 0 && minutes < 30, "in bed for \(minutes) minutes")

        let app = simple()
        says(app, "simple-line", "label == 'All done · see you tonight'")
        XCTAssertFalse(app.buttons["simple-rate-right"].waitForExistence(timeout: 8), "no question about ten minutes")
        shot("s14b-home-after-a-few-minutes", app)
    }

    // MARK: Schedule

    func testScheduleTimesAndOverallTemperature() {
        jump("14:00", left: false, right: false)
        let app = simple()
        tab("Schedule", app)
        says(app, "screen-title", "label == 'Your schedule'")
        says(app, "simple-schedule-about", "label == 'Your side cools down before bed and warms up gently before you wake. It starts when you get into bed.'")
        says(app, "simple-rhythm-weeknights", "label == 'Weeknights'")
        says(app, "simple-nights-weeknights", "label BEGINSWITH 'Nights before a work day · '")
        XCTAssertEqual(app.buttons["simple-bedtime-weeknights"].label, "Bedtime, Weeknights, 10:15 PM")
        XCTAssertEqual(app.buttons["simple-wake-weeknights"].label, "Wake up, Weeknights, 6:30 AM")
        says(app, "simple-coolest-weeknights", "label == 'Coolest part of the night 63°'")
        XCTAssertFalse(any(app, "simple-status-weeknights").exists, "nothing changed yet")
        XCTAssertEqual(app.buttons["simple-bedtime-weekends"].label, "Bedtime, Weekends, 11:00 PM")
        shot("s15-schedule", app)

        // bedtime, on a wheel: "earliest start" stays an hour before it
        app.buttons["simple-bedtime-weeknights"].tap()
        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 10))
        shot("s16-schedule-wheel", app)
        pick("9", "30", nil, app)
        waitFor(app.buttons["simple-bedtime-weeknights"], "label == 'Bedtime, Weeknights, 9:30 PM'")
        until("bedtime on the server") { self.schedule("weeknights", "bedtime") == "21:30" }
        XCTAssertEqual(schedule("weeknights", "window_start"), "20:30")
        XCTAssertEqual(schedule("weeknights", "window_end"), "01:30")
        says(app, "simple-status-weeknights", "label == 'Saved'")
        // after midnight: "keep pre-conditioning until" moves along
        app.buttons["simple-bedtime-weeknights"].tap()
        pick("12", "15", "AM", app)
        waitFor(app.buttons["simple-bedtime-weeknights"], "label == 'Bedtime, Weeknights, 12:15 AM'")
        until("bedtime on the server") { self.schedule("weeknights", "bedtime") == "00:15" }
        XCTAssertEqual(schedule("weeknights", "window_start"), "20:30")
        XCTAssertEqual(schedule("weeknights", "window_end"), "03:30")

        // wake up
        app.buttons["simple-wake-weeknights"].tap()
        pick("7", "20", nil, app)
        waitFor(app.buttons["simple-wake-weeknights"], "label == 'Wake up, Weeknights, 7:20 AM'")
        until("wake on the server") { self.schedule("weeknights", "wake") == "07:20" }

        // the whole night cooler, then a step back
        tap(app.buttons["simple-cooler-weeknights"], in: app)
        app.buttons["simple-cooler-weeknights"].tap()
        says(app, "simple-coolest-weeknights", "label == 'Coolest part of the night 61°'")
        until("every phase cooler") { abs(self.phase("weeknights", "deep") - 16.11) < 0.02 && abs(self.phase("weeknights", "wake") - 22.22) < 0.02 }
        app.buttons["simple-warmer-weeknights"].tap()
        says(app, "simple-coolest-weeknights", "label == 'Coolest part of the night 62°'")
        says(app, "simple-status-weeknights", "label == 'Saved'")
        until("a step back") { abs(self.phase("weeknights", "deep") - 16.67) < 0.02 }
        shot("s17-schedule-changed", app)
        XCTAssertEqual(schedule("weekends", "bedtime"), "23:00", "the other rhythm is left alone")
        XCTAssertEqual(phase("weekends", "deep"), 17.22, accuracy: 0.02)

        // leaving right after a change loses nothing: it is saved, and there on coming back
        app.buttons["simple-warmer-weeknights"].tap()
        tab("Me", app)
        until("saved on leaving", within: 5) { abs(self.phase("weeknights", "deep") - 17.22) < 0.02 }
        tab("Schedule", app)
        says(app, "simple-coolest-weeknights", "label == 'Coolest part of the night 63°'")
        XCTAssertEqual(app.buttons["simple-bedtime-weeknights"].label, "Bedtime, Weeknights, 12:15 AM")
        XCTAssertEqual(app.buttons["simple-wake-weeknights"].label, "Wake up, Weeknights, 7:20 AM")

        // and after the app was closed
        app.terminate()
        let again = simple()
        tab("Schedule", again)
        waitFor(again.buttons["simple-bedtime-weeknights"], "label == 'Bedtime, Weeknights, 12:15 AM'")
        XCTAssertEqual(again.buttons["simple-wake-weeknights"].label, "Wake up, Weeknights, 7:20 AM")
        says(again, "simple-coolest-weeknights", "label == 'Coolest part of the night 63°'")
    }

    // MARK: Me

    func testMeNameColourLookAndUnits() {
        jump("14:00", left: false, right: false)
        let app = simple()
        tab("Me", app)
        says(app, "screen-title", "label == 'Me'")
        let name = app.textFields["simple-name-field"]
        XCTAssertEqual(name.value as? String, "Left")
        XCTAssertTrue(app.buttons["simple-color-teal"].isSelected, "the left side's own colour")
        XCTAssertTrue(app.buttons["Like my phone"].isSelected)
        XCTAssertTrue(app.buttons["°F"].isSelected)
        says(app, "simple-more-about", "label == 'Charts, sleep details and fine-tuning are in Studio, set up by the person who installed Ember & Tide. Ask them if something needs changing.'")
        XCTAssertFalse(app.buttons["simple-sign-out"].exists, "nobody signs in on this server")
        shot("s18-me", app)

        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "Robin\n")
        toast(app, "label == 'Saved'")
        until("the name on the server") { self.side("p1")["name"] as? String == "Robin" }

        app.buttons["simple-color-rose"].tap()
        waitFor(app.buttons["simple-color-rose"], "selected == true")
        until("the colour") { self.setting("color") as? String == "rose" }
        XCTAssertFalse(app.buttons["simple-color-teal"].isSelected)

        app.buttons["Dark"].tap()
        waitFor(app.buttons["Dark"], "selected == true")
        until("dark") { self.setting("appearance") as? String == "dark" }
        shot("s19-me-dark", app)
        app.buttons["Light"].tap()
        waitFor(app.buttons["Light"], "selected == true")
        until("light") { self.setting("appearance") as? String == "light" }
        shot("s20-me-light", app)
        app.buttons["Like my phone"].tap()
        until("the phone's") { self.setting("appearance") as? String == "system" }

        app.buttons["°C"].tap()
        waitFor(app.buttons["°C"], "selected == true")
        until("Celsius") { self.setting("units") as? String == "C" }
        tab("Schedule", app)
        says(app, "simple-coolest-weeknights", "label == 'Coolest part of the night 17.2°'")
        tab("Home", app)
        says(app, "simple-name", "label == 'Robin'")
        shot("s21-home-renamed", app)
        tab("Me", app)
        app.buttons["°F"].tap()
        until("Fahrenheit") { self.setting("units") as? String == "F" }
    }

    func testToTheFullAppAndBackFromSettings() {
        jump("14:00", left: false, right: false)
        let app = simple()
        tab("Schedule", app)
        tab("Me", app)
        tap(app.buttons["simple-full-app"], in: app)
        // the four tabs, on Tonight
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 15), "Tonight")
        until("the full app") { self.setting("app_mode") as? String == "full" }
        XCTAssertTrue(app.tabBars.buttons["Tonight"].isSelected)
        XCTAssertFalse(app.tabBars.buttons["Schedule"].exists)
        shot("s22-full-app-again", app)

        // and back: Settings, Tonight screen, Simple app
        tab("Settings", app)
        tap(app.buttons["settings-tonight"], in: app)
        XCTAssertTrue(app.navigationBars["Tonight screen"].waitForExistence(timeout: 10))
        let style = app.switches["set-simple-app"].firstMatch
        reveal(style, in: app)
        style.coordinate(withNormalizedOffset: CGVector(dx: style.frame.width < 100 ? 0.5 : 0.93, dy: 0.5)).tap()
        says(app, "simple-name", "label == 'Left'")
        until("the Simple app") { self.setting("app_mode") as? String == "simple" }
        XCTAssertTrue(app.tabBars.buttons["Home"].isSelected, "it opens on Home")
        XCTAssertFalse(app.tabBars.buttons["Settings"].exists)
        shot("s23-simple-app-again", app)
    }

    // MARK: The night screen

    func testNightScreenByHand() {
        asleep(from: "22:20")
        let app = full()
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")           // in bed at night, and still Tonight
        let button = app.buttons["night-screen-button"]
        XCTAssertEqual(button.label, "Night screen: just the temperature and flashes")
        XCTAssertGreaterThanOrEqual(button.frame.height, 43.5, "a finger-sized place to tap")
        shot("s24-tonight-with-the-button", app)
        button.tap()

        let exit = app.buttons["night-exit"]
        XCTAssertTrue(exit.waitForExistence(timeout: 10), "the night screen")
        XCTAssertEqual(exit.label, "Show chart")
        noTabs(app)
        XCTAssertFalse(app.staticTexts["tonight-clock"].exists)
        says(app, "night-clock", "label BEGINSWITH '10:2'")
        says(app, "night-who", "label MATCHES 'Left · Right [0-9]+°'")
        says(app, "night-temp", "label MATCHES '6[5-8]°'")
        says(app, "night-status", "label == 'Fall asleep'")
        XCTAssertFalse(any(app, "night-hint").exists)
        waitFor(any(app, "night-screen-title"), "value != 'Red tint'")
        XCTAssertEqual(app.buttons["night-power"].label, "Off tonight")
        XCTAssertFalse(app.buttons["night-undo"].exists)
        shot("s25-night-screen", app)

        // the temperature
        app.buttons["night-warmer"].tap()
        says(app, "night-status", "label == '+1° until the next phase'")
        XCTAssertEqual(app.buttons["night-undo"].label, "Undo change")
        shot("s26-night-warmer", app)
        app.buttons["night-cooler"].tap()
        app.buttons["night-cooler"].tap()
        says(app, "night-status", "label ENDSWITH '1° until the next phase' AND NOT (label BEGINSWITH '+')")
        app.buttons["night-undo"].tap()
        says(app, "night-status", "label == 'Fall asleep'")
        gone(app.buttons["night-undo"], "the undo")

        // a flash
        app.buttons["night-hot-flash"].tap()
        says(app, "night-status", "label MATCHES 'Hot flash · 1[45]:[0-9]{2} left'")
        says(app, "night-temp", "label == '55°'")
        XCTAssertEqual(app.buttons["night-flash-extend"].label, "+5 min")
        XCTAssertEqual(app.buttons["night-flash-stop"].label, "Stop")
        XCTAssertFalse(app.buttons["night-warmer"].isEnabled)
        shot("s27-night-hot-flash", app)
        app.buttons["night-flash-extend"].tap()
        says(app, "night-status", "label MATCHES 'Hot flash · (19|20):[0-9]{2} left'")
        app.buttons["night-flash-stop"].tap()
        says(app, "night-status", "label MATCHES 'Easing back to 6[5-8]°'")
        shot("s28-night-easing-back", app)
        easedBack()
        app.buttons["night-cold-flash"].tap()
        says(app, "night-status", "label MATCHES 'Cold flash · 1[45]:[0-9]{2} left'")
        says(app, "night-temp", "label == '86°'")
        app.buttons["night-flash-stop"].tap()
        XCTAssertTrue(app.buttons["night-cold-flash"].waitForExistence(timeout: 10))
        easedBack()

        // off for tonight: the screen stays, and the plus brings the side back
        app.buttons["night-power"].tap()
        says(app, "night-temp", "label == 'Off'")
        says(app, "night-status", "label == 'Off for tonight'")
        says(app, "night-hint", "label == '+ or − turns it back on'")
        waitFor(app.buttons["night-power"], "label == 'Turn my side back on'")
        shot("s29-night-off-tonight", app)
        app.buttons["night-warmer"].tap()
        says(app, "night-temp", "label != 'Off'")
        XCTAssertTrue(exit.exists, "still the night screen")
        app.buttons["night-undo"].tap()
        gone(app.buttons["night-undo"], "the undo")

        // out again: Tonight and its tabs, in the look from before
        exit.tap()
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 10), "Tonight")
        tabsBack(app)
        XCTAssertFalse(exit.exists)
        shot("s30-tonight-again", app)
    }

    func testNightScreenOpensByItselfInBedAndStays() {
        save(["simple_at_night": true])
        jump("21:45", left: false, right: false)
        let app = full()
        says(app, "tonight-state", "label BEGINSWITH 'Pre-conditioning'")
        XCTAssertFalse(app.buttons["night-exit"].exists, "not before you are in bed")

        // into bed, and the night begins
        asleep(from: "22:20")
        let exit = app.buttons["night-exit"]
        XCTAssertTrue(exit.waitForExistence(timeout: 20), "it opens by itself")
        waitFor(exit, "label == 'Exit night screen'")
        noTabs(app)
        says(app, "night-status", "label == 'Fall asleep'")
        shot("s31-night-by-itself", app)

        // it stays, whatever the side does
        Bed.post("\(Self.me)/tonight", ["action": "skip"])
        says(app, "night-status", "label == 'Off for tonight'")
        XCTAssertTrue(exit.exists)
        Bed.post("\(Self.me)/tonight", ["action": "resume"])
        says(app, "night-temp", "label != 'Off'")
        waitFor(exit, "label == 'Exit night screen'")

        // the red tint
        save(["simple_red": true])
        waitFor(any(app, "night-screen-title"), "value == 'Red tint'")
        shot("s32-night-red", app)
        app.buttons["night-hot-flash"].tap()
        says(app, "night-status", "label BEGINSWITH 'Hot flash · '")
        shot("s33-night-red-flash", app)
        app.buttons["night-flash-stop"].tap()
        XCTAssertTrue(app.buttons["night-hot-flash"].waitForExistence(timeout: 10))
        save(["simple_red": false])
        waitFor(any(app, "night-screen-title"), "value != 'Red tint'")

        // left, it stays away although it is still night
        exit.tap()
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 10), "Tonight")
        tabsBack(app)
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(exit.exists, "it does not come back by itself")
        XCTAssertTrue(app.staticTexts["tonight-clock"].exists)
        // until Tonight is opened anew: from another tab, and when the app starts
        tab("Rhythm", app)
        XCTAssertTrue(app.staticTexts["rhythm-name"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Tonight"].tap()
        XCTAssertTrue(exit.waitForExistence(timeout: 10), "the night screen again")
        noTabs(app)
        app.terminate()
        let again = onNightScreen()
        XCTAssertEqual(again.buttons["night-exit"].label, "Exit night screen")
        XCTAssertFalse(again.staticTexts["tonight-clock"].exists)
        again.buttons["night-exit"].tap()
        XCTAssertTrue(again.staticTexts["tonight-clock"].waitForExistence(timeout: 10), "Tonight")
    }

    func testNightScreenByDefault() {
        jump("14:00", left: false, right: false)
        save(["simple_default": true])
        let app = onNightScreen()
        let exit = app.buttons["night-exit"]
        XCTAssertEqual(exit.label, "Show chart")
        noTabs(app)
        says(app, "night-temp", "label == 'Off'")
        says(app, "night-status", "label == 'Your side is off'")
        says(app, "night-hint", "label == '+ or − turns it on'")
        says(app, "night-who", "label == 'Left'")
        shot("s34-night-by-default-off", app)
        app.buttons["night-warmer"].tap()
        says(app, "night-temp", "label MATCHES '[0-9]+°'")
        says(app, "night-status", "label == 'Turned on by hand'")
        gone(any(app, "night-hint"), "the hint")
        shot("s35-night-on-by-hand", app)
        app.buttons["night-undo"].tap()
        says(app, "night-temp", "label == 'Off'")

        // the setting switched off elsewhere closes the screen it opened, and opens it again
        save(["simple_default": false])
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 15), "Tonight")
        tabsBack(app)
        save(["simple_default": true])
        XCTAssertTrue(exit.waitForExistence(timeout: 15), "the night screen again")
        // left by hand, it stays away
        exit.tap()
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 10), "Tonight")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(exit.exists)
        // and one opened by hand is not closed by the setting
        save(["simple_default": false])
        app.buttons["night-screen-button"].tap()
        XCTAssertTrue(exit.waitForExistence(timeout: 10))
        save(["simple_default": true])
        save(["simple_default": false])
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(exit.exists, "opened by hand, closed by hand")
        exit.tap()
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 10), "Tonight")
    }

    // MARK: When the network is bad

    func testAwayIsSaidOnceTheServerHasTakenIt() throws {
        jump("21:45", left: false, right: false)
        let (app, relay) = try simpleThroughRelay()
        says(app, "simple-temp", "label == '68°'")
        let away = "POST \(Self.me)/away"
        relay.rule = { $0 == away ? .hold : .pass }
        tap(app.buttons["simple-away"], in: app)
        until("it is on its way") { relay.count(away) == 1 }
        XCTAssertFalse(any(app, "toast").waitForExistence(timeout: 2), "nobody knows yet whether it arrives")
        relay.rule = { $0 == away ? .drop : .pass }
        relay.release(cut: true)
        toast(app, "label == \"Couldn't do that: can't reach your server right now\"")
        XCTAssertNotEqual(night("p1")["state"] as? String, "away")
        says(app, "simple-temp", "label == '68°'")
        relay.rule = { _ in .pass }
        tap(app.buttons["simple-away"], in: app)
        toast(app, "label == \"You're marked away. Your side stays off until you're back.\"")
        says(app, "simple-temp", "label == 'Away'")
    }

    func testQuickTapsOnASideThatIsOffAllCount() throws {
        jump("14:00", left: false, right: false)
        Bed.post("\(Self.me)/adjust", ["temp_c": 20.0, "until": "next_phase"])
        until("20 °C") { abs((self.leftAt() ?? 0) - 20) < 0.05 }
        Bed.post("\(Self.me)/adjust/clear")
        until("off again") { (self.side("p1")["bed"] as? [String: Any])?["on"] as? Bool == false }
        let step = 5.0 / 9, adjust = "POST \(Self.me)/adjust"
        let (app, relay) = try simpleThroughRelay()
        says(app, "simple-temp", "label == 'Off'")

        /// Two taps, the second while the first is still on its way, and what the bed made of them.
        func twice(_ id: String, _ what: String) throws {
            Thread.sleep(forTimeInterval: 2)                               // the app has heard where the bed was left
            let from = try XCTUnwrap(leftAt()), before = relay.count(adjust)
            relay.rule = { $0 == adjust ? .hold : .pass }
            app.buttons[id].tap()
            until("the first is on its way") { relay.count(adjust) > before }
            app.buttons[id].tap()
            relay.rule = { _ in .pass }
            relay.release()
            until("two steps up, \(what)", within: 15) { abs((self.asked() ?? 0) - from - 2 * step) < 0.05 }
            until("the bed there too") { abs((self.leftAt() ?? 0) - from - 2 * step) < 0.05 }
        }
        /// A tap that gets no answer, then another one: only the second counts.
        func lostThenOne(_ id: String, _ what: String) throws {
            Thread.sleep(forTimeInterval: 2)
            let from = try XCTUnwrap(leftAt())
            relay.rule = { $0 == adjust ? .drop : .pass }
            app.buttons[id].tap()
            toast(app, "label == \"Couldn't do that: can't reach your server right now\"")
            XCTAssertNil(asked())
            relay.rule = { _ in .pass }
            app.buttons[id].tap()
            until("on", within: 15) { self.asked() != nil }
            XCTAssertEqual(asked() ?? 0, from + step, accuracy: 0.05, "one step, \(what)")
            until("the bed there too") { abs((self.leftAt() ?? 0) - from - step) < 0.05 }
        }
        try twice("simple-warmer", "on Home")
        waitFor(app.buttons["simple-power"], "label == 'Turn off'")
        app.buttons["simple-power"].tap()
        says(app, "simple-temp", "label == 'Off'")
        try lostThenOne("simple-warmer", "on Home")

        // the night screen has the same two buttons
        save(["app_mode": "full", "simple_default": true])
        XCTAssertTrue(app.buttons["night-exit"].waitForExistence(timeout: 20), "the night screen")
        Bed.post("\(Self.me)/adjust/clear")
        says(app, "night-temp", "label == 'Off'")
        try twice("night-warmer", "on the night screen")
        says(app, "night-temp", "label != 'Off'")
        Bed.post("\(Self.me)/adjust/clear")
        says(app, "night-temp", "label == 'Off'")
        try lostThenOne("night-warmer", "on the night screen")
    }

    /// Where the left side was last set to, on or off, in °C.
    private func leftAt() -> Double? { (side("p1")["bed"] as? [String: Any])?["setpoint_c"] as? Double }
    /// The temperature the left side was turned on at by hand.
    private func asked() -> Double? { (night("p1")["override"] as? [String: Any])?["temp_c"] as? Double }

    func testTheControlsWaitWhileTheConnectionIsLost() throws {
        jump("14:00", left: false, right: false)
        let (app, relay) = try simpleThroughRelay()
        let warmer = app.buttons["simple-warmer"]
        XCTAssertTrue(warmer.waitForExistence(timeout: 10))
        XCTAssertTrue(warmer.isEnabled, "not off while the app starts")
        says(app, "simple-line", "label == 'Starts at 9:30 PM'")
        until("the live connection") { relay.count("GET /api/live") > 0 }
        Thread.sleep(forTimeInterval: 2)

        // a short break: back before anyone needs to know
        let before = relay.count("GET /api/live"), broken = Date()
        relay.cut()
        while Date().timeIntervalSince(broken) < 4 {
            let on = warmer.isEnabled
            if Date().timeIntervalSince(broken) < 4.5 { XCTAssertTrue(on, "a short break changes nothing") }
        }
        until("connected again") { relay.count("GET /api/live") > before }
        Thread.sleep(forTimeInterval: 2)

        // gone for longer
        func lost() {
            relay.rule = { _ in .drop }
            relay.cut()
            says(app, "banner", "label BEGINSWITH 'Lost the connection.'")
        }
        lost()
        let home = ["simple-hot-flash", "simple-cold-flash", "simple-warmer", "simple-cooler", "simple-power"]
        for id in home { waitFor(app.buttons[id], "isEnabled == false") }
        says(app, "simple-line", "label BEGINSWITH 'Last updated 2:0'")
        shot("s54-home-lost", app)
        relay.rule = { _ in .pass }
        for id in home { waitFor(app.buttons[id], "isEnabled == true", timeout: 60) }
        says(app, "simple-line", "label == 'Starts at 9:30 PM'")
        gone(any(app, "banner"), "the banner")

        // the night screen
        save(["app_mode": "full", "simple_default": true])
        XCTAssertTrue(app.buttons["night-exit"].waitForExistence(timeout: 20), "the night screen")
        XCTAssertTrue(app.buttons["night-warmer"].isEnabled)
        lost()
        let night = ["night-hot-flash", "night-cold-flash", "night-warmer", "night-cooler"]
        for id in night { waitFor(app.buttons[id], "isEnabled == false") }
        says(app, "night-status", "label BEGINSWITH 'Last updated 2:0'")
        XCTAssertFalse(any(app, "night-hint").exists, "+ and − turn nothing on now")
        XCTAssertTrue(app.buttons["night-exit"].isEnabled)
        shot("s55-night-lost", app)
        relay.rule = { _ in .pass }
        for id in night { waitFor(app.buttons[id], "isEnabled == true", timeout: 60) }
        says(app, "night-status", "label == 'Your side is off'")
    }

    // MARK: How it looks

    func testDark() {
        save(["appearance": "dark"])
        asleep(from: "22:20")
        let app = simple()
        says(app, "simple-temp", "label MATCHES '6[5-8]°'")
        shot("s36-dark-home", app)
        app.buttons["simple-hot-flash"].tap()
        says(app, "simple-line", "label BEGINSWITH 'Cooling you off · '")
        shot("s37-dark-home-flash", app)
        app.buttons["simple-flash-stop"].tap()
        XCTAssertTrue(app.buttons["simple-hot-flash"].waitForExistence(timeout: 10))
        tab("Schedule", app)
        XCTAssertTrue(app.buttons["simple-bedtime-weeknights"].waitForExistence(timeout: 15))
        shot("s38-dark-schedule", app)
        app.buttons["simple-wake-weeknights"].tap()
        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 10))
        shot("s39-dark-wheel", app)
        app.buttons["sheet-done"].tap()
        gone(app.buttons["sheet-done"], "the wheel")
        XCTAssertEqual(schedule("weeknights", "wake"), "06:30", "looked at, not changed")
        tab("Me", app)
        XCTAssertTrue(app.buttons["Dark"].isSelected)
        shot("s40-dark-me", app)

        // the night screen is as black in the dark look
        save(["app_mode": "full"])
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 15), "Tonight")
        app.buttons["night-screen-button"].tap()
        XCTAssertTrue(app.buttons["night-exit"].waitForExistence(timeout: 10))
        says(app, "night-status", "label BEGINSWITH 'Easing back to ' OR label == 'Fall asleep'")
        shot("s41-dark-night-screen", app)
        save(["simple_red": true])
        waitFor(any(app, "night-screen-title"), "value == 'Red tint'")
        shot("s42-dark-night-red", app)
        app.buttons["night-exit"].tap()
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 10), "Tonight")
        shot("s43-dark-tonight-again", app)
    }

    func testVeryLargeText() {
        jump("14:00", left: false, right: false)
        let app = simple(Self.large)
        says(app, "simple-temp", "label == 'Off'")
        says(app, "simple-line", "label == 'Starts at 9:30 PM'")
        shot("s44-large-home", app)
        // everything is still there to tap, further down
        tap(app.buttons["simple-hot-flash"], in: app)
        says(app, "simple-line", "label BEGINSWITH 'Cooling you off · '")
        shot("s45-large-home-flash", app)
        tap(app.buttons["simple-flash-stop"], in: app)
        XCTAssertTrue(app.buttons["simple-hot-flash"].waitForExistence(timeout: 10))
        tap(app.buttons["simple-power"], in: app)
        waitFor(app.buttons["simple-power"], "label == 'Turn off'")
        shot("s46-large-home-controls", app)
        tap(app.buttons["simple-power"], in: app)
        waitFor(app.buttons["simple-power"], "label == 'Turn on now'")

        tab("Schedule", app)
        XCTAssertTrue(app.buttons["simple-bedtime-weeknights"].waitForExistence(timeout: 15))
        shot("s47-large-schedule", app)
        tap(app.buttons["simple-cooler-weeknights"], in: app)
        says(app, "simple-coolest-weeknights", "label == 'Coolest part of the night 62°'")
        says(app, "simple-status-weeknights", "label == 'Saved'")
        shot("s48-large-schedule-changed", app)
        until("on the server") { abs(self.phase("weeknights", "deep") - 16.67) < 0.02 }

        tab("Me", app)
        XCTAssertTrue(app.textFields["simple-name-field"].waitForExistence(timeout: 10))
        shot("s49-large-me", app)
        reveal(app.buttons["°C"], in: app)
        shot("s50-large-me-lower", app)
        reveal(app.buttons["simple-full-app"], in: app)
        shot("s51-large-me-end", app)

        // the night screen: everything under each other, scrolling
        save(["app_mode": "full", "simple_default": true])
        let exit = app.buttons["night-exit"]
        XCTAssertTrue(exit.waitForExistence(timeout: 15), "the night screen")
        says(app, "night-status", "label == 'Your side is off'")
        shot("s52-large-night", app)
        tap(app.buttons["night-hot-flash"], in: app)
        says(app, "night-status", "label BEGINSWITH 'Hot flash · '")
        tap(app.buttons["night-flash-stop"], in: app)
        XCTAssertTrue(app.buttons["night-hot-flash"].waitForExistence(timeout: 10))
        reveal(exit, in: app)
        shot("s53-large-night-end", app)
        exit.tap()
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 10), "Tonight")
    }
}
