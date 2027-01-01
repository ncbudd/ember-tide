import XCTest

/// From a phone that has never seen a server to Tonight, and the first things done there.
final class FirstRunTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        Bed.sim(time: "22:20", left: true, right: true)
        Bed.post("/api/people/p1/flash/stop")
        Bed.post("/api/people/p1/tonight", ["action": "resume"])
    }

    func testFirstScreenRefusesWhatIsNotAServer() {
        let app = freshApp()
        let address = app.textFields["server-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 20))
        shot("01-first-screen", app)
        XCTAssertFalse(app.buttons["server-continue"].isEnabled)
        address.tap()
        address.typeText("http://sleep.example.com")
        app.buttons["server-continue"].tap()
        let error = app.staticTexts["form-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertEqual(error.label, "Use https:// for an address outside your home network, so your password is encrypted.")
        shot("02-needs-https", app)
    }

    /// What somebody without a server sees, and what Apple's reviewers use: the public demo, here one of our own.
    func testTheDemo() {
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-demo", ProcessInfo.processInfo.environment["ET_TEST_DEMO_SERVER"] ?? "127.0.0.1:8794"]
        app.launch()
        let demo = app.buttons["server-demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 30))
        demo.tap()
        let who = app.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "no sign-in: who is looking")
        shot("05-demo-who", app)
        who.tap()
        // the demo keeps the real time of day: at night its people are in bed, and the night screen comes up by itself
        let tonight = app.staticTexts["tonight-state"], leave = app.buttons["night-exit"]
        for _ in 0..<60 where !tonight.exists && !leave.exists { Thread.sleep(forTimeInterval: 0.5) }
        if leave.exists {
            shot("05-demo-night-screen", app)
            leave.tap()
        }
        XCTAssertTrue(tonight.waitForExistence(timeout: 20), "straight to Tonight")
        waitFor(app.staticTexts["banner"], "label BEGINSWITH 'Demo: '")
        shot("06-demo-tonight", app)
        for name in ["Rhythm", "Sleep", "Settings"] {
            app.tabBars.buttons[name].tap()
            Thread.sleep(forTimeInterval: 2)
            shot("07-demo-\(name.lowercased())", app)
            XCTAssertEqual(app.state, .runningForeground)
        }
        // and out of it again, to a server of one's own
        let out = app.buttons["change-server"]
        for _ in 0..<12 where !out.isHittable { app.swipeUp() }
        out.tap()
        XCTAssertTrue(app.textFields["server-address"].waitForExistence(timeout: 20))
    }

    func testConnectAndUseTonight() {
        let app = freshApp()
        connect(app)
        shot("03-tonight", app)
        XCTAssertTrue(app.staticTexts["tonight-temp"].exists)

        // a hot flash starts, counts down, and stops
        app.buttons["hot-flash"].tap()
        waitFor(app.staticTexts["tonight-state"], "label BEGINSWITH 'Hot flash'")
        shot("04-hot-flash", app)
        app.buttons["flash-stop"].tap()
        XCTAssertTrue(app.buttons["hot-flash"].waitForExistence(timeout: 15))

        // off for tonight, and back, from the "Tonight ⋯" sheet
        app.buttons["tonight-menu"].tap()
        XCTAssertTrue(app.buttons["tonight-skip"].waitForExistence(timeout: 15))
        app.buttons["tonight-skip"].tap()
        waitFor(app.staticTexts["tonight-temp"], "label == 'Off'")
        waitFor(app.staticTexts["tonight-state"], "label == 'Off tonight'")
        shot("05-off-tonight", app)
        app.buttons["tonight-menu"].tap()
        XCTAssertTrue(app.buttons["tonight-resume"].waitForExistence(timeout: 15))
        app.buttons["tonight-resume"].tap()
        waitFor(app.staticTexts["tonight-temp"], "label != 'Off'")

        // the other tabs open, and Settings knows which server this is
        app.tabBars.buttons["Rhythm"].tap()
        XCTAssertEqual(app.staticTexts["screen-title"].label, "Rhythm")
        app.tabBars.buttons["Sleep"].tap()
        XCTAssertEqual(app.staticTexts["screen-title"].label, "Sleep")
        app.tabBars.buttons["Settings"].tap()
        XCTAssertEqual(app.staticTexts["settings-server"].label, "Server: \(TestServer.address)")
        shot("06-settings", app)
    }

    func testTheAppRemembersItsServerAndPerson() {
        let app = freshApp()
        connect(app)
        app.terminate()
        let again = XCUIApplication()
        again.launch()
        XCTAssertTrue(again.staticTexts["tonight-state"].waitForExistence(timeout: 25))
        shot("07-relaunch", again)
    }

    func testSignInOnAServerThatAsksForIt() throws {
        try XCTSkipIf(TestServer.password.isEmpty, "no sign-in server in this run")
        let app = freshApp()
        typeServer(app, TestServer.signInAddress)
        let user = app.textFields["username"]
        XCTAssertTrue(user.waitForExistence(timeout: 20))
        shot("08-sign-in", app)

        // a wrong password is refused in words, and the form stays
        user.tap()
        user.typeText(TestServer.username)
        let pass = app.secureTextFields["password"]
        pass.tap()
        pass.typeText("not-the-password")
        app.buttons["sign-in"].tap()
        XCTAssertTrue(app.staticTexts["form-error"].waitForExistence(timeout: 15))
        shot("09-wrong-password", app)

        // the right one opens the app on this account's own side, without asking whose phone it is
        pass.tap()
        pass.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        pass.typeText(TestServer.password)
        app.buttons["sign-in"].tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 25))
        shot("10-signed-in", app)

        // still signed in after the app is closed and opened again
        app.terminate()
        let again = XCUIApplication()
        again.launch()
        XCTAssertTrue(again.staticTexts["tonight-state"].waitForExistence(timeout: 25))

        // signing out returns to the sign-in form
        again.tabBars.buttons["Settings"].tap()
        again.buttons["sign-out"].tap()
        XCTAssertTrue(again.textFields["username"].waitForExistence(timeout: 20))
    }
}
