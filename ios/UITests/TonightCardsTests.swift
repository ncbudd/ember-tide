import XCTest

/// The Tonight screen's cards (BedLayout, GuestCard & GuestStart, CareTonight, TodayCard, MorningCards, PetQuestion),
/// driven in the simulator against the server's simulated bed.
final class TonightCardsTests: XCTestCase {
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

    /// Put the simulated bed back into its standard two-sided state before and after each test.
    private func clean() {
        Bed.sim(speed: 1)
        Bed.post("/api/guest/both/stop")
        Bed.put("/api/layout", ["usual": "sides"])
        Bed.put("/api/bed-orientation", ["from_foot": false])
        Bed.put("/api/pets", ["pets": []])
        for person in ["p1", "p2"] {
            Bed.post("/api/people/\(person)/flash/stop")
            Bed.post("/api/people/\(person)/adjust/clear")
            Bed.post("/api/people/\(person)/away", ["away": false])
            Bed.post("/api/people/\(person)/tonight", ["action": "resume"])
        }
        _ = Bed.patch("/api/people/p1/settings", [
            "appearance": "system",
            "units": "F",
            "clock": "auto",
            "default_view": "me",
            "pet_questions": true,
            "autopilot": ["mode": "suggest"],
        ])
        _ = Bed.patch("/api/people/p2/settings", ["partner_can_adjust": false, "partner_can_flash": true])
        Bed.delete("/api/people/p1/phone-context")
        Bed.put("/api/people/p1/phone-priority", ["id": NSNull()])
        if let care = Bed.get("/api/care") as? [String: Any],
           let tasks = care["tasks"] as? [[String: Any]] {
            for t in tasks where t["custom"] as? Bool == true {
                if let id = t["id"] as? String {
                    Bed.delete("/api/care/\(id)")
                }
            }
        }
    }

    // MARK: Bed helpers

    private static let newYork: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }()

    private func serverNow() -> Double {
        (Bed.get("/api/snapshot") as? [String: Any])?["now"] as? Double ?? 0
    }

    /// Jump forward to this time on the next work night (Mon–Thu evening, Tue–Fri morning).
    private func jumpWork(_ time: String, left: Bool, right: Bool, speed: Double = 1) {
        let hm = time.split(separator: ":").compactMap { Int($0) }
        if !left && !right && hm[0] >= 4 && ["p1", "p2"].contains(where: { present($0) }) {
            goWork(to: hm[0] - 4, hm[1], left: false, right: false, speed: 1)
            Thread.sleep(forTimeInterval: 2)
        }
        goWork(to: hm[0], hm[1], left: left, right: right, speed: speed)
    }

    private func goWork(to hour: Int, _ minute: Int, left: Bool, right: Bool, speed: Double) {
        let cal = Self.newYork
        let now = Date(timeIntervalSince1970: serverNow())
        let work = hour < 12 ? 3...6 : 2...5
        var day = cal.startOfDay(for: now)
        var at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        while at <= now || !work.contains(cal.component(.weekday, from: at)) {
            day = cal.date(byAdding: .day, value: 1, to: day)!
            at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        jumpISO(at, left: left, right: right, speed: speed)
    }

    /// Jump forward to the very next occurrence of `hour:minute` (without skipping weekends, so the next morning
    /// or afternoon stays on the same night).
    private func jumpNext(hour: Int, minute: Int, left: Bool, right: Bool, speed: Double = 1) {
        let cal = Self.newYork
        let now = Date(timeIntervalSince1970: serverNow())
        var day = cal.startOfDay(for: now)
        var at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        if at <= now {
            day = cal.date(byAdding: .day, value: 1, to: day)!
            at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        jumpISO(at, left: left, right: right, speed: speed)
    }

    private func jumpISO(_ date: Date, left: Bool, right: Bool, speed: Double) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = Self.newYork.timeZone
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        Bed.post("/api/sim", ["jump_to": f.string(from: date), "speed": speed, "presence": ["left": left, "right": right]])
    }

    private func side(_ id: String) -> [String: Any] {
        let snap = Bed.get("/api/snapshot") as? [String: Any]
        return (snap?["people"] as? [[String: Any]])?.first { $0["id"] as? String == id } ?? [:]
    }

    private func night(_ id: String) -> [String: Any] {
        side(id)["night"] as? [String: Any] ?? [:]
    }

    private func present(_ id: String) -> Bool {
        (side(id)["presence"] as? [String: Any])?["present"] as? Bool == true
    }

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
        jumpWork(time, left: true, right: true, speed: 30)
        until("both seen in bed") { ["p1", "p2"].allSatisfy(surelyPresent) }
        for person in ["p1", "p2"] { Bed.post("/api/people/\(person)/tonight", ["action": "start_now"]) }
        Bed.sim(speed: 1)
        until("the night running") { ["p1", "p2"].allSatisfy { night($0)["state"] as? String == "rhythm" } }
    }

    // MARK: App helpers

    private func open(file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        if !Self.connected {
            let first = freshApp()
            connect(first, file: file, line: line)
            first.terminate()
            Self.connected = true
        }
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 30), "Tonight", file: file, line: line)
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

    private func underDock(_ element: XCUIElement, _ app: XCUIApplication) -> Bool {
        let dock = app.buttons["hot-flash"]
        guard dock.exists, dock.isHittable else { return false }
        let ids = ["hot-flash", "cold-flash", "warmer", "cooler", "tonight-menu", "adjust-until"]
        return !ids.contains(element.identifier) && element.frame.maxY > dock.frame.minY
    }

    private func tap(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(element) on the screen", file: file, line: line)
        for _ in 0..<6 where !element.isHittable || underDock(element, app) {
            app.swipeUp(velocity: .slow)
            settle(element)
        }
        settle(element)
        element.tap()
    }

    private func openMenu(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons["tonight-menu"], in: app, file: file, line: line)
        XCTAssertTrue(app.buttons["sheet-cancel"].waitForExistence(timeout: 10), "the Tonight sheet", file: file, line: line)
    }

    // MARK: Bed layout (LayoutSwitch & SplitOffCard)

    func testBedLayoutWholeBedAndSplit() {
        jumpWork("14:00", left: false, right: false)
        Bed.put("/api/layout", [
            "usual": "whole",
            "sleeper": "p1",
            "other": "off",
            "split_temp_c": 21.1,
            "back_to_whole": true,
            "back_after_min": 45,
        ])
        let app = open()
        let wholeBtn = app.buttons["layout-whole"]
        let splitBtn = app.buttons["layout-split"]
        XCTAssertTrue(wholeBtn.waitForExistence(timeout: 15))
        XCTAssertTrue(wholeBtn.isSelected)
        XCTAssertFalse(app.buttons["view-me"].exists, "whole-bed solo hides Me / Both / Partner")
        shot("tc01-layout-whole", app)

        // Split: other side off, Me / Both / Partner appear
        splitBtn.tap()
        waitFor(splitBtn, "selected == true")
        says(app, "layout-split-note",
             "label == \"Right side: no heating or cooling, sleep still recorded. Back to Whole bed 45 min after it's empty in the morning.\"")
        XCTAssertTrue(app.buttons["view-partner"].waitForExistence(timeout: 10))
        shot("tc02-layout-split", app)

        // Partner tab: SplitOffCard (full)
        app.buttons["view-partner"].tap()
        says(app, "split-off-temp", "label == 'Off'")
        says(app, "split-off-line", "label == 'No heating or cooling tonight. Sleep on this side is still recorded.'")
        let sideOn = app.buttons["split-side-on"]
        XCTAssertTrue(sideOn.waitForExistence(timeout: 10))
        XCTAssertTrue(sideOn.label.contains("Turn this side on · 70°"), sideOn.label)
        shot("tc03-split-off-partner", app)

        // Both tab: SplitOffCard (compact, no big Off)
        app.buttons["view-both"].tap()
        let rightSide = app.buttons["side-p2"]
        XCTAssertTrue(rightSide.waitForExistence(timeout: 10))
        settle(rightSide)
        rightSide.tap()
        XCTAssertTrue(app.buttons["split-side-on"].waitForExistence(timeout: 10))
        XCTAssertFalse(any(app, "split-off-temp").exists, "compact SplitOffCard hides the big Off")
        shot("tc04-split-off-both", app)

        // Turn this side on -> turns into guest side at its own temperature
        tap(app.buttons["split-side-on"], in: app)
        says(app, "guest-temp", "label == '70°'")
        says(app, "layout-split-note", "label BEGINSWITH 'Right side: turned on for tonight, at its own temperature.'")
        shot("tc05-split-side-on", app)

        // Back to Whole bed
        tap(wholeBtn, in: app)
        waitFor(wholeBtn, "selected == true")
        gone(app.buttons["view-partner"], "whose switch")

        // Own temperature setting + Change link to Settings
        Bed.put("/api/layout", ["other": "own_temp", "split_temp_c": 20.0])
        splitBtn.tap()
        says(app, "layout-split-note", "label BEGINSWITH 'Right side: its own temperature, 68°.'")
        shot("tc06-layout-split-own-temp", app)

        tap(app.buttons["layout-change"], in: app)
        waitFor(app.tabBars.buttons["Settings"], "selected == true")
    }

    // MARK: Guest mode (GuestStart & GuestCard)

    func testGuestModeStartControlAndStop() {
        jumpWork("22:20", left: false, right: false)
        let app = open()
        openMenu(app)
        tap(app.buttons["sheet-guest"], in: app)
        let submit = app.buttons["guest-start-submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["bed-side-right"].isSelected, "defaults to the other side")
        XCTAssertTrue(app.buttons["guest-mins-40"].isSelected)
        shot("tc07-guest-start", app)

        tap(app.buttons["guest-mins-45"], in: app)
        tap(submit, in: app)
        toast(app, "label == 'Right side in guest mode'")
        gone(submit, "guest start form")

        // Partner tab shows GuestCard
        app.buttons["view-partner"].tap()
        says(app, "guest-temp", "label == '70°'")
        says(app, "guest-line", "label == 'Turns off 45 min after they get up in the morning'")
        says(app, "guest-power", "label CONTAINS 'Turn off'")
        shot("tc08-guest-card-on", app)

        // Warmer / Cooler
        app.buttons["guest-warmer"].tap()
        says(app, "guest-temp", "label == '71°'")
        app.buttons["guest-cooler"].tap()
        app.buttons["guest-cooler"].tap()
        says(app, "guest-temp", "label == '69°'")

        // Off, then Warmer turns it back on
        app.buttons["guest-power"].tap()
        says(app, "guest-temp", "label == 'Off'")
        says(app, "guest-line", "label == 'Was 69° · turn it on any time'")
        says(app, "guest-power", "label CONTAINS 'Turn on'")
        shot("tc09-guest-card-off", app)

        app.buttons["guest-warmer"].tap()
        says(app, "guest-temp", "label == '70°'")
        says(app, "guest-power", "label CONTAINS 'Turn off'")

        // Both view shows GuestCard below the chart
        app.buttons["view-both"].tap()
        let sideP2 = app.buttons["side-p2"]
        XCTAssertTrue(sideP2.waitForExistence(timeout: 10))
        settle(sideP2)
        sideP2.tap()
        XCTAssertTrue(any(app, "guest-card").waitForExistence(timeout: 10))
        shot("tc10-guest-card-both", app)

        // End guest mode
        tap(app.buttons["guest-stop"], in: app)
        gone(any(app, "guest-card"), "guest card")

        // Whole bed guest mode
        app.buttons["view-me"].tap()
        openMenu(app)
        tap(app.buttons["sheet-guest"], in: app)
        tap(app.buttons["bed-side-both"], in: app)
        tap(app.buttons["guest-start-submit"], in: app)
        toast(app, "label == 'Whole bed in guest mode'")
        XCTAssertTrue(any(app, "guest-card").waitForExistence(timeout: 15))
        shot("tc11-guest-whole-bed", app)
    }

    // MARK: CareTonight

    func testCareTonightDueSnoozeAndDone() {
        jumpWork("14:00", left: false, right: false)
        let care = Bed.get("/api/care") as? [String: Any]
        let todayStr = care?["today"] as? String ?? "2026-12-29"
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let todayDate = df.date(from: todayStr) ?? Date()
        let twoDaysAgo = df.string(from: Calendar(identifier: .gregorian).date(byAdding: .day, value: -2, to: todayDate)!)

        Bed.post("/api/care", ["title": "Check bed filter", "interval_days": 1, "last_done": twoDaysAgo])
        Bed.post("/api/care", ["title": "Wipe hub vents", "interval_days": 1, "last_done": twoDaysAgo])

        let app = open()
        says(app, "care-tonight-title", "label CONTAINS 'Check bed filter' AND label CONTAINS 'and 1 more'")
        says(app, "care-tonight-status", "label == '1 day overdue'")
        shot("tc12-care-tonight", app)

        // Later snoozes the first job and reveals the second
        tap(app.buttons["care-tonight-later"], in: app)
        toast(app, "label == \"OK, I'll remind you next week.\"")
        says(app, "care-tonight-title", "label == 'Wipe hub vents'")
        shot("tc13-care-tonight-second", app)

        // Done clears the last due job
        tap(app.buttons["care-tonight-done"], in: app)
        toast(app, "label == 'Marked as done.'")
        gone(any(app, "care-tonight"), "care tonight")

        // Hidden while a night is running
        Bed.post("/api/care", ["title": "Check hoses", "interval_days": 1, "last_done": twoDaysAgo])
        asleep(from: "22:20")
        XCTAssertFalse(any(app, "care-tonight").waitForExistence(timeout: 5), "CareTonight hides while a night is running")
    }

    // MARK: TodayCard

    func testTodayCardStatesAndOpenSleep() {
        jumpWork("14:00", left: false, right: false)
        let app = open()
        let card = app.buttons["today-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        XCTAssertTrue((card.value as? String ?? "").contains("Autopilot is learning your nights:"), "\(card.value ?? "")")
        shot("tc14-today-card", app)

        // Tapping opens Sleep
        tap(card, in: app)
        waitFor(app.tabBars.buttons["Sleep"], "selected == true")
        app.tabBars.buttons["Tonight"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10))

        // While away: paused learning message
        Bed.post("/api/people/p1/away", ["away": true])
        waitFor(card, "value CONTAINS \"Autopilot's learning is paused while you're away\"")
        shot("tc15-today-card-away", app)

        // Back home with Autopilot off: falls back to tonight's schedule line
        Bed.post("/api/people/p1/away", ["away": false])
        _ = Bed.patch("/api/people/p1/settings", ["autopilot": ["mode": "off"]])
        waitFor(card, "value CONTAINS 'Tonight: pre-conditioning from 9:30 PM · bedtime 10:15 PM'")
        shot("tc16-today-card-schedule", app)
    }

    // MARK: MorningCards

    func testMorningCardsAfterANight() {
        asleep(from: "22:20")
        let startTs = serverNow()
        Bed.sim(speed: 300)
        // Record ~35 simulated minutes in bed so both MorningCards and TodayCard have last-night data
        until("35 simulated minutes recorded", within: 40) { serverNow() >= startTs + 35 * 60 }
        jumpNext(hour: 8, minute: 0, left: false, right: false, speed: 1)
        until("morning night card ready", within: 25) {
            let feed = Bed.get("/api/people/p1/morning") as? [String: Any]
            let cards = feed?["cards"] as? [[String: Any]] ?? []
            return cards.contains { $0["kind"] as? String == "night" }
        }

        let app = open()
        says(app, "morning-cards-title", "label == 'This morning'")
        says(app, "morning-night-title", "label == 'Good morning, Left'")
        says(app, "morning-feel-status", "label == 'How did the temperature feel?'")
        shot("tc17-morning-cards", app)

        // "See the whole night ›" opens Sleep
        tap(app.buttons["morning-see-night"], in: app)
        waitFor(app.tabBars.buttons["Sleep"], "selected == true")
        app.tabBars.buttons["Tonight"].tap()
        XCTAssertTrue(any(app, "morning-cards").waitForExistence(timeout: 15))

        // After 4 PM the same day: "Last night" header and heading
        jumpNext(hour: 17, minute: 0, left: false, right: false, speed: 1)
        says(app, "morning-cards-title", "label == 'Last night'")
        says(app, "morning-night-title", "label == 'Last night, Left'")
        shot("tc18-morning-cards-late", app)

        // Answering how it felt shows thanks, then auto-dismisses the card
        tap(app.buttons["morning-feel-right"], in: app)
        says(app, "morning-feel-status", "label == 'Noted: just right.'")
        shot("tc19-morning-feel-saved", app)
        gone(any(app, "morning-night-title"), "morning night card")
    }

    // MARK: PetQuestion

    func testPetQuestionAndAnswer() {
        Bed.put("/api/pets", [
            "pets": [[
                "name": "Biscuit",
                "kind": "dog",
                "weight_kg": 10.0,
                "side": "either",
                "sleeps_on_bed": "sometimes",
            ]],
            "ignore": true,
        ])
        jumpWork("13:00", left: true, right: false, speed: 300)
        until("left side occupied") { present("p1") }
        let startTs = serverNow()
        // Exceed ASK_AFTER_S (30 min) on an empty daytime bed, then leave so the episode ends
        until("35 simulated minutes on bed", within: 40) { serverNow() >= startTs + 35 * 60 }
        Bed.sim(left: false, right: false, speed: 300)
        until("pet question created", within: 40) {
            (Bed.get("/api/people/p1/pet-question") as? [String: Any])?["id"] != nil
        }
        Bed.sim(speed: 1)

        let app = open()
        says(app, "pet-question-title", "label CONTAINS 'Biscuit'")
        shot("tc20-pet-question", app)

        let yesBtn = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pet-choice-yes'")).firstMatch
        tap(yesBtn, in: app)
        says(app, "pet-question-done", "label == 'Thanks. Ember & Tide will know it better next time.'")
        shot("tc21-pet-question-answered", app)

        let learned = Bed.get("/api/pets/learned") as? [String: Any]
        let pets = learned?["pets"] as? [[String: Any]] ?? []
        XCTAssertEqual((pets.first?["visits"] as? [[String: Any]])?.count ?? 0, 1, "confirmed visit recorded")
    }
}
