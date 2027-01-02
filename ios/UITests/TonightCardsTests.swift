import Network
import XCTest

/// The cards on Tonight, driven in the simulator against the server's simulated bed: this morning, a pet question, a
/// care job, the Today note, the whole-bed layout and guest mode. The household is the one a new server starts with:
/// "Left" (p1, this phone) and "Right" (p2). What that server cannot be brought to say comes from a relay in between.
final class TonightCardsTests: XCTestCase {
    /// The app on this simulator has already been pointed at the open server by an earlier test here.
    private static var connected = false
    /// As they were before the first test here: a suggestion that is applied changes a rhythm.
    private static var rhythms: [[String: Any]] = []
    private static var autopilot: [String: Any] = [:]
    private static var ignorePets = true

    private var relay: CardsRelay?

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        if Self.rhythms.isEmpty {
            Self.rhythms = Bed.get("/api/people/p1/rhythms") as? [[String: Any]] ?? []
            Self.autopilot = (side("p1")["settings"] as? [String: Any])?["autopilot"] as? [String: Any] ?? [:]
            Self.ignorePets = (Bed.get("/api/pets") as? [String: Any])?["ignore"] as? Bool ?? true
        }
        clean()
    }

    override func tearDown() {
        if relay != nil {
            relay?.stop()
            relay = nil
            Self.connected = false                             // the app still knows the relay's address
        }
        clean()
        super.tearDown()
    }

    /// An empty bed for the tests after these, and the clock stays where it is: after a jump back the scale and the
    /// radar go on seeing someone until it has caught up with their last readings.
    override class func tearDown() {
        Bed.sim(left: false, right: false)
        super.tearDown()
    }

    /// Everything a test here may have left behind that outlives a jump of the clock.
    private func clean() {
        Bed.sim(speed: 1)
        Bed.post("/api/guest/both/stop")
        Bed.put("/api/layout", ["usual": "sides"])
        Bed.put("/api/bed-orientation", ["from_foot": false])
        if let open = question() { Bed.post("/api/people/p1/pet-question/\(open["id"] as? String ?? "")", ["answer": "unsure"]) }
        Bed.put("/api/pets", ["pets": [], "ignore": Self.ignorePets])
        for person in ["p1", "p2"] {
            Bed.post("/api/people/\(person)/flash/stop")
            Bed.post("/api/people/\(person)/adjust/clear")
            Bed.post("/api/people/\(person)/away", ["away": false])
            Bed.post("/api/people/\(person)/tonight", ["action": "resume"])
        }
        for r in Self.rhythms { Bed.put("/api/people/p1/rhythms/\(r["id"] as? String ?? "")", r) }
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "system", "units": "F", "clock": "auto", "default_view": "me",
                                                  "autopilot": Self.autopilot])
        Bed.delete("/api/people/p1/phone-context")
        Bed.put("/api/people/p1/phone-priority", ["id": NSNull()])
        // no care job due: the ones a test added go, the bed's own start again from today
        for job in (Bed.get("/api/care") as? [String: Any])?["tasks"] as? [[String: Any]] ?? [] {
            let id = job["id"] as? String ?? ""
            if job["custom"] as? Bool == true { Bed.delete("/api/care/\(id)") }
            else if job["trigger"] as? String == "interval" { Bed.post("/api/care/\(id)/done") }
        }
    }

    // MARK: Putting the bed where a test needs it

    private static let newYork: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }()

    private static func format(_ date: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = newYork.timeZone
        f.dateFormat = format
        return f.string(from: date)
    }

    private var now: Double { (Bed.get("/api/snapshot") as? [String: Any])?["now"] as? Double ?? 0 }

    /// To this time on the next work night, always forward (see TonightTests); `anyDay` is the very next time it is
    /// this late, so a morning belongs to the night before it.
    private func jump(_ time: String, left: Bool = false, right: Bool = false, speed: Double = 1, anyDay: Bool = false) {
        let hm = time.split(separator: ":").compactMap { Int($0) }
        if !anyDay && !left && !right && hm[0] >= 4 && ["p1", "p2"].contains(where: { present($0) }) {
            // the radar keeps seeing someone for a while after they left: up a few hours earlier
            go(to: hm[0] - 4, hm[1], left: false, right: false, speed: 1, anyDay: false)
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
        Bed.post("/api/sim", ["jump_to": Self.format(at, "yyyy-MM-dd'T'HH:mm"), "speed": speed, "presence": ["left": left, "right": right]])
    }

    private func side(_ id: String) -> [String: Any] {
        let snap = Bed.get("/api/snapshot") as? [String: Any]
        return (snap?["people"] as? [[String: Any]])?.first { $0["id"] as? String == id } ?? [:]
    }
    private func night(_ id: String) -> [String: Any] { side(id)["night"] as? [String: Any] ?? [:] }
    private func present(_ id: String) -> Bool { (side(id)["presence"] as? [String: Any])?["present"] as? Bool == true }

    /// In bed, and the bed's scale says so too (see TonightTests).
    private func surelyPresent(_ id: String) -> Bool {
        let fusion = (side(id)["presence"] as? [String: Any])?["fusion"] as? [String: Any]
        let scale = (fusion?["votes"] as? [[String: Any]])?.first { ($0["signal"] as? String)?.hasPrefix("weight:") == true }
        return present(id) && scale?["value"] as? Double == 1
    }

    private func until(_ what: String, within: TimeInterval = 40, _ ready: () -> Bool,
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

    /// 8 AM after an hour in bed in which Deep was made 3° cooler by hand, with morning reviews on: last night, its
    /// review and a suggestion.
    private func theMorningAfter() {
        var autopilot = Self.autopilot
        autopilot["ai_review"] = true
        autopilot["learn_skip"] = true                         // suggestions from the first morning
        _ = Bed.patch("/api/people/p1/settings", ["autopilot": autopilot])
        asleep(from: "22:20")
        let start = now
        Bed.sim(speed: 300)
        until("an hour in bed, in Deep") { now > start + 3600 && night("p1")["phase_id"] as? String == "deep" }
        Bed.sim(speed: 1)
        for _ in 1...3 { Bed.post("/api/people/p1/adjust", ["delta_c": -5.0 / 9, "until": "next_phase"]) }
        jump("8:00", anyDay: true)
        until("all three morning cards") { morning().map { $0["kind"] as? String ?? "" } == ["night", "review", "sugg"] }
    }

    private func morning() -> [[String: Any]] {
        (Bed.get("/api/people/p1/morning") as? [String: Any])?["cards"] as? [[String: Any]] ?? []
    }
    private func question() -> [String: Any]? { Bed.get("/api/people/p1/pet-question") as? [String: Any] }

    /// 2 PM after a night nobody slept here.
    private func afternoon() {
        jump("14:00")
        for _ in 0..<3 {
            let nights = Bed.get("/api/people/p1/nights?count=2") as? [[String: Any]] ?? []
            let last = Self.format(Date(timeIntervalSince1970: now - 86400), "yyyy-MM-dd")
            if !nights.contains(where: { $0["date"] as? String == last && ($0["in_bed_min"] as? Double ?? 0) > 0 }) { return }
            jump("14:00")
        }
    }

    // MARK: Driving the app

    private static let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]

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

    /// The app on the open server by way of a relay.
    private func openThrough(_ rule: @escaping (String) -> (Int, String)?, file: StaticString = #filePath, line: UInt = #line) throws -> XCUIApplication {
        let relay = try CardsRelay(to: TestServer.address)
        relay.rule = rule
        self.relay = relay
        let app = freshApp()
        typeServer(app, "127.0.0.1:\(relay.port)", file: file, line: line)
        let who = app.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone", file: file, line: line)
        who.tap()
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 30), "Tonight", file: file, line: line)
        return app
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// On the screen right now, on whichever tab is open (a tab that is not open may keep its views).
    private func shown(_ app: XCUIApplication, _ id: String) -> Bool {
        app.descendants(matching: .any).matching(identifier: id).allElementsBoundByIndex.contains { $0.exists && $0.isHittable }
    }

    /// Wait for something to be there and to read like this.
    private func says(_ app: XCUIApplication, _ id: String, _ format: String, timeout: TimeInterval = 20,
                      file: StaticString = #filePath, line: UInt = #line) {
        let text = any(app, id)
        XCTAssertTrue(text.waitForExistence(timeout: timeout), "\(id) on the screen", file: file, line: line)
        waitFor(text, format, timeout: timeout, file: file, line: line)
    }

    private func toast(_ app: XCUIApplication, _ format: String, file: StaticString = #filePath, line: UInt = #line) {
        let match = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'toast' AND \(format)")).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 20), "a toast with \(format)", file: file, line: line)
    }

    private func gone(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: 15), "\(what) gone", file: file, line: line)
    }

    /// Scroll until all of something small, or the top of something tall, is between the status bar and the controls.
    /// The finger goes along the edge of the screen, next to the cards.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(element) on the screen", file: file, line: line)
        let screen = app.windows.firstMatch.frame
        let dock = app.buttons["hot-flash"]
        // the controls themselves are always in sight, except at the very large text sizes
        if element.identifier == "tonight-menu" && element.isHittable { return }
        let tabs = app.tabBars.firstMatch
        let floor = dock.exists && dock.isHittable && !dock.frame.isEmpty && app.buttons["tonight-menu"].isHittable && dock.frame.minY > screen.height * 0.4
            ? dock.frame.minY - 6
            : tabs.exists && tabs.isHittable ? tabs.frame.minY - 2 : screen.height * 0.97
        var last = CGRect.null
        for _ in 0..<24 {
            settle(element)
            let f = element.frame
            if f == last && element.isHittable { return }      // the page ends here
            last = f
            let above = f.minY < screen.height * 0.08, below = min(f.maxY, f.minY + screen.height * 0.35) > floor
            if !above && !below { return }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: above ? 0.3 : 0.6))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: above ? 0.55 : 0.35)),
                       withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTFail("\(element) could not be scrolled to: \(element.frame)", file: file, line: line)
    }

    private func tap(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        reveal(element, in: app, file: file, line: line)
        element.tap()
    }

    /// A finger over a card, `by` its width to the side, starting on `start`.
    private func slide(_ start: XCUIElement, by: CGFloat, over card: XCUIElement, _ velocity: XCUIGestureVelocity = .slow) {
        let from = start.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: card.frame.width * by, dy: 0)),
                   withVelocity: velocity, thenHoldForDuration: 0.2)
    }

    private func openGuestForm(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons["tonight-menu"], in: app, file: file, line: line)
        tap(app.buttons["sheet-guest"], in: app, file: file, line: line)
        XCTAssertTrue(app.buttons["bed-both"].waitForExistence(timeout: 10), "the guest form", file: file, line: line)
        settle(app.buttons["bed-both"])
    }

    // MARK: This morning

    func testLastNightAndHowItFelt() {
        theMorningAfter()
        let app = open()
        says(app, "morning-title", "label == 'This morning'")
        says(app, "morning-hello", "label == 'Good morning, Left'")
        says(app, "morning-in-bed", "label CONTAINS '1 h ' AND label ENDSWITH 'in bed'")
        says(app, "morning-times-up", "label == '0, times up'")
        says(app, "morning-felt", "label == 'How did the temperature feel?'")
        shot("c01-morning", app)

        // only on your own view
        app.buttons["view-both"].tap()
        gone(any(app, "morning-cards"), "the morning cards on Both")
        app.buttons["view-me"].tap()
        XCTAssertTrue(any(app, "morning-cards").waitForExistence(timeout: 10))

        tap(app.buttons["morning-see-night"], in: app)
        waitFor(app.tabBars.buttons["Sleep"], "selected == true")
        waitFor(any(app, "night-title"), "label != '…'")
        app.tabBars.buttons["Tonight"].tap()
        XCTAssertTrue(any(app, "morning-night").waitForExistence(timeout: 10))

        // from 4 PM on it is "last night"
        jump("16:30", anyDay: true)
        says(app, "morning-title", "label == 'Last night'")
        says(app, "morning-hello", "label == 'Last night, Left'")
        reveal(any(app, "today-card"), in: app)
        waitFor(any(app, "today-card"), "value BEGINSWITH 'Last night · 1 h ' AND NOT (value CONTAINS 'felt')")
        shot("c02-today-note-with-last-night", app)

        // one thing at a time: while a care job is due, the Today note keeps its suggestion to itself
        let title = ((morning().last?["items"] as? [[String: Any]])?.first?["title"] as? String) ?? "?"
        waitFor(any(app, "today-card"), "value CONTAINS \"\(title)\"")
        Bed.post("/api/care", ["title": "Check the filter", "interval_days": 1,
                               "last_done": Self.format(Date(timeIntervalSince1970: now - 2 * 86400), "yyyy-MM-dd")])
        app.tabBars.buttons["Rhythm"].tap()
        app.tabBars.buttons["Tonight"].tap()               // coming back looks again
        XCTAssertTrue(any(app, "care-tonight").waitForExistence(timeout: 20))
        waitFor(any(app, "today-card"), "value BEGINSWITH 'Last night · 1 h ' AND NOT (value CONTAINS \"\(title)\")")

        // how it felt: thanks for a moment, then the card goes, here and on the server; the Today note knows
        tap(app.buttons["morning-feel-right"], in: app)
        gone(any(app, "morning-night"), "last night's card")
        until("put away on the server too", within: 15) { !morning().contains { $0["kind"] as? String == "night" } }
        waitFor(any(app, "today-card"), "value CONTAINS '· felt just right'")
        let date = (Bed.get("/api/people/p1/morning") as? [String: Any])?["night"] as? String ?? ""
        let saved = (Bed.get("/api/people/p1/night?date=\(date)") as? [String: Any])?["feedback"] as? [String: Any]
        XCTAssertEqual(saved?["temp"] as? String, "right")
    }

    func testReviewAndSuggestionAndSwiping() {
        theMorningAfter()
        let app = open()
        let night = any(app, "morning-night")
        XCTAssertTrue(night.waitForExistence(timeout: 20))
        settle(night)

        // a slide that starts on a button moves the card, does not press the button, and a short one comes back
        let still = night.frame
        slide(app.buttons["morning-feel-right"], by: 0.2, over: night)
        settle(night)
        XCTAssertEqual(night.frame.minX, still.minX, accuracy: 1, "back in its place")
        says(app, "morning-felt", "label == 'How did the temperature feel?'")
        // up over a card is the screen's own scrolling, from a button too
        let finger = app.buttons["morning-feel-right"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        finger.press(forDuration: 0.05, thenDragTo: finger.withOffset(CGVector(dx: 0, dy: -150)), withVelocity: .slow, thenHoldForDuration: 0.2)
        settle(night)
        XCTAssertLessThan(night.frame.minY, still.minY - 60, "it scrolls")
        XCTAssertEqual(night.frame.minX, still.minX, accuracy: 1, "and does not go sideways")
        XCTAssertFalse(app.buttons["morning-feel-right"].isSelected, "nor press the button")
        reveal(app.buttons["morning-feel-right"], in: app)
        slide(app.buttons["morning-feel-right"], by: -0.6, over: night, .default)
        gone(night, "last night's card")
        until("put away on the server too", within: 15) { morning().map { $0["kind"] as? String ?? "" } == ["review", "sugg"] }

        // the review in short, and what it suggests
        reveal(any(app, "morning-review"), in: app)
        says(app, "morning-review-title", "label == 'Your night, reviewed'")
        XCTAssertFalse(any(app, "morning-review-text").label.isEmpty)
        says(app, "morning-suggested", "label == 'Suggested: Deep at 60°'")
        shot("c03-review", app)
        tap(app.buttons["morning-read-review"], in: app)
        waitFor(app.tabBars.buttons["Sleep"], "selected == true")
        XCTAssertTrue(any(app, "review-text").waitForExistence(timeout: 15), "the whole review")
        app.tabBars.buttons["Tonight"].tap()
        tap(app.buttons["morning-away-review"], in: app)
        gone(any(app, "morning-review"), "the review")
        until("put away on the server too", within: 15) { morning().map { $0["kind"] as? String ?? "" } == ["sugg"] }

        // the suggestion, with its choices on the card
        let id = ((morning().first?["items"] as? [[String: Any]])?.first?["id"] as? String) ?? ""
        says(app, "sugg-change-\(id)", "label == '63° → 60°'")
        let title = any(app, "sugg-title-\(id)").label
        waitFor(any(app, "today-card"), "value CONTAINS \"\(title)\"")
        reveal(app.buttons["sugg-apply-\(id)"], in: app)
        shot("c04-suggestion", app)
        app.buttons["sugg-apply-\(id)"].tap()
        says(app, "sugg-applied-\(id)", "label == 'Added to your rhythm. Change it any time under Rhythm.'")
        XCTAssertFalse(app.buttons["sugg-apply-\(id)"].exists, "not a second time")
        XCTAssertEqual(deep(), 15.54, accuracy: 0.1)
        shot("c05-applied", app)
        // done, so the server no longer offers it: coming back reads that. Others on the card stay
        let left = (morning().first?["items"] as? [[String: Any]] ?? []).map { $0["id"] as? String ?? "" }
        XCTAssertFalse(left.contains(id), "\(left)")
        app.tabBars.buttons["Rhythm"].tap()
        app.tabBars.buttons["Tonight"].tap()
        gone(any(app, "sugg-title-\(id)"), "what was applied")
        if !left.isEmpty { tap(app.buttons["morning-away-sugg"], in: app) }
        gone(any(app, "morning-cards"), "the last morning card, and the heading with it")
    }

    /// Last night, its review and one suggestion, with `more` beside the cards.
    private func threeCards(_ more: String = "") -> String {
        """
        {"night":"2026-11-05"\(more),"cards":[
         {"id":"night-2026-11-05","kind":"night","in_bed_min":486,"settle_min":10,"times_up":1,"feel":null},
         {"id":"review-2026-11-05","kind":"review","state":"ready","answer":"Your side followed the plan closely.","model":null,"proposal":null},
         {"id":"sugg-2026-11-05","kind":"sugg","items":[{"id":"manual-1","source":"suggestion","kind":"manual",
          "title":"You made Late night 2°F cooler last night","detail":"Add it to your rhythm?",
          "proposal":{"rhythm_id":"weeknights","phase_id":"late","field":"temp_c","from":22.22,"to":21.1}}]}]}
        """
    }

    /// The server keeps what was put away. A card it did not take is not gone, so it comes back, in its place.
    func testACardThatCouldNotBePutAway() throws {
        afternoon()
        let feed = threeCards()
        let app = try openThrough { what in
            what.hasSuffix("/p1/morning") ? (200, feed) : what.hasSuffix("/dismiss") ? (409, #"{"detail":"The bed said no"}"#) : nil
        }
        let dismiss = "POST /api/people/p1/morning/dismiss", notNow = "POST /api/people/p1/autopilot/suggestions/manual-1/dismiss"
        let night = any(app, "morning-night")
        XCTAssertTrue(night.waitForExistence(timeout: 20))
        settle(night)
        let place = night.frame.minX

        tap(app.buttons["morning-away-night"], in: app)
        toast(app, "label == \"Couldn't put that away: The bed said no\"")
        XCTAssertTrue(night.waitForExistence(timeout: 5), "back after its ×")
        XCTAssertEqual(relay?.bodies(dismiss).last?["id"] as? String, "night-2026-11-05")

        reveal(app.buttons["morning-feel-right"], in: app)
        slide(app.buttons["morning-feel-right"], by: -0.6, over: night, .default)
        until("the server asked again", within: 10) { relay?.bodies(dismiss).count == 2 }
        XCTAssertTrue(night.waitForExistence(timeout: 5), "back after a swipe")
        Thread.sleep(forTimeInterval: 1)
        settle(night)
        XCTAssertEqual(night.frame.minX, place, accuracy: 1, "not still out at the side")
        XCTAssertTrue(app.buttons["morning-feel-right"].isHittable)
        shot("c29-back-again", app)

        tap(app.buttons["sugg-later-manual-1"], in: app)
        until("the server asked", within: 10) { relay?.bodies(notNow).count == 1 }
        XCTAssertTrue(any(app, "sugg-title-manual-1").waitForExistence(timeout: 5), "the card and the suggestion on it are back")
        XCTAssertEqual(relay?.bodies(dismiss).count, 2, "its card was not put away without it")

        // and it can be tried again
        relay?.rule = { what in
            what.hasSuffix("/p1/morning") ? (200, feed) : what.hasSuffix("/dismiss") || what.hasSuffix("/insights/apply") ? (200, #"{"ok":true}"#) : nil
        }
        tap(app.buttons["morning-away-night"], in: app)
        gone(night, "last night's card")

        // a server before 0.1.56 offers again what was just applied: it stays done here
        tap(app.buttons["sugg-apply-manual-1"], in: app)
        says(app, "sugg-applied-manual-1", "label BEGINSWITH 'Added to your rhythm.'")
        let reads = relay?.bodies("GET /api/people/p1/morning").count ?? 0
        app.tabBars.buttons["Rhythm"].tap()
        app.tabBars.buttons["Tonight"].tap()
        until("the cards read again", within: 15) { (relay?.bodies("GET /api/people/p1/morning").count ?? 0) > reads }
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(any(app, "sugg-applied-manual-1").exists)
        XCTAssertFalse(app.buttons["sugg-apply-manual-1"].exists, "not a second time")
        XCTAssertFalse(night.exists, "nor the card that was put away")
    }

    /// The public demo is shared: what a visitor puts away stays on their own phone, until the demo starts over.
    func testPutAwayInTheDemo() throws {
        afternoon()
        let run = String(UUID().uuidString.prefix(8))
        let first = threeCards(#","demo_run":"\#(run)-1""#), second = threeCards(#","demo_run":"\#(run)-2""#)
        func demo(_ feed: String) -> (String) -> (Int, String)? {
            return { what in
                what.hasSuffix("/p1/morning") ? (200, feed) : what.hasSuffix("/dismiss") ? (403, #"{"detail":"Not available in the demo."}"#) : nil
            }
        }
        var app = try openThrough(demo(first))
        XCTAssertTrue(any(app, "morning-night").waitForExistence(timeout: 20))
        tap(app.buttons["morning-away-night"], in: app)
        gone(any(app, "morning-night"), "last night's card")
        tap(app.buttons["sugg-later-manual-1"], in: app)
        gone(any(app, "morning-sugg"), "the suggestion, and its card with it")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(any(app, "toast").exists)
        XCTAssertFalse(any(app, "morning-night").exists, "it stays away")

        // still so when the app is opened again
        app.terminate()
        app = XCUIApplication()
        app.launch()
        XCTAssertTrue(any(app, "morning-review").waitForExistence(timeout: 30))
        XCTAssertFalse(any(app, "morning-night").exists)
        XCTAssertFalse(any(app, "morning-sugg").exists)
        XCTAssertEqual(relay?.bodies("POST /api/people/p1/morning/dismiss").count, 0, "nothing sent to a server everyone shares")
        XCTAssertEqual(relay?.bodies("POST /api/people/p1/autopilot/suggestions/manual-1/dismiss").count, 0)

        // the demo starts over
        relay?.rule = demo(second)
        app.tabBars.buttons["Rhythm"].tap()
        app.tabBars.buttons["Tonight"].tap()
        XCTAssertTrue(any(app, "morning-night").waitForExistence(timeout: 20), "back with a new run of the demo")
        XCTAssertTrue(any(app, "morning-sugg").exists)
    }

    /// Up for long in the night after: what carries on with it comes after the cards, and can still be reached.
    func testANightOnHoldBelowTheCards() throws {
        asleep(from: "23:30")
        Bed.sim(speed: 300)
        until("well into the night") { night("p1")["phase_name"] as? String == "Deep" }
        Bed.sim(speed: 1)
        let feed = """
            {"night":"2026-11-05","cards":[
             {"id":"night-2026-11-05","kind":"night","in_bed_min":486,"settle_min":10,"times_up":1,"feel":null},
             {"id":"sugg-2026-11-05","kind":"sugg","items":[{"id":"manual-1","source":"suggestion","kind":"manual",
              "title":"You made Late night 2°F cooler last night","detail":"Add it to your rhythm?",
              "proposal":{"rhythm_id":"weeknights","phase_id":"late","field":"temp_c","from":22.22,"to":21.1}}]}]}
            """
        let app = try openThrough { $0.hasSuffix("/p1/morning") ? (200, feed) : nil }
        says(app, "tonight-state", "label BEGINSWITH 'Deep'")
        XCTAssertFalse(any(app, "morning-cards").exists, "not while the night runs")
        Bed.sim(left: false, speed: 300)
        until("off after the hold", within: 60) { night("p1")["state"] as? String == "out_of_bed" }
        Bed.sim(speed: 1)
        XCTAssertTrue(any(app, "morning-cards").waitForExistence(timeout: 20))
        reveal(app.buttons["on-hold-resume"], in: app)
        shot("c28-on-hold-below-the-cards", app)
        app.buttons["on-hold-resume"].tap()
        gone(app.buttons["on-hold-resume"], "the hold")
        gone(any(app, "morning-cards"), "the cards, now that the night runs again")
    }

    /// The evening, last night's card still there: it makes room for the plan once you are in bed, and for a running
    /// flash, whose Stop button must not be below it.
    func testLastNightMakesRoomForTonight() throws {
        jump("22:30")
        let feed = """
            {"night":"2026-11-05","cards":[
             {"id":"night-2026-11-05","kind":"night","in_bed_min":486,"settle_min":10,"times_up":1,"feel":null}]}
            """
        let app = try openThrough { $0.hasSuffix("/p1/morning") ? (200, feed) : nil }
        XCTAssertTrue(any(app, "morning-cards").waitForExistence(timeout: 60), "up, before bedtime")
        Bed.sim(left: true)
        until("in bed", within: 60) { night("p1")["state"] as? String == "waiting" && !any(app, "morning-cards").exists }
        shot("c29-in-bed-without-last-night", app)
        Bed.sim(left: false)
        XCTAssertTrue(any(app, "morning-cards").waitForExistence(timeout: 60), "up again")
        app.buttons["hot-flash"].tap()
        // Twice this press lit the button up and did nothing. Some 3,500 others, with news, page changes and stalls at every
        // moment of a press, all worked, so it is taken for a tap the simulator lost; the picture tells when it happens again.
        let heard = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Hot flash'"), object: any(app, "tonight-state"))
        if XCTWaiter().wait(for: [heard], timeout: 15) != .completed {
            shot("lost-tap-hot-flash", app)
            app.buttons["hot-flash"].tap()
        }
        says(app, "tonight-state", "label BEGINSWITH 'Hot flash'")
        gone(any(app, "morning-cards"), "last night's card, while the flash runs")
        let stop = app.buttons["flash-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10) && stop.isHittable, "Stop, without scrolling")
        XCTAssertTrue(app.frame.contains(stop.frame) && stop.frame.maxY <= app.buttons["hot-flash"].frame.minY + 1, "above the controls")
        shot("c30-flash-without-last-night", app)
        stop.tap()
        XCTAssertTrue(any(app, "morning-cards").waitForExistence(timeout: 20), "and back afterwards")
    }

    /// What Deep runs at on work nights.
    private func deep() -> Double {
        let r = (Bed.get("/api/people/p1/rhythms") as? [[String: Any]])?.first { $0["id"] as? String == "weeknights" }
        return (r?["phases"] as? [[String: Any]])?.first { $0["id"] as? String == "deep" }?["temp_c"] as? Double ?? 0
    }

    func testAReviewStillBeingWrittenAndThingsThatFail() throws {
        afternoon()
        let date = Self.format(Date(timeIntervalSince1970: now - 86400), "yyyy-MM-dd")
        func feed(_ review: String) -> String {
            """
            {"night":"\(date)","cards":[
             {"id":"night-\(date)","kind":"night","in_bed_min":486,"settle_min":10,"times_up":1,"feel":"warm"},
             {"id":"review-\(date)","kind":"review",\(review)},
             {"id":"sugg-\(date)","kind":"sugg","items":[
              {"id":"guide-bedtime-weeknights","source":"guide","kind":"guide","title":"You usually get into bed 45 min before your set bedtime",
               "detail":"Moving bedtime to 10:30 PM lines up wind-down with when you actually go to bed.",
               "proposal":{"rhythm_id":"weeknights","schedule":"bedtime","from":"23:15","to":"22:30"}},
              {"id":"manual-1","source":"suggestion","kind":"manual","title":"You made Late night 2°F cooler last night",
               "detail":"Add it to your rhythm?","proposal":{"rhythm_id":"weeknights","phase_id":"late","field":"temp_c","from":22.22,"to":21.1}}]}]}
            """
        }
        let working = feed(#""state":"working""#)
        let ready = feed(#""state":"ready","answer":"Your side followed the plan closely.","model":null,"proposal":{"rhythm_id":"weeknights","phase_id":"fall_asleep","field":"temp_c","from":20,"to":21.1}"#)
        let no = (409, #"{"detail":"The bed said no"}"#)
        let app = try openThrough { what in
            if what.hasSuffix("/p1/morning") { return (200, working) }
            return what.hasPrefix("POST") && (what.hasSuffix("/feedback") || what.hasSuffix("/insights/apply")) ? no : nil
        }
        says(app, "morning-in-bed", "label == '8 h 06, in bed'")
        says(app, "morning-settle", "label == '10 min, to settle'")
        says(app, "morning-felt", "label == 'Noted: too warm. It tunes Autopilot.'")
        XCTAssertTrue(app.buttons["morning-feel-warm"].isSelected)
        tap(app.buttons["morning-feel-cold"], in: app)
        toast(app, "label == \"Couldn't save that\"")
        waitFor(app.buttons["morning-feel-warm"], "selected == true")
        XCTAssertTrue(any(app, "morning-night").exists, "it stays, to try again")

        says(app, "morning-review-title", "label == 'Reviewing your night…'")
        reveal(any(app, "morning-review"), in: app)
        shot("c06-reviewing", app)

        // two suggestions: a time and a temperature
        reveal(app.buttons["sugg-later-guide-bedtime-weeknights"], in: app)
        says(app, "sugg-change-guide-bedtime-weeknights", "label == 'Bedtime 11:15 PM → 10:30 PM'")
        shot("c07-two-suggestions", app)
        app.buttons["sugg-later-guide-bedtime-weeknights"].tap()
        gone(any(app, "sugg-title-guide-bedtime-weeknights"), "the first suggestion")
        until("the server told", within: 10) { relay?.bodies("POST /api/people/p1/insights/dismiss").count == 1 }
        let told = relay?.bodies("POST /api/people/p1/insights/dismiss").first
        XCTAssertEqual(told?["id"] as? String, "guide-bedtime-weeknights")
        XCTAssertEqual(told?["sig"] as? String, "22:30")
        tap(app.buttons["sugg-apply-manual-1"], in: app)
        toast(app, "label == \"Couldn't do that: The bed said no\"")
        let asked = relay?.bodies("POST /api/people/p1/insights/apply").last
        XCTAssertEqual(asked?["insight_id"] as? String, "manual-1")
        XCTAssertEqual(asked?["source"] as? String, "suggestion")
        XCTAssertEqual((asked?["proposal"] as? [String: Any])?["to"] as? Double, 21.1)

        // the review fills in by itself, and the suggestion put away stays away
        relay?.rule = { what in
            if what.hasSuffix("/p1/morning") { return (200, ready) }
            return what == "POST /api/people/p1/insights/apply" ? (200, #"{"ok":true,"applied":"Weeknights · Fall asleep: 68°F → 70°F"}"#)
                : what.contains("/dismiss") ? (200, #"{"ok":true}"#) : nil
        }
        says(app, "morning-review-title", "label == 'Your night, reviewed'", timeout: 50)
        XCTAssertFalse(any(app, "sugg-title-guide-bedtime-weeknights").exists)
        says(app, "morning-suggested", "label == 'Suggested: Fall asleep at 70°'")
        tap(app.buttons["morning-review-apply"], in: app)
        toast(app, "label == 'Applied: Weeknights · Fall asleep: 68°F → 70°F'")
        XCTAssertEqual(relay?.bodies("POST /api/people/p1/insights/apply").last?["source"] as? String, "autopilot")

        // the last one put away takes the card with it
        tap(app.buttons["sugg-later-manual-1"], in: app)
        gone(any(app, "morning-sugg"), "the suggestions")
        until("the server told", within: 10) {
            relay?.bodies("POST /api/people/p1/autopilot/suggestions/manual-1/dismiss").first?["forever"] as? Bool == false
                && relay?.bodies("POST /api/people/p1/morning/dismiss").last?["id"] as? String == "sugg-\(date)"
        }
    }

    // MARK: Notes

    func testAPetQuestion() {
        Bed.put("/api/pets", ["pets": [["name": "Biscuit", "kind": "dog", "weight_kg": 10.0, "side": "either", "sleeps_on_bed": "sometimes"]],
                              "ignore": true])
        jump("9:00")
        Thread.sleep(forTimeInterval: 2)
        jump("13:00", left: true, speed: 300)
        until("someone on the left side") { present("p1") }
        let start = now
        // The server asks about half an hour or more. It looks at the bed once a second, here every five minutes of the
        // bed's own time (longer on a busy runner), and counts from the first look to the last: well over half an hour, then.
        until("an hour on the bed") { now >= start + 60 * 60 }
        Bed.sim(left: false, right: false, speed: 300)
        until("a question about it") { question() != nil }
        Bed.sim(speed: 1)
        let asked = question() ?? [:]
        let app = open()
        // every word is the server's
        says(app, "pet-title", "label == \"\(asked["title"] as? String ?? "?")\"")
        says(app, "pet-detail", "label == \"\(asked["detail"] as? String ?? "?")\"")
        for choice in asked["choices"] as? [[String: Any]] ?? [] {
            says(app, "pet-\(choice["answer"] as? String ?? "")", "label == \"\(choice["label"] as? String ?? "?")\"")
        }
        shot("c08-pet-question", app)
        // the Sleep tab asks it too
        app.tabBars.buttons["Sleep"].tap()
        until("the question on the Sleep tab") { shown(app, "pet-title") }
        shot("c08-pet-question-sleep", app)
        app.tabBars.buttons["Tonight"].tap()
        tap(app.buttons["pet-yes"], in: app)
        says(app, "pet-said", "label == 'Thanks. Ember & Tide will know it better next time.'")
        shot("c09-pet-thanks", app)
        gone(any(app, "pet-said"), "the thanks, after a moment")
        XCTAssertNil(question())
        let pets = (Bed.get("/api/pets/learned") as? [String: Any])?["pets"] as? [[String: Any]]
        XCTAssertEqual((pets?.first?["visits"] as? [[String: Any]])?.count, 1, "the visit is Biscuit's")
        // answered on Tonight, so the Sleep tab stops asking
        app.tabBars.buttons["Sleep"].tap()
        XCTAssertTrue(app.staticTexts["screen-title"].waitForExistence(timeout: 10))
        until("no question left on the Sleep tab") { !shown(app, "pet-title") }
    }

    /// Asked while someone lies there and the phone counts steps. Not shown to someone who is in bed.
    func testAQuestionWhileTheBedIsTaken() {
        Bed.put("/api/pets", ["pets": [["name": "Biscuit", "kind": "dog", "weight_kg": 10.0, "side": "either", "sleeps_on_bed": "sometimes"]],
                              "ignore": true])
        jump("17:00")
        Thread.sleep(forTimeInterval: 2)
        jump("21:40", left: true)
        until("someone on the left side") { present("p1") }
        Bed.sim(speed: 10)
        Thread.sleep(forTimeInterval: 6)
        Bed.sim(speed: 1)
        Bed.post("/api/people/p1/phone-context", ["device": "Test phone", "steps_total": 1000, "steps_at": now - 1])
        Thread.sleep(forTimeInterval: 11)                      // the server takes one of these every 10 seconds
        Bed.post("/api/people/p1/phone-context", ["device": "Test phone", "steps_total": 1120, "steps_at": now])
        until("a question right away") { question()?["kind"] as? String == "live" }
        let asked = question() ?? [:]
        XCTAssertTrue((asked["detail"] as? String ?? "").contains("phone"))
        let app = open()
        says(app, "tonight-presence", "label BEGINSWITH 'In bed'")
        XCTAssertFalse(any(app, "pet-question").exists, "not while you are in bed")
        Bed.sim(left: false, right: false)
        until("the side empty") { !present("p1") }
        says(app, "pet-title", "label == \"\(asked["title"] as? String ?? "?")\"")
        says(app, "pet-detail", "label == \"\(asked["detail"] as? String ?? "?")\"")
        shot("c10-live-question", app)
        tap(app.buttons["pet-me"], in: app)
        XCTAssertTrue(any(app, "pet-said").waitForExistence(timeout: 15))
        XCTAssertNil(question())
    }

    func testCareJobs() {
        afternoon()
        let last = Self.format(Date(timeIntervalSince1970: now - 2 * 86400), "yyyy-MM-dd")
        for title in ["Check the filter", "Wipe the vents"] {
            Bed.post("/api/care", ["title": title, "interval_days": 1, "last_done": last])
        }
        let app = open()
        says(app, "care-title", "label == 'Check the filter · and 1 more'")
        says(app, "care-status", "label == '1 day overdue'")
        XCTAssertEqual(app.buttons["care-later"].label, "Remind me next week")
        shot("c11-care", app)
        tap(app.buttons["care-later"], in: app)
        toast(app, "label == \"OK, I'll remind you next week.\"")
        says(app, "care-title", "label == 'Wipe the vents'")

        // one note at a time: away comes first
        Bed.post("/api/people/p1/away", ["away": true])
        gone(any(app, "care-tonight"), "the job, behind the away note")
        XCTAssertTrue(any(app, "away-note").exists)
        Bed.post("/api/people/p1/away", ["away": false])
        tap(app.buttons["care-done"], in: app)
        toast(app, "label == 'Marked as done.'")
        gone(any(app, "care-tonight"), "the last job")
        let jobs = (Bed.get("/api/care") as? [String: Any])?["tasks"] as? [[String: Any]] ?? []
        XCTAssertEqual(jobs.filter { $0["due_now"] as? Bool == true }.count, 0)
    }

    func testNoCareJobDuringTheNight() {
        afternoon()
        let last = Self.format(Date(timeIntervalSince1970: now - 2 * 86400), "yyyy-MM-dd")
        Bed.post("/api/care", ["title": "Check the filter", "interval_days": 1, "last_done": last])
        asleep(from: "22:20")
        let app = open()
        says(app, "tonight-state", "label BEGINSWITH 'Fall asleep'")
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(any(app, "care-tonight").exists)
        XCTAssertFalse(any(app, "morning-cards").exists)
        XCTAssertFalse(any(app, "today-card").exists)
    }

    // MARK: Today

    func testTheTodayNote() {
        afternoon()
        let app = open()
        let card = app.buttons["today-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        XCTAssertEqual(card.label, "Today. Open Sleep")
        waitFor(card, "value MATCHES 'Autopilot is learning your nights: [0-9] of 7'")
        shot("c12-today", app)
        tap(card, in: app)
        waitFor(app.tabBars.buttons["Sleep"], "selected == true")
        app.tabBars.buttons["Tonight"].tap()

        Bed.post("/api/people/p1/away", ["away": true])
        waitFor(card, "value MATCHES \"Autopilot's learning is paused while you're away .[0-9] of 7 nights.\"")
        Bed.post("/api/people/p1/away", ["away": false])

        // with nothing else to say: when tonight starts
        var autopilot = Self.autopilot
        autopilot["mode"] = "off"
        _ = Bed.patch("/api/people/p1/settings", ["autopilot": autopilot])
        waitFor(card, "value == 'Tonight: pre-conditioning from 9:30 PM · bedtime 10:15 PM'")
        shot("c13-today-tonight", app)

        // your own side only
        app.buttons["view-both"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        app.buttons["view-partner"].tap()
        gone(card, "the note")
    }

    // MARK: Whole bed

    private func wholeBedHome(_ changes: [String: Any] = [:]) {
        Bed.put("/api/layout", ["usual": "whole", "sleeper": "p1", "other": "off", "split_temp_c": 21.1, "back_to_whole": true,
                                "back_after_min": 45].merging(changes) { $1 })
    }

    func testWholeBedAndSplit() {
        afternoon()
        wholeBedHome()
        let app = open()
        let whole = app.buttons["layout-whole"], split = app.buttons["layout-split"]
        XCTAssertTrue(whole.waitForExistence(timeout: 15))
        XCTAssertTrue(whole.isSelected)
        XCTAssertFalse(app.buttons["view-me"].exists, "one night to show, so nothing to choose")
        shot("c14-whole-bed", app)
        split.tap()
        waitFor(split, "selected == true")
        says(app, "layout-note", "label == \"Right side: no heating or cooling, sleep still recorded. Back to Whole bed 45 min after it's empty in the morning.\"")
        shot("c15-split", app)

        // the other side, off
        app.buttons["view-partner"].tap()
        says(app, "split-off-temp", "label == 'Off'")
        says(app, "split-off-line", "label == 'No heating or cooling tonight. Sleep on this side is still recorded.'")
        XCTAssertEqual(app.buttons["split-side-on"].label, "Turn this side on · 70°")
        XCTAssertFalse(app.buttons["hot-flash"].exists, "nothing else applies to it")
        shot("c16-side-off", app)
        app.buttons["view-both"].tap()
        tap(app.buttons["side-p2"], in: app)
        XCTAssertTrue(app.buttons["split-side-on"].waitForExistence(timeout: 10))
        XCTAssertFalse(any(app, "split-off-temp").exists, "both sides say so already")
        reveal(app.buttons["split-side-on"], in: app)
        shot("c17-side-off-both", app)
        app.buttons["split-side-on"].tap()
        says(app, "guest-temp", "label == '70°'")
        says(app, "layout-note", "label BEGINSWITH 'Right side: turned on for tonight, at its own temperature. Back to'")
        shot("c18-side-on", app)

        tap(whole, in: app)
        gone(app.buttons["view-partner"], "whose night")
        // a side that runs at its own temperature, for good
        wholeBedHome(["other": "own_temp", "split_temp_c": 20.0, "back_to_whole": false])
        split.tap()
        says(app, "layout-note", "label == 'Right side: its own temperature, 68°.'")
        app.buttons["layout-change"].tap()
        waitFor(app.tabBars.buttons["Settings"], "selected == true")
        XCTAssertTrue(app.navigationBars["Bed layouts"].waitForExistence(timeout: 10), "its own page")
    }

    // MARK: Guest mode

    func testGuestMode() {
        jump("22:20")
        let app = open()
        openGuestForm(app)
        XCTAssertTrue(app.buttons["bed-right"].isSelected, "the other side, unless you say otherwise")
        XCTAssertEqual(app.buttons["bed-right"].label, "Right side as you lie in bed, Guest")
        XCTAssertEqual(app.buttons["bed-left"].label, "Left side as you lie in bed, Left")
        XCTAssertLessThan(app.buttons["bed-right"].frame.minX, app.buttons["bed-left"].frame.minX, "seen from the foot of the bed")
        shot("c19-guest-form", app)
        tap(app.buttons["Warmer, Temperature"], in: app)
        tap(app.buttons["45 min"], in: app)
        Thread.sleep(forTimeInterval: 0.6)
        shot("c20-guest-form-end", app)
        tap(app.buttons["guest-start"], in: app)
        toast(app, "label == 'Right side in guest mode'")
        gone(app.buttons["guest-start"], "the form")

        app.buttons["view-partner"].tap()
        says(app, "guest-title", "label ==[c] 'Right side · guest'")
        says(app, "guest-temp", "label == '71°'")
        says(app, "guest-line", "label == 'Turns off 45 min after they get up in the morning'")
        XCTAssertEqual(app.buttons["guest-power"].label, "Turn off")
        XCTAssertTrue(app.buttons["guest-power"].isSelected)
        XCTAssertFalse(app.buttons["tonight-menu"].exists, "nothing else for a guest")
        shot("c21-guest-on", app)
        // quick taps add up
        for _ in 1...3 { app.buttons["guest-cooler"].tap() }
        says(app, "guest-temp", "label == '68°'")
        // every tap goes to the next whole degree of the one shown: 68° is 68°, 20 °C, for the bed too
        until("68° on the server", within: 10) { abs((guest("right")?["temp_c"] as? Double ?? 0) - 20) < 0.05 }
        app.buttons["guest-power"].tap()
        says(app, "guest-temp", "label == 'Off'")
        says(app, "guest-line", "label == 'Was 68° · turn it on any time'")
        waitFor(app.buttons["guest-power"], "label == 'Turn on'")
        shot("c22-guest-off", app)
        // warmer turns it on again
        app.buttons["guest-warmer"].tap()
        says(app, "guest-temp", "label == '69°'")
        until("on again", within: 10) { guest("right")?["on"] as? Bool == true }

        // on Both it takes the plan's place
        app.buttons["view-both"].tap()
        tap(app.buttons["side-p2"], in: app)
        XCTAssertTrue(any(app, "guest-card").waitForExistence(timeout: 10))
        shot("c23-guest-both", app)
        tap(app.buttons["guest-end"], in: app)
        gone(any(app, "guest-card"), "the guest")
        XCTAssertNil(guest("right"))
    }

    private func guest(_ zone: String) -> [String: Any]? {
        ((Bed.get("/api/snapshot") as? [String: Any])?["guest"] as? [String: Any])?[zone] as? [String: Any]
    }

    func testTheWholeBedForAGuest() {
        jump("22:20")
        Bed.post("/api/guest/right/start", ["temp_c": 21, "morning_off_min": 40])
        let app = open()
        openGuestForm(app)
        reveal(any(app, "guest-already"), in: app)
        says(app, "guest-already", "label == 'Already a guest on: Right side.'")
        tap(app.buttons["bed-both"], in: app)
        waitFor(app.buttons["bed-both"], "selected == true")
        XCTAssertEqual(app.buttons["bed-left"].label, "Left side as you lie in bed, Guest")
        shot("c24-guest-whole-form", app)
        tap(app.buttons["guest-start"], in: app)
        toast(app, "label == 'Whole bed in guest mode'")
        says(app, "guest-title", "label ==[c] 'Left side · guest'")
        XCTAssertNotNil(guest("left"))
        XCTAssertNotNil(guest("right"))
    }

    /// Some beds name their sides as seen from the foot: the bed's "left" is the right side as you lie.
    func testABedThatNamesItsSidesFromTheFoot() {
        Bed.put("/api/bed-orientation", ["from_foot": true])
        jump("22:20")
        let app = open()
        openGuestForm(app)
        waitFor(app.buttons["bed-right"], "label == 'Left side as you lie in bed, Guest'")
        XCTAssertEqual(app.buttons["bed-left"].label, "Right side as you lie in bed, Left")
        XCTAssertLessThan(app.buttons["bed-left"].frame.minX, app.buttons["bed-right"].frame.minX, "the right side as you lie is drawn on the left")
        shot("c25-from-the-foot", app)
        tap(app.buttons["guest-start"], in: app)
        toast(app, "label == 'Left side in guest mode'")
        XCTAssertNotNil(guest("right"), "the bed's own name for it")
        app.buttons["view-partner"].tap()
        says(app, "guest-title", "label ==[c] 'Left side · guest'")
    }

    func testAnswersThatCannotBeSaved() throws {
        afternoon()
        let ask = #"{"id":"q1","zone":"left","kind":"live","status":"open","title":"Is that you in bed, or Biscuit?","detail":"Your phone says you're up. Tap who it is.","start":1,"end":2,"choices":[{"answer":"yes","pet":"a1","label":"It's Biscuit"},{"answer":"me","label":"It's me"},{"answer":"unsure","label":"Not sure"}]}"#
        let no = (409, #"{"detail":"The bed said no"}"#)
        let app = try openThrough { what in
            what == "GET /api/people/p1/pet-question" ? (200, ask)
                : what.hasPrefix("POST /api/people/p1/pet-question/") || what.hasPrefix("POST /api/guest/") ? no : nil
        }
        says(app, "pet-title", "label == 'Is that you in bed, or Biscuit?'")
        tap(app.buttons["pet-yes"], in: app)
        says(app, "form-error", "label == \"Couldn't save: The bed said no\"")
        XCTAssertTrue(app.buttons["pet-yes"].isEnabled, "to try again")
        XCTAssertEqual(relay?.bodies("POST /api/people/p1/pet-question/q1").first?["pet"] as? String, "a1")
        shot("c26-not-saved", app)
        relay?.rule = { what in
            what == "GET /api/people/p1/pet-question" ? (200, ask)
                : what == "POST /api/people/p1/pet-question/q1" ? (200, #"{"ok":true,"status":"answered","text":"Good to know."}"#)
                : what.hasPrefix("POST /api/guest/") ? no : nil
        }
        tap(app.buttons["pet-me"], in: app)
        says(app, "pet-said", "label == 'Good to know.'")

        openGuestForm(app)
        tap(app.buttons["guest-start"], in: app)
        says(app, "form-error", "label == \"Couldn't start: The bed said no\"")
        shot("c27-guest-refused", app)
    }

    // MARK: How it looks

    func testDark() {
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "dark"])
        theMorningAfter()
        let app = open()
        XCTAssertTrue(any(app, "morning-night").waitForExistence(timeout: 20))
        settle(any(app, "morning-night"))
        shot("c30-dark-morning", app)
        reveal(any(app, "morning-review"), in: app)
        shot("c31-dark-review", app)
        reveal(any(app, "morning-sugg"), in: app)
        shot("c32-dark-suggestion", app)
        reveal(any(app, "today-card"), in: app)
        shot("c33-dark-today", app)
        wholeBedHome()
        Bed.post("/api/layout/live", ["live": "split"])
        openGuestForm(app)
        shot("c34-dark-guest-form", app)
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["sheet-cancel"], in: app)
        gone(app.buttons["sheet-cancel"], "the sheet")
        tap(app.buttons["view-partner"], in: app)
        XCTAssertTrue(app.buttons["split-side-on"].waitForExistence(timeout: 10))
        shot("c35-dark-side-off", app)
        app.buttons["split-side-on"].tap()
        says(app, "guest-temp", "label == '70°'")
        shot("c36-dark-guest", app)
    }

    func testVeryLargeText() {
        theMorningAfter()
        let app = open(Self.large)
        XCTAssertTrue(any(app, "morning-night").waitForExistence(timeout: 20))
        reveal(any(app, "morning-title"), in: app)
        shot("c40-large-morning", app)
        reveal(app.buttons["morning-feel-cold"], in: app)
        shot("c41-large-feel", app)
        reveal(any(app, "morning-review-title"), in: app)
        shot("c42-large-review", app)
        let sugg = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sugg-apply-'")).firstMatch
        reveal(sugg, in: app)
        shot("c43-large-suggestion", app)
        reveal(any(app, "today-card"), in: app)
        shot("c44-large-today", app)
        reveal(any(app, "turnon-card"), in: app)
        XCTAssertTrue(app.buttons["turnon-len-120"].exists, "the hand controls below the cards")
        wholeBedHome()
        Bed.post("/api/layout/live", ["live": "split"])
        // at this size the choices are only there once they are near the screen
        reveal(any(app, "layout-switch"), in: app)
        waitFor(app.buttons["layout-split"], "selected == true")
        shot("c45-large-split", app)
        tap(app.buttons["view-partner"], in: app)
        tap(app.buttons["split-side-on"], in: app)
        says(app, "guest-temp", "label == '70°'")
        reveal(app.buttons["guest-power"], in: app)
        shot("c46-large-guest", app)
        tap(app.buttons["view-me"], in: app)
        openGuestForm(app)
        shot("c47-large-guest-form", app)
        reveal(app.buttons["guest-start"], in: app)
        shot("c48-large-guest-form-end", app)
    }

    func testVeryLargeNotes() {
        afternoon()
        let last = Self.format(Date(timeIntervalSince1970: now - 2 * 86400), "yyyy-MM-dd")
        Bed.post("/api/care", ["title": "Check the filter", "interval_days": 1, "last_done": last])
        let app = open(Self.large)
        reveal(app.buttons["care-later"], in: app)
        shot("c49-large-care", app)
        app.buttons["care-later"].tap()
        gone(any(app, "care-tonight"), "the job")
    }
}

/// Between the app and the server: everything goes through as it is, except the requests a rule answers itself.
private final class CardsRelay: @unchecked Sendable {
    private let queue = DispatchQueue(label: "cards-relay")
    private let listener: NWListener
    private let host: NWEndpoint.Host
    private let to: NWEndpoint.Port
    private var asked: [(what: String, body: Data)] = []
    private var answers: (String) -> (Int, String)? = { _ in nil }

    /// Status and body for a request, given as "GET /api/people/p1/morning"; nil lets it through.
    var rule: (String) -> (Int, String)? {
        get { queue.sync { answers } }
        set { queue.sync { answers = newValue } }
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
            guard let self else { return c.cancel() }
            c.start(queue: self.queue)
            self.read(c, Data())
        }
        listener.start(queue: queue)
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success, "the relay is listening")
    }

    func stop() { listener.cancel() }

    /// What was sent with each of these requests so far.
    func bodies(_ what: String) -> [[String: Any]] {
        queue.sync { asked.filter { $0.what == what } }.map { (try? JSONSerialization.jsonObject(with: $0.body)) as? [String: Any] ?? [:] }
    }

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
            let length = head.lowercased().components(separatedBy: "\r\n").first { $0.hasPrefix("content-length:") }
                .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
            let body = Data(bytes[end.upperBound...])
            if body.count < length && !done && error == nil { return self.read(c, bytes) }
            let what = head.split(separator: " ", maxSplits: 2).prefix(2).joined(separator: " ")
            // one request for each connection, so that the rule sees every one of them
            head = head.replacingOccurrences(of: "\r\nConnection: keep-alive", with: "\r\nConnection: close", options: .caseInsensitive)
            self.asked.append((what, body))
            if let (status, text) = self.answers(what) {
                let answer = "HTTP/1.1 \(status) Answer\r\nContent-Type: application/json\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n\(text)"
                c.send(content: Data(answer.utf8), completion: .contentProcessed { _ in c.cancel() })
            } else {
                let server = NWConnection(host: self.host, port: self.to, using: .tcp)
                server.start(queue: self.queue)
                server.send(content: Data(head.utf8) + bytes[end.lowerBound...], completion: .contentProcessed { _ in })
                self.pipe(c, server)
                self.pipe(server, c)
            }
        }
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
