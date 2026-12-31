import XCTest

/// The phone's end of signing the Apple Watch in and out (App/Core/WatchLink.swift). No watch is paired with a
/// simulator, so the app is started with a stand-in for one and shows in a small line what it told the watch last;
/// what the server knows about the watch key is asked from the server itself. What the phone decides in each case is
/// tested in EmberKit (WatchHandoffTests); what the watch does with it, in the watch's own tests (WatchUITests).
final class LinkToWatchTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        Bed.reachable()
    }

    private func said(_ app: XCUIApplication) -> XCUIElement { app.staticTexts["watch-link-said"] }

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

    private func signIn(_ app: XCUIApplication) {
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
    }

    /// Scrolls until something is on the screen, clear of the bars at the top and the bottom.
    private func reveal(_ e: XCUIElement, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.tabBars.firstMatch
        let low = (bar.exists ? bar.frame.minY : app.frame.height) - 16
        for _ in 0..<20 {
            if e.exists {
                let at = e.frame
                if at.maxY <= low && at.minY >= 100 { settle(e); return }
                drag(app, by: at.minY < 100 ? 0.3 : -0.3)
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

    /// The watch keys the server has for this account.
    private func watchKeys(_ owner: String) -> [[String: Any]] {
        WatchDoor.list("/api/auth/me/device-tokens", owner).filter { $0["scope"] as? String == "watch" }
    }

    /// Signing in on the phone hands the watch a key of its own; a key revoked on the server is made again when the app
    /// comes to the front; signing out on the phone signs the watch out.
    func testSignInIsHandedToTheWatch() throws {
        let owner = try WatchDoor.token(TestServer.username, TestServer.password)
        defer { WatchDoor.call("POST", "/api/auth/logout", [:], owner) }
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-watch-link"]
        app.launch()
        XCTAssertTrue(said(app).waitForExistence(timeout: 30))
        XCTAssertEqual(said(app).label, "nothing", "no server yet: nothing to tell the watch")

        signIn(app)
        waitFor(said(app), "label == 'hand 1 · p1 · http://\(TestServer.signInAddress) · watch key'", timeout: 30)
        var keys = watchKeys(owner)
        XCTAssertEqual(keys.count, 1, "one watch key on the server")
        XCTAssertEqual(keys.first?["name"] as? String, "Apple Watch")
        XCTAssertEqual(keys.first?["person"] as? String, "p1")
        shot("link-01-handed-to-the-watch", app)

        // nothing new while nothing changed: coming to the front again does not make another key
        let first = try XCTUnwrap(keys.first?["id"] as? String)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 4)
        XCTAssertEqual(said(app).label, "hand 1 · p1 · http://\(TestServer.signInAddress) · watch key")
        XCTAssertEqual(watchKeys(owner).first?["id"] as? String, first)

        // revoked on the server (Settings on the web, say): the next time the app comes to the front the watch gets a new one
        WatchDoor.call("DELETE", "/api/auth/me/device-tokens/\(first)", nil, owner)
        XCTAssertEqual(watchKeys(owner).count, 0)
        XCUIDevice.shared.press(.home)
        app.activate()
        waitFor(said(app), "label == 'hand 2 · p1 · http://\(TestServer.signInAddress) · watch key'", timeout: 30)
        keys = watchKeys(owner)
        XCTAssertEqual(keys.count, 1)
        XCTAssertNotEqual(keys.first?["id"] as? String, first)

        // signing out on the phone: the watch is told, and the server has dropped its key with the sign-in
        app.tabBars.buttons["Settings"].tap()
        let out = app.buttons["sign-out"]
        reveal(out, app)
        out.tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 20))
        waitFor(said(app), "label == 'sign out 3'", timeout: 30)
        XCTAssertEqual(watchKeys(owner).count, 0)
        shot("link-02-watch-signed-out", app)
    }

    /// A phone without a watch asks for no watch key.
    func testNoWatchNoKey() throws {
        let owner = try WatchDoor.token(TestServer.username, TestServer.password)
        defer { WatchDoor.call("POST", "/api/auth/logout", [:], owner) }
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-watch-link-none"]
        app.launch()
        signIn(app)
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(said(app).label, "nothing")
        XCTAssertEqual(watchKeys(owner).count, 0)
    }

    /// A server without sign-in has no accounts, so there is nothing to hand over: the watch stays signed out, as the
    /// Wear OS watch does.
    func testAServerWithoutSignIn() {
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-watch-link"]
        app.launch()
        connect(app)
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(said(app).label, "nothing")
    }
}

/// The server that asks for a sign-in, asked directly.
private enum WatchDoor {
    static func token(_ name: String, _ password: String) throws -> String {
        try XCTUnwrap((ask("POST", "/api/auth/login", ["username": name, "password": password]) as? [String: Any])?["token"] as? String, "signed in")
    }

    static func list(_ path: String, _ token: String) -> [[String: Any]] {
        ask("GET", path, nil, token) as? [[String: Any]] ?? []
    }

    static func call(_ method: String, _ path: String, _ body: [String: Any]?, _ token: String) {
        _ = ask(method, path, body, token)
    }

    private static func ask(_ method: String, _ path: String, _ body: [String: Any]? = nil, _ token: String = "") -> Any? {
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
        return answer
    }
}
