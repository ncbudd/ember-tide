import XCTest

/// Siri, Shortcuts, the widgets, the Control Center buttons and the Lock Screen card, in the simulator against the
/// server's simulated bed. The app is started with `--et-outside`, which adds a test bench (debug builds only): each
/// of its buttons runs the `perform()` of the very intent iOS would run, and shows the sentence it gives back. Every
/// test here then looks at the bed on the server. This phone is "Left" (p1); the partner is "Right" (p2).
final class ShortcutsTests: XCTestCase {
    /// The app on this simulator has already been pointed at the open test server by an earlier test here.
    private static var connected = false
    /// How many buttons this test has pressed on the bench that is open.
    private var pressed = 0
    /// Undone at the end of a test on the server that asks for a sign-in.
    private var undo: [() -> Void] = []
    /// Every answer the bench gave in this test, kept with the test's results.
    private var answers: [String] = []

    /// These can be the first tests of a run, when a simulator that just started still loses requests. The clock and
    /// who is in bed are left as they are found (the evening the run starts on, both in bed): after a jump back the
    /// bed goes on seeing someone for a while, and the tests after these need to empty it.
    override class func setUp() {
        super.setUp()
        Bed.reachable()
    }

    override func setUp() {
        super.setUp()
        warmUp()
        continueAfterFailure = false
        clean()
    }

    private static var warm = false

    /// These can be the first tests of a run, and on a simulator that has just started the first launches of the app
    /// can time out ("Failed to get background assertion") and its first requests to the server can be lost. Until
    /// the app has come up and reached the server once, what does not work is tried again and does not count
    /// against the test.
    private func warmUp() {
        guard !Self.warm else { return }
        Self.warm = true
        continueAfterFailure = true
        let lenient = XCTExpectedFailure.Options()
        lenient.isStrict = false
        XCTExpectFailure("the first launches and requests on a simulator that has just started can fail", options: lenient) {
            _ = XCUIApplication(bundleIdentifier: "com.apple.springboard").wait(for: .runningForeground, timeout: 60)
            var reached = false
            for _ in 0..<4 where !reached {
                let app = XCUIApplication()
                app.launchArguments += ["--et-reset"]
                app.launch()
                guard app.wait(for: .runningForeground, timeout: 20) else { continue }
                let field = app.textFields["server-address"]
                guard field.waitForExistence(timeout: 30) else { continue }
                field.tap()
                if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { field.tap() }
                field.typeText(TestServer.address)
                let who = app.buttons["who-p1"]
                for _ in 0..<10 where !reached {
                    app.buttons["server-continue"].tap()
                    reached = who.waitForExistence(timeout: 15)
                }
                app.terminate()
            }
        }
    }

    override func tearDown() {
        if !answers.isEmpty {
            let kept = XCTAttachment(string: answers.joined(separator: "\n"))
            kept.name = "bench-answers"
            kept.lifetime = .keepAlways
            add(kept)
            answers = []
        }
        undo.reversed().forEach { $0() }
        undo = []
        clean()
        if (testRun?.failureCount ?? 0) > 0 { Self.connected = false }     // the next one starts from the first screen
        super.tearDown()
    }

    /// Everything a test here may have left behind on the open server.
    private func clean() {
        for person in people() {
            guard let zone = person["zone"] as? String, (person["night"] as? [String: Any])?["guest"] is [String: Any] else { continue }
            Bed.post("/api/guest/\(zone)/stop")
        }
        for person in ["p1", "p2"] {
            Bed.post("/api/people/\(person)/flash/stop")
            Bed.post("/api/people/\(person)/adjust/clear")
            if night(person)["flash"] is [String: Any] {                    // a stopped flash eases back for minutes: gone at once
                Bed.post("/api/people/\(person)/tonight", ["action": "skip"])
            }
            Bed.post("/api/people/\(person)/tonight", ["action": "resume"])
        }
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "system", "units": "F", "clock": "auto"])
        _ = Bed.patch("/api/people/p2/settings", ["partner_can_adjust": false, "partner_can_flash": true])
    }

    // MARK: The bed on the server

    private func people() -> [[String: Any]] {
        (Bed.get("/api/snapshot") as? [String: Any])?["people"] as? [[String: Any]] ?? []
    }
    private func side(_ id: String) -> [String: Any] { people().first { $0["id"] as? String == id } ?? [:] }
    private func night(_ id: String) -> [String: Any] { side(id)["night"] as? [String: Any] ?? [:] }
    private func called(_ id: String) -> String { side(id)["name"] as? String ?? "" }
    private func state(_ id: String) -> String { night(id)["state"] as? String ?? "" }
    private func target(_ id: String) -> Double? { night(id)["target_c"] as? Double }
    /// The change made with Warmer and Cooler, in °C; nil when there is none.
    private func nudge(_ id: String) -> Double? { (night(id)["override"] as? [String: Any])?["delta_c"] as? Double }

    /// A flash on this side: which kind, where it was started from, and the seconds it still runs (0 once stopped).
    private func flash(_ id: String, on snapshot: [String: Any]? = nil) -> (kind: String, source: String, left: Double)? {
        let snap = snapshot ?? Bed.get("/api/snapshot") as? [String: Any] ?? [:]
        let person = (snap["people"] as? [[String: Any]])?.first { $0["id"] as? String == id }
        guard let f = (person?["night"] as? [String: Any])?["flash"] as? [String: Any] else { return nil }
        let left = (f["end"] as? Double ?? 0) - (snap["now"] as? Double ?? 0)
        return (f["kind"] as? String ?? "", f["source"] as? String ?? "", max(0, left))
    }

    /// "5 more minutes", from this person's own flash settings.
    private func moreWords(_ id: String = "p1", hot: Bool = true) -> String {
        let settings = side(id)["settings"] as? [String: Any]
        let minutes = (settings?[hot ? "hot_flash" : "cold_flash"] as? [String: Any])?["extend_min"] as? Double ?? 5
        return minutes == 1 ? "1 more minute" : "\(Int(minutes)) more minutes"
    }

    private func until(_ what: String, within: TimeInterval = 30, _ ready: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(within)
        while Date() < end {
            if ready() { return }
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTFail("the bed never got to: \(what)", file: file, line: line)
    }

    /// Both sides running tonight's rhythm, as on the evening the test server starts on (both in bed at 10:20 PM).
    /// The clock is left alone: the tests after these count on the day it shows.
    private func asleep(file: StaticString = #filePath, line: UInt = #line) {
        // the tests before these may have left the bed empty, and then the night is on hold
        let lying = (Bed.get("/api/sim") as? [String: Any])?["presence"] as? [String: Bool] ?? [:]
        if lying["left"] != true || lying["right"] != true { Bed.sim(left: true, right: true, file: file, line: line) }
        for person in ["p1", "p2"] where state(person) != "rhythm" {
            Bed.post("/api/people/\(person)/tonight", ["action": "start_now"], file: file, line: line)
        }
        until("the night running on both sides", within: 60, { ["p1", "p2"].allSatisfy { state($0) == "rhythm" && target($0) != nil } },
              file: file, line: line)
    }

    // MARK: Driving the app

    /// The app on Tonight with the bench within reach, as the person on the left of the open server.
    private func open(_ arguments: [String] = [], file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        if !Self.connected {
            let first = freshApp()
            connect(first, file: file, line: line)
            first.terminate()
            Self.connected = true
        }
        let app = XCUIApplication()
        app.launchArguments += ["--et-outside"] + arguments
        app.launch()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 30), "Tonight", file: file, line: line)
        return app
    }

    private static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func bench(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let door = app.buttons["open-bench"]
        XCTAssertTrue(door.waitForExistence(timeout: 15), "the way to the bench", file: file, line: line)
        door.tap()
        XCTAssertTrue(app.buttons["bench-status"].waitForExistence(timeout: 15), "the bench", file: file, line: line)
        pressed = 0
    }

    private func closeBench(_ app: XCUIApplication) {
        app.buttons["bench-close"].tap()
        XCTAssertTrue(app.buttons["bench-status"].waitForNonExistence(timeout: 10))
    }

    /// Whose side the Siri intents on the bench are run for: "mine", "other" or "both".
    private func whose(_ side: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons["bench-side-\(side)"]
        for _ in 0..<3 where !button.isSelected {
            button.tap()
            let end = Date().addingTimeInterval(4)
            while !button.isSelected && Date() < end { Thread.sleep(forTimeInterval: 0.1) }
        }
        XCTAssertTrue(button.isSelected, "the bench is set to \(side)", file: file, line: line)
    }

    /// Presses one button of the bench (one intent's `perform()`) and gives back the sentence it answered with.
    /// `failed` says whether the intent is expected to end as an error, which is how Siri is told it did not work.
    @discardableResult
    private func press(_ id: String, _ app: XCUIApplication, failed: Bool = false, file: StaticString = #filePath, line: UInt = #line) -> String {
        let button = app.buttons["bench-\(id)"]
        button.tap()
        pressed += 1
        // The bench counts presses and says how each one ended. Its line is read several times a second: a predicate
        // is only asked once a second, and there are more than a hundred presses.
        let kind = app.staticTexts["bench-kind"]
        let ended = ["said \(pressed)", "failed \(pressed)"]
        let start = Date()
        var again = false
        var label = kind.label
        while !ended.contains(label) && Date().timeIntervalSince(start) < 46 {
            if !again && !label.hasSuffix(" \(pressed)") && Date().timeIntervalSince(start) > 6 {
                // now and then a tap made by the test does not arrive: the count shows it, and the tap is made again
                again = true
                answers.append("\(id): the tap did not arrive, once more")
                button.tap()
            }
            Thread.sleep(forTimeInterval: 0.1)
            label = kind.label
        }
        XCTAssertTrue(ended.contains(label), "an answer to \(id) (\(label))", file: file, line: line)
        let said = app.staticTexts["bench-result"].label
        answers.append("\(id): \(label) | \(said)")
        XCTAssertEqual(label, "\(failed ? "failed" : "said") \(pressed)", "\(id) answered: \(said)", file: file, line: line)
        return said
    }

    /// Presses a button again until its answer is the one that is expected to come (the app is still writing).
    private func pressUntil(_ id: String, _ app: XCUIApplication, contains part: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        var said = ""
        for _ in 0..<12 {
            said = press(id, app, file: file, line: line)
            if said.contains(part) { return said }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTFail("\(id) never said \(part): \(said)", file: file, line: line)
        return said
    }

    /// Scrolls until something is on the screen, clear of the bars at the top and the bottom.
    private func reveal(_ e: XCUIElement, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.tabBars.firstMatch
        let low = (bar.exists ? bar.frame.minY : app.frame.height) - 16
        for _ in 0..<20 {
            if e.exists {
                let at = e.frame
                if at.maxY <= low && at.minY >= 100 { settle(e); return }
                if at.minY < 100 { drag(app, by: 0.3) } else { drag(app, by: -0.3) }
            } else {
                drag(app, by: -0.3)
            }
        }
        XCTFail("never came on screen: \(e)", file: file, line: line)
    }

    /// Moves what is on the screen by a share of its height (negative: further down the page), without a fling.
    private func drag(_ app: XCUIApplication, by share: CGFloat) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 - share / 2))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 + share / 2))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.3)
    }

    /// Nothing on the page sticks out past the sides of the screen.
    private func fits(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        // one look at the whole screen: asking for each row by itself takes a second or more a row
        guard let screen = try? app.snapshot() else { return XCTFail("the screen could not be read", file: file, line: line) }
        let wide = screen.frame.width
        var left: [XCUIElementSnapshot] = [screen]
        var checked = 0
        while let e = left.popLast() {
            left.append(contentsOf: e.children)
            let row = e.identifier.hasPrefix("siri-") || e.identifier.hasPrefix("where-") || e.identifier == "widgets-state"
            guard e.elementType == .button || row, e.frame.width > 0 else { continue }
            checked += 1
            XCTAssertTrue(e.frame.minX >= -1 && e.frame.maxX <= wide + 1, "\(e.identifier) \(e.label) \(e.frame)", file: file, line: line)
        }
        XCTAssertGreaterThan(checked, 0, "something on the screen to check", file: file, line: line)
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

    // MARK: Siri and Shortcuts

    /// Every Siri intent for one's own side: the sentence it says, and what the bed on the server does.
    func testSiriOnMySide() {
        asleep()
        let phase = night("p1")["phase_name"] as? String ?? ""
        let app = open()
        bench(app)

        let status = press("status", app)
        XCTAssertTrue(status.hasPrefix("Your side: \(phase)"), status)       // the phase the Tonight screen names
        XCTAssertTrue(status.contains("°"), status)
        shot("out-01-status", app)

        XCTAssertEqual(press("hot", app), "Hot flash")
        var running = flash("p1")
        XCTAssertEqual(running?.kind, "hot")
        XCTAssertEqual(running?.source, "voice")
        let before = running?.left ?? 0
        XCTAssertGreaterThan(before, 60)
        XCTAssertNil(flash("p2"), "only this side")
        XCTAssertTrue(press("status", app).hasPrefix("Your side: Hot flash, "))

        XCTAssertEqual(press("extend", app), moreWords())
        XCTAssertGreaterThan(flash("p1")?.left ?? 0, before + 30)
        XCTAssertEqual(press("stop", app), "Flash stopped")
        XCTAssertEqual(flash("p1")?.left ?? 0, 0)
        XCTAssertEqual(press("extend", app), "No flash is running")

        XCTAssertEqual(press("cold", app), "Cold flash")
        running = flash("p1")
        XCTAssertEqual(running?.kind, "cold")
        XCTAssertEqual(running?.source, "voice")
        XCTAssertEqual(press("stop", app), "Flash stopped")
        shot("out-02-flash-stopped", app)

        // warmer and cooler: one step each, until the next phase
        XCTAssertNil(nudge("p1"))
        XCTAssertEqual(press("warmer", app), "A little warmer")
        XCTAssertGreaterThan(nudge("p1") ?? 0, 0.4)
        XCTAssertEqual(press("cooler", app), "A little cooler")
        XCTAssertEqual(press("cooler", app), "A little cooler")
        XCTAssertLessThan(nudge("p1") ?? 0, -0.4)
        Bed.post("/api/people/p1/adjust/clear")

        // nothing here toggles: said twice, each leaves the bed as asked
        XCTAssertEqual(press("on", app), "Your side is already on")
        XCTAssertEqual(state("p1"), "rhythm")
        XCTAssertEqual(press("pause", app), "Paused for an hour")
        XCTAssertEqual(state("p1"), "paused")
        XCTAssertTrue(press("status", app).hasPrefix("Your side: Paused until "))
        XCTAssertEqual(press("on", app), "Back on")
        XCTAssertEqual(state("p1"), "rhythm")
        XCTAssertEqual(press("off", app), "Off for tonight")
        XCTAssertEqual(state("p1"), "skipped")
        XCTAssertEqual(press("off", app), "Off for tonight")
        XCTAssertEqual(state("p1"), "skipped", "Off tonight a second time is still off")
        XCTAssertEqual(press("offnow", app), "Your side is already off")
        XCTAssertEqual(state("p1"), "skipped")
        XCTAssertEqual(press("warmer", app), "Your side is off right now")
        XCTAssertNil(nudge("p1"))
        shot("out-03-off", app)
        XCTAssertEqual(press("on", app), "Back on")
        XCTAssertEqual(state("p1"), "rhythm")
        XCTAssertEqual(press("offnow", app), "Off for tonight")              // Turn off ends the night that is running
        XCTAssertEqual(state("p1"), "skipped")
        XCTAssertEqual(press("on", app), "Back on")
        XCTAssertEqual(state("p2"), "rhythm", "the other side was never touched")
    }

    /// The other side, both, and a side lent to a guest: what a partner shares decides, as on the Tonight screen.
    func testSiriOnTheOtherSideAndBoth() {
        asleep()
        let left = called("p1"), right = called("p2")
        let app = open()
        bench(app)

        whose("other", app)
        XCTAssertTrue(press("status", app).hasPrefix("\(right)'s side: "))
        XCTAssertEqual(press("hot", app), "\(right): Hot flash")
        XCTAssertEqual(flash("p2")?.kind, "hot")
        XCTAssertEqual(flash("p2")?.source, "voice")
        XCTAssertNil(flash("p1"), "not this side")
        XCTAssertEqual(press("stop", app), "\(right): Flash stopped")
        XCTAssertEqual(flash("p2")?.left ?? 0, 0)

        // what the partner has not shared is refused, in the server's words for it
        XCTAssertEqual(press("warmer", app, failed: true), "\(right): They haven't shared control of their side.")
        XCTAssertEqual(press("off", app, failed: true), "\(right): They haven't shared control of their side.")
        XCTAssertNil(nudge("p2"))
        XCTAssertEqual(state("p2"), "rhythm")
        _ = Bed.patch("/api/people/p2/settings", ["partner_can_adjust": true, "partner_can_flash": false])
        XCTAssertEqual(press("warmer", app), "\(right): A little warmer")
        XCTAssertGreaterThan(nudge("p2") ?? 0, 0.4)
        XCTAssertEqual(press("hot", app, failed: true), "\(right): They haven't shared flashes on their side.")
        Bed.post("/api/people/p2/adjust/clear")
        _ = Bed.patch("/api/people/p2/settings", ["partner_can_adjust": false, "partner_can_flash": true])
        shot("out-10-other-side", app)

        whose("both", app)
        XCTAssertEqual(press("hot", app), "\(left): Hot flash. \(right): Hot flash")
        XCTAssertEqual(flash("p1")?.kind, "hot")
        XCTAssertEqual(flash("p2")?.kind, "hot")
        XCTAssertEqual(press("stop", app), "\(left): Flash stopped. \(right): Flash stopped")
        XCTAssertEqual(flash("p1")?.left ?? 0, 0)
        XCTAssertEqual(flash("p2")?.left ?? 0, 0)
        // one side refuses, the other is still done, and Siri hears that not all of it worked
        XCTAssertEqual(press("pause", app, failed: true), "\(left): Paused for an hour. \(right): They haven't shared control of their side.")
        XCTAssertEqual(state("p1"), "paused")
        XCTAssertEqual(state("p2"), "rhythm")
        let both = press("status", app)
        XCTAssertTrue(both.hasPrefix("Your side: Paused until "), both)
        XCTAssertTrue(both.contains(" \(right)'s side: "), both)
        shot("out-11-both", app)
        Bed.post("/api/people/p1/tonight", ["action": "resume"])

        // lent to a guest: only its temperature and on or off
        Bed.post("/api/guest/right/start")
        func guest() -> [String: Any] { night("p2")["guest"] as? [String: Any] ?? [:] }
        XCTAssertEqual(guest()["on"] as? Bool, true)
        let lent = guest()["temp_c"] as? Double ?? 0
        whose("other", app)
        XCTAssertTrue(press("status", app).hasPrefix("\(right)'s side: Lent to a guest"))
        XCTAssertEqual(press("hot", app), "\(right): This side is lent to a guest: only its temperature and on or off can be changed")
        XCTAssertNil(flash("p2"))
        XCTAssertEqual(press("warmer", app), "\(right): Guest side a little warmer")
        XCTAssertGreaterThan(guest()["temp_c"] as? Double ?? 0, lent + 0.4)
        XCTAssertEqual(press("on", app), "\(right): Guest side is already on")
        XCTAssertEqual(press("off", app), "\(right): Guest side off")
        XCTAssertEqual(guest()["on"] as? Bool, false)
        XCTAssertEqual(press("off", app), "\(right): Guest side off")
        XCTAssertEqual(guest()["on"] as? Bool, false, "off twice is still off")
        XCTAssertEqual(press("on", app), "\(right): Guest side on")
        XCTAssertEqual(guest()["on"] as? Bool, true)
        shot("out-12-guest", app)
        Bed.post("/api/guest/right/stop")
        asleep()
    }

    /// "Open Tonight" brings the app to the Tonight tab from wherever it was.
    func testOpenTonight() {
        let app = open()
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 15))
        bench(app)
        app.buttons["bench-open"].tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 15), "the Tonight screen")
        XCTAssertTrue(app.tabBars.buttons["Tonight"].isSelected)
    }

    // MARK: Widgets, Control Center, the Lock Screen card

    /// The buttons of the widgets, the Control Center controls and the Lock Screen card on a server without sign-in.
    func testWidgetAndControlButtons() {
        asleep()
        let phase = night("p1")["phase_name"] as? String ?? ""
        let app = open()
        bench(app)

        // what the widget extension can read: the server and whose phone this is, and no sign-in of any kind
        XCTAssertEqual(pressUntil("access", app, contains: "side p1"),
                       "server same · sign-in no · key no · side p1 · app sign-in kept apart")
        let keychain = press("keychain", app).components(separatedBy: " · ")
        XCTAssertEqual(keychain.count, 3)
        XCTAssertTrue(keychain[0].hasPrefix("shared group ") && keychain[0].contains(": works, kept in "), keychain[0])
        XCTAssertTrue(keychain[1].hasPrefix("own: works, kept in "), keychain[1])
        XCTAssertNotEqual(keychain[0].components(separatedBy: "kept in ").last, keychain[1].components(separatedBy: "kept in ").last,
                          "the shared item and the app's own are kept apart")
        // the build: the widget extension is inside the app, and Apple's processor accepted the intents and phrases
        let built = press("built", app)
        XCTAssertTrue(built.hasPrefix("extension app.embertide.widgets for com.apple.widgetkit-extension, same keychain group, "), built)
        XCTAssertFalse(built.contains("no intents metadata"), built)
        XCTAssertTrue(built.contains(" · app 14 actions, 10 shortcuts, "), built)      // twelve for Siri, two for the widgets
        let reads = press("widget", app)
        XCTAssertTrue(reads.hasPrefix("\(called("p1")) | "), reads)
        XCTAssertTrue(reads.contains(" | \(phase)"), reads)
        shot("out-20-widget-reads", app)

        // a widget's Hot flash, then the Lock Screen card's two buttons
        XCTAssertEqual(press("w-hot", app), "Hot flash")
        XCTAssertEqual(flash("p1")?.kind, "hot")
        XCTAssertEqual(flash("p1")?.source, "widget")
        let before = flash("p1")?.left ?? 0
        // the Lock Screen card is up, once, for this flash
        XCTAssertEqual(pressUntil("card", app, contains: "Hot flash"), "1 · \(called("p1")) · Hot flash · +5 min")
        shot("out-21-widget-flash", app)
        XCTAssertEqual(press("l-extend", app), moreWords())
        XCTAssertGreaterThan(flash("p1")?.left ?? 0, before + 30)
        XCTAssertEqual(press("l-stop", app), "Flash stopped")
        XCTAssertEqual(flash("p1")?.left ?? 0, 0)
        XCTAssertEqual(pressUntil("card", app, contains: "none"), "none", "the card is taken away with the flash")

        // Control Center
        XCTAssertEqual(press("c-hot", app), "Hot flash")
        XCTAssertEqual(flash("p1")?.source, "tile")
        XCTAssertEqual(press("l-stop", app), "Flash stopped")
        XCTAssertEqual(press("c-cold", app), "Cold flash")
        XCTAssertEqual(flash("p1")?.kind, "cold")
        XCTAssertEqual(flash("p1")?.source, "tile")
        XCTAssertEqual(press("l-stop", app), "Flash stopped")
        XCTAssertEqual(press("w-cold", app), "Cold flash")
        XCTAssertEqual(flash("p1")?.source, "widget")
        XCTAssertEqual(press("l-stop", app), "Flash stopped")

        // the medium widget's row: cooler, warmer, and a power button that is told what to do
        XCTAssertEqual(press("w-cooler", app), "A little cooler")
        XCTAssertLessThan(nudge("p1") ?? 0, -0.4)
        XCTAssertEqual(press("w-warmer", app), "A little warmer")
        XCTAssertEqual(press("w-warmer", app), "A little warmer")
        XCTAssertGreaterThan(nudge("p1") ?? 0, 0.4)
        Bed.post("/api/people/p1/adjust/clear")
        XCTAssertEqual(press("w-off", app), "Off for tonight")
        XCTAssertEqual(state("p1"), "skipped")
        XCTAssertEqual(press("w-off", app), "Off for tonight")
        XCTAssertEqual(state("p1"), "skipped", "pressed twice, still off")
        XCTAssertEqual(press("w-on", app), "Back on")
        XCTAssertEqual(state("p1"), "rhythm")
        XCTAssertEqual(press("w-on", app), "Your side is already on")
        XCTAssertEqual(state("p1"), "rhythm", "pressed twice, still on")
        XCTAssertEqual(press("w-offnow", app), "Off for tonight")
        XCTAssertEqual(press("w-offnow", app), "Your side is already off")
        XCTAssertEqual(state("p1"), "skipped")

        // the Control Center switch: off is Off tonight, on is back on, and neither undoes itself
        XCTAssertEqual(press("c-on", app), "Back on")
        XCTAssertEqual(state("p1"), "rhythm")
        XCTAssertEqual(press("c-on", app), "Your side is already on")
        XCTAssertEqual(press("c-off", app), "Off for tonight")
        XCTAssertEqual(press("c-off", app), "Off for tonight")
        XCTAssertEqual(state("p1"), "skipped")
        XCTAssertEqual(press("c-on", app), "Back on")
        XCTAssertEqual(state("p1"), "rhythm")
        XCTAssertEqual(state("p2"), "rhythm", "the other side was never touched")
        shot("out-22-controls", app)
    }

    /// With a sign-in: the widgets get a key for this person's own side and nothing else, the server refuses that key
    /// everything else, and after signing out the widgets say so and do nothing.
    func testWidgetsCarryOnlyAKeyForOneSide() throws {
        try XCTSkipIf(TestServer.password.isEmpty, "no sign-in server in this run")
        let owner = try Door.token(TestServer.username, TestServer.password)
        // nothing running on either side, before as well as after: it is midday there, so both sides are off
        func rest() {
            for person in ["p1", "p2"] {
                Door.call("POST", "/api/people/\(person)/flash/stop", [:], owner)
                Door.call("POST", "/api/people/\(person)/adjust/clear", [:], owner)
                Door.call("POST", "/api/people/\(person)/tonight", ["action": "skip"], owner)
                Door.call("POST", "/api/people/\(person)/tonight", ["action": "resume"], owner)
            }
        }
        rest()
        undo.append {
            rest()
            Door.call("POST", "/api/auth/logout", [:], owner)
        }
        func bed() -> [String: Any] { Door.call("GET", "/api/snapshot", nil, owner) }
        func night(_ id: String) -> [String: Any] {
            ((bed()["people"] as? [[String: Any]])?.first { $0["id"] as? String == id })?["night"] as? [String: Any] ?? [:]
        }
        func names() -> (left: String, right: String) {
            let all = bed()["people"] as? [[String: Any]] ?? []
            func called(_ id: String) -> String { all.first { $0["id"] as? String == id }?["name"] as? String ?? "" }
            return (called("p1"), called("p2"))
        }
        let left = names().left, right = names().right

        Self.connected = false
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-outside"]
        app.launch()
        typeServer(app, TestServer.signInAddress)
        let user = app.textFields["username"]
        XCTAssertTrue(user.waitForExistence(timeout: 20))
        user.tap()
        user.typeText(TestServer.username)
        let field = app.secureTextFields["password"]
        field.tap()
        field.typeText(TestServer.password)
        app.buttons["sign-in"].tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 25))
        noThanks()
        bench(app)

        // what is kept for the widgets: a device key for p1, never the app's sign-in
        XCTAssertEqual(pressUntil("access", app, contains: "key device"),
                       "server same · sign-in yes · key device · side p1 · app sign-in kept apart")
        let keychain = press("keychain", app).components(separatedBy: " · ")
        XCTAssertEqual(keychain.count, 3)
        XCTAssertTrue(keychain[0].contains(": works, kept in "), keychain[0])
        XCTAssertTrue(keychain[2].hasPrefix("sign-in: kept in "), keychain[2])
        XCTAssertNotEqual(keychain[0].components(separatedBy: "kept in ").last, keychain[2].components(separatedBy: "kept in ").last,
                          "the app's sign-in is not where the widget extension can read")
        XCTAssertTrue(press("widget", app).hasPrefix("\(left) | "))
        shot("out-30-key", app)

        // with that key: this person's own side
        XCTAssertEqual(press("w-hot", app), "Hot flash")
        XCTAssertEqual(flash("p1", on: bed())?.kind, "hot")
        XCTAssertEqual(flash("p1", on: bed())?.source, "widget")
        XCTAssertEqual(pressUntil("card", app, contains: "Hot flash"), "1 · \(left) · Hot flash · +5 min")
        XCTAssertEqual(press("l-extend", app), "5 more minutes")
        XCTAssertEqual(press("l-stop", app), "Flash stopped")
        XCTAssertEqual(flash("p1", on: bed())?.left ?? 0, 0)
        XCTAssertEqual(pressUntil("card", app, contains: "none"), "none")
        XCTAssertEqual(press("c-on", app), "On for an hour")                 // midday on this server: nothing is planned right now
        XCTAssertNotNil(night("p1")["target_c"] as? Double)
        XCTAssertEqual(press("c-on", app), "Your side is already on")
        XCTAssertEqual(press("c-off", app), "Turned off")
        XCTAssertNil(night("p1")["target_c"] as? Double)
        XCTAssertEqual(press("w-off", app), "Off for tonight")
        XCTAssertEqual(night("p1")["state"] as? String, "skipped")
        XCTAssertEqual(press("w-on", app), "Tonight is back on")
        XCTAssertNotEqual(night("p1")["state"] as? String, "skipped")

        // ... and nothing else: the server itself says no to the key
        XCTAssertEqual(press("key-other", app), "403: This device key can't do that. Open the app instead.")
        XCTAssertNil(flash("p2", on: bed()))
        XCTAssertEqual(press("key-settings", app), "403: This device key can't do that. Open the app instead.")
        shot("out-31-key-refused", app)

        // Siri runs in the app with the sign-in, so it still reaches the other side as far as that is shared
        whose("other", app)
        XCTAssertEqual(press("hot", app), "\(right): Hot flash")
        XCTAssertEqual(flash("p2", on: bed())?.source, "voice")
        XCTAssertEqual(press("stop", app), "\(right): Flash stopped")
        whose("mine", app)

        // signed out: the server has dropped the key, and the widgets and Siri say what to do
        closeBench(app)
        app.tabBars.buttons["Settings"].tap()
        let out = app.buttons["sign-out"]
        reveal(out, app)
        out.tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 20))
        bench(app)
        XCTAssertEqual(pressUntil("access", app, contains: "key no"),
                       "server same · sign-in yes · key no · side none · app sign-in kept apart")
        XCTAssertEqual(press("widget", app), "Open the app to sign in")
        XCTAssertEqual(press("w-hot", app, failed: true), "Open Ember & Tide and sign in first")
        XCTAssertEqual(press("c-on", app, failed: true), "Open Ember & Tide and sign in first")
        XCTAssertEqual(press("hot", app, failed: true), "Open Ember & Tide and sign in first")
        XCTAssertEqual(press("status", app, failed: true), "Open Ember & Tide and sign in first")
        XCTAssertEqual(flash("p1", on: bed())?.left ?? 0, 0, "nothing was started")
        XCTAssertNil(night("p1")["target_c"] as? Double)
        shot("out-32-signed-out", app)
    }

    /// Before the app knows a server, and before anyone said whose phone this is: every intent says what to do first.
    func testBeforeTheAppIsSetUp() {
        Self.connected = false
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-outside"]
        app.launch()
        XCTAssertTrue(app.textFields["server-address"].waitForExistence(timeout: 30))
        bench(app)
        XCTAssertEqual(pressUntil("access", app, contains: "nothing"), "nothing kept")
        XCTAssertEqual(press("status", app, failed: true), "Open Ember & Tide and connect to your server first")
        XCTAssertEqual(press("hot", app, failed: true), "Open Ember & Tide and connect to your server first")
        XCTAssertEqual(press("w-hot", app, failed: true), "Open Ember & Tide and connect to your server first")
        XCTAssertEqual(press("c-off", app, failed: true), "Open Ember & Tide and connect to your server first")
        XCTAssertEqual(press("widget", app), "Open the app to connect")
        shot("out-40-no-server", app)
        closeBench(app)

        // two people on this server, and nobody has said whose phone this is
        typeServer(app, TestServer.address)
        let who = app.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25))
        bench(app)
        XCTAssertEqual(pressUntil("access", app, contains: "server same"),
                       "server same · sign-in no · key no · side none · app sign-in kept apart")
        XCTAssertEqual(press("status", app, failed: true), "Open Ember & Tide and choose whose phone this is first")
        XCTAssertEqual(press("hot", app, failed: true), "Open Ember & Tide and choose whose phone this is first")
        XCTAssertEqual(press("w-hot", app, failed: true), "Open Ember & Tide and choose whose phone this is first")
        XCTAssertEqual(press("widget", app), "Open the app to choose your side")
        XCTAssertNil(flash("p1"))
        XCTAssertNil(flash("p2"))
        shot("out-41-no-side", app)
        closeBench(app)

        who.tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 20))
        bench(app)
        XCTAssertEqual(pressUntil("access", app, contains: "side p1"),
                       "server same · sign-in no · key no · side p1 · app sign-in kept apart")
        XCTAssertTrue(press("status", app).hasPrefix("Your side: "))
        Self.connected = true
    }

    // MARK: What it looks like

    /// Settings → Siri & Shortcuts, in light, dark and large text.
    func testThePageInSettings() {
        let left = called("p1")
        func page(_ app: XCUIApplication) {
            app.tabBars.buttons["Settings"].tap()
            let row = app.buttons["settings-shortcuts"]
            reveal(row, app)
            XCTAssertTrue(row.label.contains("Siri & Shortcuts"), row.label)
            row.tap()
            XCTAssertTrue(app.navigationBars["Siri & Shortcuts"].waitForExistence(timeout: 10))
        }
        var app = open()
        page(app)
        XCTAssertTrue(app.staticTexts["Reach your side of the bed without opening the app."].exists)
        for id in ["hot", "cold", "more", "stop", "warmer", "cooler", "off", "on", "pause", "status"] {
            XCTAssertTrue(any(app, "siri-\(id)").exists, id)
        }
        XCTAssertTrue(any(app, "siri-hot").label.contains("Hot flash in Ember & Tide"), any(app, "siri-hot").label)
        XCTAssertTrue(any(app, "siri-status").label.contains("How is my bed in Ember & Tide"))
        fits(app)
        shot("out-50-page", app)
        let ready = any(app, "widgets-state")
        reveal(ready, app)
        waitFor(ready, "label CONTAINS \"Ready. They show and change \(left)'s side.\"")
        XCTAssertTrue(any(app, "where-home").label.contains("Home Screen"))
        XCTAssertTrue(any(app, "where-lock").label.contains("Lock Screen"))
        XCTAssertTrue(any(app, "where-card").label.contains("While a flash runs"))
        fits(app)
        shot("out-51-page-end", app)
        reveal(any(app, "where-home"), app)
        shot("out-52-page-middle", app)

        // dark, as the person chose
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "dark"])
        Thread.sleep(forTimeInterval: 3)
        shot("out-53-page-dark-middle", app)
        reveal(any(app, "siri-hot"), app)
        shot("out-54-page-dark", app)
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "system"])
        app.terminate()

        // large text
        app = open(Self.largeText)
        page(app)
        fits(app)
        shot("out-55-page-large", app)
        let end = any(app, "widgets-state")
        var seen = 0
        while !(end.exists && end.frame.maxY < app.frame.height - 100) && seen < 12 {
            drag(app, by: -0.5)
            seen += 1
            fits(app)
            shot("out-56-page-large-\(seen)", app)
        }
        XCTAssertTrue(end.exists && end.label.contains("Ready."), "the end of the page in large text")
    }

    /// Every widget size, the Lock Screen card and its forms beside the camera, drawn by the views the widget
    /// extension uses at the sizes iOS gives them, with made-up readings. The pictures are what gets looked at.
    func testTheWidgetGallery() {
        var app = open()
        bench(app)
        app.buttons["bench-gallery"].tap()
        XCTAssertTrue(any(app, "gallery-top").waitForExistence(timeout: 10))

        // One look at the whole gallery (asking for each button by itself takes most of a second each): the buttons
        // a widget offers in each state, each at least 44 points high and wide.
        guard let gallery = try? app.snapshot() else { return XCTFail("the gallery could not be read") }
        func find(_ id: String, in e: XCUIElementSnapshot) -> XCUIElementSnapshot? {
            if e.identifier == id { return e }
            for child in e.children { if let found = find(id, in: child) { return found } }
            return nil
        }
        func all(_ type: XCUIElement.ElementType, in e: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
            e.children.flatMap { ($0.elementType == type ? [$0] : []) + all(type, in: $0) }
        }
        func sample(_ name: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElementSnapshot? {
            let box = find("sample-\(name)", in: gallery)
            XCTAssertNotNil(box, name, file: file, line: line)
            return box
        }
        func buttons(_ name: String, _ labels: [String], file: StaticString = #filePath, line: UInt = #line) {
            guard let box = sample(name, file: file, line: line) else { return }
            let found = all(.button, in: box)
            XCTAssertEqual(found.map { $0.label }.sorted(), labels.sorted(), "the buttons of \(name)", file: file, line: line)
            for b in found {
                XCTAssertGreaterThanOrEqual(b.frame.height, 43.5, "\(name): \(b.label)", file: file, line: line)
                XCTAssertGreaterThanOrEqual(b.frame.width, 43.5, "\(name): \(b.label)", file: file, line: line)
            }
        }
        func reads(_ name: String, _ words: String, file: StaticString = #filePath, line: UInt = #line) {
            guard let box = sample(name, file: file, line: line) else { return }
            let texts = all(.staticText, in: box).map { $0.label }
            XCTAssertTrue(texts.contains(words), "\(name): \(texts)", file: file, line: line)
        }
        buttons("small-night", ["Hot flash"])
        buttons("small-flash", ["Stop the flash"])
        buttons("medium-night", ["Cooler", "Warmer", "Off tonight", "Hot flash", "Cold flash"])
        buttons("medium-flash", ["More time for the flash", "Stop the flash"])
        buttons("medium-day", ["Cooler", "Warmer", "Turn on for an hour", "Hot flash", "Cold flash"])
        buttons("medium-other", ["Cooler", "Warmer", "Turn off", "Hot flash", "Cold flash"])
        buttons("medium-skipped", ["Cooler", "Warmer", "Back on", "Hot flash", "Cold flash"])
        let cooler = sample("medium-day").map { all(.button, in: $0) }?.first { $0.label == "Cooler" }
        XCTAssertEqual(cooler?.isEnabled, false, "nothing to make cooler on a side that is off")
        // nothing to press where pressing would do nothing or cannot be allowed
        for which in ["guest", "leak", "stale", "signin", "offline", "noside"] {
            buttons("small-\(which)", [])
            buttons("medium-\(which)", [])
        }
        reads("medium-signin", "Open the app to sign in")
        reads("medium-leak", "Possible leak: both sides turned off")
        reads("medium-stale", "Fall asleep · cooling · not updated")

        /// A picture of every screenful, from the top of the gallery to its end, or from its end back to the top.
        func walk(_ name: String, back: Bool = false) {
            let high = app.frame.height
            let mark = any(app, back ? "gallery-top" : "gallery-end")
            func there() -> Bool { back ? mark.frame.minY > 90 : mark.frame.maxY < high - 20 }
            var n = 1
            shot("\(name)-\(String(format: "%02d", n))", app)
            while !there() && n < 16 {
                drag(app, by: back ? 0.62 : -0.62)
                n += 1
                shot("\(name)-\(String(format: "%02d", n))", app)
            }
            XCTAssertTrue(there(), "the \(back ? "top" : "end") of the gallery")
        }
        walk("out-60-gallery-light")

        // dark, from the end back to the top
        let scheme = app.buttons["gallery-scheme"]
        for _ in 0..<3 where scheme.label != "Light" {
            scheme.tap()
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertEqual(scheme.label, "Light", "the gallery is in dark")
        walk("out-61-gallery-dark", back: true)
        app.terminate()

        app = open(Self.largeText)
        bench(app)
        app.buttons["bench-gallery"].tap()
        XCTAssertTrue(any(app, "gallery-top").waitForExistence(timeout: 10))
        walk("out-62-gallery-large")
    }
}

// MARK: The server that asks for a sign-in

private enum Door {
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
