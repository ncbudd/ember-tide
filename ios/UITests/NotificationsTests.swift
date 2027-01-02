import Network
import XCTest

/// Notifications from end to end: the app puts this phone on the server's list, the server encrypts a message for it and
/// gives it to the push relay (the real one, ios/scripts/push-relay.mjs), which hands it to the simulator in Apple's
/// place. There it is decrypted, and these tests read it where the person does: on the Home Screen and in Notification
/// Centre. Then they press its buttons and look at the bed.
///
/// Two things a simulator on these machines does not do. It gets no address from Apple, so the tests bring one
/// (`--et-push-token`). And it does not start the app's notification extension for a push (`testWhatASimulatorDoesItself`
/// notices when that changes), so the app, while it is in front, has the extension's own class do the work and shows
/// the result some seconds later (`--et-push-stand-in`). What the buttons send, the encryption and the wording have
/// tests of their own in EmberKit (PushTests, PushServerTests).
final class NotificationsTests: XCTestCase {
    private let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private static let token = String(repeating: "5e", count: 32)
    private var wire: PushWire?
    private var came = 0                        // pushes since the app was started

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        Bed.reachable()
        for person in ["p1", "p2"] { for d in devices(person) { remove(d["id"] as? String ?? "", person) } }
    }

    override func tearDown() {
        // no notification of a later test's bed comes to this simulator
        for person in ["p1", "p2"] { for d in devices(person) { remove(d["id"] as? String ?? "", person) } }
        wire?.stop()
        wire = nil
        super.tearDown()
    }

    // MARK: The server

    private func devices(_ person: String = "p1") -> [[String: Any]] {
        (Bed.get("/api/notify/me/push?person=\(person)") as? [String: Any])?["devices"] as? [[String: Any]] ?? []
    }

    private func remove(_ id: String, _ person: String) { Bed.post("/api/notify/me/push/remove", ["id": id, "person": person]) }

    /// The server sends a message (ios/scripts/serve.py): encrypted, through the relay, to the simulator.
    private func say(_ kind: String, _ title: String, _ body: String = "", _ actions: [[String: Any]] = [], more: [String: Any] = [:],
                     file: StaticString = #filePath, line: UInt = #line) {
        let all = ["kind": kind, "title": title, "body": body, "actions": actions].merging(more) { $1 }
        let sent = (Bed.post("/api/notify/me/push/say?person=p1", all, file: file, line: line) as? [String: Any])?["sent"] as? [Bool]
        XCTAssertEqual(sent, [true], "handed to the simulator", file: file, line: line)
    }

    private func person(_ id: String = "p1") -> [String: Any] {
        let people = (Bed.get("/api/snapshot") as? [String: Any])?["people"] as? [[String: Any]] ?? []
        return people.first { $0["id"] as? String == id } ?? [:]
    }
    private func night() -> [String: Any] { person()["night"] as? [String: Any] ?? [:] }

    private func until(_ what: String, within: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line, _ there: () -> Bool) {
        let end = Date().addingTimeInterval(within)
        while Date() < end {
            if there() { return }
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTFail("never: \(what)", file: file, line: line)
    }

    // MARK: The app

    private func launch(_ more: [String] = [], reset: Bool = true, apple: Bool = false) -> XCUIApplication {
        came = 0
        let app = XCUIApplication()
        app.launchArguments = (reset ? ["--et-reset"] : []) + (apple ? [] : ["--et-push-token", Self.token, "--et-push-stand-in", "4"]) + more
        app.launch()
        return app
    }

    private func start(_ address: String = TestServer.address, _ more: [String] = [], apple: Bool = false,
                       file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = launch(more, apple: apple)
        typeServer(app, address, file: file, line: line)
        let who = app.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone", file: file, line: line)
        who.tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 25), "Tonight", file: file, line: line)
        return app
    }

    private func reveal(_ e: XCUIElement, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.tabBars.firstMatch
        let low = (bar.exists ? bar.frame.minY : app.frame.height) - 12
        for _ in 0..<24 {
            if e.exists, case let at = e.frame, at.maxY <= low, at.minY >= 90 { settle(e); return }
            let up = e.exists && e.frame.minY < 90
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: up ? 0.78 : 0.22))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.2)
            // iOS may ask only now whether to keep the password, over everything else
            for it in [board, app] {
                let later = it.buttons["Not Now"].firstMatch
                if later.exists { later.tap(); break }
            }
        }
        XCTFail("never came on screen: \(e)", file: file, line: line)
    }

    private func settings(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 {
            app.tabBars.buttons["Settings"].tap()
            if app.buttons["settings-you"].waitForExistence(timeout: 6) { return }
        }
        XCTFail("Settings never opened", file: file, line: line)
    }

    /// Settings, "On this phone".
    private func page(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        settings(app, file: file, line: line)
        let row = app.buttons["settings-notify-device"]
        reveal(row, app, file: file, line: line)
        row.tap()
        XCTAssertTrue(app.navigationBars["On this phone"].waitForExistence(timeout: 10), "the page", file: file, line: line)
    }

    /// iOS asks once for each install; later tests find it answered.
    private func allow(or there: XCUIElement) {
        let yes = board.buttons["Allow"].firstMatch
        for _ in 0..<15 {
            if yes.exists {
                shot("push-02-ios-asks", board)
                yes.tap()
                return
            }
            if there.exists { return }
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    private func turnOn(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let on = app.buttons["push-on"]
        XCTAssertTrue(on.waitForExistence(timeout: 15), "Turn on", file: file, line: line)
        on.tap()
        allow(or: app.buttons["push-test"])
        XCTAssertTrue(app.buttons["push-test"].waitForExistence(timeout: 30), "on", file: file, line: line)
    }

    /// From nothing to a phone that gets notifications.
    private func ready(_ address: String = TestServer.address) -> XCUIApplication {
        let app = start(address)
        page(app)
        turnOn(app)
        return app
    }

    /// The push has come, and the app goes behind the Home Screen before the notification shows.
    private func tookThenHome(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        came += 1
        waitFor(app.staticTexts["toast"], "label == 'push \(came)'", timeout: 60, file: file, line: line)
        home()
    }

    private func back(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "the app again", file: file, line: line)
    }

    private func home() {
        XCUIDevice.shared.press(.home)
        _ = XCUIApplication().wait(for: .runningBackground, timeout: 10)
    }

    // MARK: The Home Screen

    /// What the board looks like to a test: kept with the results when something was not found there.
    private func keepBoard(_ name: String) {
        let a = XCTAttachment(string: board.debugDescription)
        a.name = "\(name).txt"
        a.lifetime = .keepAlways
        add(a)
        shot(name, board)
    }

    private func shown(_ words: String) -> XCUIElement {
        board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func openCentre() {
        let top = board.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0))
        top.press(forDuration: 0.05, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.85)), withVelocity: .fast, thenHoldForDuration: 0.1)
    }

    /// The notification with these words: as a banner, or else in Notification Centre.
    private func notification(_ words: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let it = shown(words)
        if it.waitForExistence(timeout: 8) { return it }
        openCentre()
        if !it.waitForExistence(timeout: 8) {
            keepBoard("push-99-not-there")
            XCTFail("no notification says \(words)", file: file, line: line)
        }
        return it
    }

    /// Long-press it, as a person does for its buttons.
    private func unfold(_ words: String, for button: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let b = board.buttons[button].firstMatch
        for _ in 0..<3 {
            notification(words, file: file, line: line).press(forDuration: 1.3)
            if b.waitForExistence(timeout: 5) { return b }
        }
        keepBoard("push-99-no-buttons")
        XCTFail("no button \(button)", file: file, line: line)
        return b
    }

    // MARK: Tests

    /// The whole way: turned on in Settings, a test, and then the real thing. The bed was switched on by hand and nobody
    /// lies in it; the server notices, and "Turn it off" is pressed without opening the app.
    func testFromTurningItOnToTheBed() throws {
        let app = start()
        settings(app)
        reveal(app.buttons["settings-notify-device"], app)
        XCTAssertTrue(app.buttons["settings-notify-device"].label.contains("Off"), app.buttons["settings-notify-device"].label)
        page(app)
        XCTAssertTrue(app.staticTexts["Alerts with buttons that work right from the notification"].exists)
        XCTAssertEqual(devices().count, 0, "nothing happens before the person asks")
        shot("push-01-off", app)
        turnOn(app)
        XCTAssertEqual(devices().map { $0["kind"] as? String }, ["apns"])
        XCTAssertEqual(devices().first?["device"] as? String, "iPhone")
        shot("push-03-on", app)

        app.buttons["push-test"].tap()
        XCTAssertTrue(shown("Notifications work").waitForExistence(timeout: 60), "shown over the open app, decrypted")
        waitFor(app.staticTexts["push-result"], "label BEGINSWITH 'It arrived.'", timeout: 60)
        shot("push-04-test-arrived", app)
        came += 1

        // the simulated radar and scale go on saying "in bed" when the clock is put back: only the bed itself is asked
        let sensors = ((Bed.get("/api/sources") as? [String: Any])?["sources"] as? [[String: Any]] ?? [])
            .filter { $0["zone"] as? String == "left" && $0["votes"] as? Bool == true && $0["enabled"] as? Bool == true }
        for s in sensors { Bed.put("/api/sources/\(s["id"] as? String ?? "")", s.merging(["enabled": false]) { $1 }) }
        addTeardownBlock { for s in sensors { Bed.put("/api/sources/\(s["id"] as? String ?? "")", s) } }
        Bed.sim(time: "18:00", left: false, right: false)
        until("nobody in bed") { (self.person()["presence"] as? [String: Any])?["present"] as? Bool == false }
        Bed.post("/api/people/p1/adjust", ["temp_c": 30, "until": "night"])
        XCTAssertNotNil(night()["target_c"] as? Double)
        Bed.sim(speed: 300)
        tookThenHome(app)
        Bed.sim(speed: 1)
        // the server says it in one of three ways each time; these words are in all of them
        let words = "on by hand and has been empty"
        _ = notification(words)
        shot("push-05-left-on", board)
        let off = unfold(words, for: "Turn it off")
        shot("push-06-left-on-buttons", board)
        off.tap()
        until("the side is off") { self.night()["target_c"] as? Double == nil }
        let events = Bed.get("/api/events?limit=10") as? [[String: Any]] ?? []
        XCTAssertEqual(events.filter { $0["kind"] as? String == "adjust_cleared" && $0["source"] as? String == "notification" }.count, 1, "once")
        XCTAssertTrue(notification("Done: Turn it off").exists)
        shot("push-07-done", board)
        XCTAssertTrue(shown("Done: Turn it off").waitForNonExistence(timeout: 20), "gone by itself")
        XCTAssertFalse(shown("New message").exists, "the neutral words never show")
    }

    /// Buttons iOS has never seen before: a pet's name is in them, so the extension has to tell iOS about them first. And
    /// an answer the server does not take is not called done.
    func testAQuestionWithAPetsNameAndARefusal() {
        let app = ready()
        say("pet_live", "Is that you in bed, or Biscuit?", "Left side, since 11:40 PM", [["label": "It's Biscuit", "act": "pet_yes", "ref": "nosuchquestion"],
                                                                                    ["label": "It's me", "act": "pet_me", "ref": "nosuchquestion"]], more: ["priority": 4])
        tookThenHome(app)
        let me = unfold("or Biscuit?", for: "It's me")
        XCTAssertTrue(board.buttons["It's Biscuit"].exists)
        shot("push-08-pet", board)
        me.tap()
        XCTAssertTrue(notification("Couldn't do that").exists)
        shot("push-09-refused", board)
    }

    func testWhereATapGoes() {
        let app = ready()
        say("maintenance", "Purification tablets are due", "Every three months.", [["label": "It's done", "act": "care_done", "ref": "tablets"]])
        tookThenHome(app)
        notification("Purification tablets are due").tap()
        XCTAssertTrue(app.navigationBars["Care"].waitForExistence(timeout: 20), "its page in Settings")
        shot("push-10-care", app)

        say("review", "Your night, reviewed", "A calm night.", [["label": "Read review", "act": "open", "ref": "/sleep#review"],
                                                              ["label": "Not now", "act": "card_later", "ref": "review-\(TestServer.day)"]])
        tookThenHome(app)
        unfold("Your night, reviewed", for: "Read review").tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        waitFor(app.tabBars.buttons["Sleep"], "isSelected == true", timeout: 20)
        shot("push-11-review", app)

        // the app is not running at all
        say("account", "An account needs signing in again", "Its sign-in has run out.", more: ["link": "/settings#units"])
        tookThenHome(app)
        app.terminate()
        notification("An account needs signing in again").tap()
        XCTAssertTrue(app.navigationBars["Units and language"].waitForExistence(timeout: 40), "its page, from nothing")
        shot("push-12-from-nothing", app)
    }

    /// A newer message of the same kind takes the place of the earlier one, and a night that is over can't be changed.
    func testAnUpdateAndANightThatIsOver() {
        let app = ready()
        let feel = [["label": "Too cold", "act": "feel_cold"], ["label": "Just right", "act": "feel_right"], ["label": "Too warm", "act": "feel_warm"]]
        say("morning", "Good morning", "First words of the day.", feel)
        tookThenHome(app)
        XCTAssertTrue(notification("First words of the day.").exists)
        back(app)
        say("morning", "Good morning", "Your night is reviewed.", feel, more: ["update": true])
        tookThenHome(app)
        XCTAssertTrue(notification("Your night is reviewed.").exists)
        XCTAssertFalse(shown("First words of the day.").exists, "one of each kind")
        shot("push-13-update", board)

        back(app)
        let over = Date().addingTimeInterval(45)
        say("empty_side", "Your side is ready and empty", "It was ready at 10.", [["label": "Off tonight", "act": "skip"]], more: ["expires_in": 45])
        tookThenHome(app)
        let skip = unfold("Your side is ready and empty", for: "Off tonight")
        XCTAssertLessThan(Date(), over, "shown with its button while the night lasts")
        Thread.sleep(until: over.addingTimeInterval(2))
        skip.tap()
        XCTAssertTrue(notification("That night is over").exists)
        XCTAssertNotEqual(night()["state"] as? String, "skipped")
        shot("push-14-night-over", board)
    }

    /// The server can't be reached when the button is pressed: that is said, and nothing is sent later on its own.
    func testAButtonOutOfReach() throws {
        let wire = try PushWire(to: TestServer.address)
        self.wire = wire
        let app = ready("127.0.0.1:\(wire.port)")
        say("left_on", "Your side is still on", "", [["label": "Turn it off", "act": "manual_off"]])
        tookThenHome(app)
        let off = unfold("Your side is still on", for: "Turn it off")
        wire.rule = { _ in .drop }
        off.tap()
        XCTAssertTrue(notification("Couldn't reach Ember & Tide").exists)
        shot("push-15-out-of-reach", board)
        wire.rule = { _ in .pass }
        Thread.sleep(forTimeInterval: 3)
        XCTAssertEqual(wire.count("POST /api/people/p1/adjust/clear"), 1, "asked once")
    }

    /// Switched off in the iPhone's Settings: the page says so and leads there; the server stops sending here. Allowed
    /// again, everything is back by itself. Turned off in the app, it stays off.
    func testBlockedInTheIPhonesSettings() {
        let app = start()
        page(app)
        turnOn(app)
        let phone = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        func flip(_ to: String) {
            let open = app.buttons["push-settings"]
            reveal(open, app)
            open.tap()
            XCTAssertTrue(phone.wait(for: .runningForeground, timeout: 20), "the iPhone's Settings")
            let allow = phone.switches["Allow Notifications"].firstMatch
            if !allow.waitForExistence(timeout: 6) {
                // a simulator opens its Settings on the first page, not on this app's: the rest of the way by hand
                shot("push-15-phones-settings-first-page", phone)
                for name in ["Apps", "Ember & Tide", "Notifications"] {
                    let row = phone.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
                    for _ in 0..<8 where !(row.waitForExistence(timeout: 1) && row.isHittable) { phone.swipeUp() }
                    if !row.exists {
                        let a = XCTAttachment(string: phone.debugDescription)
                        a.name = "push-98-settings.txt"
                        a.lifetime = .keepAlways
                        add(a)
                        shot("push-98-settings-no-\(name)", phone)
                    }
                    settle(row)
                    row.tap()
                }
            }
            XCTAssertTrue(allow.waitForExistence(timeout: 10), "this app's page there")
            shot("push-15-phones-settings-\(to)", phone)
            settle(allow)
            if allow.value as? String != to { allow.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() }
            waitFor(allow, "value == '\(to)'")
            app.activate()
        }
        flip("0")
        XCTAssertTrue(app.staticTexts["push-trouble"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["push-trouble"].label,
                       "iOS is blocking notifications from Ember & Tide. Turn them on in the iPhone's Settings → Notifications → Ember & Tide.")
        XCTAssertEqual(devices().count, 0)
        shot("push-16-blocked", app)
        flip("1")
        XCTAssertTrue(app.buttons["push-test"].waitForExistence(timeout: 20), "on again by itself")
        XCTAssertEqual(devices().count, 1)

        // and turned off here
        reveal(app.buttons["push-off"], app)
        app.buttons["push-off"].tap()
        XCTAssertTrue(app.buttons["push-on"].waitForExistence(timeout: 20))
        XCTAssertEqual(devices().count, 0)
        // that stays so when the app is started again
        let again = launch(reset: false)
        XCTAssertTrue(again.staticTexts["tonight-state"].waitForExistence(timeout: 30))
        settings(again)
        let row = again.buttons["settings-notify-device"]
        reveal(row, again)
        waitFor(row, "label CONTAINS 'Off'")
        XCTAssertEqual(devices().count, 0)
    }

    /// With accounts: signing out takes this phone off that person's list, before the sign-in is gone.
    func testSigningOut() throws {
        let owner = try signedIn()
        func list() -> Int { (ask("GET", "/api/notify/me/push", nil, owner) as? [String: Any]).flatMap { $0["devices"] as? [Any] }?.count ?? -1 }
        XCTAssertEqual(list(), 0)
        let app = launch()
        typeServer(app, TestServer.signInAddress)
        let user = app.textFields["username"]
        XCTAssertTrue(user.waitForExistence(timeout: 20))
        user.tap()
        user.typeText(TestServer.username)
        app.secureTextFields["password"].tap()
        app.secureTextFields["password"].typeText(TestServer.password)
        app.buttons["sign-in"].tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 25))
        for it in [board, app] where it.buttons["Not Now"].firstMatch.waitForExistence(timeout: 4) { it.buttons["Not Now"].firstMatch.tap(); break }
        page(app)
        turnOn(app)
        XCTAssertEqual(list(), 1)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let out = app.buttons["sign-out"]
        reveal(out, app)
        out.tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 30))
        XCTAssertEqual(list(), 0)
        _ = ask("POST", "/api/auth/logout", [:], owner)
    }

    /// Servers that can't send to an iPhone, and one that doesn't answer: a plain sentence for each, in light and dark.
    func testWhatCanBeInTheWay() throws {
        let wire = try PushWire(to: TestServer.address)
        self.wire = wire
        let here = #"{"server": null, "fcm": true"#
        wire.rule = { $0.hasPrefix("GET /api/notify/me/push") ? .answer(200, here + #", "devices": []}"#) : .pass }
        let app = start("127.0.0.1:\(wire.port)")
        page(app)
        app.buttons["push-on"].tap()
        let trouble = app.staticTexts["push-trouble"]
        allow(or: trouble)
        waitFor(trouble, "label BEGINSWITH 'This server is from before iPhones could get notifications.'", timeout: 25)
        shot("push-17-old-server", app)

        func again(_ name: String, _ words: String, _ rule: @escaping (String) -> PushWire.Way) {
            wire.rule = rule
            app.buttons["push-again"].tap()
            waitFor(trouble, "label CONTAINS \"\(words)\"", timeout: 25)
            shot(name, app)
        }
        again("push-18-no-relay", "through the Ember & Tide push relay, and this server has it turned off") {
            $0.hasPrefix("GET /api/notify/me/push") ? .answer(200, here + #", "apns": false, "devices": []}"#) : .pass
        }
        again("push-19-refused", "The app's push keys aren't valid.") {
            $0.hasPrefix("POST /api/notify/me/push") ? .answer(422, #"{"detail": "The app's push keys aren't valid."}"#) : .pass
        }
        again("push-20-out-of-reach", "Can't reach your server right now.") { $0.contains("/api/notify/me/push") ? .drop : .pass }
        wire.rule = { _ in .pass }
        _ = Bed.patch("/api/people/p1/settings", ["appearance": "dark"])
        addTeardownBlock { _ = Bed.patch("/api/people/p1/settings", ["appearance": "system"]) }
        app.buttons["push-again"].tap()
        XCTAssertTrue(app.buttons["push-test"].waitForExistence(timeout: 25))
        XCTAssertEqual(devices().count, 1)
        Thread.sleep(forTimeInterval: 1)
        shot("push-21-on-dark", app)

        // the test message does not get through: the server's reason; and the web app on the Home Screen gets them as well
        wire.rule = {
            if $0.hasPrefix("POST /api/notify/me/push/test") { return .answer(502, #"{"detail": "The push server didn't accept it (iPhone push: daily limit reached)."}"#) }
            if $0.hasPrefix("GET /api/notify/me/webpush") { return .answer(200, #"{"available": true, "devices": [{"id": "w1", "device": "iPhone", "platform": "ios"}]}"#) }
            return .pass
        }
        app.buttons["push-test"].tap()
        waitFor(app.staticTexts["push-result"], "label CONTAINS 'daily limit reached'", timeout: 25)
        let web = app.buttons["push-web-off"]
        XCTAssertTrue(web.waitForExistence(timeout: 15))
        shot("push-22-test-failed-and-web", app)
        web.tap()
        XCTAssertTrue(web.waitForNonExistence(timeout: 15))
        XCTAssertEqual(wire.count("POST /api/notify/me/push/remove"), 1)
    }

    /// The same page in very large text, in the Simple app, and the step of the welcome.
    func testLargeTextTheSimpleAppAndTheWelcome() {
        let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        let app = start(TestServer.address, large)
        page(app)
        shot("push-23-off-large", app)
        turnOn(app)
        shot("push-24-on-large", app)

        let settings = ((Bed.get("/api/household") as? [String: Any])?["people"] as? [[String: Any]])?.first { $0["id"] as? String == "p1" }?["settings"] as? [String: Any] ?? [:]
        addTeardownBlock {
            _ = Bed.patch("/api/people/p1/settings", ["app_mode": settings["app_mode"] as? String ?? "full", "welcomed": true,
                                                      "setup_steps": settings["setup_steps"] as? [String] ?? []])
        }
        _ = Bed.patch("/api/people/p1/settings", ["app_mode": "simple"])
        XCTAssertTrue(app.tabBars.buttons["Me"].waitForExistence(timeout: 20))
        let simple = launch(reset: false)
        XCTAssertTrue(simple.tabBars.buttons["Me"].waitForExistence(timeout: 30))
        simple.tabBars.buttons["Me"].tap()
        reveal(simple.buttons["push-test"], simple)
        shot("push-25-simple", simple)

        _ = Bed.patch("/api/people/p1/settings", ["app_mode": "full", "welcomed": false,
                                                  "setup_steps": ["persona", "you", "bedlayout", "staysover", "style", "times", "autopilot", "wearable", "pets"]])
        let fresh = launch()
        typeServer(fresh, TestServer.address)
        let who = fresh.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25))
        who.tap()
        let title = fresh.descendants(matching: .any)["welcome-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 30), "the welcome")
        waitFor(fresh.buttons["welcome-next"], "isEnabled == true")
        fresh.buttons["welcome-next"].tap()
        waitFor(title, "label BEGINSWITH 'What should it tell you?'")
        let ask = fresh.buttons["welcome-push"]
        reveal(ask, fresh)
        shot("push-26-welcome", fresh)
        ask.tap()
        allow(or: fresh.buttons["Notifications on ✓"])
        waitFor(ask, "label == 'Notifications on ✓'", timeout: 25)
        shot("push-27-welcome-on", fresh)
        fresh.buttons["welcome-next"].tap()
        waitFor(fresh.descendants(matching: .any)["summary-notify"], "label CONTAINS 'on · this phone'")
    }

    /// Without an address from the test: Apple's own answer for a simulator, whichever it is, ends in a clear state.
    func testWhatAppleGivesASimulator() {
        let app = start(apple: true)
        page(app)
        app.buttons["push-on"].tap()
        let on = app.buttons["push-test"], none = app.staticTexts["push-trouble"]
        allow(or: on)
        until("an answer", within: 40) { on.exists || none.exists }
        if none.exists { XCTAssertTrue(none.label.hasPrefix("Apple gave this iPhone no address for notifications."), none.label) }
        let a = XCTAttachment(string: on.exists ? "Apple gave this simulator an address: \(devices())" : none.label)
        a.name = "push-28-apple.txt"
        a.lifetime = .keepAlways
        add(a)
        shot("push-28-apple", app)
    }

    /// A push with the app behind the Home Screen, where only iOS can start the extension. On today's simulators it
    /// does not, and the neutral words stay: that is also what a phone shows that can't decrypt. Never the cipher.
    func testWhatASimulatorDoesItself() {
        _ = ready()
        home()
        say("hub", "The hub needs a look", "Water is low.")
        let neutral = shown("New message"), real = shown("The hub needs a look")
        until("either of them", within: 60) { neutral.exists || real.exists }
        shot("push-29-by-itself", board)
        let a = XCTAttachment(string: real.exists ? "iOS started the extension: \(real.label)" : "iOS did not start the extension: \(neutral.label)")
        a.name = "push-29-by-itself.txt"
        a.lifetime = .keepAlways
        add(a)
        if !real.exists { XCTAssertTrue(neutral.label.contains("Ember & Tide"), neutral.label) }
    }

    // MARK: The server with accounts

    private func signedIn() throws -> String {
        let t = try XCTUnwrap((ask("POST", "/api/auth/login", ["username": TestServer.username, "password": TestServer.password], "") as? [String: Any])?["token"] as? String)
        for d in (ask("GET", "/api/notify/me/push", nil, t) as? [String: Any])?["devices"] as? [[String: Any]] ?? [] {
            _ = ask("POST", "/api/notify/me/push/remove", ["id": d["id"] ?? ""], t)
        }
        return t
    }

    private func ask(_ method: String, _ path: String, _ body: [String: Any]?, _ token: String) -> Any? {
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
        let quiet = URLSessionConfiguration.ephemeral
        quiet.httpShouldSetCookies = false
        let session = URLSession(configuration: quiet)
        defer { session.finishTasksAndInvalidate() }
        let done = DispatchSemaphore(value: 0)
        var answer: Any?
        session.dataTask(with: r) { data, _, _ in
            answer = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            done.signal()
        }.resume()
        done.wait()
        return answer
    }
}

/// The network between the app and the test server, in the test's hands: everything goes through as it is, except what
/// the rule drops or answers itself.
private final class PushWire: @unchecked Sendable {
    enum Way { case pass, drop, answer(Int, String) }

    private let queue = DispatchQueue(label: "wire")
    private let listener: NWListener
    private let host: NWEndpoint.Host
    private let to: NWEndpoint.Port
    private var asked: [String] = []
    private var way: (String) -> Way = { _ in .pass }

    /// What to do with a request, given as "POST /api/notify/me/push".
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
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success, "the wire is up")
    }

    func stop() { listener.cancel() }
    func count(_ start: String) -> Int { queue.sync { asked.filter { $0.hasPrefix(start) }.count } }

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
            self.asked.append(what)
            switch self.way(what) {
            case .pass: self.pass(c, Data(head.utf8) + bytes[end.lowerBound...])
            case .drop: c.cancel()
            case .answer(let status, let json):
                let text = "HTTP/1.1 \(status) Answer\r\nContent-Type: application/json\r\nContent-Length: \(json.utf8.count)\r\nConnection: close\r\n\r\n\(json)"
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
