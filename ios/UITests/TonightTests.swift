import XCTest

/// The Tonight screen, driven in the simulator against the server's simulated bed: every state a side can be in, and
/// everything you can do about it. The household is the one a new server starts with: "Left" (p1, this phone) and
/// "Right" (p2).
final class TonightTests: XCTestCase {
    /// The app on this simulator has already been pointed at the test server by an earlier test here.
    private static var connected = false
    private var relay: NetRelay?

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        clean()
    }

    override func tearDown() {
        relay?.stop()
        relay = nil
        clean()
        super.tearDown()
    }

    /// The clock goes back to this evening only once, for the tests after these.
    override class func tearDown() {
        Bed.sim(time: "22:20", left: true, right: true)
        super.tearDown()
    }

    /// Everything a test here may have left behind that outlives a jump of the clock.
    private func clean() {
        Bed.sim(speed: 1)
        for person in ["p1", "p2"] {
            Bed.post("/api/people/\(person)/flash/stop")
            Bed.post("/api/people/\(person)/adjust/clear")
            Bed.post("/api/people/\(person)/away", ["away": false])
            Bed.post("/api/people/\(person)/tonight", ["action": "resume"])
        }
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "system", "units": "F", "clock": "auto",
                                                  "default_view": "me", "wake_with_calendar": true])
        _ = Bed.patch("/api/people/p2/settings", ["partner_can_adjust": false, "partner_can_flash": true])
        Bed.delete("/api/people/p1/phone-context")
        Bed.put("/api/people/p1/phone-priority", ["id": NSNull()])
    }

    // MARK: Putting the bed where a test needs it

    private static let newYork: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }()

    /// To this time on the next work night (Friday and Saturday run another rhythm). Always forward: after a jump back
    /// the server's sensors still hold readings "from the future", and who is in bed goes wrong.
    private func jump(_ time: String, left: Bool, right: Bool, speed: Double = 1) {
        let hm = time.split(separator: ":").compactMap { Int($0) }
        if !left && !right && hm[0] >= 4 && ["p1", "p2"].contains(where: { present($0) }) {
            // the radar keeps seeing someone for a while after they left: up a few hours earlier
            go(to: hm[0] - 4, hm[1], left: false, right: false, speed: 1)
            Thread.sleep(forTimeInterval: 2)
        }
        go(to: hm[0], hm[1], left: left, right: right, speed: speed)
    }

    private func go(to hour: Int, _ minute: Int, left: Bool, right: Bool, speed: Double) {
        let cal = Self.newYork
        let now = Date(timeIntervalSince1970: (Bed.get("/api/snapshot") as? [String: Any])?["now"] as? Double ?? 0)
        let work = hour < 12 ? 3...6 : 2...5                   // Tuesday to Friday morning, Monday to Thursday evening
        var day = cal.startOfDay(for: now)
        var at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        while at <= now || !work.contains(cal.component(.weekday, from: at)) {
            day = cal.date(byAdding: .day, value: 1, to: day)!
            at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = cal.timeZone
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        Bed.post("/api/sim", ["jump_to": f.string(from: at), "speed": speed, "presence": ["left": left, "right": right]])
    }

    private func present(_ id: String) -> Bool { (side(id)["presence"] as? [String: Any])?["present"] as? Bool == true }

    /// In bed, and the bed's scale says so too. After a jump the scale is silent for a moment: the bed alone then already
    /// says "in bed", and the scale's first ten seconds (of the bed's own clock) say "nobody" again.
    private func surelyPresent(_ id: String) -> Bool {
        let fusion = (side(id)["presence"] as? [String: Any])?["fusion"] as? [String: Any]
        let scale = (fusion?["votes"] as? [[String: Any]])?.first { ($0["signal"] as? String)?.hasPrefix("weight:") == true }
        return present(id) && scale?["value"] as? Double == 1
    }

    private func side(_ id: String) -> [String: Any] {
        let snap = Bed.get("/api/snapshot") as? [String: Any]
        return (snap?["people"] as? [[String: Any]])?.first { $0["id"] as? String == id } ?? [:]
    }
    private func night(_ id: String) -> [String: Any] { side(id)["night"] as? [String: Any] ?? [:] }

    private func until(_ what: String, within: TimeInterval = 30, _ ready: () -> Bool,
                       file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(within)
        while Date() < end {
            if ready() { return }
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTFail("the bed never got to: \(what)", file: file, line: line)
    }

    /// Both in bed with the night running, from `time` on.
    private func asleep(from time: String) {
        jump(time, left: true, right: true, speed: 30)
        until("both seen in bed") { ["p1", "p2"].allSatisfy(surelyPresent) }
        for person in ["p1", "p2"] { Bed.post("/api/people/\(person)/tonight", ["action": "start_now"]) }
        Bed.sim(speed: 1)
        until("the night running") { ["p1", "p2"].allSatisfy { night($0)["state"] as? String == "rhythm" } }
    }

    // MARK: Driving the app

    /// The app on Tonight, as the person on the left. Only the first test here types the server's address.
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
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 30), "Tonight", file: file, line: line)
        return app
    }

    /// The app on Tonight, with this test between it and the server.
    private func openThroughRelay(file: StaticString = #filePath, line: UInt = #line) throws -> (XCUIApplication, NetRelay) {
        let relay = try NetRelay(to: TestServer.address)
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

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Wait for a text to be there and to read like this.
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

    /// Tap something, scrolling to it first when it is further down.
    private func tap(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(element) on the screen", file: file, line: line)
        for _ in 0..<6 where !element.isHittable || underDock(element, app) {
            app.swipeUp(velocity: .slow)
            settle(element)
        }
        element.tap()
    }

    /// Scrolled under the controls at the bottom: "hittable" to the test, but a tap there would press a control.
    private func underDock(_ element: XCUIElement, _ app: XCUIApplication) -> Bool {
        let dock = app.buttons["hot-flash"]
        guard dock.exists, dock.isHittable else { return false }
        let ids = ["hot-flash", "cold-flash", "warmer", "cooler", "tonight-menu", "adjust-until"]
        return !ids.contains(element.identifier) && element.frame.maxY > dock.frame.minY
    }

    private func openMenu(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons["tonight-menu"], in: app, file: file, line: line)
        XCTAssertTrue(app.buttons["sheet-cancel"].waitForExistence(timeout: 10), "the Tonight sheet", file: file, line: line)
    }

    // MARK: Daytime

    func testDaytimeTurnOnByHandWithATimer() {
        jump("14:00", left: false, right: false)
        let app = open()
        says(app, "tonight-state", "label == 'Off until wind-down'")
        says(app, "tonight-temp", "label == 'Off'")
        says(app, "tonight-next", "label == 'Starts pre-conditioning at 9:30 PM · bedtime 10:15 PM'")
        says(app, "tonight-clock", "label BEGINSWITH '2:0'")
        XCTAssertFalse(app.buttons["adjust-until"].exists, "nothing is running for a change to last")
        XCTAssertTrue(any(app, "horizon").exists)
        shot("t01-day", app)

        // Cooler and Warmer set what "Turn on" will use, nothing is sent yet
        says(app, "turnon-temp", "label == '68°'")
        app.buttons["warmer"].tap()
        says(app, "turnon-temp", "label == '69°'")
        app.buttons["cooler"].tap()
        app.buttons["cooler"].tap()
        says(app, "turnon-temp", "label == '67°'")
        XCTAssertTrue(app.buttons["turnon-len-60"].isSelected, "an hour unless you say otherwise")
        says(app, "turnon-ends", "label BEGINSWITH 'until 3:0'")
        tap(app.buttons["turnon-len-bedtime"], in: app)
        says(app, "turnon-ends", "label == 'until bedtime'")
        app.buttons["turnon-len-120"].tap()
        says(app, "turnon-ends", "label BEGINSWITH 'until 4:0'")
        shot("t02-day-two-hours", app)
        app.buttons["turnon-start"].tap()

        says(app, "tonight-state", "label BEGINSWITH 'On by hand'")
        says(app, "tonight-temp", "label == '67°'")
        says(app, "tonight-next", "label BEGINSWITH 'Until 4:0' AND label ENDSWITH 'then off'")
        says(app, "manual-remaining", "label == '2 h left, then off'")
        XCTAssertFalse(any(app, "turnon-card").exists)
        shot("t03-on-by-hand", app)
        app.buttons["manual-extend"].tap()
        says(app, "manual-remaining", "label == '2 h 30 min left, then off'")
        app.buttons["warmer"].tap()
        says(app, "tonight-temp", "label == '68°'")
        says(app, "manual-remaining", "label == '2 h 30 min left, then off'")
        app.buttons["manual-off"].tap()
        says(app, "tonight-state", "label == 'Off until wind-down'")
        says(app, "turnon-temp", "label == '68°'")
    }

    func testPracticeBedAndMovingIn() {
        jump("14:00", left: false, right: false)
        let app = open()
        XCTAssertTrue(any(app, "practice-bed-note").waitForExistence(timeout: 15))
        XCTAssertTrue(any(app, "practice-connect").exists, "the way to connect the real bed")
        tap(app.buttons["practice-move-in"], in: app)
        let code = app.staticTexts["move-in-code"]
        XCTAssertTrue(code.waitForExistence(timeout: 15))
        XCTAssertTrue(code.label.hasPrefix("Code "))
        shot("t04-moving-in", app)
        app.buttons["move-in-close"].tap()
        gone(code, "the code")
        Bed.delete("/api/move/code")
    }

    // MARK: Before the night

    func testWaitingForSomeoneThenStartNow() {
        jump("21:45", left: false, right: false)
        let app = open()
        says(app, "tonight-state", "label == 'Pre-conditioning · ready for bed'")
        says(app, "tonight-presence", "label == 'Not in bed'")
        says(app, "plan-waiting", "label == 'The night starts when you get into bed.'")
        says(app, "plan-wind_down", "label CONTAINS 'Now' AND label CONTAINS 'Wind-down' AND label CONTAINS '68°'")
        says(app, "plan-deep", "label CONTAINS 'Deep' AND label CONTAINS '63°'")
        XCTAssertTrue(any(app, "plan-off").label.contains("6:45 AM"))
        shot("t05-waiting", app)

        openMenu(app)
        XCTAssertFalse(app.buttons["sheet-end"].exists, "no night to end yet")
        shot("t06-menu-waiting", app)
        app.buttons["sheet-start"].tap()
        says(app, "tonight-state", "label == 'Out of bed · side kept ready' OR label BEGINSWITH 'Fall asleep'")
        XCTAssertEqual(night("p1")["started"] as? Bool, true)
    }

    func testGettingIntoBed() {
        jump("22:20", left: true, right: true, speed: 10)
        let app = open()
        says(app, "plan-waiting", "label BEGINSWITH \"You're in bed. The night starts in about\" OR label == \"Waiting until you've settled in.\"", timeout: 40)
        says(app, "tonight-clock", "label CONTAINS 'sim ×10'")
        says(app, "tonight-presence", "label BEGINSWITH 'In bed'")
        shot("t07-settling-in", app)
    }

    func testAnEarlyStartOffersAnEarlierWake() {
        jump("21:45", left: false, right: false)
        _ = Bed.patch("/api/people/p1/settings", ["wake_with_calendar": false])
        // tomorrow 6:15 AM: 8.5 h after the jump
        let now = (Bed.get("/api/snapshot") as? [String: Any])?["now"] as? Double ?? 0
        let early = ((now / 60).rounded(.down) * 60) + 8.5 * 3600
        Bed.post("/api/people/p1/phone-context", ["device": "Test phone", "early_start": early])
        let app = open()
        says(app, "tonight-context", "label == 'Early start tomorrow · 6:15 AM · from your calendar'")
        openMenu(app)
        let offer = app.buttons["sheet-wake-earlier"]
        XCTAssertTrue(offer.waitForExistence(timeout: 10))
        XCTAssertTrue(offer.label.contains("early start at 6:15 AM · warm wake from 5:00 AM"), offer.label)
        shot("t08-early-start", app)
        offer.tap()
        says(app, "tonight-wake-source", "label == 'Wake 5:30 AM · from your calendar'")
    }

    // MARK: The night

    func testInBedFollowingTheRhythm() {
        asleep(from: "22:20")
        let app = open()
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        says(app, "tonight-temp", "label == '68°'")
        says(app, "tonight-presence", "label BEGINSWITH 'In bed'")
        says(app, "tonight-bed", "label BEGINSWITH 'Bed '")
        says(app, "plan-fall_asleep", "label CONTAINS 'Now'")
        shot("t09-in-bed", app)

        // warmer, until the next phase
        XCTAssertEqual(app.buttons["adjust-until"].label, "Changes last until the next phase")
        app.buttons["warmer"].tap()
        says(app, "tonight-next", "label == '+1° from your rhythm · until the next phase'")
        says(app, "tonight-temp", "label == '69°'")
        // cooler, for the rest of the night: the plan shows what it usually is
        app.buttons["adjust-until"].tap()
        waitFor(app.buttons["adjust-until"], "label == 'Changes last the rest of the night'")
        // (a change that lasts differently starts counting from the rhythm again)
        for n in 1...2 {
            app.buttons["cooler"].tap()
            until("\(n) cooler") { abs(((night("p1")["override"] as? [String: Any])?["delta_c"] as? Double ?? 0) + Double(n) * 5 / 9) < 0.02 }
        }
        says(app, "tonight-next", "label == '-2° from your rhythm · rest of the night'")
        says(app, "plan-late", "label CONTAINS '63°' AND label CONTAINS 'usually 65°'")
        shot("t10-changed", app)

        openMenu(app)
        shot("t11-menu", app)
        app.buttons["sheet-undo"].tap()
        says(app, "tonight-next", "NOT (label CONTAINS 'from your rhythm')")

        // how it feels changes nothing by itself, and says so
        openMenu(app)
        app.buttons["feel-too_hot"].tap()
        toast(app, "label == 'Noted. Cooler is one tap away if you want it now.'")
        XCTAssertTrue(night("p1")["override"] is NSNull || night("p1")["override"] == nil)
    }

    func testTheCurveReadsOutAnyMoment() {
        asleep(from: "22:20")
        Bed.sim(speed: 300)                                    // into deep sleep, with some of the bed's own line behind it
        until("deep sleep", within: 40) { night("p1")["phase_name"] as? String == "Deep" }
        Thread.sleep(forTimeInterval: 6)
        Bed.sim(speed: 1)
        let app = open(["-et-curve-stay", "12"])               // usually 1.8 s: over before a slow runner has looked twice
        says(app, "tonight-state", "label BEGINSWITH 'Deep'")
        let curve = any(app, "horizon")
        XCTAssertTrue(curve.waitForExistence(timeout: 10))
        XCTAssertTrue((curve.value as? String ?? "").contains("Deep, plan "), "\(curve.value ?? "")")
        shot("t12-deep", app)

        // slide back to the evening: what was planned, and what the bed measured
        let from = curve.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        let tip = any(app, "horizon-tip")
        from.press(forDuration: 0.05, thenDragTo: curve.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(tip.waitForExistence(timeout: 5), "values under the finger")
        shot("t13-curve-values", app)
        XCTAssertTrue(tip.waitForNonExistence(timeout: 25), "the values go again by themselves")

        // sliding up or down over the curve scrolls the screen as anywhere else
        let before = curve.frame.minY
        curve.swipeUp()
        XCTAssertLessThan(curve.frame.minY, before - 20, "the screen scrolls from the curve too")
        shot("t14-plan-scrolled", app)
    }

    func testHotFlashLongerAndStopped() {
        asleep(from: "22:20")
        let app = open()
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        app.buttons["hot-flash"].tap()
        says(app, "tonight-state", "label == 'Hot flash'")
        says(app, "tonight-next", "label == 'Then back to Fall asleep'")
        says(app, "flash-countdown", "label MATCHES '1[45]:[0-9]{2} left'")
        let first = app.staticTexts["flash-countdown"].label
        waitFor(app.staticTexts["flash-countdown"], "label != '\(first)'")
        XCTAssertFalse(any(app, "tonight-plan").exists, "the flash stands in for the plan")
        shot("t15-hot-flash", app)
        app.buttons["flash-extend"].tap()
        waitFor(app.staticTexts["flash-countdown"], "label MATCHES '(19|20):[0-9]{2} left'")
        shot("t16-hot-flash-longer", app)
        app.buttons["flash-stop"].tap()
        says(app, "tonight-next", "label == 'Easing back after the flash'")
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        shot("t17-easing-back", app)
    }

    func testColdFlash() {
        asleep(from: "22:20")
        let app = open()
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        app.buttons["cold-flash"].tap()
        says(app, "tonight-state", "label == 'Cold flash'")
        XCTAssertTrue(app.buttons["flash-stop"].waitForExistence(timeout: 10))
        shot("t18-cold-flash", app)
        // the other kind takes over
        app.buttons["hot-flash"].tap()
        says(app, "tonight-state", "label == 'Hot flash'")
        app.buttons["flash-stop"].tap()
        gone(app.buttons["flash-stop"], "the flash")
    }

    func testPauseThenOffTonightAndBack() {
        asleep(from: "22:20")
        let app = open()
        openMenu(app)
        tap(app.buttons["sheet-pause"], in: app)
        says(app, "tonight-state", "label BEGINSWITH 'Paused until 11:2'")
        says(app, "tonight-next", "label == 'Then back to your rhythm'")
        shot("t19-paused", app)
        openMenu(app)
        XCTAssertTrue(app.buttons["sheet-resume"].label.contains("paused until 11:2"), app.buttons["sheet-resume"].label)
        app.buttons["sheet-resume"].tap()
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")

        openMenu(app)
        tap(app.buttons["tonight-skip"], in: app)
        toast(app, "label == 'Your side stays off tonight.'")
        says(app, "tonight-state", "label == 'Off tonight'")
        says(app, "tonight-temp", "label == 'Off'")
        says(app, "tonight-next", "label == 'Your side stays off'")
        shot("t20-off-tonight", app)
        openMenu(app)
        XCTAssertTrue(app.buttons["tonight-resume"].label.contains("Turn your side back on"), app.buttons["tonight-resume"].label)
        tap(app.buttons["tonight-resume"], in: app)
        says(app, "tonight-temp", "label != 'Off'")
    }

    func testAwayForAFewDaysAndBack() {
        jump("21:45", left: false, right: false)
        let app = open()
        openMenu(app)
        tap(app.buttons["sheet-away"], in: app)
        says(app, "tonight-state", "label == \"You're away\"")
        says(app, "tonight-next", "label == 'Your side stays off'")
        says(app, "away-text", "label BEGINSWITH \"You're away. Your side stays off and Autopilot's learning waits.\"")
        shot("t21-away", app)
        tap(app.buttons["away-back"], in: app)
        says(app, "tonight-state", "label == 'Pre-conditioning · ready for bed'")
        gone(any(app, "away-note"), "the note")

        // the sheet has the same way back
        Bed.post("/api/people/p1/away", ["away": true])
        says(app, "tonight-state", "label == \"You're away\"")
        openMenu(app)
        tap(app.buttons["sheet-back"], in: app)
        says(app, "tonight-state", "label == 'Pre-conditioning · ready for bed'")
    }

    func testNotHomeYet() {
        jump("21:45", left: false, right: false)
        Bed.post("/api/people/p1/context", ["home": false])
        defer { Bed.post("/api/people/p1/context", ["home": true]) }
        let app = open()
        says(app, "tonight-state", "label == 'Not home yet · pre-condition waits'")
        XCTAssertTrue(app.buttons["turnon-start"].exists, "the side can be turned on by hand")
        shot("t22-not-home", app)
    }

    // MARK: Ending it

    func testMorningEndTheNightThenOffForTheNextOne() {
        asleep(from: "06:05")
        let app = open()
        says(app, "tonight-state", "label BEGINSWITH 'Warm wake'")
        says(app, "tonight-next", "label BEGINSWITH 'Easing to 74°' OR label BEGINSWITH 'Turns off at 6:45 AM'")
        tap(app.buttons["end-night"], in: app)
        XCTAssertTrue(app.buttons["end-confirm"].waitForExistence(timeout: 5), "asks once")
        shot("t23-end-the-night", app)
        XCTAssertFalse(underDock(app.buttons["end-confirm"], app), "the question is in sight, not under the controls")
        tap(app.buttons["end-cancel"], in: app)
        shot("t24-morning", app)
        openMenu(app)
        XCTAssertFalse(app.buttons["sheet-end"].exists, "the big button is there instead")
        app.buttons["sheet-cancel"].tap()
        gone(app.buttons["sheet-cancel"], "the sheet")
        tap(app.buttons["end-night"], in: app)
        tap(app.buttons["end-confirm"], in: app)
        toast(app, "label == 'Night ended. Your side is off.'")
        says(app, "tonight-state", "label == 'Done for the night'")

        // "off tonight" now means the coming night, and can be taken back
        openMenu(app)
        tap(app.buttons["tonight-skip"], in: app)
        says(app, "tonight-next", "label == 'Your side stays off tonight'")
        shot("t25-off-next-night", app)
        openMenu(app)
        XCTAssertTrue(app.buttons["tonight-resume"].label.contains("Undo off tonight"), app.buttons["tonight-resume"].label)
        tap(app.buttons["tonight-resume"], in: app)
        toast(app, "label == 'Your side runs tonight as usual.'")
        says(app, "tonight-next", "label != 'Your side stays off tonight'")
    }

    func testEndTheNightFromTheSheet() {
        asleep(from: "22:20")
        let app = open()
        openMenu(app)
        app.buttons["sheet-end"].tap()
        XCTAssertTrue(app.buttons["end-confirm"].waitForExistence(timeout: 5))
        shot("t26-end-from-the-sheet", app)
        app.buttons["end-cancel"].tap()
        XCTAssertTrue(app.buttons["sheet-end"].waitForExistence(timeout: 5))
        app.buttons["sheet-end"].tap()
        tap(app.buttons["end-confirm"], in: app)
        says(app, "tonight-state", "label == 'Done for the night'")
        XCTAssertEqual(night("p1")["state"] as? String, "done")
    }

    func testTheSettingsRowOpensSettings() {
        jump("21:45", left: false, right: false)
        let app = open()
        openMenu(app)
        tap(app.buttons["sheet-settings"], in: app)
        gone(app.buttons["sheet-cancel"], "the sheet")
        let tab = app.tabBars.buttons["Settings"]
        waitFor(tab, "selected == true")
    }

    func testOutOfBedForLongPutsTheNightOnHold() {
        asleep(from: "23:30")
        Bed.sim(speed: 300)
        until("well into the night", within: 40) { night("p1")["phase_name"] as? String == "Deep" }
        Bed.sim(left: false, speed: 300)
        until("off after the hold", within: 60) { night("p1")["state"] as? String == "out_of_bed" }
        Bed.sim(speed: 1)
        let app = open()
        says(app, "tonight-state", "label == 'Out of bed · side off'")
        XCTAssertTrue(app.buttons["on-hold-resume"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["turnon-start"].exists, "carry on with the night, not a by-hand session")
        shot("t27-on-hold", app)
        tap(app.buttons["on-hold-resume"], in: app)             // the morning's cards can be above it
        gone(app.buttons["on-hold-resume"], "the hold")
        says(app, "tonight-temp", "label != 'Off'")
    }

    // MARK: When the network is bad

    func testNothingIsCalledDoneBeforeTheServerHasTakenIt() throws {
        asleep(from: "22:20")
        let (app, relay) = try openThroughRelay()
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        let tonight = "POST /api/people/p1/tonight"

        // off tonight, and it does not arrive
        openMenu(app)
        relay.rule = { $0 == tonight ? .hold : .pass }
        tap(app.buttons["tonight-skip"], in: app)
        until("it is on its way") { relay.count(tonight) == 1 }
        XCTAssertFalse(any(app, "toast").waitForExistence(timeout: 2), "nobody knows yet whether it arrives")
        relay.rule = { $0 == tonight ? .drop : .pass }
        relay.release(cut: true)
        toast(app, "label == \"Couldn't do that: can't reach your server right now\"")
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        XCTAssertNotEqual(night("p1")["skip"] as? Bool, true)

        // the night ended, and it arrives after a while
        openMenu(app)
        app.buttons["sheet-end"].tap()
        let before = relay.count(tonight)
        relay.rule = { $0 == tonight ? .hold : .pass }
        tap(app.buttons["end-confirm"], in: app)
        until("it is on its way") { relay.count(tonight) == before + 1 }
        XCTAssertFalse(any(app, "toast").waitForExistence(timeout: 2), "not ended yet")
        relay.rule = { _ in .pass }
        relay.release()
        toast(app, "label == 'Night ended. Your side is off.'")
        says(app, "tonight-state", "label == 'Done for the night'")
    }

    func testAQuickTapAfterTurnOnCountsAndARefusedOneKeepsWhatWasPicked() throws {
        jump("14:00", left: false, right: false)
        let (app, relay) = try openThroughRelay()
        let adjust = "POST /api/people/p1/adjust"
        says(app, "turnon-temp", "label == '68°'")
        waitFor(app.buttons["warmer"], "isEnabled == true")

        // warmer, while "Turn on" is still on its way
        relay.rule = { $0 == adjust ? .hold : .pass }
        tap(app.buttons["turnon-start"], in: app)
        until("it is on its way") { relay.count(adjust) == 1 }
        app.buttons["warmer"].tap()
        relay.rule = { _ in .pass }
        relay.release()
        says(app, "tonight-temp", "label == '69°'")
        tap(app.buttons["manual-off"], in: app)
        says(app, "turnon-temp", "label == '68°'")

        // a temperature picked, and "Turn on" gets no answer
        app.buttons["warmer"].tap()
        app.buttons["warmer"].tap()
        says(app, "turnon-temp", "label == '70°'")
        relay.rule = { $0 == adjust ? .drop : .pass }
        tap(app.buttons["turnon-start"], in: app)
        toast(app, "label == \"Couldn't do that: can't reach your server right now\"")
        says(app, "turnon-temp", "label == '70°'")
        relay.rule = { _ in .pass }
        app.buttons["warmer"].tap()                                        // it is a pick again, not a step sent to the bed
        says(app, "turnon-temp", "label == '71°'")
        tap(app.buttons["turnon-start"], in: app)
        says(app, "tonight-temp", "label == '71°'")
    }

    // MARK: Two people

    func testBothSidesAndThePartner() {
        asleep(from: "22:20")
        let app = open()
        XCTAssertTrue(app.buttons["view-me"].isSelected)
        app.buttons["view-both"].tap()
        let left = app.buttons["side-p1"], right = app.buttons["side-p2"]
        XCTAssertTrue(left.waitForExistence(timeout: 10))
        XCTAssertTrue(left.isSelected)
        XCTAssertTrue(right.label.contains("Right") && right.label.contains("In bed · Fall asleep"), right.label)
        says(app, "plan-whose", "label == 'Your plan · tap a side above to switch'")
        shot("t28-both", app)

        // tapping a side points the plan and the controls at it
        right.tap()
        says(app, "plan-whose", "label == \"Right's plan · tap a side above to switch\"")
        says(app, "for-whom", "label == \"Flashes only: Right hasn't shared the temperature\"")
        XCTAssertFalse(app.buttons["warmer"].isEnabled)
        XCTAssertTrue(app.buttons["hot-flash"].isEnabled)
        shot("t29-both-partner-side", app)
        app.buttons["hot-flash"].tap()
        XCTAssertTrue(app.buttons["flash-stop"].waitForExistence(timeout: 15))
        XCTAssertTrue(night("p1")["flash"] is NSNull || night("p1")["flash"] == nil, "only their side")
        app.buttons["flash-stop"].tap()
        gone(app.buttons["flash-stop"], "the flash")
        says(app, "tonight-clock", "label BEGINSWITH '10:2'")
        Bed.sim(speed: 60)                                     // past the few minutes of easing back
        until("eased back") {                                  // warm again comes first; "Easing back after the flash" stays until it is over
            let n = night("p2")
            return (n["target_c"] as? Double ?? 0) > 23 && (n["flash"] is NSNull || n["flash"] == nil)
        }
        Bed.sim(speed: 1)

        // the partner's own page, and what its sheet still offers
        app.buttons["view-partner"].tap()
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        shot("t30-partner", app)
        openMenu(app)
        XCTAssertTrue(any(app, "sheet-not-shared").exists)
        XCTAssertFalse(app.buttons["feel-too_hot"].exists, "how it feels is for the one lying there")
        XCTAssertFalse(app.buttons["tonight-skip"].exists)
        XCTAssertTrue(app.buttons["sheet-away"].exists, "the owner can mark them away")
        shot("t31-partner-menu", app)
        app.buttons["sheet-cancel"].tap()
        gone(app.buttons["sheet-cancel"], "the sheet")

        // once they share it, the temperature works too
        _ = Bed.patch("/api/people/p2/settings", ["partner_can_adjust": true])
        says(app, "for-whom", "label == \"These change Right's side\"")
        waitFor(app.buttons["warmer"], "enabled == true")
        app.buttons["warmer"].tap()
        says(app, "tonight-next", "label BEGINSWITH '+1° from ' AND label ENDSWITH ' · until the next phase'")
        XCTAssertTrue(night("p1")["override"] is NSNull || night("p1")["override"] == nil, "only their side")
        // and nothing works when they share nothing
        _ = Bed.patch("/api/people/p2/settings", ["partner_can_adjust": false, "partner_can_flash": false])
        says(app, "for-whom", "label == \"Right hasn't shared their side\"")
        waitFor(app.buttons["hot-flash"], "enabled == false")
        app.buttons["view-me"].tap()
        gone(any(app, "for-whom"), "whose controls")
    }

    func testTheGlanceColumn() {
        asleep(from: "22:20")
        // the iPad's second column, put under the first one on this phone
        let app = open(["-et-layout", "tablet"])
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        XCTAssertTrue(any(app, "tonight-glance").waitForExistence(timeout: 10))
        for _ in 0..<5 where !any(app, "glance-partner").isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(any(app, "glance-partner").label.contains("Fall asleep"), any(app, "glance-partner").label)
        shot("t32-glance", app)
        for _ in 0..<3 { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["Suggesting only"].waitForExistence(timeout: 15))
        shot("t33-glance-autopilot", app)
    }

    // MARK: Notes

    func testALeakTurnsTheBedOffUntilYouHaveChecked() {
        jump("14:00", left: false, right: false)
        var sensor: [String: Any] = ["id": "testleak", "name": "Water sensor", "driver": "sim", "kind": "leak", "role": "leak",
                                     "params": ["kind": "leak", "wet": true]]
        Bed.post("/api/sources", sensor)
        defer {
            sensor["params"] = ["kind": "leak", "wet": false]
            Bed.put("/api/sources/testleak", sensor)
            Thread.sleep(forTimeInterval: 2)
            Bed.post("/api/leak/clear")
            Bed.delete("/api/sources/testleak")
        }
        let app = open()
        says(app, "leak-text", "label BEGINSWITH 'Water sensor reported water at 2:0' AND label CONTAINS 'still reading wet'")
        shot("t34-leak", app)
        app.buttons["leak-clear"].tap()
        toast(app, "label BEGINSWITH \"Couldn't do that: Water sensor still reports water.\"")
        sensor["params"] = ["kind": "leak", "wet": false]
        Bed.put("/api/sources/testleak", sensor)
        says(app, "leak-text", "label CONTAINS 'make sure everything is dry'")
        app.buttons["leak-clear"].tap()
        gone(any(app, "leak-note"), "the leak")
    }

    func testTwoPhonesSendingForYou() {
        jump("21:45", left: false, right: false)
        Bed.post("/api/people/p1/phone-context", ["device": "Bedside phone", "home": true])
        Thread.sleep(forTimeInterval: 5.5)                     // the server takes one report every 5 s
        Bed.post("/api/people/p1/phone-context", ["device": "Old phone", "home": true])
        let app = open()
        XCTAssertTrue(app.staticTexts["Two phones are sending for you"].waitForExistence(timeout: 20))
        shot("t35-two-phones", app)

        // a banner of the app's own (the bed's hub needs a look) puts the notes away until it is over
        Bed.post("/api/sim", ["low_water": true])
        XCTAssertTrue(app.staticTexts["banner"].waitForExistence(timeout: 20))
        gone(any(app, "two-phones-note"), "the note")
        Bed.post("/api/sim", ["low_water": false])
        XCTAssertTrue(any(app, "two-phones-note").waitForExistence(timeout: 20))

        tap(app.buttons["phone-use-dev:Bedside phone"], in: app)
        toast(app, "label == 'Listening to Bedside phone.'")
        gone(any(app, "two-phones-note"), "the note")
    }

    // MARK: How it looks

    func testCelsiusAndA24HourClock() {
        _ = Bed.patch("/api/people/p1/settings", ["units": "C", "clock": "24"])
        jump("14:00", left: false, right: false)
        let app = open()
        says(app, "tonight-next", "label == 'Starts pre-conditioning at 21:30 · bedtime 22:15'")
        says(app, "tonight-clock", "label BEGINSWITH '14:0'")
        says(app, "turnon-temp", "label == '20°'")
        shot("t36-celsius", app)
    }

    func testDark() {
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "dark"])
        asleep(from: "22:20")
        let app = open()
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        shot("t37-dark-in-bed", app)
        app.buttons["hot-flash"].tap()
        says(app, "tonight-state", "label == 'Hot flash'")
        shot("t38-dark-flash", app)
        openMenu(app)
        shot("t39-dark-menu", app)
        app.buttons["sheet-cancel"].tap()
        gone(app.buttons["sheet-cancel"], "the sheet")
        app.buttons["view-both"].tap()
        XCTAssertTrue(app.buttons["side-p2"].waitForExistence(timeout: 10))
        shot("t40-dark-both", app)
        jump("14:00", left: false, right: false)
        app.buttons["view-me"].tap()
        says(app, "tonight-state", "label == 'Off until wind-down'")
        shot("t41-dark-day", app)
    }

    func testVeryLargeText() {
        let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        asleep(from: "22:20")
        let app = open(large)
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        shot("t42-large-1", app)
        app.swipeUp()
        shot("t43-large-2", app)
        // the controls come last at this size, and still all work
        tap(app.buttons["hot-flash"], in: app)
        XCTAssertTrue(app.buttons["flash-stop"].waitForExistence(timeout: 15))
        shot("t44-large-controls", app)
        openMenu(app)
        shot("t45-large-menu", app)
        app.buttons["sheet-done"].tap()
        gone(app.buttons["sheet-cancel"], "the sheet")
        Bed.post("/api/people/p1/flash/stop")
        jump("14:00", left: false, right: false)
        XCTAssertTrue(any(app, "turnon-card").waitForExistence(timeout: 20))
        // at this size the lengths are far below the cards, and only there once scrolled to
        for _ in 0..<12 where !app.buttons["turnon-len-120"].exists { app.swipeUp() }
        tap(app.buttons["turnon-len-120"], in: app)
        shot("t46-large-day", app)
    }

    /// One size up from the usual, where the controls are still at the bottom: everything has to fit.
    func testLargerText() {
        asleep(from: "22:20")
        let app = open(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        for id in ["hot-flash", "cold-flash", "warmer", "cooler", "tonight-menu", "adjust-until"] {
            XCTAssertTrue(app.buttons[id].isHittable, "\(id) within reach")
        }
        shot("t47-larger-text", app)
    }
}
