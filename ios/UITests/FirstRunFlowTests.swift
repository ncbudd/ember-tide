import UIKit
import XCTest

/// Whose phone this is, the welcome with everything it asks and saves, and a server from its first setup through a
/// forgotten password to an invited second person. The household is the one a new server starts with: "Left" (p1, this
/// phone) and "Right" (p2). Everything is put back as it was before the first test here.
final class FirstRunFlowTests: XCTestCase {
    private typealias Object = [String: Any]
    private static var before: Object?
    private static var phoneIsDark = false

    override class func setUp() {
        super.setUp()
        Bed.reachable()                                   // these are the first tests of all
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        if Self.before == nil { Self.before = Bed.get("/api/household") as? Object }
        Bed.put("/api/bed-orientation", ["from_foot": false])
        welcomeAgain()
    }

    override func tearDown() {
        XCUIApplication().terminate()
        if Self.phoneIsDark { try? phone(dark: false) }
        putBack()
        super.tearDown()
    }

    /// The person on this phone has not been through the welcome, or only through these steps of it.
    private func welcomeAgain(_ done: [String] = [], more: Object = [:]) {
        var changes = more
        changes["welcomed"] = false
        changes["setup_steps"] = done
        _ = Bed.patch("/api/people/p1/settings", changes)
    }

    private func putBack() {
        guard let before = Self.before, let people = before["people"] as? [Object] else { return XCTFail("nothing to put back") }
        if person()["zone"] as? String != "left" { Bed.post("/api/household/swap-sides") }
        for p in people {
            guard let id = p["id"] as? String, var settings = p["settings"] as? Object else { continue }
            settings["welcomed"] = true
            Bed.put("/api/people/\(id)/profile", ["name": p["name"] ?? "", "persona": p["persona"] ?? "neutral"])
            _ = Bed.patch("/api/people/\(id)/settings", settings)
            for r in p["rhythms"] as? [Object] ?? [] { Bed.put("/api/people/\(id)/rhythms/\(r["id"] ?? "")", r) }
        }
        if let layout = before["layout"] as? Object { Bed.put("/api/layout", layout) }
        Bed.put("/api/pets", ["ignore": before["pets_ignore"] ?? true, "pets": before["pets"] ?? []])
        Bed.put("/api/bed-orientation", ["from_foot": false])
    }

    // MARK: What the server has

    private func household() -> Object { Bed.get("/api/household") as? Object ?? [:] }
    private func person(_ id: String = "p1") -> Object {
        (household()["people"] as? [Object])?.first { $0["id"] as? String == id } ?? [:]
    }
    private func settings(_ id: String = "p1") -> Object { person(id)["settings"] as? Object ?? [:] }
    private func rhythm(_ nights: String) -> Object {
        (person()["rhythms"] as? [Object])?.first { $0["nights"] as? String == nights }?["schedule"] as? Object ?? [:]
    }

    // MARK: Getting around

    private func el(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func reads(_ app: XCUIApplication, _ id: String, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let e = el(app, id)
        XCTAssertTrue(e.waitForExistence(timeout: 20), "\(id) on the screen", file: file, line: line)
        waitFor(e, "label == \"\(text)\"", file: file, line: line)
    }

    private func onStep(_ app: XCUIApplication, _ title: String, _ progress: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        reads(app, "welcome-title", title, file: file, line: line)
        if let progress { reads(app, "welcome-progress", progress, file: file, line: line) }
    }

    /// Scroll to something between the top line and the buttons, and tap it.
    private func tap(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let e = reveal(app, id, file: file, line: line)
        e.tap()
    }

    @discardableResult
    private func reveal(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = el(app, id)
        XCTAssertTrue(e.waitForExistence(timeout: 15), "\(id) on the screen", file: file, line: line)
        let next = app.buttons["welcome-next"]
        for _ in 0..<14 {
            settle(e)
            let low = next.exists ? next.frame.minY - 8 : app.frame.maxY - 20
            if e.frame.maxY > low { drag(app, by: -0.22) } else if e.frame.minY < 100 { drag(app, by: 0.22) } else { return e }
        }
        XCTFail("could not scroll to \(id)", file: file, line: line)
        return e
    }

    private func drag(_ app: XCUIApplication, by part: CGFloat) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5 + part)),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    private func flip(_ app: XCUIApplication, _ id: String) {
        reveal(app, id).coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    private func type(_ app: XCUIApplication, _ id: String, _ text: String, clear: Int = 0, file: StaticString = #filePath, line: UInt = #line) {
        let field = reveal(app, id, file: file, line: line)
        field.tap()
        if clear > 0 { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: clear)) }
        field.typeText(text)
    }

    /// To the next screen. Now and then the simulator shows a tap and then drops it (it does so in Apple's own Settings
    /// too). That is certain when for five seconds the same screen stands there with its button ready: a tap that came
    /// through turns the button off ("Saving…") or changes the screen or says what went wrong. Only then once more, and
    /// never silently: it leaves a picture called "welcome-lost-tap-…".
    private func next(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let b = app.buttons["welcome-next"], title = el(app, "welcome-title"), problem = el(app, "welcome-error")
        waitFor(b, "isEnabled == true", file: file, line: line)
        let from = title.label, said = b.label, failed = problem.exists
        func dropped() -> Bool {
            let end = Date().addingTimeInterval(5)
            while Date() < end {
                guard let button = try? b.snapshot(), let head = try? title.snapshot() else { return false }
                if !button.isEnabled || button.label != said || head.label != from { return false }
                Thread.sleep(forTimeInterval: 0.3)
            }
            return !failed && !problem.exists
        }
        b.tap()
        if !dropped() { return }
        shot("welcome-lost-tap-\(from)", app)
        b.tap()
        XCTAssertFalse(dropped(), "a second tap on \(said)", file: file, line: line)
    }

    /// From a new phone to the first screen of the welcome.
    private func welcome(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        typeServer(app, TestServer.address, file: file, line: line)
        let who = app.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone", file: file, line: line)
        settle(who)
        who.tap()
        onStep(app, "Hi there", file: file, line: line)
    }

    private func onTonight(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 25), "Tonight", file: file, line: line)
        XCTAssertTrue(el(app, "welcome-title").waitForNonExistence(timeout: 5), "the welcome is gone", file: file, line: line)
    }

    // MARK: Whose phone

    func testWhosePhoneIsDrawnAsTheBedLies() {
        let app = freshApp()
        typeServer(app, TestServer.address)
        reads(app, "who-title", "Who's using this phone?")
        let p1 = app.buttons["who-p1"], p2 = app.buttons["who-p2"]
        XCTAssertTrue(p1.waitForExistence(timeout: 20))
        // seen from the foot of the bed, the left side as you lie is on the right
        XCTAssertEqual(p1.label, "Left side as you lie in bed, Left")
        XCTAssertEqual(p2.label, "Right side as you lie in bed, Right")
        XCTAssertLessThan(p2.frame.minX, p1.frame.minX)
        shot("101-whose-phone", app)

        // this bed names its sides from the foot: its left is the right side as you lie
        Bed.put("/api/bed-orientation", ["from_foot": true])
        app.terminate()
        let other = freshApp()
        typeServer(other, TestServer.address)
        let q1 = other.buttons["who-p1"], q2 = other.buttons["who-p2"]
        XCTAssertTrue(q1.waitForExistence(timeout: 25))
        XCTAssertEqual(q1.label, "Right side as you lie in bed, Left")
        XCTAssertEqual(q2.label, "Left side as you lie in bed, Right")
        XCTAssertLessThan(q1.frame.minX, q2.frame.minX)
        shot("102-whose-phone-from-the-foot", other)

        // and so does the question in the welcome
        settle(q1)
        q1.tap()
        onStep(other, "Hi there")
        next(other)
        next(other)
        onStep(other, "Your name and your side")
        let mine = other.buttons["bed-side-left"]
        XCTAssertTrue(mine.waitForExistence(timeout: 10))
        XCTAssertEqual(mine.label, "Right side as you lie in bed, You")
        XCTAssertTrue(mine.isSelected)
        XCTAssertLessThan(mine.frame.minX, other.buttons["bed-side-right"].frame.minX)
    }

    // MARK: The welcome

    func testTheWholeWelcome() throws {
        let app = freshApp()
        welcome(app)
        shot("103-hi", app)

        // moving in from the phone app: a code to type there
        app.buttons["welcome-move-in"].tap()
        XCTAssertTrue(el(app, "move-in-code").waitForExistence(timeout: 20))
        app.buttons["move-in-close"].tap()
        XCTAssertTrue(el(app, "move-in-code").waitForNonExistence(timeout: 10))
        next(app)

        onStep(app, "How do you usually sleep?", "Step 1 of 7: Warm or cool")
        XCTAssertTrue(app.buttons["persona-tide"].isSelected)
        XCTAssertEqual(app.buttons["persona-tide"].label, "Tide, I run hot. Starts cooler, around 63–68°F")
        shot("104-persona-tide", app)
        tap(app, "persona-neutral")
        waitFor(app.buttons["persona-neutral"], "isSelected == true")
        shot("105-persona-between", app)
        tap(app, "persona-ember")
        waitFor(app.buttons["persona-ember"], "isSelected == true")
        XCTAssertFalse(app.buttons["persona-tide"].isSelected)
        shot("106-persona-ember", app)
        next(app)

        onStep(app, "Your name and your side", "Step 2 of 7: About you")
        XCTAssertEqual(person()["persona"] as? String, "ember")
        type(app, "welcome-name", "Sam\n")
        XCTAssertTrue(app.buttons["bed-side-left"].isSelected)
        XCTAssertFalse(el(app, "welcome-swap-note").exists)
        tap(app, "bed-side-right")
        reads(app, "welcome-swap-note", "Right moves to the other side when you tap Next.")
        tap(app, "bed-side-right")
        XCTAssertEqual(app.buttons["bed-side-right"].label, "Right side as you lie in bed, Sam")
        tap(app, "°C")
        shot("107-about-you", app)
        next(app)

        onStep(app, "How is this bed used?", "Step 3 of 7: The bed")
        let me = person()
        XCTAssertEqual(me["name"] as? String, "Sam")
        XCTAssertEqual(me["zone"] as? String, "right")
        XCTAssertEqual(person("p2")["zone"] as? String, "left")
        XCTAssertEqual(settings()["units"] as? String, "C")
        XCTAssertEqual(settings()["clock"] as? String, "12")
        XCTAssertTrue(app.buttons["layout-sides"].isSelected)
        tap(app, "layout-whole")
        reads(app, "welcome-progress", "Step 3 of 8: The bed")            // one more question now
        shot("108-the-bed", app)
        next(app)

        onStep(app, "When someone stays over", "Step 4 of 8: Someone staying over")
        XCTAssertEqual((household()["layout"] as? Object)?["usual"] as? String, "whole")
        XCTAssertEqual((household()["layout"] as? Object)?["sleeper"] as? String, "p1")
        tap(app, "stays-own-temp")
        flip(app, "stays-back")
        waitFor(app.switches["stays-back"].firstMatch, "value == '0'")
        shot("109-staying-over", app)
        next(app)

        onStep(app, "How much do you want to see?", "Step 5 of 8: App style")
        XCTAssertEqual((household()["layout"] as? Object)?["other"] as? String, "own_temp")
        XCTAssertEqual((household()["layout"] as? Object)?["back_to_whole"] as? Bool, false)
        tap(app, "style-simple")
        shot("110-app-style", app)
        next(app)

        // back, and the other one after all
        onStep(app, "When do you usually sleep?", "Step 6 of 8: Bedtime")
        XCTAssertEqual(settings()["app_mode"] as? String, "simple")
        app.buttons["welcome-back"].tap()
        onStep(app, "How much do you want to see?")
        XCTAssertTrue(app.buttons["style-simple"].isSelected)
        tap(app, "style-full")
        next(app)

        onStep(app, "When do you usually sleep?")
        XCTAssertEqual(settings()["app_mode"] as? String, "full")
        reads(app, "times-work-bedtime", "Bedtime, 10:15 PM")
        tap(app, "times-work-bedtime-earlier")
        reads(app, "times-work-bedtime", "Bedtime, 10:00 PM")
        tap(app, "times-off-wake-later")
        reads(app, "times-off-wake", "Wake up, 8:15 AM")
        tap(app, "times-off-bedtime")                                     // any time, on a wheel
        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 10))
        let minutes = app.pickerWheels.element(boundBy: 1)
        minutes.adjust(toPickerWheelValue: "20")
        waitFor(minutes, "value BEGINSWITH '20'")
        Thread.sleep(forTimeInterval: 1)                                  // and has come to rest
        app.buttons["sheet-done"].tap()
        reads(app, "times-off-bedtime", "Bedtime, 11:20 PM")
        shot("111-bedtime", app)
        tap(app, "workday-4")
        XCTAssertFalse(app.buttons["workday-4"].isSelected)
        shot("112-work-days", app)
        next(app)

        onStep(app, "Should it fine\u{2011}tune your nights?", "Step 7 of 8: Autopilot")
        XCTAssertEqual(settings()["work_days"] as? [Int], [0, 1, 2, 3])
        XCTAssertEqual(rhythm("work")["bedtime"] as? String, "22:00")
        XCTAssertEqual(rhythm("work")["wake"] as? String, "06:30")
        XCTAssertEqual(rhythm("off")["bedtime"] as? String, "23:20")
        XCTAssertEqual(rhythm("off")["wake"] as? String, "08:15")
        XCTAssertTrue(app.buttons["autopilot-suggest"].isSelected)
        tap(app, "autopilot-act")
        shot("113-autopilot", app)
        next(app)

        onStep(app, "What should it tell you?", "Step 8 of 8: Notifications")
        XCTAssertEqual((settings()["autopilot"] as? Object)?["mode"] as? String, "act")
        flip(app, "notify-morning")
        waitFor(app.switches["notify-morning"].firstMatch, "value == '0'")
        shot("114-notifications", app)
        next(app)

        onStep(app, "Do you wear a watch or ring to bed?", "Optional · 1 of 2: Watch or ring")
        let notify = settings()["notify"] as? Object
        XCTAssertEqual(notify?["morning"] as? Bool, false)
        XCTAssertEqual(notify?["left_on"] as? Bool, true)
        shot("115-watch-or-ring", app)
        tap(app, "wearable-samsung")
        reads(app, "wearable-how", "Galaxy Watch doesn't share with iPhone. The bed's own sensors still work well.")
        tap(app, "wearable-change")
        tap(app, "wearable-garmin")
        reads(app, "wearable-how", "In Garmin Connect: More → Settings → Connected Apps → Apple Health → turn it on.")
        reads(app, "wearable-gives", "Usually gives heart rate. Sometimes sleep stages and breathing rate, depending on the model.")
        tap(app, "The bed")
        reads(app, "trust-why", "If your watch is often loose or off at night.")
        shot("116-garmin", app)
        tap(app, "wearable-direct")
        XCTAssertTrue(app.secureTextFields["key-field"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["cloud-connect"].isEnabled)
        reveal(app, "key-field")
        shot("117-garmin-directly", app)
        next(app)

        onStep(app, "Any pets on the bed?", "Optional · 2 of 2: Pets")
        XCTAssertEqual(settings()["wearable"] as? String, "garmin")
        XCTAssertEqual((settings()["autopilot"] as? Object)?["trust_more"] as? String, "bed")
        XCTAssertEqual((settings()["autopilot"] as? Object)?["mode"] as? String, "act")
        try pets(app)
        next(app)

        onStep(app, "You're all set, Sam", "Done: You're set")
        shot("121-ready", app)
        reads(app, "summary-persona", "Ember, runs cold")
        reads(app, "summary-you", "Sam · right side · °C")
        reads(app, "summary-bedlayout", "Just me, the whole bed")
        reads(app, "summary-staysover", "Their own temperature")
        reads(app, "summary-style", "Full app")
        reads(app, "summary-times", "Mon, Tue, Wed, Thu: 10:00 PM–6:30 AM · days off 11:20 PM–8:15 AM")
        reads(app, "summary-autopilot", "Act")
        reads(app, "summary-notify", "3 of 4 on")
        reads(app, "summary-wearable", "Garmin")
        reads(app, "summary-pets", "1 pet")
        reveal(app, "welcome-help")
        shot("122-ready-below", app)

        // change one of them, and through the rest again
        tap(app, "change-notify")
        onStep(app, "What should it tell you?")
        flip(app, "notify-morning")
        waitFor(app.switches["notify-morning"].firstMatch, "value == '1'")
        next(app)
        onStep(app, "Do you wear a watch or ring to bed?")
        app.buttons["welcome-skip"].tap()
        onStep(app, "Pets on the bed")
        app.buttons["welcome-skip"].tap()
        onStep(app, "You're all set, Sam")
        reads(app, "summary-notify", "4 of 4 on")
        XCTAssertNotEqual(settings()["welcomed"] as? Bool, true)

        next(app)
        Thread.sleep(forTimeInterval: 0.9)
        shot("123-sleep-well", app)
        onTonight(app)
        shot("124-tonight", app)
        XCTAssertEqual(settings()["welcomed"] as? Bool, true)
        XCTAssertEqual(settings()["setup_steps"] as? [String], ["persona", "you", "bedlayout", "staysover", "style", "workdays", "times",
                                                                "autopilot", "notify", "wearable", "pets"])
    }

    /// Adding, changing and removing on the pets screen; one stays.
    private func pets(_ app: XCUIApplication) throws {
        func saved() -> [Object] { household()["pets"] as? [Object] ?? [] }
        shot("118-pets", app)
        tap(app, "pet-add")
        tap(app, "pet-save")
        reads(app, "pet-error", "Give them a name")
        type(app, "pet-name", "Biscuit\n")
        reads(app, "pet-error", "Add their weight (a guess is fine)")
        type(app, "pet-weight", "4.5")
        XCTAssertTrue(app.buttons["Small"].isSelected)
        app.buttons["Cat"].tap()
        reveal(app, "pet-save")
        shot("119-a-pet", app)
        tap(app, "pet-save")
        reads(app, "pet-about-0", "Cat · 4.5 kg · Either side · Sometimes")
        onStep(app, "Pets on the bed")
        XCTAssertEqual(saved().first?["name"] as? String, "Biscuit")
        XCTAssertEqual(saved().first?["weight_kg"] as? Double, 4.5)

        tap(app, "pet-edit-0")
        reads(app, "pet-form-title", "Edit Biscuit")
        tap(app, "Most nights")
        tap(app, "pet-save")
        reads(app, "pet-about-0", "Cat · 4.5 kg · Either side · Most nights")
        XCTAssertEqual(saved().count, 1)
        XCTAssertEqual(saved().first?["sleeps_on_bed"] as? String, "yes")

        tap(app, "pet-add")
        type(app, "pet-name", "Rex\n")
        type(app, "pet-weight", "30")
        tap(app, "pet-save")
        reads(app, "pet-about-1", "Dog · 30 kg · Either side · Sometimes")
        tap(app, "pet-remove-1")
        shot("120-remove-a-pet", app)
        tap(app, "pet-remove-yes-1")
        XCTAssertTrue(el(app, "pet-about-1").waitForNonExistence(timeout: 15))
        XCTAssertEqual(saved().compactMap { $0["name"] as? String }, ["Biscuit"])
    }

    /// Steps done before are not asked again; "Skip setup" ends it with everything as it was.
    func testStepsDoneBeforeAndSkipping() {
        welcomeAgain(["persona", "you", "bedlayout", "staysover", "style"])
        let app = freshApp()
        welcome(app)
        next(app)
        onStep(app, "When do you usually sleep?", "Step 1 of 3: Bedtime")
        app.buttons["welcome-skip-all"].tap()
        onStep(app, "Ready to explore", "Done: Ready to explore")
        reads(app, "welcome-lead", "Using the usual settings for now. Set your side and bedtime any time in Settings.")
        XCTAssertTrue(el(app, "summary-style").exists)
        XCTAssertFalse(app.buttons["change-style"].exists)                 // done before: in Settings
        XCTAssertTrue(app.buttons["change-times"].exists)
        shot("125-skipped", app)
        app.buttons["welcome-back"].tap()
        onStep(app, "Any pets on the bed?")
        app.buttons["welcome-skip-all"].tap()
        onStep(app, "Ready to explore")
        next(app)
        onTonight(app)
        XCTAssertEqual(settings()["welcomed"] as? Bool, true)
        XCTAssertEqual(settings()["setup_steps"] as? [String], ["persona", "you", "bedlayout", "staysover", "style"])
        XCTAssertEqual(person()["persona"] as? String, "tide")

        // "Run first-time setup again" in Settings, or on another phone: it is there at once
        welcomeAgain()
        onStep(app, "Hi there")
        app.buttons["welcome-skip-all"].tap()
        next(app)
        onTonight(app)
        // and once done, not when the app opens again
        app.terminate()
        let again = XCUIApplication()
        again.launch()
        onTonight(again)
    }

    /// The server says no: in words, on the same screen, and nothing is kept as if it had been saved.
    func testATimeTheServerRefuses() {
        guard var weeknights = (person()["rhythms"] as? [Object])?.first(where: { $0["id"] as? String == "weeknights" }),
              var times = weeknights["schedule"] as? Object else { return XCTFail("no rhythm") }
        times["wake"] = "04:00"
        weeknights["schedule"] = times
        Bed.put("/api/people/p1/rhythms/weeknights", weeknights)
        welcomeAgain(["persona", "you", "bedlayout", "style"])
        let app = freshApp()
        welcome(app)
        next(app)
        reads(app, "times-work-wake", "Wake up, 4:00 AM")
        for time in ["3:45", "3:30", "3:15"] {                             // Late night starts at 3:00, the warm wake 30 min before
            tap(app, "times-work-wake-earlier")
            reads(app, "times-work-wake", "Wake up, \(time) AM")
        }
        next(app)
        let error = el(app, "welcome-error")
        XCTAssertTrue(error.waitForExistence(timeout: 20))
        XCTAssertTrue(error.label.hasPrefix("Couldn't save that: "), error.label)
        XCTAssertTrue(error.label.hasSuffix(". You can skip it and change it later in Settings."), error.label)
        onStep(app, "When do you usually sleep?")
        shot("126-refused", app)
        XCTAssertEqual(rhythm("work")["wake"] as? String, "04:00")

        // a time it takes
        tap(app, "times-work-wake-later")
        tap(app, "times-work-wake-later")
        reads(app, "times-work-wake", "Wake up, 3:45 AM")
        next(app)
        onStep(app, "Should it fine\u{2011}tune your nights?")
        XCTAssertEqual(rhythm("work")["wake"] as? String, "03:45")
    }

    private static let steps: [(name: String, title: String)] = [
        ("persona", "How do you usually sleep?"), ("you", "Your name and your side"), ("bed", "How is this bed used?"),
        ("staying-over", "When someone stays over"), ("style", "How much do you want to see?"), ("bedtime", "When do you usually sleep?"),
        ("autopilot", "Should it fine\u{2011}tune your nights?"), ("notifications", "What should it tell you?"),
        ("wearable", "Do you wear a watch or ring to bed?"), ("pets", "Any pets on the bed?"),
    ]

    /// Every screen once, with what is already picked; the one person of a whole bed, so that all of them are there.
    private func lookAtAll(_ app: XCUIApplication, _ number: Int, lower: Bool = false) {
        Bed.put("/api/layout", ["usual": "whole", "sleeper": "p1"])
        typeServer(app, TestServer.address)
        XCTAssertTrue(app.buttons["who-p1"].waitForExistence(timeout: 25))
        shot("\(number)-a-whose-phone", app)
        tap(app, "who-p1")
        onStep(app, "Hi there")
        shot("\(number)-b-hi", app)
        next(app)
        for (k, step) in Self.steps.enumerated() {
            onStep(app, step.title)
            if step.name == "pets" { XCTAssertTrue(el(app, "pet-add").waitForExistence(timeout: 15)) }
            Thread.sleep(forTimeInterval: 0.7)                             // it slides in
            let letter = Character(UnicodeScalar(UInt8(99 + k)))
            shot("\(number)-\(letter)-\(step.name)", app)
            if lower {
                drag(app, by: -0.45)
                shot("\(number)-\(letter)-\(step.name)-lower", app)
            }
            next(app)
        }
        onStep(app, "You're all set")
        Thread.sleep(forTimeInterval: 1)
        shot("\(number)-m-ready", app)
        if lower { drag(app, by: -0.45); shot("\(number)-m-ready-lower", app) }
        next(app)
        onTonight(app)
    }

    /// Diagnosis: does a redraw under the finger drop a tap?
    func testZTaps() {
        continueAfterFailure = true
        welcome(freshApp())
        XCUIApplication().terminate()
        let app = XCUIApplication()
        app.launchArguments += ["-et-redraw", "YES"]
        app.launch()
        onStep(app, "Hi there")
        let title = el(app, "welcome-title")
        var lost: [String] = []
        for n in 1...40 {
            for (id, to) in [("welcome-next", "How do you usually sleep?"), ("welcome-back", "Hi there")] {
                Thread.sleep(forTimeInterval: .random(in: 0...0.4))
                app.buttons[id].tap()
                let there = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", to), object: title)
                if XCTWaiter().wait(for: [there], timeout: 5) != .completed {
                    lost.append("\(n) \(id)")
                    shot("zz-lost-\(n)-\(id)", app)
                    app.buttons[id].tap()
                    waitFor(title, "label == '\(to)'")
                }
            }
        }
        XCTFail("LOST \(lost.count) of 80: \(lost)")
    }

    func testInTheDark() {
        welcomeAgain(more: ["appearance": "dark"])
        lookAtAll(freshApp(), 130)
    }

    func testVeryLargeText() throws {
        lookAtAll(try launch(dark: false), 140, lower: true)
    }

    // MARK: Before anybody is signed in

    /// The phone's own dark mode, with the switch a simulator has under Settings, Developer. (XCUIDevice's `appearance`
    /// changes nothing on the simulators of iOS 26: Apple's own apps stay light too.)
    private func phone(dark: Bool) throws {
        if Self.phoneIsDark == dark { return }
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let row = settings.staticTexts["Developer"]
        for _ in 0..<8 where !(row.exists && row.isHittable) { settings.swipeUp() }
        guard row.exists, row.isHittable else {
            shot("189-no-developer-row", settings)
            throw XCTSkip("this simulator has no dark mode switch")
        }
        settle(row)
        row.tap()
        let look = settings.switches["Dark Appearance"]
        guard look.waitForExistence(timeout: 15) else {
            shot("189-no-dark-switch", settings)
            throw XCTSkip("this simulator has no dark mode switch")
        }
        settle(look)
        let there = NSPredicate(format: "value == %@", dark ? "1" : "0")
        func flipped() -> Bool { XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: there, object: look)], timeout: 5) == .completed }
        if !there.evaluate(with: look) {
            let knob = look.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
            knob.tap()
            if !flipped() {                                              // the page just slid in, and the tap was lost
                shot("189-lost-tap-dark-switch", settings)
                knob.tap()
            }
        }
        XCTAssertTrue(flipped(), "the phone is \(dark ? "dark" : "light")")
        Self.phoneIsDark = dark
        settings.terminate()
    }

    /// A new phone set to dark, or else to very large text.
    private func launch(dark: Bool) throws -> XCUIApplication {
        try phone(dark: dark)
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset"]
        if !dark { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"] }
        app.launch()
        return app
    }

    /// The ground near the top left corner is dark, or light, within a few seconds.
    private func looks(dark: Bool, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        var red = -1
        for _ in 0..<20 {
            red = -1
            if let whole = app.screenshot().image.cgImage,
               let point = whole.cropping(to: CGRect(x: 12, y: whole.height / 6, width: 1, height: 1)) {
                var bytes = [UInt8](repeating: 0, count: 4)
                bytes.withUnsafeMutableBytes { room in
                    let paper = CGContext(data: room.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                    paper?.draw(point, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                }
                red = Int(bytes[0])
            }
            if red >= 0, (red < 100) == dark { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTFail("the screen is not \(dark ? "dark" : "light"): red \(red)", file: file, line: line)
    }

    /// The first request of a simulator that just started can get lost: Continue once more, then.
    private func opens(_ app: XCUIApplication, _ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        if !element.waitForExistence(timeout: 25), app.buttons["server-continue"].exists { tap(app, "server-continue") }
        XCTAssertTrue(element.waitForExistence(timeout: 40), "the server's own first screen", file: file, line: line)
    }

    /// Before anybody's settings are known the phone decides, also when it changes while the app is open.
    func testTheAppFollowsThePhonesLook() throws {
        try phone(dark: false)
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset"]
        app.launch()
        looks(dark: false, app)
        try phone(dark: true)
        app.activate()
        looks(dark: true, app)
        shot("165-followed-to-dark", app)
        try phone(dark: false)
        app.activate()
        looks(dark: false, app)
    }

    func testSigningInInTheDarkAndVeryLarge() throws {
        try XCTSkipIf(TestServer.password.isEmpty, "no sign-in server in this run")
        for dark in [true, false] {
            guard let app = try? launch(dark: dark) else { continue }        // no dark mode here: the rest still counts
            let number = dark ? 160 : 170
            looks(dark: dark, app)
            shot("\(number)-a-first-screen", app)
            typeServer(app, TestServer.signInAddress)
            opens(app, app.textFields["username"])
            Thread.sleep(forTimeInterval: 1.2)
            shot("\(number)-b-sign-in", app)
            tap(app, "forgot-password")
            reads(app, "forgot-title", "Reset your password")
            shot("\(number)-c-forgot", app)
            tap(app, "auth-back")
            tap(app, "open-join")
            reads(app, "join-title", "Join with an invite")
            XCTAssertFalse(app.buttons["join-check"].isEnabled)
            shot("\(number)-d-join", app)
            type(app, "join-code", "not-a-real-invite\n")
            refuses(app, "This invite link has expired or was already used. Ask for a new one.")
            shot("\(number)-e-used-invite", app)
            tap(app, "join-retry")
            tap(app, "auth-back")
            XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 10))
            app.terminate()
        }
    }

    // MARK: A new server

    /// Ask the new server something the app has no screen for (making an invite is Studio's), as its owner.
    private func ask(_ path: String, _ body: Object? = nil, token: String = "") throws -> Any? {
        var r = URLRequest(url: try XCTUnwrap(URL(string: "http://\(TestServer.newAddress)\(path)")))
        r.timeoutInterval = 60
        r.setValue("1", forHTTPHeaderField: "X-Embertide")
        r.setValue("app", forHTTPHeaderField: "X-Embertide-Client")
        if !token.isEmpty { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let done = expectation(description: path)
        var answer: Any?
        var status = 0
        let session = URLSession(configuration: .ephemeral)
        session.dataTask(with: r) { data, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            answer = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 70)
        XCTAssertEqual(status, 200, path)
        return answer
    }

    private func signOut(_ app: XCUIApplication) {
        app.tabBars.buttons["Settings"].tap()
        let out = app.buttons["sign-out"]
        XCTAssertTrue(out.waitForExistence(timeout: 15))
        for _ in 0..<12 where !out.isHittable { app.swipeUp() }
        out.tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 20))
    }

    /// The error, once it reads like this.
    private func refuses(_ app: XCUIApplication, _ start: String, file: StaticString = #filePath, line: UInt = #line) {
        let error = el(app, "form-error")
        XCTAssertTrue(error.waitForExistence(timeout: 20), "an error", file: file, line: line)
        waitFor(error, "label BEGINSWITH \"\(start)\"", file: file, line: line)
    }

    /// One after the other, since a server can be set up only once.
    func testANewServerAForgottenPasswordAndAnInvite() throws {
        try XCTSkipIf(TestServer.setupCode.isEmpty, "no new server in this run")
        let first = "first-\(UUID().uuidString.prefix(8))", second = "second-\(UUID().uuidString.prefix(8))"

        for dark in [true, false] {
            guard let look = try? launch(dark: dark) else { continue }
            let number = dark ? 158 : 159
            typeServer(look, TestServer.newAddress)
            opens(look, look.buttons["setup-start"])
            Thread.sleep(forTimeInterval: 1.2)
            shot("\(number)-a-new-server", look)
            tap(look, "setup-start")
            reads(look, "setup-title", "Make your account")
            shot("\(number)-b-owner-account", look)
            drag(look, by: -0.45)
            shot("\(number)-c-owner-account-lower", look)
            look.terminate()
        }

        // setting it up
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset"]
        app.launchEnvironment["TZ"] = "America/New_York"                    // the server has none and takes the phone's
        app.launch()
        typeServer(app, TestServer.newAddress)
        XCTAssertTrue(app.buttons["setup-start"].waitForExistence(timeout: 25))
        shot("150-new-server", app)
        app.buttons["setup-start"].tap()
        reads(app, "setup-title", "Make your account")
        XCTAssertFalse(app.buttons["setup-submit"].isEnabled)
        shot("151-owner-account", app)
        type(app, "setup-code", "ABCD-EFGH-JKLM")
        type(app, "setup-username", "owner")
        type(app, "setup-password", first)
        type(app, "setup-password-again", second + "\n")
        refuses(app, "The two passwords don't match.")
        type(app, "setup-password-again", first + "\n", clear: 24)
        refuses(app, "That setup code isn't right. It is in the server log.")
        reads(app, "setup-tz-note", "Times will use America/New York, this device's time zone.")
        reveal(app, "setup-submit")
        shot("152-wrong-setup-code", app)
        type(app, "setup-code", TestServer.setupCode, clear: 20)
        tap(app, "setup-submit")
        onStep(app, "Hi there")
        app.buttons["welcome-skip-all"].tap()
        onStep(app, "Ready to explore")
        next(app)
        onTonight(app)
        signOut(app)

        // the password is forgotten
        type(app, "username", "owner")
        tap(app, "forgot-password")
        reads(app, "forgot-title", "Reset your password")
        XCTAssertEqual(app.textFields["forgot-username"].value as? String, "owner")      // what was typed is carried over
        shot("153-forgot", app)
        tap(app, "forgot-request")
        XCTAssertTrue(app.textFields["forgot-code"].waitForExistence(timeout: 20))
        XCTAssertTrue(el(app, "forgot-log-hint").label.contains("docker compose logs embertide"))
        shot("154-reset-code", app)
        type(app, "forgot-code", "ABCD-EFGH-JKLM")
        type(app, "forgot-password", second)
        type(app, "forgot-password-again", second + "\n")
        XCTAssertTrue(el(app, "form-error").waitForExistence(timeout: 20))
        tap(app, "forgot-resend")
        reads(app, "forgot-resent", "A new code is in the server log now.")
        let log = try String(contentsOfFile: TestServer.newLog, encoding: .utf8)
        let code = try XCTUnwrap(log.components(separatedBy: "Password reset code for owner: ").dropFirst().last?.prefix { !$0.isWhitespace })
        type(app, "forgot-code", String(code), clear: 20)
        tap(app, "forgot-confirm")
        onTonight(app)
        signOut(app)

        // the other sleeper joins from the link the owner sent
        let login = try ask("/api/auth/login", ["username": "owner", "password": second]) as? Object
        let token = try XCTUnwrap(login?["token"] as? String)
        let made = try ask("/api/auth/invites", ["person": "p2", "role": "sleeper"], token: token) as? Object
        let invite = try XCTUnwrap(made?["path"] as? String)
        tap(app, "open-join")
        reads(app, "join-title", "Join with an invite")
        type(app, "join-code", "not-a-real-invite\n")
        refuses(app, "This invite link has expired or was already used. Ask for a new one.")
        shot("155-used-invite", app)
        app.terminate()
        let phone = freshApp()
        typeServer(phone, "http://\(TestServer.newAddress)\(invite)")
        reads(phone, "join-invite-copy", "You're invited as Right. Your side, your rhythm, your settings.")
        shot("156-invited", phone)
        type(phone, "join-username", "owner")
        type(phone, "join-password", first)
        type(phone, "join-password-again", first + "\n")
        refuses(phone, "That username is taken.")
        type(phone, "join-username", "guest", clear: 8)
        tap(phone, "join-submit")

        // their own welcome: nothing about the household, which is the owner's
        onStep(phone, "Hi there")
        next(phone)
        onStep(phone, "How do you usually sleep?", "Step 1 of 6: Warm or cool")
        XCTAssertTrue(phone.buttons["persona-ember"].isSelected)
        next(phone)
        onStep(phone, "Your name and your side")
        XCTAssertTrue(phone.buttons["bed-side-right"].isSelected)
        next(phone)
        onStep(phone, "How much do you want to see?", "Step 3 of 6: App style")
        phone.buttons["welcome-skip-all"].tap()
        onStep(phone, "Ready to explore")
        XCTAssertFalse(el(phone, "summary-pets").exists)
        next(phone)
        onTonight(phone)
        signOut(phone)

        // a link from the owner for a new password
        let users = try ask("/api/auth/users", token: token) as? [Object]
        let guest = try XCTUnwrap(users?.first { $0["username"] as? String == "guest" }?["id"] as? String)
        let link = try ask("/api/auth/users/\(guest)/reset", [:], token: token) as? Object
        let reset = try XCTUnwrap(link?["path"] as? String)
        tap(phone, "open-join")
        type(phone, "join-code", "http://\(TestServer.newAddress)\(reset)\n")
        reads(phone, "join-reset-copy", "Set a new password for guest. Every device signed in with the old one gets signed out.")
        shot("157-reset-link", phone)
        type(phone, "join-password", second)
        type(phone, "join-password-again", second + "\n")
        onTonight(phone)
    }
}
