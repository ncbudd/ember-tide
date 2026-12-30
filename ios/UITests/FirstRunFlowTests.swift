import XCTest

/// First-run flows against the simulated bed: bed-orientation-aware WhoAmI, every step of Welcome (including MoveIn,
/// BedSidePicker, Bed layout, Someone staying over, Work days & times, Autopilot, Notifications, Watch or ring, Pets,
/// Summary/Change, Skip setup, and resuming partial setup_steps), plus Forgot password and Join on the sign-in server.
final class FirstRunFlowTests: XCTestCase {
    private static var originalRhythms: [[String: Any]] = []
    private static var originalWelcomed = false

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        if Self.originalRhythms.isEmpty {
            Self.originalRhythms = Bed.get("/api/people/p1/rhythms") as? [[String: Any]] ?? []
            if let snap = Bed.get("/api/snapshot") as? [String: Any],
               let people = snap["people"] as? [[String: Any]],
               let p1 = people.first(where: { $0["id"] as? String == "p1" }),
               let settings = p1["settings"] as? [String: Any],
               let w = settings["welcomed"] as? Bool {
                Self.originalWelcomed = w
            }
        }
        resetServer(welcomed: false)
    }

    override func tearDown() {
        resetServer(welcomed: Self.originalWelcomed)
        super.tearDown()
    }

    private func resetServer(welcomed: Bool) {
        Bed.sim(time: "22:20", left: true, right: true)
        Bed.put("/api/bed-orientation", ["from_foot": false])
        Bed.put("/api/layout", ["usual": "sides"])
        Bed.put("/api/pets", ["ignore": true, "pets": []])
        // Ensure p1 is left and p2 is right before resetting profile names/personas.
        if let snap = Bed.get("/api/snapshot") as? [String: Any],
           let people = snap["people"] as? [[String: Any]],
           let p1 = people.first(where: { $0["id"] as? String == "p1" }),
           p1["zone"] as? String == "right" {
            Bed.post("/api/household/swap-sides")
        }
        Bed.put("/api/people/p1/profile", ["name": "Left", "persona": "tide", "persona_temps": true])
        Bed.put("/api/people/p2/profile", ["name": "Right", "persona": "ember", "persona_temps": true])
        for r in Self.originalRhythms {
            if let id = r["id"] as? String {
                Bed.put("/api/people/p1/rhythms/\(id)", r)
            }
        }
        _ = Bed.patch("/api/people/p1/settings", [
            "units": "F",
            "clock": "auto",
            "app_mode": "full",
            "work_days": [0, 1, 2, 3, 4],
            "wearable": "",
            "welcomed": welcomed,
            "setup_steps": [],
            "appearance": "system",
            "autopilot": ["mode": "suggest", "trust_more": "wearable"],
            "notify": ["left_on": true, "away_precool": true, "empty_side": true, "morning": true],
        ])
    }

    private func person(_ id: String = "p1") -> [String: Any] {
        let people = (Bed.get("/api/snapshot") as? [String: Any])?["people"] as? [[String: Any]] ?? []
        return people.first { $0["id"] as? String == id } ?? [:]
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 12), "\(element) exists", file: file, line: line)
        let low = app.frame.maxY - 120
        for _ in 0..<10 {
            settle(element)
            if element.frame.maxY > low {
                app.swipeUp(velocity: .slow)
            } else if element.frame.minY < 80 {
                app.swipeDown(velocity: .slow)
            } else {
                return
            }
        }
    }

    private func tapButton(_ id: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let b = app.buttons[id].firstMatch
        reveal(b, in: app, file: file, line: line)
        settle(b)
        b.tap()
    }

    // MARK: Bed orientation on WhoAmI

    func testWhoAmIRespectsBedOrientation() {
        Bed.put("/api/bed-orientation", ["from_foot": false])
        let app = freshApp()
        typeServer(app, TestServer.address)
        let leftBtn = app.buttons["who-p1"]
        let rightBtn = app.buttons["who-p2"]
        XCTAssertTrue(leftBtn.waitForExistence(timeout: 25))
        XCTAssertTrue(rightBtn.waitForExistence(timeout: 10))
        // Seen from the foot of the bed with sides named as you lie: Right side (p2) sits on screen-left.
        XCTAssertLessThan(rightBtn.frame.minX, leftBtn.frame.minX)
        XCTAssertEqual(leftBtn.label, "Left side as you lie in bed, Left")
        XCTAssertEqual(rightBtn.label, "Right side as you lie in bed, Right")
        shot("f01-whoami-as-you-lie", app)
        app.terminate()

        Bed.put("/api/bed-orientation", ["from_foot": true])
        let flipped = freshApp()
        typeServer(flipped, TestServer.address)
        let p1 = flipped.buttons["who-p1"]
        let p2 = flipped.buttons["who-p2"]
        XCTAssertTrue(p1.waitForExistence(timeout: 25))
        XCTAssertTrue(p2.waitForExistence(timeout: 10))
        // Wait for GET /api/bed-orientation to update the halves.
        waitFor(p1, "label == 'Right side as you lie in bed, Left'")
        XCTAssertLessThan(p1.frame.minX, p2.frame.minX)
        XCTAssertEqual(p2.label, "Left side as you lie in bed, Right")
        shot("f02-whoami-from-foot", flipped)
    }

    // MARK: Full Welcome flow + MoveIn + Pets + Summary

    func testFullWelcomeFlowAndMoveIn() {
        let app = freshApp()
        typeServer(app, TestServer.address)
        let who = app.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25))
        settle(who)
        who.tap()

        // Step 0: Hi
        let title = app.staticTexts["welcome-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertEqual(title.label, "Hi there")
        shot("f03-welcome-hi", app)

        // Move-in sheet
        app.buttons["welcome-move-in"].tap()
        XCTAssertTrue(app.staticTexts["movein-code"].waitForExistence(timeout: 15))
        shot("f04-welcome-move-in", app)
        app.buttons["movein-close"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))

        // Step 1: Persona
        app.buttons["welcome-next"].tap()
        waitFor(title, "label == 'How do you usually sleep?'")
        tapButton("persona-ember", in: app)
        shot("f05-welcome-persona-ember", app)
        tapButton("persona-tide", in: app)
        shot("f06-welcome-persona-tide", app)
        tapButton("persona-neutral", in: app)
        shot("f07-welcome-persona-neutral", app)
        tapButton("persona-ember", in: app)
        app.buttons["welcome-next"].tap()

        // Step 2: About you
        waitFor(title, "label == 'Your name and your side'")
        XCTAssertEqual(person()["persona"] as? String, "ember")
        let nameField = app.textFields["welcome-name"]
        nameField.tap()
        nameField.typeText("Sam\n")
        tapButton("bed-side-right", in: app)
        XCTAssertTrue(app.staticTexts["welcome-swap-note"].waitForExistence(timeout: 5))
        tapButton("welcome-units-C", in: app)
        shot("f08-welcome-you", app)
        tapButton("bed-side-left", in: app)
        tapButton("welcome-units-F", in: app)
        app.buttons["welcome-next"].tap()

        // Step 3: Bed layout (owner)
        waitFor(title, "label == 'How is this bed used?'")
        XCTAssertEqual(person()["name"] as? String, "Sam")
        tapButton("layout-whole", in: app)
        shot("f09-welcome-bedlayout", app)
        app.buttons["welcome-next"].tap()

        // Step 4: Someone staying over (shown because layout == whole)
        waitFor(title, "label == 'When someone stays over'")
        tapButton("stays-own-temp", in: app)
        shot("f10-welcome-staysover", app)
        app.buttons["welcome-next"].tap()

        // Step 5: App style
        waitFor(title, "label == 'How much do you want to see?'")
        tapButton("style-full", in: app)
        shot("f11-welcome-style", app)
        app.buttons["welcome-next"].tap()

        // Step 6: Bedtime and work days
        waitFor(title, "label == 'When do you usually sleep?'")
        tapButton("workday-5", in: app)
        shot("f12-welcome-times", app)
        app.buttons["welcome-next"].tap()

        // Step 7: Autopilot
        waitFor(title, "label == 'Should it fine\u{2011}tune your nights?'")
        tapButton("ap-act", in: app)
        shot("f13-welcome-autopilot", app)
        app.buttons["welcome-next"].tap()

        // Step 8: Notifications
        waitFor(title, "label == 'What should it tell you?'")
        shot("f14-welcome-notify", app)
        app.buttons["welcome-next"].tap()

        // Optional 1: Watch or ring
        waitFor(title, "label == 'Do you wear a watch or ring to bed?'")
        shot("f15-welcome-wearable-grid", app)
        tapButton("wearable-oura", in: app)
        XCTAssertTrue(app.buttons["wearable-change"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["trust-why"].waitForExistence(timeout: 10))
        shot("f16-welcome-wearable-oura", app)
        app.buttons["welcome-next"].tap()

        // Optional 2: Pets
        waitFor(title, "label == 'Any pets on the bed?'")
        tapButton("pet-add", in: app)
        let petName = app.textFields["pet-name"]
        XCTAssertTrue(petName.waitForExistence(timeout: 10))
        petName.tap()
        petName.typeText("Milo")
        let petWeight = app.textFields["pet-weight"]
        petWeight.tap()
        petWeight.typeText("14")
        app.staticTexts["pet-form-title"].tap()
        tapButton("pet-save", in: app)
        XCTAssertTrue(app.otherElements["pet-card-0"].waitForExistence(timeout: 10) || app.buttons["pet-edit-0"].waitForExistence(timeout: 10))
        shot("f17-welcome-pets", app)
        app.buttons["welcome-next"].tap()

        // Done / Summary
        let doneTitle = app.staticTexts["welcome-done-title"]
        XCTAssertTrue(doneTitle.waitForExistence(timeout: 15))
        XCTAssertEqual(doneTitle.label, "You're all set, Sam")
        shot("f18-welcome-done", app)

        // Tap Change on App style, then Skip back to Done and Start
        tapButton("summary-change-style", in: app)
        waitFor(title, "label == 'How much do you want to see?'")
        app.buttons["welcome-skip-all"].tap()
        XCTAssertTrue(doneTitle.waitForExistence(timeout: 10))
        app.buttons["welcome-next"].tap()

        // Lands on Tonight, with welcomed == true saved on the server
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 25))
        shot("f19-after-welcome-tonight", app)
        let settings = person()["settings"] as? [String: Any]
        XCTAssertEqual(settings?["welcomed"] as? Bool, true)
        XCTAssertEqual(settings?["wearable"] as? String, "oura")
    }

    // MARK: Skip setup & partial resume

    func testPartialSetupResumeAndSkipSetup() {
        _ = Bed.patch("/api/people/p1/settings", [
            "welcomed": false,
            "setup_steps": ["persona", "you", "bedlayout", "style"],
        ])
        let app = freshApp()
        typeServer(app, TestServer.address)
        let who = app.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25))
        settle(who)
        who.tap()

        let title = app.staticTexts["welcome-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        app.buttons["welcome-next"].tap()
        // Already-done steps are skipped, landing straight on Bedtime.
        waitFor(title, "label == 'When do you usually sleep?'")
        app.buttons["welcome-skip-all"].tap()

        let doneTitle = app.staticTexts["welcome-done-title"]
        XCTAssertTrue(doneTitle.waitForExistence(timeout: 10))
        XCTAssertEqual(doneTitle.label, "Ready to explore")
        shot("f20-welcome-skipped", app)

        app.buttons["welcome-next"].tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 25))
    }

    // MARK: Forgot password & Join on sign-in server

    func testForgotPasswordAndJoinFlows() throws {
        try XCTSkipIf(TestServer.password.isEmpty, "no sign-in server in this run")
        let app = freshApp()
        typeServer(app, TestServer.signInAddress)
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 20))

        // Forgot password step 1 -> step 2 -> resend -> back
        app.buttons["forgot-password"].tap()
        XCTAssertTrue(app.staticTexts["forgot-title"].waitForExistence(timeout: 10))
        shot("f21-forgot-step1", app)
        let userField = app.textFields["forgot-username"]
        userField.tap()
        userField.typeText(TestServer.username)
        app.buttons["forgot-request"].tap()
        XCTAssertTrue(app.textFields["forgot-code"].waitForExistence(timeout: 15))
        shot("f22-forgot-step2", app)

        tapButton("forgot-resend", in: app)
        XCTAssertTrue(app.staticTexts["forgot-resent"].waitForExistence(timeout: 15))

        app.buttons["auth-back"].tap()
        XCTAssertTrue(app.buttons["forgot-request"].waitForExistence(timeout: 10))
        app.buttons["auth-back"].tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 10))

        // Join with an invite code -> invalid code error -> back to sign in
        app.buttons["open-join"].tap()
        XCTAssertTrue(app.staticTexts["join-title"].waitForExistence(timeout: 10))
        shot("f23-join-code-entry", app)
        let codeField = app.textFields["join-code"]
        codeField.tap()
        codeField.typeText("invalid-invite-code-for-test")
        app.buttons["join-check"].tap()
        let err = app.staticTexts["form-error"]
        XCTAssertTrue(err.waitForExistence(timeout: 15))
        XCTAssertEqual(err.label, "This invite link has expired or was already used. Ask for a new one.")
        shot("f24-join-expired-error", app)
        app.buttons["join-back-signin"].tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 10))
    }
}
