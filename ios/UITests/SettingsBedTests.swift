import Network
import XCTest

/// The Settings pages about the bed and the household (side of the bed, pets, bed layouts, guest mode, bed hub, care),
/// driven in the simulator against the server's simulated bed. Every change made on a page is looked up on the
/// server, and every answer the server gives is looked up on the page. This phone is p1, on the left; the partner is
/// p2. The clock is never set here and both sides are left in bed, as the tests after these expect.
final class SettingsBedTests: XCTestCase {
    /// The app on this simulator has already been pointed at the open test server by an earlier test here.
    private static var connected = false
    /// The hub's light and fan as they were before the first test here.
    private static var light: [String: Any]?
    private var relay: BedRelay?
    /// Undone at the end of a test on the server that asks for a sign-in.
    private var undo: [() -> Void] = []

    override class func setUp() {
        super.setUp()
        Bed.reachable()
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        if Self.light == nil {
            let now = system()
            Self.light = ["quiet": now["quiet"] as? Bool ?? true, "brightness": Int(now["brightness"] as? Double ?? 20),
                          "rgb": now["rgb"] as? [Int] ?? [255, 160, 80]]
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

    /// Everything a test here may have left behind on the open server. Only what differs is put back.
    private func clean() {
        Bed.post("/api/sim", ["speed": 1, "clear_faults": true, "low_water": false])
        let snap = snapshot()
        for zone in (snap["guest"] as? [String: Any] ?? [:]).keys { Bed.post("/api/guest/\(zone)/stop") }
        if zone("p1") == "right" { Bed.post("/api/household/swap-sides") }
        let layout = snap["layout"] as? [String: Any] ?? [:]
        if layout["usual"] as? String != "sides" || layout["other"] as? String != "off" || layout["split_temp_c"] as? Double != 21
            || layout["back_to_whole"] as? Bool != true {
            Bed.put("/api/layout", ["usual": "sides", "other": "off", "split_temp_c": 21.0, "back_to_whole": true])
        }
        if (Bed.get("/api/bed-orientation") as? [String: Any])?["from_foot"] as? Bool == true {
            Bed.put("/api/bed-orientation", ["from_foot": false])
        }
        let animals = Bed.get("/api/pets") as? [String: Any] ?? [:]
        if !(animals["pets"] as? [Any] ?? []).isEmpty || animals["ignore"] as? Bool == false {
            Bed.put("/api/pets", ["pets": [Any](), "ignore": true])
        }
        if let light = Self.light {
            let now = snap["system"] as? [String: Any] ?? [:]
            if now["quiet"] as? Bool != light["quiet"] as? Bool { Bed.put("/api/hub/fan", ["quiet": light["quiet"] ?? true]) }
            if Int(now["brightness"] as? Double ?? -1) != light["brightness"] as? Int || now["rgb"] as? [Int] != light["rgb"] as? [Int] {
                Bed.put("/api/hub/light", ["brightness": light["brightness"] ?? 20, "rgb": light["rgb"] ?? [255, 160, 80]])
            }
        }
        for job in care() {
            guard let id = job["id"] as? String else { continue }
            if job["custom"] as? Bool == true {
                Bed.delete("/api/care/\(id)")
            } else if job["enabled"] as? Bool != true || job["last_done"] is String || job["snoozed_until"] is String
                        || job["interval_days"] as? Int != job["default_interval_days"] as? Int {
                var fresh: [String: Any] = ["enabled": true, "last_done": ""]
                if let days = job["default_interval_days"] as? Int { fresh["interval_days"] = days }
                Bed.put("/api/care/\(id)", fresh)
            }
        }
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "system"])
        // both in bed, as the simulated bed was told at the start. What the server makes of two people who got in at
        // the same moment takes it some minutes to settle, so that is not what is asked here
        let lying = (Bed.get("/api/sim") as? [String: Any])?["presence"] as? [String: Bool] ?? [:]
        if lying["left"] != true || lying["right"] != true { Bed.sim(left: true, right: true) }
    }

    // MARK: The server

    private func snapshot() -> [String: Any] { Bed.get("/api/snapshot") as? [String: Any] ?? [:] }
    private func person(_ id: String) -> [String: Any] {
        (snapshot()["people"] as? [[String: Any]] ?? []).first { $0["id"] as? String == id } ?? [:]
    }
    private func name(_ id: String) -> String { person(id)["name"] as? String ?? "" }
    private func zone(_ id: String) -> String { person(id)["zone"] as? String ?? "" }
    private func system() -> [String: Any] { snapshot()["system"] as? [String: Any] ?? [:] }
    private func layout() -> [String: Any] { snapshot()["layout"] as? [String: Any] ?? [:] }
    private func guests() -> [String: Any] { snapshot()["guest"] as? [String: Any] ?? [:] }
    /// What the bed itself sees on a side.
    private func seen(_ zone: String) -> Bool? {
        ((snapshot()["zones"] as? [String: Any])?[zone] as? [String: Any])?["bed_present"] as? Bool
    }
    private func pets() -> [[String: Any]] { (Bed.get("/api/pets") as? [String: Any])?["pets"] as? [[String: Any]] ?? [] }
    private func careList() -> [String: Any] { Bed.get("/api/care") as? [String: Any] ?? [:] }
    private func care() -> [[String: Any]] { careList()["tasks"] as? [[String: Any]] ?? [] }
    private func job(_ id: String) -> [String: Any] { care().first { $0["id"] as? String == id } ?? [:] }
    private func hub() -> [String: Any] { Bed.get("/api/hub") as? [String: Any] ?? [:] }
    /// How often the hub was restarted ("restart") or put into its fill mode ("water_fill").
    private func hubActions(_ action: String) -> Int {
        (Bed.get("/api/events?limit=5000") as? [[String: Any]] ?? [])
            .filter { $0["kind"] as? String == "hub_action" && $0["action"] as? String == action }.count
    }
    /// A night or a guest is running, as the page works it out.
    private func running() -> Bool {
        let snap = snapshot()
        let nights = (snap["people"] as? [[String: Any]] ?? []).compactMap { ($0["night"] as? [String: Any])?["state"] as? String }
        return nights.contains { ["rhythm", "out_of_bed_hold"].contains($0) } || !(snap["guest"] as? [String: Any] ?? [:]).isEmpty
    }
    /// The words a row of the care list reads out for a job.
    private func careRow(_ job: [String: Any]) -> String {
        let later = job["snoozed_until"] is String ? " · later" : ""
        return "\(job["title"] as? String ?? ""): \(job["status_text"] as? String ?? "")\(later). Show the steps"
    }
    /// What the Care row of the first screen says.
    private func careSummary() -> String {
        let due = care().filter { $0["due"] as? Bool == true }.count
        return due > 0 ? "\(due) due" : "All up to date"
    }
    /// "Dec 30, 2026" for the server's "2026-12-30", as the page writes a day.
    private func dayText(_ iso: String) -> String {
        let read = DateFormatter()
        read.locale = Locale(identifier: "en_US_POSIX")
        read.timeZone = TimeZone(identifier: "UTC")
        read.dateFormat = "yyyy-MM-dd HH:mm"
        guard let noon = read.date(from: "\(iso) 12:00") else { return iso }
        let write = DateFormatter()
        write.timeZone = TimeZone(identifier: "UTC")
        write.setLocalizedDateFormatFromTemplate("dMMMy")
        return write.string(from: noon)
    }

    private func until(_ what: String, within: TimeInterval = 20, _ ready: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(within)
        while Date() < end {
            if ready() { return }
            Thread.sleep(forTimeInterval: 0.4)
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
        openTab(app, "Settings", file: file, line: line)
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 15), "the first screen", file: file, line: line)
    }

    /// The app with this test between it and the server.
    private func openThroughRelay(_ rule: @escaping (String) -> String?, file: StaticString = #filePath,
                                  line: UInt = #line) throws -> (XCUIApplication, BedRelay) {
        let relay = try BedRelay(to: TestServer.address, rule: rule)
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

    private func any(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Bring something on the screen, clear of the tabs (or a sheet's buttons) over its lower edge.
    private func reveal(_ e: XCUIElement, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForExistence(timeout: 10), "\(e) exists", file: file, line: line)
        let screen = screenHeight ?? app.frame.height
        screenHeight = screen
        let bar = app.tabBars.firstMatch
        let tabs = bar.exists ? tabsTop ?? bar.frame.minY : screen
        if tabs > screen * 0.8, tabs < screen { tabsTop = tabs }
        let board = typed && app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : screen
        let keys = board < screen ? board - 60 : screen      // with room for its bar of suggestions
        let low = min(tabs - 70, keys)          // and of a message above the tabs
        let high: CGFloat = 110
        var last: CGRect?
        for _ in 0..<24 {
            let f = still(e)
            let over = f.maxY > low ? f.maxY - low + 30 : f.minY < high && f.height < low - high ? f.minY - high - 30 : 0
            if over == 0 { return }
            if let last, abs(last.minY - f.minY) < 2, f.maxY <= min(tabs, board - 8), f.minY > 60 {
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

    private func tap(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let b = app.buttons[id].firstMatch
        reveal(b, app, file: file, line: line)
        b.tap()
    }
    /// The switch itself is at the right end of its row.
    private func flip(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let s = app.switches["set-\(id)"].firstMatch
        reveal(s, app, file: file, line: line)
        let was = s.value as? String
        s.coordinate(withNormalizedOffset: CGVector(dx: s.frame.width < 100 ? 0.5 : 0.93, dy: 0.5)).tap()
        waitFor(s, "value != '\(was ?? "")'", file: file, line: line)
    }
    /// Type into a field, after rubbing out `clearing` characters that are in it.
    private func write(_ id: String, _ text: String, _ app: XCUIApplication, clearing: Int = 0, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields[id].firstMatch
        reveal(field, app, file: file, line: line)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()      // after what is in it
        typed = true
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { field.tap() }
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: clearing) + text)
    }
    private func reads(_ id: String, _ label: String, _ app: XCUIApplication, within: TimeInterval = 15,
                       file: StaticString = #filePath, line: UInt = #line) {
        let e = any(id, app)
        let same = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: e)      // it may have quotes in it
        let there = XCTWaiter().wait(for: [same], timeout: within) == .completed
        XCTAssertTrue(there, "\(id) reads \(label), not \(e.exists ? e.label : "there at all")", file: file, line: line)
    }
    /// Something on the screen that reads exactly this.
    private func says(_ label: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let e = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(e.waitForExistence(timeout: 15), "nothing reads: \(label)", file: file, line: line)
    }
    /// Something on the screen whose words end like this (a numbered step).
    private func ends(_ label: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let e = app.descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH %@", label)).firstMatch
        XCTAssertTrue(e.waitForExistence(timeout: 15), "nothing ends with: \(label)", file: file, line: line)
    }
    /// Wait until something no longer reads what it did.
    private func changes(_ e: XCUIElement, from was: String, file: StaticString = #filePath, line: UInt = #line) {
        let other = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", was), object: e)
        XCTAssertEqual(XCTWaiter().wait(for: [other], timeout: 15), .completed, "still reads \(was)", file: file, line: line)
    }
    private func chosen(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(app.buttons[id].firstMatch, "isSelected == true", file: file, line: line)
    }
    private func gone(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(any(id, app).waitForNonExistence(timeout: 15), "\(id) is still there", file: file, line: line)
    }
    private func unfold(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let b = app.buttons["fold-\(id)"].firstMatch
        reveal(b, app, file: file, line: line)
        if b.value as? String != "open" { b.tap() }
        waitFor(b, "value == 'open'", file: file, line: line)
    }
    private func toast(_ text: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        reads("toast", text, app, file: file, line: line)
    }

    /// Open one section's page from the first screen.
    private func page(_ id: String, _ title: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tap("settings-\(id)", app, file: file, line: line)
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "the page \(title)", file: file, line: line)
    }
    private func back(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10), "back on the first screen", file: file, line: line)
        settle(app.buttons["settings-you"])
    }
    /// What a row of the first screen says about its page.
    private func row(_ id: String, says text: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let e = app.buttons["settings-\(id)"].firstMatch
        let has = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: e)
        let there = XCTWaiter().wait(for: [has], timeout: 15) == .completed
        XCTAssertTrue(there, "the row \(id) says \(text), not \(e.exists ? e.label : "there at all")", file: file, line: line)
    }
    /// Nothing sticks out past the sides of the screen.
    private func fits(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let wide = app.frame.width
        for e in app.buttons.allElementsBoundByIndex + app.switches.allElementsBoundByIndex where e.exists && e.frame.width > 0 {
            XCTAssertTrue(e.frame.minX >= -1 && e.frame.maxX <= wide + 1, "\(e.identifier) \(e.label) \(e.frame)", file: file, line: line)
        }
    }

    // MARK: Side of the bed

    func testSwappingSidesAndWhichWayTheBedNamesThem() {
        let me = name("p1"), partner = name("p2")
        let app = open()
        row("side", says: "Left side", app)
        page("side", "Side of the bed", app)
        reads("side-half-left", "Left side as you lie in bed, \(me)", app)
        reads("side-half-right", "Right side as you lie in bed, \(partner)", app)
        chosen("side-half-left", app)
        shot("sb-01-side", app)

        // asked first, and nothing happens on Cancel
        tap("side-swap", app)
        reads("swap-title", "Swap sides?", app)
        reads("swap-text", "\(me) moves to the right side and \(partner) to the left side. Rhythms, settings and sleep history move with each of you, and the bed changes both sides right away.", app)
        shot("sb-02-swap", app)
        app.buttons["swap-cancel"].tap()
        gone("swap-title", app)
        XCTAssertEqual(zone("p1"), "left")

        tap("side-swap", app)
        app.buttons["swap-yes"].tap()
        toast("Sides swapped", app)
        until("the two swapped on the server") { zone("p1") == "right" && zone("p2") == "left" }
        reads("side-half-right", "Right side as you lie in bed, \(me)", app)
        chosen("side-half-right", app)
        back(app)
        row("side", says: "Right side", app)

        // the other half is the partner's: tapping it asks the same question
        page("side", "Side of the bed", app)
        tap("side-half-left", app)
        reads("swap-text", "\(me) moves to the left side and \(partner) to the right side. Rhythms, settings and sleep history move with each of you, and the bed changes both sides right away.", app)
        app.buttons["swap-yes"].tap()
        until("back on their own sides") { zone("p1") == "left" && zone("p2") == "right" }
        chosen("side-half-left", app)

        // a bed that names its sides from the foot: only the words change
        chosen("orientation-lie", app)
        tap("orientation-foot", app)
        toast("Labels now follow a bed that names its sides from the foot", app)
        until("the server knows") { (Bed.get("/api/bed-orientation") as? [String: Any])?["from_foot"] as? Bool == true }
        chosen("orientation-foot", app)
        reads("side-half-left", "Right side as you lie in bed, \(me)", app)
        XCTAssertEqual(zone("p1"), "left", "nobody moved")
        shot("sb-03-from-the-foot", app)
        back(app)
        row("side", says: "Right side", app)
        page("side", "Side of the bed", app)
        tap("orientation-lie", app)
        toast("Labels now follow a bed that names its sides as you lie", app)
        until("the server knows") { (Bed.get("/api/bed-orientation") as? [String: Any])?["from_foot"] as? Bool == false }
        reads("side-half-left", "Left side as you lie in bed, \(me)", app)
        back(app)
        row("side", says: "Left side", app)
    }

    func testCheckingSidesWithTheBed() {
        let me = name("p1"), partner = name("p2")
        Bed.sim(left: false, right: false)
        until("an empty bed", within: 40) { seen("left") == false && seen("right") == false }
        let app = open()
        page("side", "Side of the bed", app)
        tap("side-check", app)
        reads("sidecheck-title", "Check sides with the bed", app)
        reads("sidecheck-msg", "Lie on your side (left side) for a moment. The bed takes a few seconds to notice.", app)
        reads("sidecheck-left", "Left side as you lie in bed, \(me), Empty", app, within: 25)
        reads("sidecheck-right", "Right side as you lie in bed, \(partner), Empty", app, within: 25)
        XCTAssertTrue(app.buttons["sidecheck-skip"].exists)
        shot("sb-04-check-waiting", app)

        // the bed sees someone on the other side: it offers to put that right, and does
        Bed.sim(right: true)
        reads("sidecheck-right", "Right side as you lie in bed, \(partner), Someone's here", app, within: 40)
        reads("sidecheck-msg", "The bed sees you on the right side (its \"right\" side). Swap?", app)
        reads("sidecheck-then", "You'd be on the right side and \(partner) on the left side. Plans, history, your watch and dial move with each of you.", app)
        XCTAssertEqual(app.buttons["sidecheck-fix"].label, "Yes, I'm on the right side")
        shot("sb-05-check-other-side", app)
        XCTAssertEqual(zone("p1"), "left", "nothing changes before the answer")
        app.buttons["sidecheck-fix"].tap()
        until("the two swapped on the server") { zone("p1") == "right" && zone("p2") == "left" }
        reads("sidecheck-msg", "We see you on the right side", app, within: 25)
        reads("sidecheck-right", "Right side as you lie in bed, \(me), Someone's here", app)
        shot("sb-06-check-right", app)
        app.buttons["sidecheck-done"].tap()
        gone("sidecheck-title", app)
        reads("side-half-right", "Right side as you lie in bed, \(me)", app)
        chosen("side-half-right", app)
    }

    // MARK: Pets

    func testPetsOnTheBed() {
        let app = open()
        row("pets", says: "None", app)
        page("pets", "Pets on the bed", app)
        says("Their readings are recognised and set aside, so a pet won't start your night or sway Autopilot.", app)
        XCTAssertFalse(app.switches["set-pet-ignore"].exists, "nothing to ignore without a pet")
        tap("pet-add", app)
        write("pet-name", "Biscuit\n", app)
        write("pet-weight", "10", app)
        tap("pet-save", app)
        typed = false
        waitFor(any("pet-about-0", app), "label BEGINSWITH 'Dog · 10 ' AND label ENDSWITH ' · Either side · Sometimes'")
        until("the pet on the server") { pets().first?["name"] as? String == "Biscuit" }
        let saved = pets()[0]
        let id = saved["id"] as? String ?? ""
        let kilos = saved["weight_kg"] as? Double ?? 0
        XCTAssertTrue(abs(kilos - 10) < 0.01 || abs(kilos - 4.536) < 0.01, "10 lb or 10 kg, not \(kilos) kg")
        // what the bed has learned about it: nothing yet, so nothing to forget
        reads("pet-learned-\(id)", "Nothing learned yet. This fills in after a few visits you confirm were Biscuit.", app)
        XCTAssertFalse(app.buttons["pet-forget-\(id)"].exists)

        flip("pet-ignore", app)
        until("readings like a pet's no longer ignored") { (Bed.get("/api/pets") as? [String: Any])?["ignore"] as? Bool == false }
        XCTAssertEqual(pets().count, 1, "the pet is still on the list")
        flip("pet-ignore", app)
        until("ignored again") { (Bed.get("/api/pets") as? [String: Any])?["ignore"] as? Bool == true }
        shot("sb-07-pets", app)
        back(app)
        row("pets", says: "1 pet", app)

        page("pets", "Pets on the bed", app)
        tap("pet-remove-0", app)
        tap("pet-remove-yes-0", app)
        until("no pet on the server") { pets().isEmpty }
        back(app)
        row("pets", says: "None", app)
    }

    /// The simulated bed learns a pet only from visits spread over days, which these tests cannot make without
    /// setting the clock. So the answers to two questions are written here, between the app and the server: what was
    /// learned about the pet, and the maker's guide to the hub's light, which the simulated bed has none of.
    /// Forgetting goes to the real server, and what it answers is what the page shows next.
    func testWhatWasLearnedAboutAPetAndTheHubsLightGuide() throws {
        Bed.put("/api/pets", ["pets": [["name": "Biscuit", "kind": "dog", "weight_kg": 10.0, "side": "either", "sleeps_on_bed": "sometimes"]],
                              "ignore": true])
        let id = try XCTUnwrap(pets().first?["id"] as? String)
        let signature = "{\"hr\":92,\"hr_sd\":6.0,\"br\":24,\"br_sd\":3.0,\"readings\":80,\"minutes\":40,\"stays\":3,\"updated\":null}"
        let learned = "{\"pets\":[{\"id\":\"\(id)\",\"name\":\"Biscuit\",\"learned\":\(signature),\"distinct\":true,\"visits\":[],"
            + "\"waiting\":{\"count\":0,\"next_at\":null},\"partial\":false}]}"
        var list = careList()
        let lines: [[String]] = [["Blue", "The water is being cooled."], ["Orange", "The water is being warmed."]]
        let made: [String: Any] = ["title": "What the hub's light colours mean", "source": "From the maker's own guide",
                                   "items": lines, "note": "Colours can differ a little between hubs."]
        list["hub_guide"] = made
        let guide = String(decoding: try JSONSerialization.data(withJSONObject: list), as: UTF8.self)
        let (app, relay) = try openThroughRelay { asked -> String? in
            if asked == "GET /api/pets/learned" { return learned }
            if asked == "GET /api/care" { return guide }
            return nil
        }

        page("pets", "Pets on the bed", app)
        reads("pet-learned-\(id)", "Heart rate around 92, breathing around 24 · learned from 3 visits", app)
        shot("sb-08-pet-learned", app)
        // asked first
        tap("pet-forget-\(id)", app)
        says("Forget what's been learned about Biscuit?", app)
        tap("pet-keep-\(id)", app)
        XCTAssertEqual(relay.count("DELETE /api/pets/\(id)/learned"), 0)
        // when the server won't, that is said and nothing is forgotten
        relay.refuse("DELETE /api/pets/", "the server is busy")
        tap("pet-forget-\(id)", app)
        app.buttons["pet-forget-yes-\(id)"].tap()
        toast("Couldn't forget: the server is busy", app)
        reads("pet-learned-\(id)", "Heart rate around 92, breathing around 24 · learned from 3 visits", app)
        relay.refuse(nil)
        tap("pet-forget-\(id)", app)
        tap("pet-forget-yes-\(id)", app)
        until("the server told to forget") { relay.count("DELETE /api/pets/\(id)/learned") == 2 }
        reads("pet-learned-\(id)", "Nothing learned yet. This fills in after a few visits you confirm were Biscuit.", app)
        gone("pet-forget-\(id)", app)
        back(app)

        page("hub", "Bed hub", app)
        unfold("settings.hub.lightguide", app)
        XCTAssertTrue(app.buttons["fold-settings.hub.lightguide"].label.contains("What the hub's light colours mean"))
        says("Blue, The water is being cooled.", app)
        says("Orange, The water is being warmed.", app)
        says("From the maker's own guide. Colours can differ a little between hubs.", app)
        shot("sb-09-hub-light-guide", app)
    }

    // MARK: Bed layouts

    func testBedLayouts() {
        let app = open()
        row("layout", says: "A side each", app)
        page("layout", "Bed layouts", app)
        chosen("layout-sides", app)
        XCTAssertFalse(app.buttons["layout-other-off"].exists, "nothing about a split with a side each")
        shot("sb-10-layout-sides", app)

        tap("layout-whole", app)
        toast("Whole bed: both sides follow you", app)
        until("the whole bed on the server") { layout()["usual"] as? String == "whole" && layout()["sleeper"] as? String == "p1" }
        chosen("layout-whole", app)
        chosen("layout-other-off", app)
        reads("layout-other-note", "No heating or cooling on their side. Presence and sleep are still recorded.", app)
        says("Their side (right side)", app)

        tap("layout-other-own_temp", app)
        until("their side with its own temperature") { layout()["other"] as? String == "own_temp" }
        chosen("layout-other-own_temp", app)
        gone("layout-other-note", app)
        let before = layout()["split_temp_c"] as? Double ?? 0
        let shown = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Their temperature: '")).firstMatch
        reveal(shown, app)
        let was = shown.label
        let warmer = app.buttons["Warmer, Their temperature"].firstMatch
        reveal(warmer, app)
        warmer.tap()
        until("a warmer side on the server") { (layout()["split_temp_c"] as? Double ?? 0) > before + 0.4 }
        XCTAssertLessThan(layout()["split_temp_c"] as? Double ?? 99, before + 1.01, "one step")
        changes(shown, from: was)

        flip("layout-back", app)
        until("not back to the whole bed in the morning") { layout()["back_to_whole"] as? Bool == false }
        shot("sb-11-layout-whole", app)
        back(app)
        row("layout", says: "Whole bed", app)

        // and back to a side each
        page("layout", "Bed layouts", app)
        tap("layout-sides", app)
        toast("A side each", app)
        until("a side each on the server") { layout()["usual"] as? String == "sides" }
        chosen("layout-sides", app)
        gone("layout-other-off", app)
        back(app)
        row("layout", says: "A side each", app)
    }

    // MARK: Guest mode

    func testGuestMode() {
        let app = open()
        row("guest", says: "Off", app)
        page("guest", "Guest mode", app)
        XCTAssertFalse(any("guest-on-right", app).exists)
        shot("sb-12-guest", app)
        // the other side from mine is the one offered
        tap("guest-start", app)
        toast("Right side in guest mode", app)
        until("a guest on the right side of the server") { (guests()["right"] as? [String: Any])?["on"] as? Bool == true }
        XCTAssertEqual((guests()["right"] as? [String: Any])?["temp_c"] as? Double, 21)
        XCTAssertNil(guests()["left"])
        reads("guest-on-right", "Right side · guest", app)
        reads("guest-already", "Already a guest on: Right side.", app)
        XCTAssertEqual(app.buttons["guest-end-right"].label, "End guest mode on the right side")
        shot("sb-13-guest-on", app)
        back(app)
        row("guest", says: "On · right side", app)

        page("guest", "Guest mode", app)
        tap("guest-end-right", app)
        until("no guest on the server") { guests().isEmpty }
        gone("guest-on-right", app)
        gone("guest-already", app)
        back(app)
        row("guest", says: "Off", app)
    }

    // MARK: Bed hub

    func testTheHubsLightAndFan() {
        let before = system()
        let app = open()
        row("hub", says: "All good", app)
        page("hub", "Bed hub", app)
        reads("hub-line", "All good", app)
        says("The hub reports no problems.", app)
        shot("sb-14-hub", app)

        // the slider: what it shows is what the hub gets
        let slider = app.sliders["hub-brightness"].firstMatch
        reveal(slider, app)
        let dim = Int(before["brightness"] as? Double ?? 0)
        slider.adjust(toNormalizedSliderPosition: dim < 55 ? 0.8 : 0.2)
        let value = any("hub-brightness-value", app)
        changes(value, from: dim == 0 ? "Off" : "\(dim)%")
        Thread.sleep(forTimeInterval: 1)                       // the thumb has come to rest
        let level = Int(value.label.replacingOccurrences(of: "%", with: "")) ?? -1
        XCTAssertTrue(level % 5 == 0 && level != dim && level > 0, "in steps of five: \(value.label)")
        until("that brightness at the hub") { Int(system()["brightness"] as? Double ?? -1) == level }

        // a colour, off, and a colour again, which brings some light with it
        tap("hub-colour-rose", app)
        until("rose at the hub") { system()["rgb"] as? [Int] == [235, 110, 140] }
        chosen("hub-colour-rose", app)
        XCTAssertEqual(Int(system()["brightness"] as? Double ?? -1), level, "the brightness stays")
        tap("hub-colour-off", app)
        until("the light off at the hub") { Int(system()["brightness"] as? Double ?? -1) == 0 }
        reads("hub-brightness-value", "Off", app)
        chosen("hub-colour-off", app)
        tap("hub-colour-sage", app)
        until("sage and some light at the hub") {
            system()["rgb"] as? [Int] == [130, 200, 150] && Int(system()["brightness"] as? Double ?? -1) == 30
        }
        reads("hub-brightness-value", "30%", app)
        chosen("hub-colour-sage", app)

        let quiet = before["quiet"] as? Bool ?? true
        flip("hub-quiet", app)
        until("the fan told") { system()["quiet"] as? Bool == !quiet }
        shot("sb-15-hub-light", app)
        flip("hub-quiet", app)
        until("the fan told again") { system()["quiet"] as? Bool == quiet }
    }

    /// A colour tapped while the brightness is still on its way to the hub: both arrive, nothing is said to have gone
    /// wrong, and the page goes on showing what the bed says.
    func testAColourWhileTheBrightnessIsOnItsWay() throws {
        let (app, relay) = try openThroughRelay { _ in nil }
        page("hub", "Bed hub", app)
        let slider = app.sliders["hub-brightness"].firstMatch
        reveal(app.buttons["hub-colour-rose"], app)
        reveal(slider, app)
        let dim = Int(system()["brightness"] as? Double ?? 0)
        let value = any("hub-brightness-value", app)
        relay.hold("PUT /api/hub/light", for: 6)
        slider.adjust(toNormalizedSliderPosition: dim < 55 ? 0.8 : 0.2)
        app.buttons["hub-colour-rose"].tap()
        XCTAssertFalse(any("toast", app).waitForExistence(timeout: 3), "nothing went wrong")
        let level = Int(value.label.replacingOccurrences(of: "%", with: "")) ?? -1
        XCTAssertTrue(level > 0 && level != dim, "the page shows what was asked for: \(value.label)")
        until("the brightness and the colour at the hub") {
            Int(system()["brightness"] as? Double ?? -1) == level && system()["rgb"] as? [Int] == [235, 110, 140]
        }
        chosen("hub-colour-rose", app)
        shot("sb-33-hub-light-both", app)
        // changed somewhere else: the page follows
        let other = level == 45 ? 55 : 45
        Bed.put("/api/hub/light", ["brightness": other])
        reads("hub-brightness-value", "\(other)%", app)
    }

    func testRestartAndAddWaterAskFirst() {
        let app = open()
        page("hub", "Bed hub", app)
        let people = snapshot()["people"] as? [[String: Any]] ?? []
        let lit = people.filter { ($0["bed"] as? [String: Any])?["on"] as? Bool == true }.compactMap { $0["id"] as? String }
        let restarts = hubActions("restart"), fills = hubActions("water_fill")

        tap("hub-restart-open", app)
        reads("hub-ask-title", "Restart the hub?", app)
        says("The hub restarts and is back in about a minute. Temperatures resume afterwards.", app)
        // a night may begin or end while the sheet is open: what it offers follows the server
        until("the sheet offers what the server would take") {
            app.buttons["hub-ask-yes"].label == (running() ? "Restart anyway" : "Restart")
        }
        if app.buttons["hub-ask-yes"].label == "Restart anyway" {
            reads("hub-ask-running", "A night is running, so both sides pause heating and cooling for that minute.", app)
        } else {
            XCTAssertFalse(any("hub-ask-running", app).exists)
        }
        shot("sb-16-hub-restart", app)
        app.buttons["hub-ask-cancel"].tap()
        gone("hub-ask-title", app)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(hubActions("restart"), restarts, "Cancel restarts nothing")

        tap("hub-restart-open", app)
        yes("Restarting the hub. It's back in about a minute.", app)
        until("the hub restarted") { hubActions("restart") == restarts + 1 }
        gone("hub-ask-title", app)
        XCTAssertLessThan(hub()["uptime_s"] as? Double ?? 9999, 120, "it has only just started")

        // straight away again: the server's answer is shown in the sheet, which stays
        tap("hub-restart-open", app)
        let again = app.buttons["hub-ask-yes"]
        let plain = !again.label.hasSuffix("anyway")
        again.tap()
        let problem = any("hub-ask-problem", app)
        XCTAssertTrue(problem.waitForExistence(timeout: 15), "what the server said")
        if plain, !problem.label.hasPrefix("The hub was restarted"), again.label.hasSuffix("anyway") {
            again.tap()                                        // a night began meanwhile: that was said first
        }
        waitFor(problem, "label BEGINSWITH 'The hub was restarted a moment ago. Try again in '")
        shot("sb-17-hub-restart-refused", app)
        XCTAssertEqual(hubActions("restart"), restarts + 1)
        app.buttons["hub-ask-cancel"].tap()
        gone("hub-ask-title", app)

        // add water: the steps first
        let untried = (hub()["untried"] as? [String] ?? []).contains("water_fill")
        reveal(app.buttons["hub-fill-open"], app)
        XCTAssertEqual(app.buttons["hub-fill-open"].label, untried ? "Add water (not tried yet)…" : "Add water…")
        tap("hub-fill-open", app)
        reads("hub-ask-title", "Add water", app)
        says("This puts the hub into its fill mode. Follow the maker's instructions for adding water.", app)
        ends("Make sure nobody is on the topper.", app)
        ends("Start fill mode here, then add water as the maker describes.", app)
        ends("Stop when it's full, then check the status here.", app)
        if untried { reads("hub-ask-untried", "Not tried on this setup yet. Go slowly, and stop if anything looks wrong.", app) }
        until("the sheet offers what the server would take") {
            app.buttons["hub-ask-yes"].label == (running() ? "Start anyway" : "Start fill mode")
        }
        if app.buttons["hub-ask-yes"].label == "Start anyway" {
            reads("hub-ask-running", "A night is running. Filling now interrupts it.", app)
        }
        shot("sb-18-hub-add-water", app)
        app.buttons["hub-ask-cancel"].tap()
        gone("hub-ask-title", app)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(hubActions("water_fill"), fills, "Cancel starts nothing")

        tap("hub-fill-open", app)
        yes("Fill mode started.", app)
        until("fill mode started at the hub") { hubActions("water_fill") == fills + 1 && hub()["last_command"] as? String == "FILL START" }
        gone("hub-ask-title", app)

        // the tests after these find the bed as it was: on again where it was on
        Bed.sim(speed: 20)
        until("the bed on again after the restart", within: 90) {
            let now = snapshot()["people"] as? [[String: Any]] ?? []
            return lit.allSatisfy { id in (now.first { $0["id"] as? String == id }?["bed"] as? [String: Any])?["on"] as? Bool == true }
        }
        Bed.sim(speed: 1)
    }

    /// Yes in the sheet that asks, and what the app says once it is done. That line stays for under three seconds, so
    /// it is looked for at once. A night that began in that very moment makes the server say no once; the sheet then
    /// offers "anyway", and that is pressed too.
    private func yes(_ said: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons["hub-ask-yes"]
        let plain = !button.label.hasSuffix("anyway")
        button.tap()
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", said), object: any("toast", app))
        if XCTWaiter().wait(for: [shown], timeout: plain ? 8 : 15) == .completed { return }
        guard plain, any("hub-ask-running", app).exists, button.exists else {
            XCTFail("nothing said: \(said)", file: file, line: line)
            return
        }
        button.tap()
        toast(said, app, file: file, line: line)
    }

    func testTroubleAtTheHubAndItsDetails() {
        Bed.post("/api/sim", ["low_water": true])
        until("the hub short of water") { (system()["hub"] as? [String: Any])?["ok"] as? Bool == false }
        until("the water job due") { job("water")["status_text"] as? String == "Needs water now" }
        let app = open()
        row("hub", says: "Check the water", app)
        row("care", says: careSummary(), app)
        page("care", "Care", app)
        reads("care-job-water", careRow(job("water")), app)
        back(app)

        page("hub", "Bed hub", app)
        reads("hub-line", "Check the water", app)
        says("Reported by the hub.", app)
        unfold("settings.hub.detail", app)
        reads("hub-fact-water", "Water, Check the water, The hub reports: reservoir 0. What these numbers mean isn't confirmed, so it's worth a look.",
              app, within: 25)
        reads("hub-fact-safety", "Safety check, OK", app)
        reads("hub-fact-wifi", "Wi-Fi, Strong · -52 dBm, Home network · 192.0.2.10", app)
        let detail = hub()
        let power = (detail["fan"] as? [String: Any])?["pwm"] as? Double ?? 0
        reads("hub-fact-fan", "Fan, Left 1800 rpm · Right 1790 rpm, Power \(Int(power))%", app)
        reads("hub-fact-humidity", "Room humidity, 42%", app)
        let firmware = detail["firmware"] as? [String: Any] ?? [:]
        reads("hub-fact-firmware", "Installed, \(firmware["version"] as? String ?? "")", app)
        reads("hub-fact-build", "Build, \(firmware["build"] as? String ?? "")", app)
        reads("hub-fact-panel", "Light panel, \(firmware["panel"] as? String ?? "")", app)
        reveal(any("hub-fact-panel", app), app)
        shot("sb-19-hub-detail", app)

        // a fault: named, with the side and what to do
        Bed.post("/api/sim", ["low_water": false, "fault": "water_flow", "fault_zone": "left"])
        reads("hub-fault-water_flow", "Water isn't flowing · Left side, Check the water level and that the hoses aren't kinked.", app, within: 40)
        reads("hub-line", (system()["hub"] as? [String: Any])?["line"] as? String ?? "?", app)
        reveal(any("hub-fault-water_flow", app), app)
        shot("sb-20-hub-fault", app)
        Bed.post("/api/sim", ["clear_faults": true])
        reads("hub-line", "All good", app, within: 40)
        gone("hub-fault-water_flow", app)
        reads("hub-fact-water", "Water, OK", app, within: 25)
        back(app)
        row("hub", says: "All good", app)
        row("care", says: careSummary(), app)
    }

    // MARK: Care

    func testCareDoneLaterAndTheOwnersChanges() throws {
        let first = try XCTUnwrap(care().first { $0["trigger"] as? String == "interval" }, "a job on a schedule")
        let id = try XCTUnwrap(first["id"] as? String), title = first["title"] as? String ?? ""
        let today = try XCTUnwrap(careList()["today"] as? String)
        let app = open()
        row("care", says: "All up to date", app)
        page("care", "Care", app)
        says("Small jobs that keep the bed clean and quiet. Each one counts from the day you last did it.", app)
        // every job, in the server's words
        for job in care() { reads("care-job-\(job["id"] as? String ?? "")", careRow(job), app) }
        XCTAssertTrue(app.buttons["care-add"].exists)
        shot("sb-21-care", app)

        // the steps, and how often
        tap("care-job-\(id)", app)
        reads("care-sheet-title", title, app)
        reads("care-sheet-status", first["status_text"] as? String ?? "", app)
        reads("care-sheet-history", "Not marked as done yet, counting from \(dayText(first["counting_from"] as? String ?? ""))", app)
        for step in first["steps"] as? [String] ?? [] { ends(step, app) }
        shot("sb-22-care-job", app)
        XCTAssertFalse(app.buttons["care-days-save"].isEnabled, "nothing to save yet")
        write("care-days", "45", app, clearing: 4)
        tap("care-days-save", app)
        typed = false
        reads("care-said", "Interval saved.", app)
        until("every 45 days on the server") { job(id)["interval_days"] as? Int == 45 }
        reads("care-sheet-status", job(id)["status_text"] as? String ?? "", app)

        // when it was last done: a year ago, so it is late now
        tap("care-when-pick", app)
        let year = String(today.prefix(4)), ago = "\((Int(year) ?? 0) - 1)\(today.dropFirst(4))"
        let wheel = app.pickerWheels.matching(NSPredicate(format: "value BEGINSWITH %@", year)).firstMatch
        reveal(wheel, app)
        wheel.adjust(toPickerWheelValue: String(ago.prefix(4)))
        reads("care-when-value", dayText(ago), app)
        tap("care-when-save", app)
        reads("care-said", "Date saved.", app)
        until("the date on the server") { job(id)["last_done"] as? String == ago }
        reads("care-sheet-history", "Last done \(dayText(ago))", app)
        XCTAssertEqual(job(id)["status"] as? String, "overdue")
        reads("care-sheet-status", job(id)["status_text"] as? String ?? "", app)
        reveal(any("care-when-value", app), app)
        shot("sb-23-care-job-edit", app)
        app.buttons["care-sheet-close"].tap()
        gone("care-sheet-title", app)
        reads("care-job-\(id)", careRow(job(id)), app)
        shot("sb-24-care-late", app)
        back(app)
        row("care", says: "1 due", app)

        // put off for a week, from the sheet
        page("care", "Care", app)
        tap("care-job-\(id)", app)
        app.buttons["care-sheet-later"].tap()
        toast("OK, I'll remind you next week.", app)
        until("put off on the server") { job(id)["snoozed_until"] is String }
        gone("care-sheet-title", app)
        reads("care-job-\(id)", careRow(job(id)), app)
        XCTAssertTrue(careRow(job(id)).contains(" · later"))

        // done, from the list
        tap("care-done-\(id)", app)
        toast("Marked as done.", app)
        until("done today on the server") { job(id)["last_done"] as? String == today && !(job(id)["snoozed_until"] is String) }
        reads("care-job-\(id)", careRow(job(id)), app)

        // no reminders for it, and on again
        tap("care-job-\(id)", app)
        reads("care-sheet-history", "Last done \(dayText(today))", app)
        flip("care-remind", app)
        reads("care-said", "Turned off.", app)
        until("turned off on the server") { job(id)["enabled"] as? Bool == false }
        reads("care-sheet-status", "Turned off", app)
        XCTAssertFalse(app.buttons["care-sheet-done"].exists, "nothing to mark done while it is off")
        flip("care-remind", app)
        reads("care-said", "Turned on.", app)
        until("turned on again") { job(id)["enabled"] as? Bool == true }
        app.buttons["care-sheet-close"].tap()
        gone("care-sheet-title", app)
        back(app)
        row("care", says: "All up to date", app)
    }

    /// A phone that counts the years another way (2026 is 2569 in Thailand): the wheel shows them so, and the server
    /// still gets the day it means.
    func testTheDateWheelOnAPhoneWithAnotherCalendar() throws {
        let first = try XCTUnwrap(care().first { $0["trigger"] as? String == "interval" }, "a job on a schedule")
        let id = try XCTUnwrap(first["id"] as? String)
        let today = try XCTUnwrap(careList()["today"] as? String), year = Int(today.prefix(4)) ?? 0
        let app = open(["-AppleLocale", "en_US@calendar=buddhist"])
        page("care", "Care", app)
        tap("care-job-\(id)", app)
        tap("care-when-pick", app)
        let wheel = app.pickerWheels.matching(NSPredicate(format: "value BEGINSWITH %@", "\(year + 543)")).firstMatch
        reveal(wheel, app)
        let shown = wheel.value as? String ?? ""
        wheel.adjust(toPickerWheelValue: shown.replacingOccurrences(of: "\(year + 543)", with: "\(year + 542)"))
        tap("care-when-save", app)
        reads("care-said", "Date saved.", app)
        let ago = "\(year - 1)\(today.dropFirst(4))"
        until("the day on the server") { job(id)["last_done"] as? String == ago }
        shot("sb-34-care-other-calendar", app)
    }

    func testAJobOfYourOwn() throws {
        let app = open()
        page("care", "Care", app)
        tap("care-add", app)
        reads("care-add-title", "Add your own job", app)
        XCTAssertFalse(app.buttons["care-add-yes"].isEnabled, "it needs a name")
        shot("sb-25-care-add", app)
        write("care-new-name", "Wash the topper cover", app)
        XCTAssertEqual(app.textFields["care-new-days"].value as? String, "30")
        waitFor(app.buttons["care-add-yes"], "isEnabled == true")
        app.buttons["care-add-yes"].tap()
        typed = false
        toast("Added.", app)
        gone("care-add-title", app)
        until("the job on the server") { care().contains { $0["title"] as? String == "Wash the topper cover" } }
        let made = try XCTUnwrap(care().first { $0["title"] as? String == "Wash the topper cover" })
        let id = try XCTUnwrap(made["id"] as? String)
        XCTAssertEqual(made["interval_days"] as? Int, 30)
        XCTAssertEqual(made["custom"] as? Bool, true)
        reads("care-job-\(id)", careRow(made), app)

        // the same name again: the server's answer is shown, and what was typed stays
        tap("care-add", app)
        write("care-new-name", "Wash the topper cover", app)
        app.buttons["care-add-yes"].tap()
        typed = false
        reads("care-add-problem", "There's already a task with that name.", app)
        XCTAssertEqual(app.textFields["care-new-name"].value as? String, "Wash the topper cover")
        shot("sb-26-care-add-refused", app)
        app.buttons["care-add-cancel"].tap()
        gone("care-add-title", app)
        XCTAssertEqual(care().filter { $0["custom"] as? Bool == true }.count, 1)

        // removing it asks first
        tap("care-job-\(id)", app)
        reads("care-sheet-history", "Not marked as done yet, counting from \(dayText(made["counting_from"] as? String ?? ""))", app)
        tap("care-remove", app)
        says("Remove “Wash the topper cover” from the list?", app)
        reveal(app.buttons["care-remove-yes"], app)
        shot("sb-27-care-remove", app)
        tap("care-remove-cancel", app)
        XCTAssertFalse(job(id).isEmpty, "kept")
        tap("care-remove", app)
        tap("care-remove-yes", app)
        toast("Removed.", app)
        until("gone from the server") { job(id).isEmpty }
        gone("care-sheet-title", app)
        gone("care-job-\(id)", app)
    }

    // MARK: Someone who is not the owner

    func testSomeoneWhoIsNotTheOwner() throws {
        try XCTSkipIf(TestServer.password.isEmpty, "no sign-in server in this run")
        let owner = try Gate.token(TestServer.username, TestServer.password)
        let code = try XCTUnwrap(Gate.call("POST", "/api/auth/invites", ["person": "p2", "role": "sleeper"], owner)["code"] as? String)
        let password = UUID().uuidString
        let made = Gate.call("POST", "/api/auth/accept", ["code": code, "username": "visitor", "password": password])
        let account = try XCTUnwrap((made["me"] as? [String: Any])?["id"] as? String)
        undo.append { Gate.call("DELETE", "/api/auth/users/\(account)", nil, owner) }
        func jobs() -> [[String: Any]] { Gate.call("GET", "/api/care", nil, owner)["tasks"] as? [[String: Any]] ?? [] }
        let first = try XCTUnwrap(jobs().first { $0["trigger"] as? String == "interval" })
        let job = try XCTUnwrap(first["id"] as? String)
        undo.append { Gate.call("PUT", "/api/care/\(job)", ["last_done": ""], owner) }

        Self.connected = false
        let app = freshApp()
        typeServer(app, TestServer.signInAddress)
        let user = app.textFields["username"]
        XCTAssertTrue(user.waitForExistence(timeout: 20))
        user.tap()
        user.typeText("visitor")
        let field = app.secureTextFields["password"]
        field.tap()
        field.typeText(password)
        app.buttons["sign-in"].tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 25))
        noThanks()
        settingsTab(app)

        // the household's pages are the owner's
        XCTAssertTrue(app.buttons["settings-hub"].waitForExistence(timeout: 10))
        for id in ["pets", "layout", "guest"] { XCTAssertFalse(app.buttons["settings-\(id)"].exists, "\(id) is the owner's") }

        // their own side, but not which way the bed names its sides
        page("side", "Side of the bed", app)
        XCTAssertTrue(app.buttons["side-half-right"].waitForExistence(timeout: 10))
        chosen("side-half-right", app)
        XCTAssertTrue(app.buttons["side-check"].exists)
        XCTAssertTrue(app.buttons["side-swap"].exists)
        XCTAssertFalse(app.buttons["orientation-lie"].exists)
        XCTAssertFalse(app.buttons["orientation-foot"].exists)
        shot("sb-30-side-not-owner", app)
        back(app)

        // the hub: how it is doing, and nothing to change
        page("hub", "Bed hub", app)
        XCTAssertTrue(any("hub-line", app).waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        for id in ["hub-restart-open", "hub-fill-open", "fold-settings.hub.detail", "hub-colour-off"] {
            XCTAssertFalse(app.buttons[id].exists, "\(id) is the owner's")
        }
        XCTAssertFalse(app.sliders["hub-brightness"].exists)
        XCTAssertFalse(app.switches["set-hub-quiet"].exists)
        shot("sb-31-hub-not-owner", app)
        back(app)

        // care: done and later, but not how often, and no jobs of their own
        page("care", "Care", app)
        XCTAssertTrue(app.buttons["care-job-\(job)"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["care-add"].exists)
        tap("care-job-\(job)", app)
        reads("care-sheet-title", first["title"] as? String ?? "", app)
        XCTAssertTrue(app.buttons["care-sheet-later"].exists)
        for id in ["care-days", "care-days-save", "care-when-pick", "care-remove"] {
            XCTAssertFalse(any(id, app).exists, "\(id) is the owner's")
        }
        XCTAssertFalse(app.switches["set-care-remind"].exists)
        shot("sb-32-care-not-owner", app)
        app.buttons["care-sheet-done"].tap()
        toast("Marked as done.", app)
        until("done on the server") { jobs().first { $0["id"] as? String == job }?["last_done"] is String }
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

    // MARK: How it looks in the dark and in large text

    func testEveryPageInTheDark() {
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "dark"])
        furnish()
        tour(open(), "dark")
    }

    func testEveryPageInLargeText() {
        furnish()
        tour(open(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]), "large")
    }

    /// Something on every page: a pet, the whole bed with a split of its own temperature, a job that is late.
    private func furnish() {
        Bed.put("/api/pets", ["pets": [["name": "Biscuit", "kind": "dog", "weight_kg": 10.0, "side": "either", "sleeps_on_bed": "sometimes"]],
                              "ignore": true])
        Bed.put("/api/layout", ["usual": "whole", "sleeper": "p1", "other": "own_temp"])
        let today = careList()["today"] as? String ?? TestServer.day
        let ago = "\((Int(today.prefix(4)) ?? 0) - 1)\(today.dropFirst(4))"
        Bed.post("/api/care", ["title": "Wash the topper cover", "interval_days": 30, "last_done": ago,
                               "why": "A clean cover keeps the topper fresh.", "steps": ["Unzip the cover.", "Wash it cool and let it dry."]])
    }

    /// Every page and every sheet, top and bottom, with a picture of each.
    private func tour(_ app: XCUIApplication, _ look: String) {
        func picture(_ name: String) {
            fits(app)
            shot("sb-\(look)-\(name)", app)
        }
        let late = care().first { $0["custom"] as? Bool == true }?["id"] as? String ?? ""
        reveal(app.buttons["settings-care"], app)
        picture("00-home")

        page("side", "Side of the bed", app)
        picture("01-side")
        reveal(app.buttons["orientation-foot"], app)
        picture("02-side-end")
        tap("side-swap", app)
        XCTAssertTrue(any("swap-title", app).waitForExistence(timeout: 10))
        picture("03-swap")
        app.buttons["swap-cancel"].tap()
        gone("swap-title", app)
        tap("side-check", app)
        XCTAssertTrue(any("sidecheck-left", app).waitForExistence(timeout: 25))
        picture("04-check")
        app.buttons["sidecheck-skip"].tap()
        gone("sidecheck-title", app)
        back(app)

        page("pets", "Pets on the bed", app)
        XCTAssertTrue(any("pet-about-0", app).waitForExistence(timeout: 15))
        picture("05-pets")
        reveal(app.switches["set-pet-ignore"], app)
        picture("06-pets-end")
        back(app)

        page("layout", "Bed layouts", app)
        chosen("layout-whole", app)
        picture("07-layout")
        reveal(app.switches["set-layout-back"], app)
        picture("08-layout-end")
        back(app)

        page("guest", "Guest mode", app)
        picture("09-guest")
        reveal(app.buttons["guest-start"], app)
        picture("10-guest-end")
        back(app)

        page("hub", "Bed hub", app)
        XCTAssertTrue(any("hub-line", app).waitForExistence(timeout: 10))
        picture("11-hub")
        reveal(app.buttons["hub-fill-open"], app)
        picture("12-hub-maintenance")
        unfold("settings.hub.detail", app)
        reveal(any("hub-fact-firmware", app), app)
        picture("13-hub-detail")
        tap("hub-restart-open", app)
        XCTAssertTrue(any("hub-ask-title", app).waitForExistence(timeout: 10))
        picture("14-hub-restart")
        app.buttons["hub-ask-cancel"].tap()
        gone("hub-ask-title", app)
        tap("hub-fill-open", app)
        XCTAssertTrue(any("hub-ask-title", app).waitForExistence(timeout: 10))
        picture("15-hub-add-water")
        app.buttons["hub-ask-cancel"].tap()
        gone("hub-ask-title", app)
        back(app)

        page("care", "Care", app)
        XCTAssertTrue(app.buttons["care-job-\(late)"].waitForExistence(timeout: 15))
        picture("16-care")
        reveal(app.buttons["care-add"], app)
        picture("17-care-end")
        tap("care-job-\(late)", app)
        XCTAssertTrue(any("care-sheet-title", app).waitForExistence(timeout: 10))
        picture("18-care-job")
        reveal(app.buttons["care-remove"], app)
        picture("19-care-job-end")
        app.buttons["care-sheet-close"].tap()
        gone("care-sheet-title", app)
        tap("care-add", app)
        XCTAssertTrue(any("care-add-title", app).waitForExistence(timeout: 10))
        picture("20-care-add")
        app.buttons["care-add-cancel"].tap()
        gone("care-add-title", app)
        back(app)
    }
}

// MARK: The server that asks for a sign-in

private enum Gate {
    static func token(_ name: String, _ password: String) throws -> String {
        try XCTUnwrap(call("POST", "/api/auth/login", ["username": name, "password": password])["token"] as? String, "signed in")
    }

    @discardableResult
    static func call(_ method: String, _ path: String, _ body: [String: Any]? = nil, _ token: String = "") -> [String: Any] {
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
        var answer: Any?
        session.dataTask(with: r) { data, _, _ in
            answer = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            done.signal()
        }.resume()
        done.wait()
        return answer as? [String: Any] ?? [:]
    }
}

// MARK: Between the app and the server

/// The network between the app and the test server: everything goes through as it is, except a request the rule
/// answers itself (with the JSON it gives for "GET /api/care").
private final class BedRelay: @unchecked Sendable {
    private let queue = DispatchQueue(label: "bed-relay")
    private let listener: NWListener
    private let host: NWEndpoint.Host
    private let to: NWEndpoint.Port
    private let rule: (String) -> String?
    private var asked: [String] = []
    private var held: (start: String, seconds: TimeInterval)?
    private var refused: (start: String, words: String)?

    var port: UInt16 { listener.port?.rawValue ?? 0 }

    init(to address: String, rule: @escaping (String) -> String?) throws {
        let parts = address.split(separator: ":")
        host = NWEndpoint.Host(String(parts[0]))
        to = try XCTUnwrap(NWEndpoint.Port(String(parts[1])))
        self.rule = rule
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

    /// The next request that starts like this waits so long before it goes on.
    func hold(_ start: String, for seconds: TimeInterval) { queue.sync { held = (start, seconds) } }

    /// Requests that start like this are answered with an error in these words, until told otherwise.
    func refuse(_ start: String?, _ words: String = "") { queue.sync { refused = start.map { ($0, words) } } }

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
            // one request for each connection, so that the rule sees every one of them
            head = head.replacingOccurrences(of: "\r\nConnection: keep-alive", with: "\r\nConnection: close", options: .caseInsensitive)
            let request = Data(head.utf8) + bytes[end.lowerBound...]
            self.asked.append(what)
            if let no = self.refused, what.hasPrefix(no.start) {
                self.answer(c, "503 Service Unavailable", "{\"detail\":\"\(no.words)\"}")
            } else if let json = self.rule(what) {
                self.answer(c, "200 OK", json)
            } else if let wait = self.held, what.hasPrefix(wait.start) {
                self.held = nil
                self.queue.asyncAfter(deadline: .now() + wait.seconds) { self.pass(c, request) }
            } else {
                self.pass(c, request)
            }
        }
    }

    private func answer(_ c: NWConnection, _ status: String, _ json: String) {
        let text = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(json.utf8.count)\r\nConnection: close\r\n\r\n\(json)"
        c.send(content: Data(text.utf8), completion: .contentProcessed { _ in c.cancel() })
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
