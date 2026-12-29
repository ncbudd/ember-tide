import XCTest

/// What the tests are told about the server they run against (a simulated bed started next to the simulator; see
/// .github/workflows/ios.yml). Passed in through `TEST_RUNNER_…` environment variables.
enum TestServer {
    static var address: String { ProcessInfo.processInfo.environment["ET_TEST_SERVER"] ?? "127.0.0.1:8790" }
    static var username: String { ProcessInfo.processInfo.environment["ET_TEST_USER"] ?? "" }
    static var password: String { ProcessInfo.processInfo.environment["ET_TEST_PASSWORD"] ?? "" }
    /// "on": the server asks for a sign-in; anything else: it is open.
    static var signIn: Bool { ProcessInfo.processInfo.environment["ET_TEST_AUTH"] == "on" }
}

extension XCTestCase {
    /// A screenshot kept with the test results, named so it sorts in the order it was taken.
    func shot(_ name: String, _ app: XCUIApplication) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// A phone that has never seen a server.
    func freshApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset"]
        app.launch()
        return app
    }

    /// From the first screen to the tabs: the server's address, a sign-in when the server asks for one, and whose
    /// phone it is when it asks that.
    func connect(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let address = app.textFields["server-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 20), "first screen", file: file, line: line)
        address.tap()
        address.typeText(TestServer.address)
        app.buttons["server-continue"].tap()
        if TestServer.signIn {
            let user = app.textFields["username"]
            XCTAssertTrue(user.waitForExistence(timeout: 20), "sign-in screen", file: file, line: line)
            user.tap()
            user.typeText(TestServer.username)
            let pass = app.secureTextFields["password"]
            pass.tap()
            pass.typeText(TestServer.password)
            app.buttons["sign-in"].tap()
        }
        let who = app.buttons["who-p1"]
        let tonight = app.staticTexts["tonight-state"]
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline, !who.exists, !tonight.exists { usleep(200_000) }
        if who.exists { who.tap() }
        XCTAssertTrue(tonight.waitForExistence(timeout: 20), "Tonight", file: file, line: line)
    }
}
