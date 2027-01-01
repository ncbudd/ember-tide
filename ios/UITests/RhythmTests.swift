import Network
import XCTest

/// The Rhythm tab, driven in the simulator against the server's simulated bed: what it shows, every control, and that
/// no edit is lost or undone on its way to the server. The household is the one a new server starts with: "Left" (p1,
/// this phone) and "Right" (p2), each with the rhythms "Weeknights" and "Weekends".
final class RhythmTests: XCTestCase {
    /// The app on this simulator has already been pointed at the test server by an earlier test here.
    private static var connected = false
    /// The rhythms as they were before the first test here.
    private static var before: [[String: Any]] = []
    private var relay: Relay?

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        if Self.before.isEmpty { Self.before = Bed.get("/api/people/p1/rhythms") as? [[String: Any]] ?? [] }
        clean()
        jump("20:00", inBed: false)
    }

    override func tearDown() {
        relay?.stop()
        relay = nil
        clean()
        Bed.sim(time: "22:20", left: true, right: true)
        super.tearDown()
    }

    private func clean() {
        Bed.sim(speed: 1)
        for r in Self.before { Bed.put("/api/people/p1/rhythms/\(r["id"] as? String ?? "")", r) }
        for person in ["p1", "p2"] {
            Bed.post("/api/people/\(person)/flash/stop")
            Bed.post("/api/people/\(person)/tonight", ["action": "resume"])
        }
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "system", "units": "F", "clock": "auto"])
    }

    // MARK: The bed and the server

    /// A work night whatever today is (Friday and Saturday run another rhythm): the last Wednesday.
    private static let wednesday: String = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = cal.timeZone
        f.dateFormat = "yyyy-MM-dd"
        var day = f.date(from: TestServer.day) ?? Date()        // the run's own day, also past midnight
        while cal.component(.weekday, from: day) != 4 { day = cal.date(byAdding: .day, value: -1, to: day)! }
        return f.string(from: day)
    }()

    private func jump(_ time: String, inBed: Bool, speed: Double = 1) {
        Bed.post("/api/sim", ["jump_to": "\(Self.wednesday)T\(time)", "speed": speed, "presence": ["left": inBed, "right": inBed]])
    }

    private func saved(_ id: String = "weeknights") -> [String: Any] {
        (Bed.get("/api/people/p1/rhythms") as? [[String: Any]])?.first { $0["id"] as? String == id } ?? [:]
    }
    private func schedule(_ key: String, _ id: String = "weeknights") -> Any? { (saved(id)["schedule"] as? [String: Any])?[key] }
    private func phase(_ phase: String, _ key: String, _ id: String = "weeknights") -> Any? {
        (saved(id)["phases"] as? [[String: Any]])?.first { $0["id"] as? String == phase }?[key]
    }
    /// A phase's temperature on the server, in whole degrees Fahrenheit.
    private func degrees(_ id: String) -> Int? { (phase(id, "temp_c") as? Double).map { Int(($0 * 9 / 5 + 32).rounded()) } }

    private func until(_ what: String, within: TimeInterval = 20, _ ready: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(within)
        while Date() < end {
            if ready() { return }
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTFail("never happened: \(what)", file: file, line: line)
    }

    // MARK: Driving the app

    /// The app, on the Rhythm tab. Only the first test here types the server's address.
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
        rhythmTab(app)
        XCTAssertTrue(app.staticTexts["rhythm-name"].waitForExistence(timeout: 15), "the rhythm", file: file, line: line)
        return app
    }

    /// The app on Tonight, with this test between it and the server.
    private func openThroughRelay(file: StaticString = #filePath, line: UInt = #line) throws -> (XCUIApplication, Relay) {
        let relay = try Relay(to: TestServer.address)
        self.relay = relay
        Self.connected = false
        let app = freshApp()
        typeServer(app, "http://127.0.0.1:\(relay.port)", file: file, line: line)
        let who = app.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone", file: file, line: line)
        who.tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 20), "Tonight", file: file, line: line)
        return (app, relay)
    }

    private func rhythmTab(_ app: XCUIApplication) { app.tabBars.buttons["Rhythm"].tap() }

    /// Bring something on the screen, clear of the tabs that float over its lower edge.
    private func reveal(_ e: XCUIElement, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForExistence(timeout: 10), "\(e) exists", file: file, line: line)
        let low = app.tabBars.firstMatch.frame.minY - 80                  // and of a message above them
        for _ in 0..<14 {
            settle(e)
            if e.frame.maxY > low { drag(app, by: -0.25) } else if e.frame.minY < 70 { drag(app, by: 0.25) } else { return }
        }
        XCTFail("could not scroll to \(e)", file: file, line: line)
    }
    /// A slow drag along the left edge, where nothing is hit by it.
    private func drag(_ app: XCUIApplication, by part: CGFloat) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5 + part)),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    private func tap(_ id: String, _ app: XCUIApplication, times: Int = 1, file: StaticString = #filePath, line: UInt = #line) {
        let b = app.buttons[id].firstMatch
        reveal(b, app, file: file, line: line)
        for i in 0..<times {
            if i > 0 { settle(b) }              // the row may move as what the tap before changed is drawn
            b.tap()
        }
    }
    private func reads(_ id: String, _ label: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(app.descendants(matching: .any).matching(identifier: id).firstMatch, "label == \"\(label)\"", file: file, line: line)
    }
    private func openTiming(_ app: XCUIApplication, _ open: Bool = true) {
        let fold = app.buttons["fold-rhythm.timing"]
        reveal(fold, app)
        if (fold.value as? String == "open") != open { fold.tap() }
        waitFor(fold, "value == '\(open ? "open" : "closed")'")
    }
    /// The switch itself is at the right end of its row.
    private func flip(_ id: String, _ app: XCUIApplication) {
        let s = app.switches[id].firstMatch
        reveal(s, app)
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    // MARK: What it shows

    func testShowsBothRhythms() {
        let app = open()
        openTiming(app, false)
        reads("screen-title", "Rhythm", app)
        reads("rhythm-name", "Weeknights", app)
        reads("rhythm-nights", "Nights before a work day · Sun–Thu nights · tonight", app)
        XCTAssertTrue(app.buttons["Weeknights"].isSelected)
        reads("rhythm-bedtime", "Bedtime, 10:15 PM", app)
        reads("rhythm-wake", "Wake, 6:30 AM", app)
        XCTAssertTrue(app.buttons["fold-rhythm.timing"].label.contains("Starts when you get in · ready 45 min before"))
        reads("phase-wind-down", "Wind-down, 45 min before bedtime, 68°", app)
        reads("phase-fall-asleep", "Fall asleep, when you get in bed, 66°", app)
        reads("phase-deep", "Deep, 40 min after getting in bed, 63°", app)
        reads("phase-late", "Late night, at 3:00 AM, 65°", app)
        reads("phase-wake", "Warm wake, 30 min before wake, 74°", app)
        shot("r01-weeknights", app)
        app.swipeUp(velocity: .fast)
        let studio = app.descendants(matching: .any)["rhythm-studio"].firstMatch
        waitFor(studio, "isHittable == true")
        XCTAssertTrue(studio.label.hasPrefix("This is the same rhythm as in Studio: a change in one shows in the other."))
        XCTAssertTrue(studio.frame.maxY <= app.tabBars.firstMatch.frame.minY, "all of it can be read above the tabs")
        shot("r02-weeknights-end", app)

        reveal(app.buttons["Weekends"], app)
        app.buttons["Weekends"].tap()
        reads("rhythm-name", "Weekends", app)
        reads("rhythm-nights", "Nights before a day off · Fri & Sat nights", app)
        XCTAssertTrue(app.buttons["Weekends"].isSelected)
        XCTAssertFalse(app.buttons["Weeknights"].isSelected)
        reads("rhythm-bedtime", "Bedtime, 11:00 PM", app)
        reads("rhythm-wake", "Wake, 8:00 AM", app)
        shot("r03-weekends", app)

        // the days themselves are chosen in Settings
        app.buttons["setting-link-workdays"].tap()
        waitFor(app.tabBars.buttons["Settings"], "isSelected == true")
    }

    func testMarksThePhaseRunningNow() {
        jump("22:20", inBed: true, speed: 30)
        func me(_ part: String) -> [String: Any]? {
            let people = (Bed.get("/api/snapshot") as? [String: Any])?["people"] as? [[String: Any]]
            return people?.first { $0["id"] as? String == "p1" }?[part] as? [String: Any]
        }
        until("seen in bed", within: 40) { me("presence")?["present"] as? Bool == true }
        Bed.post("/api/people/p1/tonight", ["action": "start_now"])
        until("the night running") { me("night")?["phase_id"] as? String == "fall_asleep" }
        Bed.sim(speed: 1)
        let app = open()
        reads("phase-fall-asleep", "Fall asleep, now, when you get in bed, 66°", app)
        reads("phase-deep", "Deep, 40 min after getting in bed, 63°", app)
        reveal(app.buttons["phase-late"], app)
        shot("r04-now", app)
        // the other rhythm has the same phases, but it is not running
        reveal(app.buttons["Weekends"], app)
        app.buttons["Weekends"].tap()
        reads("phase-fall-asleep", "Fall asleep, when you get in bed, 66°", app)
    }

    func testInCelsiusWithA24HourClock() {
        _ = Bed.patch("/api/people/p1/settings", ["units": "C", "clock": "24"])
        let app = open()
        reads("rhythm-bedtime", "Bedtime, 22:15", app)
        reads("phase-late", "Late night, at 03:00, 18.3°", app)
        tap("phase-late", app)
        tap("Warmer, Late night", app)
        reads("phase-late", "Late night, at 03:00, 18.5°", app)
        until("the next half degree on the server") { (self.phase("late", "temp_c") as? Double) == 18.5 }
        shot("r05-celsius", app)
        tap("rhythm-wake", app)
        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.pickerWheels.count, 2, "no AM and PM on a 24-hour wheel")
        shot("r06-wheel-24h", app)
    }

    // MARK: Every control

    func testBedtimeAndWake() {
        let app = open()
        tap("rhythm-bedtime-earlier", app, times: 2)
        reads("rhythm-bedtime", "Bedtime, 9:45 PM", app)
        tap("rhythm-wake-later", app)
        reads("rhythm-wake", "Wake, 6:45 AM", app)
        XCTAssertTrue(app.staticTexts["toast"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["toast"].label, "Saved")
        shot("r07-saved", app)
        until("both on the server") { self.schedule("bedtime") as? String == "21:45" && self.schedule("wake") as? String == "06:45" }

        // any minute, on a wheel
        tap("rhythm-wake", app)
        let wheels = app.pickerWheels
        XCTAssertTrue(wheels.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(wheels.count, 3)
        wheels.element(boundBy: 0).adjust(toPickerWheelValue: "7")
        wheels.element(boundBy: 1).adjust(toPickerWheelValue: "20")
        shot("r08-wheel", app)
        app.buttons["sheet-done"].tap()
        reads("rhythm-wake", "Wake, 7:20 AM", app)
        until("on the server") { self.schedule("wake") as? String == "07:20" }
        XCTAssertEqual(schedule("bedtime") as? String, "21:45")
    }

    func testTimingDetails() {
        let app = open()
        openTiming(app)
        let start = app.switches["rhythm-start-in-bed"].firstMatch
        XCTAssertEqual(start.value as? String, "1")
        XCTAssertTrue(app.buttons["rhythm-lead-45"].isSelected)
        reveal(app.switches["rhythm-wait-for-sleep"].firstMatch, app)
        shot("r09-timing", app)
        reads("rhythm-window-start", "Earliest start, 9:00 PM", app)
        reads("rhythm-window-end", "Keep pre-conditioning until, 1:30 AM", app)
        reveal(app.buttons["rhythm-window-end"], app)
        shot("r10-timing-end", app)

        // what the little i says
        tap("About pre-conditioning", app)
        let words = "Your side gets to its first temperature before bedtime, so the bed is ready when you get in. If your phone shows you're out, it waits."
        let tip = app.staticTexts.matching(NSPredicate(format: "label == %@", words)).firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)                                    // it grows out of the little i
        shot("r11-tip", app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78)).tap()
        XCTAssertTrue(tip.waitForNonExistence(timeout: 10))

        flip("rhythm-wait-for-sleep", app)
        waitFor(app.switches["rhythm-wait-for-sleep"].firstMatch, "value == '0'")
        tap("rhythm-lead-30", app)
        waitFor(app.buttons["rhythm-lead-30"], "isSelected == true")
        tap("rhythm-window-start-later", app)
        reads("rhythm-window-start", "Earliest start, 9:15 PM", app)
        tap("rhythm-window-end-earlier", app)
        reads("rhythm-window-end", "Keep pre-conditioning until, 1:15 AM", app)
        until("all four on the server") {
            self.schedule("wait_for_sleep") as? Bool == false && self.schedule("precool_lead_min") as? Int == 30
                && self.schedule("window_start") as? String == "21:15" && self.schedule("window_end") as? String == "01:15"
        }

        // starting at bedtime instead: what only matters when you get in goes away
        flip("rhythm-start-in-bed", app)
        waitFor(start, "value == '0'")
        XCTAssertTrue(app.switches["rhythm-wait-for-sleep"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["rhythm-window-start"].exists)
        XCTAssertFalse(app.buttons["rhythm-window-end"].exists)
        shot("r12-starts-at-bedtime", app)
        until("on the server") { self.schedule("start_on_presence") as? Bool == false }
        openTiming(app, false)
        XCTAssertTrue(app.buttons["fold-rhythm.timing"].label.contains("Starts at bedtime · ready 30 min before"))
    }

    func testPhases() {
        let app = open()
        let deep = app.buttons["phase-deep"]
        XCTAssertEqual(deep.value as? String, "closed")
        tap("phase-deep", app)
        waitFor(deep, "value == 'open'")
        XCTAssertTrue(app.buttons["phase-deep-ramp-20"].isSelected)
        reveal(app.buttons["phase-deep-ramp-0"], app)
        shot("r13-phase-open", app)
        tap("Warmer, Deep", app, times: 3)
        reads("phase-deep", "Deep, 40 min after getting in bed, 66°", app)
        tap("Cooler, Deep", app)
        tap("phase-deep-start-later", app)
        reads("phase-deep", "Deep, 55 min after getting in bed, 65°", app)
        XCTAssertEqual(app.staticTexts["phase-deep-start"].label, "55 min after getting in bed")
        tap("phase-deep-ramp-0", app)
        waitFor(app.buttons["phase-deep-ramp-0"], "isSelected == true")
        XCTAssertEqual(app.buttons["phase-deep-ramp-0"].label, "now")
        until("all of it on the server") {
            self.degrees("deep") == 65 && self.phase("deep", "ramp_min") as? Int == 0
                && (self.phase("deep", "start") as? [String: Any])?["offset_min"] as? Int == 55
        }

        // one with a time of its own; opening it closes the other
        tap("phase-late", app)
        waitFor(app.buttons["phase-late"], "value == 'open'")
        XCTAssertEqual(deep.value as? String, "closed")
        tap("phase-late-start-earlier", app, times: 2)
        reads("phase-late", "Late night, at 2:30 AM, 65°", app)
        reads("phase-late-start", "Starts at, 2:30 AM", app)
        reveal(app.buttons["phase-late-ramp-30"], app)
        shot("r14-phase-at-a-time", app)
        until("on the server") { (self.phase("late", "start") as? [String: Any])?["time"] as? String == "02:30" }

        // before bedtime, down to nothing
        tap("phase-wind-down", app)
        tap("phase-wind-down-start-later", app, times: 3)
        reads("phase-wind-down", "Wind-down, at bedtime, 68°", app)
        XCTAssertEqual(app.staticTexts["phase-wind-down-start"].label, "at bedtime")
        tap("phase-wind-down", app)
        waitFor(app.buttons["phase-wind-down"], "value == 'closed'")
    }

    func testStopsAtWhatTheBedCanDo() throws {
        let household = try XCTUnwrap((Bed.get("/api/snapshot") as? [String: Any])?["household"] as? [String: Any])
        let most = try XCTUnwrap(household["max_c"] as? Double)
        var r = saved()
        var phases = try XCTUnwrap(r["phases"] as? [[String: Any]])
        phases[4]["temp_c"] = most - 0.3
        r["phases"] = phases
        Bed.put("/api/people/p1/rhythms/weeknights", r)
        let app = open()
        tap("phase-wake", app)
        tap("Warmer, Warm wake", app, times: 3)
        until("the bed's warmest") { self.phase("wake", "temp_c") as? Double == most }
        reads("phase-wake", "Warm wake, 30 min before wake, \(Int((most * 9 / 5 + 32).rounded()))°", app)
    }

    // MARK: No edit is lost or undone

    /// The web app once undid the first of these: it went back to a copy from before it.
    func testAnEditThenAnotherTabThenAnotherEdit() {
        let app = open()
        tap("phase-deep", app)
        tap("Warmer, Deep", app)
        app.tabBars.buttons["Tonight"].tap()                                // at once: inside the pause before saving
        rhythmTab(app)
        reads("phase-deep", "Deep, 40 min after getting in bed, 64°", app)
        tap("rhythm-wake-later", app)
        reads("rhythm-wake", "Wake, 6:45 AM", app)
        until("both edits on the server") { self.degrees("deep") == 64 && self.schedule("wake") as? String == "06:45" }
        Thread.sleep(forTimeInterval: 2)                                    // and nothing sent after that undoes one
        XCTAssertEqual(degrees("deep"), 64)
        XCTAssertEqual(schedule("wake") as? String, "06:45")
        reads("phase-deep", "Deep, 40 min after getting in bed, 64°", app)
        shot("r15-both-edits", app)
    }

    func testPuttingTheAppAwaySavesAtOnce() {
        let app = open()
        tap("rhythm-wake-later", app)
        XCUIDevice.shared.press(.home)
        until("on the server") { self.schedule("wake") as? String == "06:45" }
        app.activate()
        reads("rhythm-wake", "Wake, 6:45 AM", app)

        // changed in Studio meanwhile: shown when the app is opened again
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        var r = saved()
        var s = r["schedule"] as? [String: Any] ?? [:]
        s["bedtime"] = "21:30"
        r["schedule"] = s
        Bed.put("/api/people/p1/rhythms/weeknights", r)
        app.activate()
        reads("rhythm-bedtime", "Bedtime, 9:30 PM", app)
        reads("rhythm-wake", "Wake, 6:45 AM", app)
    }

    func testAnEditTheServerRefusesIsShownToBePutRight() {
        var r = saved()
        var s = r["schedule"] as? [String: Any] ?? [:]
        s["wake"] = "11:45"
        r["schedule"] = s
        Bed.put("/api/people/p1/rhythms/weeknights", r)
        let app = open()
        tap("rhythm-wake-later", app)
        let why = "Couldn't save: the wake time has to be in the morning after bedtime, before 12:00 noon"
        reads("rhythm-not-saved", why, app)
        reads("rhythm-wake", "Wake, 12:00 PM", app)
        XCTAssertFalse(app.buttons["rhythm-save-again"].exists, "the same would be refused again")
        shot("r16-refused", app)
        XCTAssertEqual(schedule("wake") as? String, "11:45")

        // put right
        tap("rhythm-wake-earlier", app, times: 2)
        XCTAssertTrue(app.staticTexts["rhythm-not-saved"].waitForNonExistence(timeout: 10))
        until("on the server") { self.schedule("wake") as? String == "11:30" }

        // or left: then it is as it was
        tap("rhythm-wake-later", app, times: 2)
        reads("rhythm-not-saved", why, app)
        app.tabBars.buttons["Sleep"].tap()
        rhythmTab(app)
        // what the server has: 11:30, or 11:45 when a slow runner left more than the pause between the two taps, so
        // that the first of them was saved by itself before the second was refused
        let kept = schedule("wake") as? String
        XCTAssertTrue(kept == "11:30" || kept == "11:45", "the refused time is not on the server: \(kept ?? "nothing")")
        reads("rhythm-wake", kept == "11:45" ? "Wake, 11:45 AM" : "Wake, 11:30 AM", app)
        XCTAssertFalse(app.staticTexts["rhythm-not-saved"].exists)
    }

    func testComingBackWhileASaveIsStillOnItsWay() throws {
        let (app, relay) = try openThroughRelay()
        rhythmTab(app)
        XCTAssertTrue(app.staticTexts["rhythm-name"].waitForExistence(timeout: 15))
        relay.rule = { $0.hasPrefix("PUT ") ? .hold : .pass }
        tap("phase-deep", app)
        tap("Warmer, Deep", app)
        app.tabBars.buttons["Tonight"].tap()
        until("the save on its way") { relay.count("PUT ") == 1 }
        let sent = Date()
        rhythmTab(app)
        reads("phase-deep", "Deep, 40 min after getting in bed, 64°", app)
        tap("rhythm-wake-later", app)
        reads("rhythm-wake", "Wake, 6:45 AM", app)
        Thread.sleep(forTimeInterval: 1.5)
        // The app gives a request 12 seconds and then sends the edit again, as it should. On a slow runner the steps
        // above can take that long, and the held save is then asked a second time: only inside the limit does a
        // second request mean that the new edit did not wait.
        let inTime = Date().timeIntervalSince(sent) < 9
        if inTime { XCTAssertEqual(relay.count("PUT "), 1, "the second waits for the first") }
        relay.rule = { _ in .pass }
        relay.release()
        until("both edits on the server") { self.degrees("deep") == 64 && self.schedule("wake") as? String == "06:45" }
        reads("phase-deep", "Deep, 40 min after getting in bed, 64°", app)
        reads("rhythm-wake", "Wake, 6:45 AM", app)
        if inTime { XCTAssertEqual(relay.count("PUT "), 2) }
    }

    func testAnEditThatCouldNotBeSavedIsKeptAndSentAgain() throws {
        let (app, relay) = try openThroughRelay()
        rhythmTab(app)
        XCTAssertTrue(app.staticTexts["rhythm-name"].waitForExistence(timeout: 15))
        relay.rule = { $0.contains("/rhythms") ? .drop : .pass }
        tap("rhythm-wake-later", app)
        reads("rhythm-not-saved", "Couldn't save: can't reach your server right now", app)
        reads("rhythm-wake", "Wake, 6:45 AM", app)
        shot("r17-could-not-save", app)
        app.buttons["rhythm-save-again"].tap()                              // still no luck
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(app.staticTexts["rhythm-not-saved"].exists)
        XCTAssertEqual(schedule("wake") as? String, "06:30")
        relay.rule = { _ in .pass }
        waitFor(app.buttons["rhythm-save-again"], "isEnabled == true")
        app.buttons["rhythm-save-again"].tap()
        until("on the server") { self.schedule("wake") as? String == "06:45" }
        XCTAssertTrue(app.staticTexts["rhythm-not-saved"].waitForNonExistence(timeout: 10))

        // left while it could not be saved, changed elsewhere meanwhile: both are there afterwards
        relay.rule = { $0.contains("/rhythms") ? .drop : .pass }
        tap("rhythm-wake-later", app)
        app.tabBars.buttons["Tonight"].tap()
        let toast = app.staticTexts["toast"]
        XCTAssertTrue(toast.waitForExistence(timeout: 20))
        XCTAssertEqual(toast.label, "Couldn't save: can't reach your server right now")
        shot("r18-could-not-save-elsewhere", app)
        var r = saved()
        var s = r["schedule"] as? [String: Any] ?? [:]
        s["bedtime"] = "21:30"
        r["schedule"] = s
        Bed.put("/api/people/p1/rhythms/weeknights", r)
        relay.rule = { _ in .pass }
        rhythmTab(app)
        reads("rhythm-wake", "Wake, 7:00 AM", app)
        until("on the server") { self.schedule("wake") as? String == "07:00" }
        XCTAssertEqual(schedule("bedtime") as? String, "21:30")
        reads("rhythm-bedtime", "Bedtime, 9:30 PM", app)
    }

    func testWhenTheRhythmCannotBeLoaded() throws {
        let (app, relay) = try openThroughRelay()
        relay.rule = { $0.contains("/rhythms") ? .hold : .pass }
        rhythmTab(app)
        reads("rhythm-loading", "Loading your rhythm…", app)
        shot("r19-loading", app)
        relay.rule = { $0.contains("/rhythms") ? .drop : .pass }
        relay.release(cut: true)
        reads("rhythm-load-error", "Couldn't load your rhythm right now.", app)
        shot("r20-could-not-load", app)
        relay.rule = { $0.contains("/rhythms") ? .answer("[]") : .pass }
        app.buttons["rhythm-load-again"].tap()
        reads("rhythm-none", "No rhythm yet. Run first-time setup again from Settings, or make one in Studio's Rhythm editor.", app)
        shot("r21-none", app)

        // five of them, one with days of its own
        let names = ["Weeknights", "Weekends", "Early shift", "Holidays at the lake", "Naps"]
        let many = names.enumerated().map { i, name -> [String: Any] in
            var r = Self.before[min(i, 1)]
            r["id"] = i < 2 ? r["id"] : "r\(i)"
            r["name"] = name
            if i > 1 { r["nights"] = ""; r["days"] = (i == 2 ? [0, 2] : []) as [Int] }
            return r
        }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: many), as: UTF8.self)
        relay.rule = { $0.contains("/rhythms") ? .answer(json) : .pass }
        app.tabBars.buttons["Sleep"].tap()
        rhythmTab(app)
        XCTAssertTrue(app.buttons["Early shift"].waitForExistence(timeout: 15))
        app.buttons["Early shift"].tap()
        reads("rhythm-name", "Early shift", app)
        reads("rhythm-nights", "Mon, Wed nights", app)
        XCTAssertFalse(app.buttons["setting-link-workdays"].exists, "it does not follow work days")
        shot("r22-five-rhythms", app)
    }

    // MARK: Looks

    func testInTheDark() {
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "dark"])
        let app = open()
        openTiming(app, false)
        shot("r23-dark", app)
        tap("phase-deep", app)
        reveal(app.buttons["phase-deep-ramp-0"], app)
        shot("r24-dark-phase", app)
        tap("phase-deep", app)
        openTiming(app)
        reveal(app.buttons["rhythm-lead-45"], app)
        shot("r25-dark-timing", app)
        openTiming(app, false)
        tap("rhythm-bedtime", app)
        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 10))
        shot("r26-dark-wheel", app)
    }

    func testWithLargeText() {
        let app = open(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        openTiming(app, false)
        shot("r27-large", app)
        reveal(app.buttons["rhythm-wake"], app)
        shot("r28-large-times", app)
        openTiming(app)
        reveal(app.switches["rhythm-wait-for-sleep"].firstMatch, app)
        shot("r29-large-timing", app)
        reveal(app.buttons["rhythm-window-end"], app)
        shot("r30-large-timing-end", app)
        openTiming(app, false)
        let row = app.buttons["phase-wake"].frame
        tap("phase-deep", app)
        XCTAssertTrue(app.buttons["Warmer, Deep"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["phase-wake"].frame.minX, row.minX, accuracy: 0.5, "nothing in it is wider than the screen")
        XCTAssertEqual(app.buttons["phase-wake"].frame.width, row.width, accuracy: 0.5)
        reveal(app.buttons["Warmer, Deep"], app)
        shot("r31-large-phase", app)
        reveal(app.buttons["phase-deep-ramp-30"], app)
        shot("r32-large-phase-end", app)
        tap("About changing over gradually", app)
        Thread.sleep(forTimeInterval: 1)
        shot("r33-large-tip", app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        for id in ["rhythm-wake", "rhythm-wake-later", "Warmer, Deep", "phase-deep-start-later", "phase-deep-ramp-30"] {
            let f = app.buttons[id].firstMatch.frame
            XCTAssertTrue(f.minX >= 0 && f.maxX <= app.frame.maxX, "\(id) is inside the screen")
            XCTAssertTrue(f.width >= 43.5 && f.height >= 43.5, "\(id) is big enough")
        }
    }
}

// MARK: Between the app and the server

/// The network between the app and the test server, in the test's hands: everything goes through as it is, except what
/// a rule holds up, drops or answers itself.
private final class Relay: @unchecked Sendable {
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
