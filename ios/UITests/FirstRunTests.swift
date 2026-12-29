import XCTest

/// From a phone that has never seen a server to Tonight, and the first things done there.
final class FirstRunTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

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

    func testConnectAndUseTonight() {
        let app = freshApp()
        connect(app)
        shot("03-tonight", app)
        XCTAssertTrue(app.staticTexts["tonight-temp"].exists)

        // a hot flash starts, counts down, and stops
        app.buttons["hot-flash"].tap()
        let state = app.staticTexts["tonight-state"]
        let started = NSPredicate(format: "label BEGINSWITH 'Hot flash'")
        expectation(for: started, evaluatedWith: state)
        waitForExpectations(timeout: 15)
        shot("04-hot-flash", app)
        app.buttons["flash-stop"].tap()
        XCTAssertTrue(app.buttons["hot-flash"].waitForExistence(timeout: 15))

        // off for tonight, and back
        app.buttons["tonight-skip"].tap()
        XCTAssertTrue(app.buttons["tonight-resume"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["tonight-temp"].label, "Off")
        shot("05-off-tonight", app)
        app.buttons["tonight-resume"].tap()
        XCTAssertTrue(app.buttons["tonight-skip"].waitForExistence(timeout: 15))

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
}
