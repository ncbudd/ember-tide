import Network
import XCTest

/// The Settings tab, driven in the simulator against the server's simulated bed: what its rows say, every control on
/// every page, the search, links to one setting, and that a change is saved once, whole, or honestly not at all.
/// This phone is "Left" (p1); the partner is "Right" (p2).
final class SettingsTests: XCTestCase {
    /// The app on this simulator has already been pointed at the test server by an earlier test here.
    private static var connected = false
    /// Both people as they were before the first test here.
    private static var before: [[String: Any]] = []
    /// This phone's person's rhythms: the server changes their nights, and their names, with the work days.
    private static var rhythms: [[String: Any]] = []
    private var relay: SettingsRelay?
    /// Undone at the end of a test on the server that asks for a sign-in.
    private var undo: [() -> Void] = []

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        if Self.before.isEmpty {
            Self.before = Self.people()
            Self.rhythms = Bed.get("/api/people/p1/rhythms") as? [[String: Any]] ?? []
        }
        clean()
    }

    override func tearDown() {
        relay?.stop()
        relay = nil
        undo.reversed().forEach { $0() }
        undo = []
        clean()
        if (testRun?.failureCount ?? 0) > 0 { Self.connected = false }     // the next one starts from the first screen
        super.tearDown()
    }

    private func clean() {
        for p in Self.before {
            guard let id = p["id"] as? String, let settings = p["settings"] as? [String: Any] else { continue }
            _ = Bed.patch("/api/people/\(id)/settings", settings)
            Bed.put("/api/people/\(id)/profile", ["name": p["name"] ?? "", "persona": p["persona"] ?? "neutral"])
        }
        for r in Self.rhythms { Bed.put("/api/people/p1/rhythms/\(r["id"] as? String ?? "")", r) }
    }

    // MARK: The server

    private static func people() -> [[String: Any]] {
        (Bed.get("/api/snapshot") as? [String: Any])?["people"] as? [[String: Any]] ?? []
    }
    private func person(_ id: String = "p1") -> [String: Any] { Self.people().first { $0["id"] as? String == id } ?? [:] }
    private func setting(_ key: String) -> Any? { (person()["settings"] as? [String: Any])?[key] }
    private func group(_ key: String) -> [String: Any] { setting(key) as? [String: Any] ?? [:] }
    private func number(_ key: String, _ name: String) -> Double? { group(key)[name] as? Double }
    /// Whether the server has all of these, in this person's settings or in one group of them.
    private func has(_ values: [String: Any], in name: String? = nil) -> Bool {
        let all = name.map { group($0) } ?? (person()["settings"] as? [String: Any] ?? [:])
        for (key, value) in values {
            guard let there = all[key] as? NSObject, let wanted = value as? NSObject, there.isEqual(wanted) else { return false }
        }
        return true
    }
    private func save(_ settings: [String: Any]) { _ = Bed.patch("/api/people/p1/settings", settings) }
    /// Change part of a group of settings, keeping the rest of it (the server replaces a group whole).
    private func save(_ key: String, _ part: [String: Any]) { save([key: group(key).merging(part) { _, new in new }]) }

    private func until(_ what: String, within: TimeInterval = 20, _ ready: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(within)
        while Date() < end {
            if ready() { return }
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTFail("never happened: \(what)", file: file, line: line)
    }

    // MARK: Driving the app

    /// The app on the Settings tab. Only the first test here types the server's address.
    private func open(_ arguments: [String] = [], file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        if !Self.connected {
            let first = freshApp()
            connect(first, file: file, line: line)
            first.terminate()
            Self.connected = true
        }
        let app = XCUIApplication()
        app.launchArguments += arguments
        app.launch()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 30), "Tonight", file: file, line: line)
        settingsTab(app, file: file, line: line)
        return app
    }

    private func settingsTab(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        // (after a sign-in the question about the password may still be on its way out and take the tap)
        press(app.tabBars.buttons["Settings"], app, "settings-tab") { app.buttons["settings-you"].waitForExistence(timeout: 15) }
    }
    /// iOS offers to keep a password that was just typed; its question takes the next tap.
    private func noThanks() {
        for app in [XCUIApplication(bundleIdentifier: "com.apple.springboard"), XCUIApplication()] {
            let later = app.buttons["Not Now"].firstMatch
            if later.waitForExistence(timeout: 4) {
                later.tap()
                _ = later.waitForNonExistence(timeout: 5)
                return
            }
        }
    }

    /// The app with this test between it and the server.
    private func openThroughRelay(_ rule: @escaping (String) -> SettingsRelay.Way = { _ in .pass }, file: StaticString = #filePath,
                                  line: UInt = #line) throws -> (XCUIApplication, SettingsRelay) {
        let relay = try SettingsRelay(to: TestServer.address)
        relay.rule = rule
        self.relay = relay
        Self.connected = false
        let app = freshApp()
        typeServer(app, "http://127.0.0.1:\(relay.port)", file: file, line: line)
        let who = app.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone", file: file, line: line)
        who.tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 20), "Tonight", file: file, line: line)
        settingsTab(app, file: file, line: line)
        return (app, relay)
    }

    private var screenHeight: CGFloat?          // asked once: every question to the app takes its time
    private var tabsTop: CGFloat?
    private var typed = false                   // there may be a keyboard over the page

    /// Bring something on the screen, clear of the tabs that float over its lower edge.
    private func reveal(_ e: XCUIElement, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForExistence(timeout: 10), "\(e) exists", file: file, line: line)
        let screen = screenHeight ?? app.frame.height
        screenHeight = screen
        let bar = app.tabBars.firstMatch
        let tabs = bar.exists ? tabsTop ?? bar.frame.minY : screen
        if tabs > screen * 0.8, tabs < screen { tabsTop = tabs }
        let keys = typed && app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY - 60 : screen      // with its bar of suggestions
        let low = min(tabs - 70, keys)          // and of a message above the tabs
        let high: CGFloat = 110
        var last: CGRect?
        for _ in 0..<24 {
            let f = still(e)
            let over = f.maxY > low ? f.maxY - low + 30 : f.minY < high && f.height < low - high ? f.minY - high - 30 : 0
            if over == 0 { return }
            if let last, abs(last.minY - f.minY) < 2, f.maxY <= min(tabs, keys), f.minY > 60 {
                // the page ends here: what is last on it stays clear of the tabs, but not of a message
                _ = app.staticTexts["toast"].waitForNonExistence(timeout: 6)
                return
            }
            last = f
            drag(app, by: -max(-0.4, min(0.4, over / screen)))
        }
        XCTFail("could not scroll to \(e)", file: file, line: line)
    }
    /// Where something is once it has stopped moving.
    private func still(_ e: XCUIElement) -> CGRect {
        var last = e.frame
        for _ in 0..<25 {
            Thread.sleep(forTimeInterval: 0.12)
            let now = e.frame
            if now == last { return now }
            last = now
        }
        return last
    }
    /// A slow drag along the right edge, where nothing is hit by it.
    private func drag(_ app: XCUIApplication, by part: CGFloat) {
        let part = abs(part) < 0.05 ? (part < 0 ? -0.05 : 0.05) : part
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5 + part)),
                   withVelocity: .default, thenHoldForDuration: 0.1)
    }

    private func tap(_ id: String, _ app: XCUIApplication, times: Int = 1, file: StaticString = #filePath, line: UInt = #line) {
        let b = app.buttons[id].firstMatch
        reveal(b, app, file: file, line: line)
        for i in 0..<times {
            if i > 0 { settle(b) }              // the row may move as what the tap before changed is drawn
            b.tap()
        }
    }
    /// The switch itself is at the right end of its row.
    private func flip(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let s = app.switches["set-\(id)"].firstMatch
        reveal(s, app, file: file, line: line)
        let was = s.value as? String
        s.coordinate(withNormalizedOffset: CGVector(dx: s.frame.width < 100 ? 0.5 : 0.93, dy: 0.5)).tap()
        waitFor(s, "value != '\(was ?? "")'", file: file, line: line)
    }
    /// One of a menu's choices.
    private func pick(_ id: String, _ choice: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tap("set-\(id)", app, file: file, line: line)
        let item = app.buttons[choice].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "\(choice) in the menu", file: file, line: line)
        settle(item)
        press(item, app, id) { item.waitForNonExistence(timeout: 5) }
        // Right after that the page under the menu is nowhere for a moment (its frames are at infinity), and only asking
        // whether something there can be tapped would end the test.
        let row = app.buttons["set-\(id)"].firstMatch
        for _ in 0..<40 {
            if row.exists, case let f = row.frame, f.width > 0, f.minX.isFinite, f.minY.isFinite { return }
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTFail("the page is back after the menu", file: file, line: line)
    }
    private func reads(_ id: String, _ label: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let e = app.descendants(matching: .any).matching(identifier: id).firstMatch
        let same = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: e)      // it may have quotes in it
        let there = XCTWaiter().wait(for: [same], timeout: 15) == .completed
        XCTAssertTrue(there, "\(id) reads \(label), not \(e.exists ? e.label : "there at all")", file: file, line: line)
    }
    private func chosen(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(app.buttons[id].firstMatch, "isSelected == true", file: file, line: line)
    }
    private func fold(_ id: String, _ app: XCUIApplication, open: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        let b = app.buttons["fold-\(id)"].firstMatch
        reveal(b, app, file: file, line: line)
        let now = NSPredicate(format: "value == %@", open ? "open" : "closed")
        if (b.value as? String == "open") != open {
            press(b, app, id) { XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: now, object: b)], timeout: 5) == .completed }
        }
        waitFor(b, "value == '\(open ? "open" : "closed")'", file: file, line: line)
    }
    /// Tap, and once more when nothing came of it. A second tap is never silent: it leaves a picture called
    /// "set-lost-tap-…", because a tap the app loses is worth knowing about.
    private func press(_ e: XCUIElement, _ app: XCUIApplication, _ id: String, _ worked: () -> Bool) {
        e.tap()
        if worked() { return }
        shot("set-lost-tap-\(id)", app)
        e.tap()
        XCTAssertTrue(worked(), "a second tap for \(id)")
    }
    /// Turn a wheel to a value and wait until it stands still there.
    private func turn(_ wheel: XCUIElement, to value: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<4 {
            wheel.adjust(toPickerWheelValue: value)
            Thread.sleep(forTimeInterval: 1)
            if (wheel.value as? String ?? "").split(separator: " ").first.map(String.init) == value { return }
        }
        XCTFail("the wheel stands at \(wheel.value ?? ""), not at \(value)", file: file, line: line)
    }
    /// Turn the minutes with a finger, wait until the wheel stands still, and say what it shows ("6:42").
    private func spin(_ app: XCUIApplication) -> String {
        let wheels = app.pickerWheels
        XCTAssertTrue(wheels.firstMatch.waitForExistence(timeout: 10))
        wheels.element(boundBy: 1).swipeUp()
        func now() -> String {
            let parts = [0, 1].map { ((wheels.element(boundBy: $0).value as? String) ?? "").split(separator: " ").first.map(String.init) ?? "" }
            return "\(parts[0]):\(parts[1].count == 1 ? "0" : "")\(parts[1])"
        }
        var last = ""
        for _ in 0..<15 {
            Thread.sleep(forTimeInterval: 1)
            let shown = now()
            if shown == last { break }
            last = shown
        }
        return last
    }
    private func toast(_ text: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(app.staticTexts["toast"].firstMatch, "label == \"\(text)\"", file: file, line: line)
    }

    /// Open one section's page from the first screen.
    private func page(_ id: String, _ title: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tap("settings-\(id)", app, file: file, line: line)
        onPage(title, app, file: file, line: line)
    }
    private func onPage(_ title: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "the page \(title)", file: file, line: line)
    }
    private func back(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10), "back on the first screen", file: file, line: line)
        settle(app.buttons["settings-you"])
    }
    private func row(_ id: String, says text: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(app.buttons["settings-\(id)"].firstMatch, "label CONTAINS \"\(text)\"", file: file, line: line)
    }
    private func find(_ words: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields["settings-search"]
        reveal(field, app, file: file, line: line)
        if app.buttons["settings-search-clear"].exists { app.buttons["settings-search-clear"].tap() } else { field.tap() }
        typed = true
        field.typeText(words)
    }
    /// Nothing sticks out past the sides of the screen.
    private func fits(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let wide = app.frame.width
        for e in app.buttons.allElementsBoundByIndex + app.switches.allElementsBoundByIndex where e.exists && e.frame.width > 0 {
            XCTAssertTrue(e.frame.minX >= -1 && e.frame.maxX <= wide + 1, "\(e.identifier) \(e.label) \(e.frame)", file: file, line: line)
        }
    }

    // MARK: The first screen

    func testEverySectionInOrderWithWhereItStands() {
        let app = open()
        reads("settings-for", "For Left · left side", app)
        shot("set-01-top", app)
        let expected = ["you", "side", "week", "units", "flash", "autopilot", "sleepdata", "rhythm", "notify-device", "notify", "notify-where",
                        "watch", "sensors", "sharing", "pets", "layout", "guest", "hub", "care", "people", "connections",
                        "appearance", "tonight", "account", "updates", "setup", "shortcuts"]
        XCTAssertTrue(app.buttons["settings-care"].waitForExistence(timeout: 10))
        let ids = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'settings-'")).allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(ids, expected.map { "settings-\($0)" })
        for (id, text) in [("you", "Left · teal"), ("side", "Left side"), ("week", "Monday to Friday"), ("units", "°F · lb · auto clock"),
                           ("flash", "Hot 55° · Cold 86° · 15 min"), ("autopilot", "Suggests only"), ("sleepdata", "Watch or ring counts more"),
                           ("notify-device", "Off"), ("notify", "All on · quiet while you sleep"), ("notify-where", "The app, ntfy, Home Assistant…"),
                           ("sensors", "Radar, scales, room sensors"), ("sharing", "Shares flashes"), ("pets", "None"), ("layout", "A side each"),
                           ("guest", "Off"), ("hub", "All good"), ("people", "Sign-in is off"), ("connections", "Home Assistant, dials, AI, export"),
                           ("appearance", "Automatic"), ("tonight", "Opens on Left"), ("account", "Sign-in is off")] {
            row(id, says: text, app)
        }
        XCTAssertTrue(app.buttons["settings-rhythm"].label.contains(" – "), app.buttons["settings-rhythm"].label)
        reveal(app.buttons["settings-watch"], app)
        shot("set-02-middle", app)
        reveal(app.buttons["settings-people"], app)
        shot("set-03-home", app)
        reveal(app.buttons["change-server"], app)
        XCTAssertEqual(app.staticTexts["settings-server"].label, "Server: \(TestServer.address)")
        shot("set-04-end", app)

        // the nightly plan has its own tab
        tap("settings-rhythm", app)
        waitFor(app.tabBars.buttons["Rhythm"], "isSelected == true")
    }

    func testThisPhoneAndTheLinksToStudio() {
        let app = open()
        page("notify-device", "On this phone", app)
        XCTAssertTrue(app.buttons["push-on"].waitForExistence(timeout: 5))         // the rest of it: NotificationsTests
        back(app)
        page("connections", "Connections", app)
        for id in ["studio-integrations", "studio-ai", "studio-mcp", "studio-data", "learn-more"] {
            XCTAssertTrue(app.descendants(matching: .any)[id].firstMatch.exists, id)
        }
        shot("set-05-connections", app)
        back(app)
        page("updates", "App version", app)
        XCTAssertTrue(app.staticTexts["version-number"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["version-number"].label.isEmpty)
        back(app)
        // (not opened: that would leave the app for the browser)
        reveal(app.descendants(matching: .any)["privacy"].firstMatch, app)
        shot("set-06-this-phone", app)
    }

    // MARK: You

    func testAboutYou() {
        let app = open()
        page("you", "About you", app)
        XCTAssertTrue(app.buttons["color-teal"].isSelected)
        shot("set-10-you", app)
        let name = app.textFields["set-name"]
        name.tap()
        typed = true
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "Robin\n")
        until("the name on the server") { self.person()["name"] as? String == "Robin" }
        toast("Saved", app)

        tap("persona-ember", app)
        chosen("persona-ember", app)
        until("how they sleep") { self.person()["persona"] as? String == "ember" }

        tap("color-blue", app)
        chosen("color-blue", app)
        until("the colour") { self.setting("color") as? String == "blue" }
        XCTAssertFalse(app.staticTexts["color-same"].exists)
        tap("color-orange", app)                                           // the right side's own colour
        reads("color-same", "Same as Right's. Fine, but a different one makes the chart easier to read.", app)
        shot("set-11-you-changed", app)
        back(app)
        reads("settings-for", "For Robin · left side", app)
        row("you", says: "Robin · orange", app)

        // this phone is the other person's
        page("you", "About you", app)
        pick("phone-owner", "Right", app)
        waitFor(app.textFields["set-name"], "value == 'Right'")
        XCTAssertEqual(person()["name"] as? String, "Robin", "changing whose phone it is changes no name")
        back(app)
        reads("settings-for", "For Right · right side", app)
        page("you", "About you", app)
        pick("phone-owner", "Robin", app)
        waitFor(app.textFields["set-name"], "value == 'Robin'")
    }

    func testWorkDaysAndTheRhythmsThatFollowThem() {
        func nights(_ id: String) -> [Int] {
            let all = Bed.get("/api/people/p1/rhythms") as? [[String: Any]]
            return all?.first { $0["id"] as? String == id }?["days"] as? [Int] ?? []
        }
        let app = open()
        app.tabBars.buttons["Rhythm"].tap()                                // it has read the rhythms before the work days change
        XCTAssertTrue(app.staticTexts["rhythm-nights"].waitForExistence(timeout: 15))
        settingsTab(app)
        page("week", "Work days", app)
        shot("set-12-week", app)
        tap("workday-4", app)
        until("Friday is off") { self.setting("work_days") as? [Int] == [0, 1, 2, 3] }
        until("the rhythms follow") { nights("weeknights") == [0, 1, 2, 6] }
        tap("week-rhythm", app)
        waitFor(app.tabBars.buttons["Rhythm"], "isSelected == true")
        tap("Work nights", app)                                            // no longer "Weeknights"
        waitFor(app.staticTexts["rhythm-nights"], "label CONTAINS 'Sun–Wed nights'")
        settingsTab2(app)
        tap("No fixed work days", app)
        until("none") { self.setting("work_days") as? [Int] == [] }
        back(app)
        row("week", says: "No work days", app)
    }
    /// The Settings tab as it was left, on one of its pages.
    private func settingsTab2(_ app: XCUIApplication) {
        app.tabBars.buttons["Settings"].tap()
        onPage("Work days", app)
    }

    func testUnitsAndLanguage() {
        let app = open()
        page("units", "Units and language", app)
        chosen("units-F", app)
        chosen("weights-lb", app)
        shot("set-13-units", app)
        tap("units-C", app)
        chosen("units-C", app)
        chosen("weights-kg", app)                                          // follows the temperature units until one is picked
        until("Celsius") { self.setting("units") as? String == "C" }
        tap("weights-lb", app)
        until("pounds") { self.setting("weight_units") as? String == "lb" }
        tap("clock-24", app)
        until("24 hours") { self.setting("clock") as? String == "24" }
        pick("language", "Deutsch", app)
        until("the language") { self.setting("language") as? String == "de" }
        shot("set-14-units-changed", app)
        back(app)
        row("units", says: "°C · lb · 24 h", app)
        row("flash", says: "Hot 12.8° · Cold 30° · 15 min", app)
        let plan = app.buttons["settings-rhythm"].label                    // another bedtime on Fridays and Saturdays
        XCTAssertNotNil(plan.range(of: #"2[23]:\d\d – 0\d:\d\d"#, options: .regularExpression), plan)
    }

    // MARK: Your nights

    func testFlashes() {
        let app = open()
        page("flash", "Hot and cold flashes", app)
        reads("hot-to-value", "55°", app)
        shot("set-20-flash", app)
        tap("hot-to-more", app, times: 3)
        reads("hot-to-value", "58°", app)
        until("58 degrees") { self.number("hot_flash", "target_c").map { Int(($0 * 9 / 5 + 32).rounded()) } == 58 }
        tap("hot-ease-less", app, times: 5)
        reads("hot-ease-value", "at once", app)
        XCTAssertFalse(app.buttons["hot-ease-less"].isEnabled)
        tap("hot-extra-more", app)
        tap("hot-lasts-more", app)
        until("all of it") {
            self.has(["ease_min": 0, "extend_min": 6, "duration_min": 20], in: "hot_flash")
        }
        XCTAssertEqual(number("hot_flash", "max_total_min"), 60)
        XCTAssertEqual(number("cold_flash", "target_c"), 30, "the other flash is as it was")

        // by how much, instead of to what
        tap("cold-goes-by", app)
        chosen("cold-goes-by", app)
        reads("cold-by-value", "10°", app)
        tap("cold-by-less", app)
        reads("cold-by-value", "9°", app)
        until("warmer by 9") { self.group("cold_flash")["relative"] as? Bool == true && (self.number("cold_flash", "delta_c") ?? 0) == 5 }
        tap("cold-longest-less", app, times: 3)
        reads("cold-longest-value", "15 min", app)
        XCTAssertFalse(app.buttons["cold-longest-less"].isEnabled, "never shorter than one flash")
        tap("cold-lasts-more", app)
        reads("cold-longest-value", "20 min", app)                         // and it grows with it
        until("both") { self.number("cold_flash", "duration_min") == 20 && self.number("cold_flash", "max_total_min") == 20 }
        shot("set-21-flash-cold", app)
        back(app)
        row("flash", says: "Hot 58° · Cold 9° warmer · 20 min", app)
    }

    func testAutopilot() {
        // what this app doesn't show must survive its changes
        save("autopilot", ["trust": ["bed": 0.5, "wearable": 1.0, "room": 0.25], "sensitivity": "high"])
        let app = open()
        page("autopilot", "Autopilot", app)
        chosen("autopilot-suggest", app)
        reads("autopilot-means", "Recommended. Ideas show up each morning; nothing changes overnight.", app)
        shot("set-22-autopilot", app)
        tap("autopilot-act", app)
        reads("autopilot-means", "Makes small changes overnight within the limits below, and tells you about them in the morning.", app)
        tap("suggestions-weekly", app)
        tap("suggest-day-2", app)
        reads("suggestions-when", "Saved up and shown once a week, on Wednesday.", app)
        until("the mode and the day") {
            self.has(["mode": "act", "suggest_cadence": "weekly", "suggest_weekday": 2], in: "autopilot")
        }
        fold("settings.autopilot.limits", app)
        reads("max-change-value", "±3°", app)
        tap("max-change-more", app)
        reads("max-change-value", "±4°", app)
        tap("floor-more", app, times: 6)
        XCTAssertTrue(app.staticTexts["floor-note"].waitForExistence(timeout: 5), "the rhythm goes below that")
        shot("set-23-autopilot-limits", app)
        tap("max-actions-less", app)
        tap("min-gap-more", app)
        tap("respect-manual-more", app)
        tap("quiet-wake-less", app)
        flip("phase-wake", app)
        until("every limit") {
            self.has(["max_actions": 3, "min_gap_min": 25, "respect_manual_min": 45, "quiet_before_wake_min": 30], in: "autopilot")
                && Set(self.group("autopilot")["phases"] as? [String] ?? []) == ["fall_asleep", "deep", "late", "wake"]
        }
        shot("set-24-autopilot-parts", app)
        tap("ap-phases-recommended", app)
        until("back to recommended") { Set(self.group("autopilot")["phases"] as? [String] ?? []) == ["fall_asleep", "deep", "late"] }
        let trust = group("autopilot")["trust"] as? [String: Double]
        XCTAssertEqual(trust, ["bed": 0.5, "wearable": 1.0, "room": 0.25])
        XCTAssertEqual(group("autopilot")["sensitivity"] as? String, "high")

        // starting over asks first
        tap("recalibrate", app)
        XCTAssertTrue(app.staticTexts["Start Autopilot over for Left?"].waitForExistence(timeout: 5))
        reveal(app.buttons["recalibrate-cancel"], app)
        shot("set-25-start-over", app)
        app.buttons["recalibrate-cancel"].tap()
        tap("recalibrate", app)
        tap("recalibrate-yes", app)
        toast("Starting over", app)
        let skip = app.buttons["learning-skip"]
        tap("learning-skip", app)
        XCTAssertTrue(skip.waitForNonExistence(timeout: 15), "nothing left to wait for")
        until("learning skipped") { self.group("autopilot")["learn_skip"] as? Bool == true }
        tap("autopilot-off", app)
        reads("autopilot-means", "Never changes or suggests anything.", app)
        XCTAssertFalse(app.buttons["fold-settings.autopilot.limits"].exists)
        back(app)
        waitFor(app.buttons["settings-autopilot"], "label ENDSWITH 'Off'")
    }

    func testNightsThatDidNotCount() throws {
        let learning = #"{"learning":{"need":7,"have":3,"done":false,"skipped":false,"paused":true,"left_out":[{"date":"2026-11-04","why":"away"},{"date":"2026-11-02","why":"no data from the bed"}]}}"#
        let (app, _) = try openThroughRelay { $0 == "GET /api/people/p1/autopilot" ? .answer(learning) : .pass }
        row("autopilot", says: "Suggests only · learning 3 of 7 (paused, away)", app)
        page("autopilot", "Autopilot", app)
        XCTAssertTrue(app.staticTexts["3 of 7 nights so far. Start now to skip the wait."].waitForExistence(timeout: 5))
        reads("learning-left-out", "Nights that didn't count:, Wed, Nov 4 · away, Mon, Nov 2 · no data from the bed", app)
        shot("set-26-learning", app)
    }

    func testSleepData() {
        let app = open()
        page("sleepdata", "Sleep data", app)
        chosen("trust-wearable", app)
        shot("set-27-sleepdata", app)
        tap("trust-bed", app)
        reads("trust-why", "If your watch is often loose or off at night.", app)
        flip("alarm", app)
        flip("calendar-wake", app)
        flip("bed-stage-estimate", app)
        flip("pet-questions-notify", app)
        flip("pet-questions", app)
        XCTAssertTrue(app.switches["set-pet-questions-notify"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.switches["set-end-maker-session"].exists, "only for a bed connected through that account")
        until("all of it") {
            self.has(["trust_more": "bed"], in: "autopilot") && self.has(["pet_question": false], in: "notify")
                && self.has(["wake_with_alarm": false, "wake_with_calendar": false, "bed_stage_estimate": false, "pet_questions": false])
        }
        fold("settings.sleepdata.timings", app, open: false)
        XCTAssertTrue(app.buttons["fold-settings.sleepdata.timings"].label.contains("Recommended: 3 min each"))
        fold("settings.sleepdata.timings", app)
        pick("in-bed-after", "At once", app)
        pick("up-after", "5 min", app)
        pick("lie-in-up", "20 min", app)
        until("the timings") {
            self.has(["in_bed_after_min": 0, "up_after_min": 5, "lie_in_up_min": 20])
        }
        reveal(app.buttons["timings-recommended"], app)
        shot("set-28-timings", app)
        tap("timings-recommended", app)
        until("nobody's own times") {
            self.has(["in_bed_after_min": NSNull(), "up_after_min": NSNull(), "lie_in_up_min": NSNull()])
        }
        back(app)
        row("sleepdata", says: "The bed counts more", app)
    }

    // MARK: Notifications

    func testNotifications() {
        let app = open()
        page("notify", "What to tell you", app)
        shot("set-30-notify", app)
        flip("quiet-hours", app)
        flip("notify-reminders", app)                                      // five kinds at once
        reads("notify-off", "6 turned off. Recommended: all on.", app)
        until("the group") {
            self.has(["quiet_hours": false, "away_precool": false, "empty_side": false, "left_on": false, "not_started": false,
                      "pet_question": false, "morning": true], in: "notify")
        }
        fold("settings.notify.each", app)
        flip("notify-left-on", app)
        waitFor(app.switches["set-notify-reminders"], "label CONTAINS '1 of 5 on'")
        shot("set-31-notify-each", app)
        flip("notify-storage", app)
        until("one by one") { self.group("notify")["left_on"] as? Bool == true && self.group("notify")["storage"] as? Bool == false }
        back(app)
        row("notify", says: "13 of 18 on · not quiet at night", app)
        page("notify", "What to tell you", app)
        tap("notify-all-on", app)
        until("all on") { self.group("notify").values.allSatisfy { $0 as? Bool == true } }
        XCTAssertTrue(app.buttons["notify-all-on"].waitForNonExistence(timeout: 10))

        // how it says things
        let sample = app.staticTexts["tone-sample"].firstMatch
        reveal(sample, app)
        let calm = sample.label
        XCTAssertGreaterThan(calm.count, 5)
        tap("tone-cheeky", app)
        reads("tone-how", "Playful teasing; alerts stay plain. For example:", app)
        waitFor(sample, "label != \"\(calm)\"")
        until("the tone") { self.setting("tone") as? String == "cheeky" }
        shot("set-32-tone", app)
    }

    // MARK: Home, phone, app

    func testSharing() {
        let app = open()
        page("sharing", "Sharing with your partner", app)
        XCTAssertTrue(app.switches["set-partner-flash"].label.hasPrefix("Right can start a hot or cold flash on your side"))
        flip("partner-flash", app)
        flip("partner-adjust", app)
        until("both") { self.setting("partner_can_flash") as? Bool == false && self.setting("partner_can_adjust") as? Bool == true }
        shot("set-40-sharing", app)
        back(app)
        row("sharing", says: "Shares temperature", app)
    }

    func testAppearance() {
        let app = open()
        page("appearance", "Appearance", app)
        tap("theme-dark", app)
        reads("theme-means", "Always dark.", app)
        until("dark") { self.setting("appearance") as? String == "dark" }
        settle(app.buttons["theme-dark"])
        shot("set-42-dark", app)
        tap("theme-light", app)
        until("light") { self.setting("appearance") as? String == "light" }
        tap("theme-schedule", app)
        reads("set-light-from", "Light from, 7:00 AM", app)
        // what the wheel shows when it stands still is what must be saved
        for (id, title, half, hour, minute) in [("light", "Light from", "AM", 6, 30), ("dark", "Dark from", "PM", 9, 45)] {
            tap("set-\(id)-from", app)
            let wheels = app.pickerWheels
            XCTAssertTrue(wheels.firstMatch.waitForExistence(timeout: 10))
            turn(wheels.element(boundBy: 0), to: "\(hour)")
            turn(wheels.element(boundBy: 1), to: "\(minute)")
            app.buttons["sheet-done"].tap()
            reads("set-\(id)-from", "\(title), \(hour):\(minute) \(half)", app)
            let saved = String(format: "%02d:%02d", half == "PM" ? hour + 12 : hour, minute)
            until("the time") { self.setting("\(id)_from") as? String == saved }
        }
        XCTAssertEqual(setting("light_from") as? String, "06:30", "the other time stays")

        // turned with a finger, wherever it comes to rest
        tap("set-light-from", app)
        let shown = spin(app)
        shot("set-43-wheel", app)
        app.buttons["sheet-done"].tap()
        XCTAssertNotEqual(shown, "6:30", "it turned")
        reads("set-light-from", "Light from, \(shown) AM", app)
        shot("set-43-schedule", app)
        back(app)
        row("appearance", says: "By time", app)
    }

    func testTonightScreen() {
        let app = open()
        save(["simple_default": true, "simple_at_night": true])     // as on a new server (the tests keep it off, see Support)
        page("tonight", "Tonight screen", app)
        tap("open-on-partner", app)
        until("on the partner") { self.setting("default_view") as? String == "partner" }
        flip("night-screen-default", app)
        until("no longer by default") { self.setting("simple_default") as? Bool == false }
        XCTAssertTrue(app.switches["set-night-screen-default"].exists, "stays until the page is left")
        flip("night-screen-auto", app)
        flip("night-red", app)
        until("both") { self.setting("simple_at_night") as? Bool == false && self.setting("simple_red") as? Bool == true }
        shot("set-44-tonight", app)
        back(app)
        row("tonight", says: "Opens on Right", app)
        page("tonight", "Tonight screen", app)
        XCTAssertFalse(app.switches["set-night-screen-default"].exists)
        // the Simple app takes the place of the four tabs at once, as on the web: Settings, this page and its rows go
        // with them, so the switch is flipped without waiting for what it says next
        let style = app.switches["set-simple-app"].firstMatch
        reveal(style, app)
        style.coordinate(withNormalizedOffset: CGVector(dx: style.frame.width < 100 ? 0.5 : 0.93, dy: 0.5)).tap()
        until("simple") { self.setting("app_mode") as? String == "simple" }
        XCTAssertTrue(app.buttons["open-on-me"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["simple-name"].waitForExistence(timeout: 10), "the Simple app")
        XCTAssertTrue(app.tabBars.buttons["Schedule"].exists)
        XCTAssertFalse(app.tabBars.buttons["Settings"].exists)
        shot("set-44b-simple-app", app)
    }

    func testSetupAgainAndMovingIn() {
        save(["welcomed": true, "setup_steps": ["persona", "you"]])
        Bed.put("/api/people/p1/profile", ["persona": "ember"])
        let app = open()
        page("setup", "First-time setup", app)
        shot("set-45-setup", app)
        tap("setup-move-in", app)
        let code = app.staticTexts["move-in-code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        XCTAssertTrue(code.label.hasPrefix("Code "), code.label)
        shot("set-46-move-in", app)
        app.buttons["move-in-close"].tap()
        XCTAssertTrue(code.waitForNonExistence(timeout: 5))

        // the welcome, at once and with every question, starting on the answers so far
        tap("setup-again", app)
        reads("welcome-title", "Hi there", app)
        until("not welcomed yet") { self.setting("welcomed") as? Bool == false && (self.setting("setup_steps") as? [String]) == ["again"] }
        XCTAssertFalse(app.tabBars.firstMatch.exists, "in front of the tabs")
        app.buttons["welcome-next"].tap()
        reads("welcome-title", "How do you usually sleep?", app)
        waitFor(app.buttons["persona-ember"].firstMatch, "isSelected == true")
        shot("set-47-setup-again", app)
        app.buttons["welcome-skip-all"].tap()
        reads("summary-persona", "Ember, runs cold", app)
        app.buttons["welcome-next"].tap()
        until("welcomed") { self.setting("welcomed") as? Bool == true }
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 20), "back in Settings")
    }

    // MARK: Finding a setting

    func testSearch() {
        let app = open()
        find("too hot", app)
        XCTAssertTrue(app.buttons["found-hot-flash"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["settings-you"].exists, "only what was found")
        shot("set-50-search", app)

        find("never below", app)                                           // opens the part of the page it is in
        app.buttons["found-floor"].tap()
        onPage("Autopilot", app)
        let floor = app.buttons["floor-less"]
        waitFor(floor, "isHittable == true")
        shot("set-51-found-lit", app)
        XCTAssertEqual(app.buttons["fold-settings.autopilot.limits"].value as? String, "open")
        back(app)
        XCTAssertEqual(app.textFields["settings-search"].value as? String, "Search, e.g. alarm or dark mode", "the search is over")

        // a slip of the finger
        find("pasword", app)
        XCTAssertTrue(app.buttons["found-password"].waitForExistence(timeout: 5))
        app.buttons["search-fix"].tap()
        waitFor(app.textFields["settings-search"], "value == 'password'")
        find("colr", app)
        reads("search-note", "Nothing for \"colr\". Showing color.", app)
        XCTAssertTrue(app.buttons["found-color"].exists)
        XCTAssertTrue(app.staticTexts["Related"].exists)
        shot("set-52-search-fixed", app)
        find("xyzzyq", app)
        waitFor(app.staticTexts["search-note"], "label BEGINSWITH 'Nothing in Settings matches'")
        shot("set-53-search-nothing", app)

        // Search on the keyboard opens the best one; one that lives elsewhere goes there
        find("dark mode\n", app)
        onPage("Appearance", app)
        back(app)
        find("bedtime", app)
        app.buttons["found-bedtime"].tap()
        waitFor(app.tabBars.buttons["Rhythm"], "isSelected == true")
    }

    func testALinkFromAnotherTabOpensItsSetting() {
        let app = open()
        page("flash", "Hot and cold flashes", app)                         // some other page is open there
        app.tabBars.buttons["Rhythm"].tap()
        let link = app.buttons["setting-link-workdays"]
        reveal(link, app)
        link.tap()
        waitFor(app.tabBars.buttons["Settings"], "isSelected == true")
        onPage("Work days", app)
        waitFor(app.buttons["workday-0"], "isHittable == true")
        back(app)
        // and again, now that this has been opened before
        app.tabBars.buttons["Rhythm"].tap()
        reveal(link, app)
        link.tap()
        onPage("Work days", app)

        // and from Tonight's sheet, with that page still open
        app.tabBars.buttons["Tonight"].tap()
        waitFor(app.buttons["tonight-menu"], "isHittable == true")
        app.buttons["tonight-menu"].tap()
        tap("sheet-settings", app)
        waitFor(app.tabBars.buttons["Settings"], "selected == true")
        onPage("Hot and cold flashes", app)
        waitFor(app.buttons["hot-to-more"], "isHittable == true")
        shot("set-55-from-tonight", app)
    }

    func testSuggestions() {
        save("notify", ["problems": false, "quiet_hours": false])
        save("autopilot", ["mode": "off"])
        let app = open()
        XCTAssertTrue(app.buttons["suggested-alerts"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["suggested-autopilot"].exists, "two at a time")
        shot("set-54-suggested", app)
        tap("suggested-alerts", app)
        until("alerts on") { self.group("notify")["problems"] as? Bool == true }
        XCTAssertEqual(group("notify")["quiet_hours"] as? Bool, false)
        XCTAssertTrue(app.buttons["suggested-autopilot"].waitForExistence(timeout: 5), "the next one")
        tap("suggested-quiet-hide", app)
        XCTAssertTrue(app.buttons["suggested-quiet"].waitForNonExistence(timeout: 5))
        tap("suggested-autopilot", app)
        until("suggests") { self.group("autopilot")["mode"] as? String == "suggest" }
        XCTAssertTrue(app.buttons["suggested-autopilot"].waitForNonExistence(timeout: 5))
        // "Not now" is remembered on this phone
        app.terminate()
        let again = open()
        XCTAssertFalse(again.buttons["suggested-quiet"].exists)
        XCTAssertEqual(group("notify")["quiet_hours"] as? Bool, false)
    }

    // MARK: Saving when the network is bad

    func testAChangeThatCannotBeSavedGoesBack() throws {
        let (app, relay) = try openThroughRelay()
        page("sharing", "Sharing with your partner", app)
        relay.rule = { $0.hasPrefix("PATCH") ? .drop : .pass }
        let s = app.switches["set-partner-adjust"]
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        toast("Couldn't save: can't reach your server right now", app)
        waitFor(s, "value == '0'")
        shot("set-60-not-saved", app)
        XCTAssertEqual(setting("partner_can_adjust") as? Bool, false)
        relay.rule = { _ in .pass }
        flip("partner-adjust", app)
        until("saved this time") { self.setting("partner_can_adjust") as? Bool == true }
    }

    func testANameThatCouldNotBeSavedStaysWithWhoeverTypedIt() throws {
        let (app, relay) = try openThroughRelay()
        page("you", "About you", app)
        relay.rule = { $0.hasSuffix("/profile") ? .drop : .pass }
        let name = app.textFields["set-name"]
        name.tap()
        typed = true
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "Robin\n")
        toast("Couldn't save: can't reach your server right now", app)
        Thread.sleep(forTimeInterval: 2)                                   // past its own tries
        XCTAssertEqual(person()["name"] as? String, "Left")

        // the phone becomes the other person's, and the field saves once more as it goes
        relay.rule = { _ in .pass }
        pick("phone-owner", "Right", app)
        waitFor(app.textFields["set-name"], "value == 'Right'")
        until("the name where it belongs") { self.person()["name"] as? String == "Robin" }
        XCTAssertEqual(person("p2")["name"] as? String, "Right", "and not on the other person")
    }

    func testQuickStepsAreSavedTogetherAndNoneIsLost() throws {
        let (app, relay) = try openThroughRelay()
        page("flash", "Hot and cold flashes", app)
        relay.rule = { $0.hasPrefix("PATCH") ? .hold : .pass }
        tap("hot-to-more", app)
        until("the first is on its way") { relay.count("PATCH") == 1 }
        let sent = Date()
        tap("hot-to-more", app, times: 2)
        tap("hot-lasts-more", app)
        reads("hot-to-value", "58°", app)
        // the app gives a request 12 seconds: past that it rightly goes on with the next one
        let inTime = Date().timeIntervalSince(sent) < 9
        if inTime { XCTAssertEqual(relay.count("PATCH"), 1, "one at a time") }
        relay.rule = { _ in .pass }
        relay.release()
        until("all of them") {
            self.number("hot_flash", "target_c").map { Int(($0 * 9 / 5 + 32).rounded()) } == 58 && self.number("hot_flash", "duration_min") == 20
        }
        if inTime { XCTAssertEqual(relay.count("PATCH"), 2, "the rest together") }
        Thread.sleep(forTimeInterval: 5)                                   // when the server's own answer is all that is shown
        reads("hot-to-value", "58°", app)
        reads("hot-lasts-value", "20 min", app)
    }

    // MARK: Watch or ring

    func testConnectingAMakersCloud() throws {
        let state = SettingsBox(#"{"available":true,"connected":false,"needs_reconnect":false,"connect":"key"}"#)
        let (app, relay) = try openThroughRelay { what in
            if what.hasPrefix("GET /api/cloud/me/garmin") { return .answer(state.value) }
            if what == "POST /api/cloud/me/garmin/connect" {
                state.value = #"{"available":true,"connected":true,"needs_reconnect":false,"connect":"key","last_sync":null,"key_expires":"2099-11-30","key_expires_soon":true}"#
                return .answer(#"{"ok":true}"#)
            }
            if what == "POST /api/cloud/me/garmin/disconnect" {
                state.value = #"{"available":true,"connected":false,"needs_reconnect":false,"connect":"key"}"#
                return .answer(#"{"ok":true}"#)
            }
            return .pass
        }
        page("watch", "Watch or ring", app)
        fold("settings.oura", app)
        XCTAssertTrue(app.staticTexts["oura-unavailable"].waitForExistence(timeout: 10))
        fold("settings.oura", app, open: false)
        fold("settings.garmin", app)
        let connect = app.buttons["cloud-connect"]
        reveal(connect, app)
        XCTAssertFalse(connect.isEnabled, "nothing to connect with yet")
        let key = app.secureTextFields["key-field"]
        reveal(key, app)
        key.tap()
        typed = true
        key.typeText("not-a-real-key\n")
        pick("key-life", "90 days", app)
        shot("set-61-key", app)
        tap("cloud-connect", app)
        XCTAssertTrue(app.staticTexts["Garmin connected"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Your Garmin key runs out on November 30. Make a new one at Garmin Connect and paste it here."].exists)
        XCTAssertFalse(key.exists)
        shot("set-62-connected", app)
        tap("cloud-disconnect", app)
        XCTAssertTrue(key.waitForExistence(timeout: 10))
        XCTAssertNotEqual(key.value as? String, "not-a-real-key")
        XCTAssertEqual(relay.count("POST /api/cloud/me/garmin/"), 2)
        fold("settings.garmin", app, open: false)
    }

    // MARK: The account

    /// Signs the app in on the server that asks for it, as an account made for this test (or as the owner).
    private func signIn(role: String?, _ arguments: [String] = [], at address: String = TestServer.signInAddress) throws
        -> (app: XCUIApplication, name: String, password: String) {
        try XCTSkipIf(TestServer.password.isEmpty, "no sign-in server in this run")
        var name = TestServer.username, password = TestServer.password
        if let role {
            let owner = try Door.token(name, password)
            let code = try XCTUnwrap(Door.call("POST", "/api/auth/invites", ["person": "p2", "role": role], owner)["code"] as? String)
            name = "visitor"
            password = UUID().uuidString
            let made = Door.call("POST", "/api/auth/accept", ["code": code, "username": name, "password": password])
            let id = try XCTUnwrap((made["me"] as? [String: Any])?["id"] as? String)
            undo.append { Door.call("DELETE", "/api/auth/users/\(id)", nil, owner) }
        }
        Self.connected = false
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset"] + arguments
        app.launch()
        typeServer(app, address)
        let user = app.textFields["username"]
        XCTAssertTrue(user.waitForExistence(timeout: 20))
        user.tap()
        user.typeText(name)
        let field = app.secureTextFields["password"]
        field.tap()
        field.typeText(password)
        app.buttons["sign-in"].tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 25))
        noThanks()
        settingsTab(app)
        return (app, name, password)
    }
    private func fill(_ text: String, into id: String, _ app: XCUIApplication) {
        let field = app.secureTextFields[id]
        reveal(field, app)
        field.tap()
        typed = true
        field.typeText(text)
    }

    func testAnAccountOfOnesOwn() throws {
        let (app, name, password) = try signIn(role: "sleeper")
        row("account", says: "Signed in as visitor", app)
        for id in ["notify-where", "sensors", "pets", "layout", "guest", "people", "connections"] {
            XCTAssertFalse(app.buttons["settings-\(id)"].exists, "\(id) is the owner's")
        }
        find("ntfy", app)
        XCTAssertFalse(app.buttons["found-notify-where"].exists, "and so is finding it")
        app.buttons["settings-search-clear"].tap()
        page("account", "Account", app)
        XCTAssertFalse(app.buttons["account-invite"].exists)

        // where else they are signed in: here, and where the account was made
        tap("account-signed-in-devices", app)
        let others = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'session-out-'"))
        XCTAssertTrue(others.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(others.count, 1)
        XCTAssertTrue(app.staticTexts["iPhone · Ember & Tide · this one"].exists)
        shot("set-70-devices", app)
        others.firstMatch.tap()
        XCTAssertTrue(others.firstMatch.waitForNonExistence(timeout: 10))
        tap("account-signed-in-devices", app)

        // a new password: first typed wrong twice, then right, and the other device is out
        _ = try Door.token(name, password)
        let next = UUID().uuidString
        tap("account-password", app)
        fill(password, into: "password-current", app)
        fill(next, into: "password-new", app)
        fill("something-else\n", into: "password-again", app)
        tap("password-change", app)
        reads("form-error", "The two new passwords don't match.", app)
        shot("set-71-password", app)
        noThanks()
        let again = app.secureTextFields["password-again"]
        reveal(again, app)
        again.tap()
        again.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + next + "\n")
        tap("password-change", app)
        noThanks()
        reads("account-message", "Password changed. Signed out 1 other device.", app)
        XCTAssertEqual(Door.status("POST", "/api/auth/login", ["username": name, "password": password]), 401)
        XCTAssertNoThrow(try Door.token(name, next))

        app.buttons["account-sign-out"].tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 20))
    }

    /// Deleting one's own account, as somebody invited for this test: never the owner, whom the other tests sign in as.
    func testDeleteAccount() throws {
        let (app, name, password) = try signIn(role: "sleeper", ["--et-watch-link"])
        waitFor(app.staticTexts["watch-link-said"], "label CONTAINS ' p2 '", timeout: 30)
        let owner = try Door.token(TestServer.username, TestServer.password)
        let elsewhere = try Door.token(name, password)
        undo.append {
            // theirs is a fresh side now; the other tests expect somebody who has been through the welcome
            Door.call("PATCH", "/api/people/p2/settings", ["welcomed": true], owner)
            Door.call("PUT", "/api/people/p2/profile", ["name": "Right", "persona": "ember"], owner)
            Door.call("POST", "/api/auth/logout", [:], owner)
        }
        func called() -> String? {
            let people = Door.call("GET", "/api/snapshot", nil, owner)["people"] as? [[String: Any]] ?? []
            return people.first { $0["id"] as? String == "p2" }?["name"] as? String
        }
        Door.call("PUT", "/api/people/p2/profile", ["name": "Robin", "persona": "neutral"], owner)
        XCTAssertEqual(called(), "Robin")

        // it can be searched for, and says what it does before it asks for anything
        find("delete my account", app)
        XCTAssertTrue(app.buttons["found-delete-account"].waitForExistence(timeout: 10))
        app.buttons["settings-search-clear"].tap()
        func words(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any).matching(identifier: "delete-words").firstMatch }
        page("account", "Account", app)
        tap("account-delete-account", app)
        waitFor(words(app), "label CONTAINS 'Your nights and your plan stay on the server'")
        let button = app.buttons["delete-my-account"]
        reveal(button, app)
        XCTAssertFalse(button.isEnabled, "not without the password")
        // (not the switch: that is iOS's own, in a row of 52 points, as for every other setting)
        for e in [button, app.buttons["account-delete-account"], app.secureTextFields["delete-password"]] {
            XCTAssertGreaterThanOrEqual(e.frame.height, 43.5, "a finger-sized place to tap: \(e)")
        }
        shot("set-74-delete-account", app)
        flip("delete-erase", app)
        waitFor(words(app), "label CONTAINS \"This can't be undone\"")
        shot("set-75-delete-nights-too", app)

        // the wrong password changes nothing
        fill("not-the-password\n", into: "delete-password", app)
        tap("delete-my-account", app)
        reads("form-error", "That password isn't right.", app)
        shot("set-76-delete-wrong-password", app)
        XCTAssertFalse(Door.list("/api/auth/me/sessions", elsewhere).isEmpty)
        XCTAssertEqual(called(), "Robin")
        app.terminate()

        // in the largest text there is
        let large = XCUIApplication()
        large.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        large.launch()
        XCTAssertTrue(large.staticTexts["tonight-state"].waitForExistence(timeout: 30))
        settingsTab(large)
        page("account", "Account", large)
        tap("account-delete-account", large)
        waitFor(words(large), "label CONTAINS 'This deletes your sign-in'")
        fits(large)
        shot("set-77-delete-large", large)
        flip("delete-erase", large)
        shot("set-77-delete-large-2", large)
        reveal(large.buttons["delete-my-account"], large)
        fits(large)
        shot("set-77-delete-large-3", large)
        large.terminate()

        // and then for real
        let last = XCUIApplication()
        last.launchArguments += ["--et-watch-link"]
        last.launch()
        XCTAssertTrue(last.staticTexts["tonight-state"].waitForExistence(timeout: 30))
        waitFor(last.staticTexts["watch-link-said"], "label CONTAINS ' p2 '", timeout: 30)
        settingsTab(last)
        page("account", "Account", last)
        tap("account-delete-account", last)
        flip("delete-erase", last)
        fill(password + "\n", into: "delete-password", last)
        tap("delete-my-account", last)
        XCTAssertTrue(last.textFields["username"].waitForExistence(timeout: 40), "signed out")
        noThanks()
        waitFor(last.staticTexts["watch-link-said"], "label BEGINSWITH 'sign out'", timeout: 30)
        shot("set-78-account-deleted", last)
        XCTAssertEqual(Door.status("POST", "/api/auth/login", ["username": name, "password": password]), 401)
        XCTAssertTrue(Door.list("/api/auth/me/sessions", elsewhere).isEmpty, "signed out everywhere")
        let left = Door.list("/api/auth/users", owner).compactMap { $0["username"] as? String }
        XCTAssertTrue(left.contains(TestServer.username) && !left.contains(name), "\(left)")
        XCTAssertEqual(called(), "Right", "their side is a fresh one")
    }

    /// The phone was signed out from elsewhere while the page was open: nothing is deleted, and it doesn't look as if.
    func testDeletingAfterBeingSignedOutElsewhere() throws {
        try XCTSkipIf(TestServer.password.isEmpty, "no sign-in server in this run")
        let relay = try NetRelay(to: TestServer.signInAddress)
        defer { relay.stop() }
        let (app, name, password) = try signIn(role: "sleeper", at: "127.0.0.1:\(relay.port)")
        let owner = try Door.token(TestServer.username, TestServer.password)
        undo.append { Door.call("POST", "/api/auth/logout", [:], owner) }
        page("account", "Account", app)
        tap("account-delete-account", app)
        fill(password + "\n", into: "delete-password", app)
        // the app hears within seconds that it is signed out, and leaves this page: here it only hears it from the button
        relay.rule = { ["POST /api/auth/me/delete", "GET /healthz"].contains($0) ? .pass : .hold }
        let elsewhere = try Door.token(name, password)
        for s in Door.list("/api/auth/me/sessions", elsewhere) where s["current"] as? Bool != true {
            Door.call("DELETE", "/api/auth/me/sessions/\(s["id"] as? String ?? "")", nil, elsewhere)
        }
        tap("delete-my-account", app)
        reads("form-error", "This phone has been signed out, so nothing was deleted. Sign in again and try once more.", app)
        shot("set-80-delete-signed-out", app)
        XCTAssertEqual(Door.status("POST", "/api/auth/login", ["username": name, "password": password]), 200, "the account is still there")
        relay.rule = { _ in .pass }
        relay.release()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 60), "and the sign-in form comes by itself")
    }

    /// The Simple app has it too, on Me: Apple asks for a way that is easy to find.
    func testDeleteAccountInTheSimpleApp() throws {
        let (app, _, password) = try signIn(role: "sleeper")
        let owner = try Door.token(TestServer.username, TestServer.password)
        undo.append {
            Door.call("PATCH", "/api/people/p2/settings", ["app_mode": "full"], owner)
            Door.call("POST", "/api/auth/logout", [:], owner)
        }
        Door.call("PATCH", "/api/people/p2/settings", ["app_mode": "simple"], owner)
        let me = app.tabBars.buttons["Me"]
        XCTAssertTrue(me.waitForExistence(timeout: 30), "the Simple app")
        press(me, app, "me-tab") { app.buttons["simple-full-app"].waitForExistence(timeout: 15) }
        reveal(app.buttons["simple-delete-account"], app)
        XCTAssertTrue(app.buttons["simple-sign-out"].exists)
        app.buttons["simple-delete-account"].tap()
        let words = app.descendants(matching: .any).matching(identifier: "delete-words").firstMatch
        waitFor(words, "label CONTAINS 'Your nights and your plan stay on the server'")
        reveal(app.buttons["delete-my-account"], app)
        XCTAssertFalse(app.buttons["delete-my-account"].isEnabled, "not without the password")
        fits(app)
        shot("set-79-delete-simple", app)
        fill(password + "\n", into: "delete-password", app)
        tap("delete-my-account", app)
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 40), "signed out")
        noThanks()
        XCTAssertEqual(Door.status("POST", "/api/auth/login", ["username": "visitor", "password": password]), 401)
    }

    func testSomeoneWhoCanOnlyLook() throws {
        let (app, _, _) = try signIn(role: "viewer")
        reads("looks-only", "This account can look but not change anything.", app)
        page("sharing", "Sharing with your partner", app)
        XCTAssertFalse(app.switches["set-partner-flash"].isEnabled)
        shot("set-72-looks-only", app)
        back(app)
        page("account", "Account", app)
        XCTAssertTrue(app.staticTexts["Can look, can't change anything"].exists)
        app.buttons["account-sign-out"].tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 20))
    }

    func testTheOwnerInvites() throws {
        let (app, name, password) = try signIn(role: nil)
        let owner = try Door.token(name, password)
        undo.append {
            for i in Door.list("/api/auth/invites", owner) { Door.call("DELETE", "/api/auth/invites/\(i["id"] as? String ?? "")", nil, owner) }
            Door.call("POST", "/api/auth/logout", [:], owner)
        }
        row("people", says: "Accounts, invites and keys", app)
        page("account", "Account", app)
        XCTAssertTrue(app.staticTexts["Owner · can set up devices and invite people"].exists)
        shot("set-73-account", app)
        tap("account-invite", app)
        let link = app.staticTexts["invite-link"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        XCTAssertTrue(link.label.hasPrefix("http://\(TestServer.signInAddress)/join#"), "an address on this server")
        XCTAssertEqual(Door.list("/api/auth/invites", owner).count, 1)
        app.buttons["invite-copy"].tap()
        reads("account-message", "Link copied. Paste it into a message.", app)
        XCTAssertTrue(app.buttons["invite-share"].exists)
        app.buttons["account-sign-out"].tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 20))
    }

    // MARK: How it looks

    func testInTheDark() {
        save(["appearance": "dark"])
        let app = open()
        settle(app.buttons["settings-you"])
        shot("set-80-dark", app)
        for (id, title, name) in [("you", "About you", "81"), ("flash", "Hot and cold flashes", "82"), ("autopilot", "Autopilot", "83"), ("notify", "What to tell you", "84")] {
            page(id, title, app)
            shot("set-\(name)-dark-\(id)", app)
            back(app)
        }
    }

    func testInVeryLargeText() {
        let app = open(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        settle(app.buttons["settings-you"])
        fits(app)
        shot("set-85-large", app)
        for (id, title, name, last) in [("you", "About you", "86", "set-phone-owner"), ("units", "Units and language", "87", "set-language"),
                                        ("flash", "Hot and cold flashes", "88", "hot-lasts-more"), ("autopilot", "Autopilot", "89", "suggestions-off"),
                                        ("sleepdata", "Sleep data", "90", "trust-bed")] {
            page(id, title, app)
            fits(app)
            shot("set-\(name)-large-\(id)", app)
            reveal(app.buttons[last], app)
            shot("set-\(name)-large-\(id)-2", app)
            back(app)
        }
    }
}

/// A value the relay's rule changes while a test runs.
private final class SettingsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var held: String
    init(_ value: String) { held = value }
    var value: String {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
}

// MARK: The server that asks for a sign-in

private enum Door {
    static func token(_ name: String, _ password: String) throws -> String {
        try XCTUnwrap(call("POST", "/api/auth/login", ["username": name, "password": password])["token"] as? String, "signed in")
    }
    @discardableResult
    static func call(_ method: String, _ path: String, _ body: [String: Any]? = nil, _ token: String = "") -> [String: Any] {
        send(method, path, body, token).answer as? [String: Any] ?? [:]
    }
    static func list(_ path: String, _ token: String) -> [[String: Any]] { send("GET", path, nil, token).answer as? [[String: Any]] ?? [] }
    static func status(_ method: String, _ path: String, _ body: [String: Any]) -> Int { send(method, path, body, "").status }

    private static func send(_ method: String, _ path: String, _ body: [String: Any]?, _ token: String) -> (status: Int, answer: Any?) {
        var r = URLRequest(url: URL(string: "http://\(TestServer.signInAddress)\(path)")!)
        r.httpMethod = method
        r.timeoutInterval = 60
        r.setValue("1", forHTTPHeaderField: "X-Embertide")
        r.setValue("app", forHTTPHeaderField: "X-Embertide-Client")
        if !token.isEmpty { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        let done = DispatchSemaphore(value: 0)
        var status = 0
        var answer: Any?
        session.dataTask(with: r) { data, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            answer = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            done.signal()
        }.resume()
        done.wait()
        return (status, answer)
    }
}

// MARK: Between the app and the server

/// The network between the app and the test server, in the test's hands: everything goes through as it is, except what
/// a rule holds up, drops or answers itself.
private final class SettingsRelay: @unchecked Sendable {
    enum Way { case pass, hold, drop, answer(String) }

    private let queue = DispatchQueue(label: "relay")
    private let listener: NWListener
    private let host: NWEndpoint.Host
    private let to: NWEndpoint.Port
    private var asked: [String] = []
    private var held: [(NWConnection, Data)] = []
    private var way: (String) -> Way = { _ in .pass }

    /// What to do with a request, given as "PUT /api/people/p1/rhythms/weeknights".
    var rule: (String) -> Way {
        get { queue.sync { way } }
        set { queue.sync { way = newValue } }
    }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    init(to address: String) throws {
        let parts = address.split(separator: ":")
        host = NWEndpoint.Host(String(parts[0]))
        to = try XCTUnwrap(NWEndpoint.Port(String(parts[1])))
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            c.start(queue: self.queue)
            self.read(c, Data())
        }
        listener.start(queue: queue)
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success, "the relay is listening")
    }

    func stop() { listener.cancel() }

    /// How many requests so far start like this.
    func count(_ start: String) -> Int { queue.sync { asked.filter { $0.hasPrefix(start) }.count } }

    /// Let go of what was held up: on to the server, or cut off.
    func release(cut: Bool = false) {
        queue.sync {
            for (c, bytes) in held { if cut { c.cancel() } else { pass(c, bytes) } }
            held = []
        }
    }

    /// The first bytes of a connection, until its request line and headers are complete.
    private func read(_ c: NWConnection, _ before: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return c.cancel() }
            let bytes = before + (data ?? Data())
            guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
                // 0x16 begins an encrypted connection, which the test server does not speak
                if done || error != nil || bytes.first == 0x16 { c.cancel() } else { self.read(c, bytes) }
                return
            }
            var head = String(decoding: bytes[..<end.lowerBound], as: UTF8.self)
            let what = head.split(separator: " ", maxSplits: 2).prefix(2).joined(separator: " ")
            // one request for each connection, so that a rule sees every one of them
            head = head.replacingOccurrences(of: "\r\nConnection: keep-alive", with: "\r\nConnection: close", options: .caseInsensitive)
            let request = Data(head.utf8) + bytes[end.lowerBound...]
            self.asked.append(what)
            switch self.way(what) {
            case .pass: self.pass(c, request)
            case .hold: self.held.append((c, request))
            case .drop: c.cancel()
            case .answer(let json):
                let text = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(json.utf8.count)\r\nConnection: close\r\n\r\n\(json)"
                c.send(content: Data(text.utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
    }

    private func pass(_ c: NWConnection, _ first: Data) {
        let server = NWConnection(host: host, port: to, using: .tcp)
        server.start(queue: queue)
        server.send(content: first, completion: .contentProcessed { _ in })
        pipe(c, server)
        pipe(server, c)
    }

    private func pipe(_ a: NWConnection, _ b: NWConnection) {
        a.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            let over = done || error != nil
            b.send(content: data, completion: .contentProcessed { _ in
                if over { a.cancel(); b.cancel() } else { self.pipe(a, b) }
            })
        }
    }
}
