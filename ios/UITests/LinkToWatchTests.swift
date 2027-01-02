import Network
import XCTest

/// The phone's end of signing the Apple Watch in and out (App/Core/WatchLink.swift). No watch is paired with a
/// simulator, so the app is started with a stand-in for one and shows in a small line what it told the watch last;
/// what the server knows about the watch key is asked from the server itself. What the phone decides in each case is
/// tested in EmberKit (WatchHandoffTests); what the watch does with it, in the watch's own tests (WatchUITests).
final class LinkToWatchTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        Bed.reachable()
        _ = Bed.get("/api/snapshot")                    // (the night screen stays closed: see Support.swift)
    }

    /// Signed in on the server as the owner, next to the app, with no watch key left from another test (a test that
    /// fails stops where it is, so tidying up comes first and not last).
    private func ownersDoor() throws -> String {
        let owner = try WatchDoor.token(TestServer.username, TestServer.password)
        for key in watchKeys(owner) { WatchDoor.call("DELETE", "/api/auth/me/device-tokens/\(key["id"] as? String ?? "")", nil, owner) }
        XCTAssertEqual(watchKeys(owner).count, 0)
        addTeardownBlock { WatchDoor.call("POST", "/api/auth/logout", [:], owner) }
        return owner
    }

    /// To the Settings tab. The question about the password may still be on its way out and take the tap.
    private func settings(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 {
            app.tabBars.buttons["Settings"].tap()
            if app.buttons["settings-you"].waitForExistence(timeout: 6) { return }
        }
        XCTFail("Settings never opened", file: file, line: line)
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

    private func signIn(_ app: XCUIApplication, at address: String = TestServer.signInAddress) {
        typeServer(app, address)
        let user = app.textFields["username"]
        if !user.waitForExistence(timeout: 20), app.staticTexts["form-error"].exists {
            app.buttons["server-continue"].tap()     // a runner that stalls for many seconds: try again, as anyone would
        }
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
    private func watchKeys(_ owner: String) -> [[String: Any]] { allKeys(owner).filter { $0["scope"] as? String == "watch" } }

    /// Those of its watches and its widgets.
    private func allKeys(_ owner: String) -> [[String: Any]] { WatchDoor.list("/api/auth/me/device-tokens", owner) }

    /// Signing in on the phone hands the watch a key of its own; a key revoked on the server is made again when the app
    /// comes to the front; signing out on the phone signs the watch out.
    func testSignInIsHandedToTheWatch() throws {
        let owner = try ownersDoor()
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
        settings(app)
        let out = app.buttons["sign-out"]
        reveal(out, app)
        out.tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 20))
        waitFor(said(app), "label == 'sign out 3'", timeout: 30)
        XCTAssertEqual(watchKeys(owner).count, 0)
        shot("link-02-watch-signed-out", app)
    }

    /// The app is opened while the phone has no connection yet, as right after unlocking it: the keys that were taken
    /// away meanwhile are made again as soon as the server answers, not only the next time the app is opened.
    func testOpenedBeforeTheConnectionIsBack() throws {
        let owner = try ownersDoor()
        let line = try Line(to: TestServer.signInAddress)
        defer { line.cut() }
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-watch-link"]
        app.launch()
        signIn(app, at: "http://127.0.0.1:\(line.port)")
        waitFor(said(app), "label BEGINSWITH 'hand 1 '", timeout: 30)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)

        line.shut()
        for key in allKeys(owner) { WatchDoor.call("DELETE", "/api/auth/me/device-tokens/\(key["id"] as? String ?? "")", nil, owner) }
        XCTAssertEqual(allKeys(owner).count, 0)
        app.activate()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 6)
        XCTAssertTrue(said(app).label.hasPrefix("hand 1 "), "no connection, no key: \(said(app).label)")

        try line.lead(to: TestServer.signInAddress)
        waitFor(said(app), "label BEGINSWITH 'hand 2 '", timeout: 45)
        XCTAssertEqual(watchKeys(owner).count, 1)
        for _ in 0..<20 where allKeys(owner).count < 2 { Thread.sleep(forTimeInterval: 1) }
        XCTAssertEqual(allKeys(owner).compactMap { $0["scope"] as? String }.sorted(), ["phone", "watch"], "the widgets have one again too")
    }

    /// The app is put on the watch later, while the phone's app is closed: the next time that is opened the watch gets
    /// its key.
    func testTheAppPutOnTheWatchLater() throws {
        let owner = try ownersDoor()
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-watch-link-later"]
        app.launch()
        signIn(app)
        Thread.sleep(forTimeInterval: 4)
        XCTAssertEqual(said(app).label, "nothing", "no watch app: no key")
        XCTAssertEqual(watchKeys(owner).count, 0)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)
        XCTAssertEqual(watchKeys(owner).count, 0, "nothing is made behind the person's back")
        app.activate()
        waitFor(said(app), "label == 'hand 1 · p1 · http://\(TestServer.signInAddress) · watch key'", timeout: 30)
        XCTAssertEqual(watchKeys(owner).count, 1)
    }

    /// The watch says that it lost what it was handed (the watch app was deleted and installed again, say): it gets the
    /// key that is there once more, and no second one is made.
    func testTheWatchLostItsKey() throws {
        let owner = try ownersDoor()
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-watch-link-lost"]
        app.launch()
        signIn(app)
        waitFor(said(app), "label == 'hand 2 · p1 · http://\(TestServer.signInAddress) · watch key'", timeout: 40)
        XCTAssertEqual(watchKeys(owner).count, 1)
    }

    /// Settings lists the watch's key. Revoked there, the watch gets no new one until the app is opened again, which is
    /// what the message says.
    func testRevokingTheWatchInSettings() throws {
        let owner = try ownersDoor()
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-watch-link"]
        app.launch()
        signIn(app)
        waitFor(said(app), "label BEGINSWITH 'hand 1 '", timeout: 30)
        settings(app)
        let account = app.buttons["settings-account"]
        reveal(account, app)
        account.tap()
        XCTAssertTrue(app.navigationBars["Account"].waitForExistence(timeout: 15))
        let devices = app.buttons["account-signed-in-devices"]
        reveal(devices, app)
        devices.tap()
        let key = try XCTUnwrap(watchKeys(owner).first?["id"] as? String)
        let revoke = app.buttons["key-revoke-\(key)"]             // the home-screen widget has a key of its own there
        XCTAssertTrue(revoke.waitForExistence(timeout: 15))
        reveal(revoke, app)
        XCTAssertTrue(app.staticTexts["Watch · from this phone"].exists)
        shot("link-03-watch-in-settings", app)
        revoke.tap()
        let message = app.staticTexts["account-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 15))
        XCTAssertEqual(message.label, "Watch key revoked. Opening the app on that phone makes a new one.")
        reveal(message, app)
        shot("link-04-watch-revoked", app)
        Thread.sleep(forTimeInterval: 4)
        XCTAssertEqual(watchKeys(owner).count, 0, "it stays revoked")
        XCTAssertTrue(said(app).label.hasPrefix("hand 1 "))
        XCUIDevice.shared.press(.home)
        app.activate()
        waitFor(said(app), "label BEGINSWITH 'hand 2 '", timeout: 30)
        XCTAssertEqual(watchKeys(owner).count, 1)
    }

    /// Signing out on the phone while the server is out of reach: nobody can tell the server, but the watch is told.
    func testSigningOutWhileTheServerIsOutOfReach() throws {
        _ = try ownersDoor()
        let line = try Line(to: TestServer.signInAddress)
        defer { line.cut() }
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-watch-link"]
        app.launch()
        signIn(app, at: "http://127.0.0.1:\(line.port)")
        waitFor(said(app), "label == 'hand 1 · p1 · http://127.0.0.1:\(line.port) · watch key'", timeout: 30)
        settings(app)
        let out = app.buttons["sign-out"]
        reveal(out, app)
        line.cut()
        // out of reach alone changes nothing for the watch
        XCUIDevice.shared.press(.home)
        app.activate()
        // after five seconds the app says so at the top, and everything under it moves down: not while the button is pressed
        waitFor(app.descendants(matching: .any)["banner"].firstMatch, "label BEGINSWITH 'Lost the connection'", timeout: 30)
        XCTAssertTrue(said(app).label.hasPrefix("hand 1 "))
        reveal(out, app)
        out.tap()
        waitFor(said(app), "label == 'sign out 2'", timeout: 45)
        shot("link-05-signed-out-out-of-reach", app)
    }

    /// The phone on another Wi-Fi, where a different Ember & Tide server has the same address: it is not told anything,
    /// and the app says what is the matter. Back home it goes on as if nothing had happened.
    func testAnotherServerAtTheSameAddressIsToldNothing() throws {
        _ = try ownersDoor()
        let line = try Line(to: TestServer.signInAddress)
        defer { line.cut() }
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-watch-link"]
        app.launch()
        signIn(app, at: "http://127.0.0.1:\(line.port)")
        waitFor(said(app), "label BEGINSWITH 'hand 1 '", timeout: 30)
        XCTAssertTrue(line.sent().contains("Bearer "), "the sign-in goes to the person's own server")
        app.terminate()

        try line.lead(to: TestServer.address)
        let away = XCUIApplication()
        away.launchArguments = ["--et-watch-link"]
        away.launch()
        let says = away.staticTexts["connecting"]
        XCTAssertTrue(says.waitForExistence(timeout: 30))
        waitFor(says, "label BEGINSWITH 'A different Ember & Tide server answers at this address.'", timeout: 30)
        XCTAssertTrue(away.buttons["change-server"].exists)
        shot("link-06-another-server", away)
        Thread.sleep(forTimeInterval: 6)                                       // it has tried again meanwhile
        let sent = line.sent()
        XCTAssertTrue(sent.contains("/healthz"), "it was asked who it is")
        XCTAssertFalse(sent.contains("Bearer ") || sent.contains("/api/"), "and told nothing else: \(sent)")

        try line.lead(to: TestServer.signInAddress)
        away.buttons["retry-now"].tap()
        XCTAssertTrue(away.staticTexts["tonight-state"].waitForExistence(timeout: 30), "still signed in")
    }

    /// The encrypted address is out of reach (the internet is down): the home address stands in, after it has proved that
    /// it knows this sign-in. Somebody in between, who knows the server's id and passes the question on from outside,
    /// gets nothing.
    func testTheHomeAddressStandsInOnceItHasProvedItself() throws {
        _ = try ownersDoor()
        let line = try Line(to: TestServer.signInAddress)
        defer { line.cut() }
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-watch-link"]
        app.launch()
        signIn(app, at: "http://127.0.0.1:\(line.port)")
        app.terminate()

        // as after "yes" to the encrypted address, which nobody answers now
        try line.lead(to: TestServer.signInAddress)
        let down = XCUIApplication()
        down.launchArguments = ["--et-watch-link", "-et.server", "https://127.0.0.1:9", "-et.lan", "http://127.0.0.1:\(line.port)"]
        down.launch()
        XCTAssertTrue(down.staticTexts["tonight-state"].waitForExistence(timeout: 40), "the home address stands in")
        for _ in 0..<20 where !line.sent().contains("GET /api/live?ticket=") { Thread.sleep(forTimeInterval: 1) }
        let sent = line.sent()
        XCTAssertTrue(sent.contains("POST /api/live/ticket") && sent.contains("GET /api/live?ticket="), "live, and not only once")
        let proof = try XCTUnwrap(sent.range(of: "POST /api/auth/proof"), "it was asked to prove itself")
        let first = try XCTUnwrap(sent.range(of: "Bearer "))
        XCTAssertLessThan(proof.lowerBound, first.lowerBound, "before it was told the sign-in")
        shot("link-07-home-address", down)
        down.terminate()

        try line.lead(to: TestServer.signInAddress, outside: true)
        down.launch()
        let says = down.staticTexts["connecting"]
        XCTAssertTrue(says.waitForExistence(timeout: 30))
        waitFor(says, "label BEGINSWITH \"Can't reach your server\"", timeout: 30)
        shot("link-08-no-proof", down)
        down.buttons["retry-now"].tap()
        Thread.sleep(forTimeInterval: 6)
        let asked = line.sent()
        XCTAssertGreaterThan(asked.components(separatedBy: "POST /api/auth/proof").count, 2, "asked again when told to")
        XCTAssertFalse(asked.contains("Bearer "), "and told nothing: \(asked)")
        XCTAssertFalse(down.staticTexts["tonight-state"].exists)

        try line.lead(to: TestServer.signInAddress)
        down.buttons["retry-now"].tap()
        XCTAssertTrue(down.staticTexts["tonight-state"].waitForExistence(timeout: 30), "at home again")
    }

    /// No server at that address: nothing to hand over.
    func testAServerThatCannotBeReached() {
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-watch-link"]
        app.launch()
        typeServer(app, "127.0.0.1:9")
        Thread.sleep(forTimeInterval: 8)
        XCTAssertEqual(said(app).label, "nothing")
    }

    /// A phone without a watch asks for no watch key.
    func testNoWatchNoKey() throws {
        let owner = try ownersDoor()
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

/// The network between the app and the server, until it is cut.
/// (Its other end can be moved, and it remembers what the app sent since then.)
private final class Line: @unchecked Sendable {
    private let queue = DispatchQueue(label: "line")
    private let listener: NWListener
    private var open: [NWConnection] = []
    private var end: (host: NWEndpoint.Host, port: NWEndpoint.Port)
    private var heard = Data()
    private var outside = false
    private var closed = false

    var port: UInt16 { listener.port?.rawValue ?? 0 }

    init(to address: String) throws {
        end = try Self.place(address)
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] app in
            guard let self else { return app.cancel() }
            guard !self.closed else {
                app.start(queue: self.queue)
                return app.cancel()
            }
            let server = NWConnection(host: self.end.host, port: self.end.port, using: .tcp)
            self.open += [app, server]
            app.start(queue: self.queue)
            server.start(queue: self.queue)
            self.pass(app, server, listen: true)
            self.pass(server, app)
        }
        listener.start(queue: queue)
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success, "the line is open")
    }

    private static func place(_ address: String) throws -> (host: NWEndpoint.Host, port: NWEndpoint.Port) {
        let parts = address.split(separator: ":")
        return (NWEndpoint.Host(String(parts[0])), try XCTUnwrap(NWEndpoint.Port(String(parts[1]))))
    }

    /// From now on somebody else is at the other end. `outside`: what goes there arrives as from outside the home, the way
    /// a tunnel or a proxy passes it on.
    func lead(to address: String, outside: Bool = false) throws {
        let place = try Self.place(address)
        queue.sync {
            end = place
            self.outside = outside
            closed = false
            for c in open { c.cancel() }
            open = []
            heard = Data()
        }
    }

    private static func fromOutside(_ data: Data) -> Data {
        guard let host = data.range(of: Data("\r\nHost: ".utf8)) else { return data }
        return data[..<host.lowerBound] + Data("\r\nX-Forwarded-For: 203.0.113.9".utf8) + data[host.lowerBound...]
    }

    func sent() -> String { queue.sync { String(decoding: heard, as: UTF8.self) } }

    /// Nothing gets through for now: every connection ends at once, until the line leads somewhere again.
    func shut() {
        queue.sync {
            closed = true
            for c in open { c.cancel() }
            open = []
        }
    }

    func cut() {
        queue.sync {
            listener.cancel()
            for c in open { c.cancel() }
            open = []
        }
    }

    private func pass(_ a: NWConnection, _ b: NWConnection, listen: Bool = false) {
        a.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            let over = done || error != nil
            if listen, let data { self.heard.append(data) }
            b.send(content: listen && self.outside ? data.map(Self.fromOutside) : data, completion: .contentProcessed { _ in
                if over { a.cancel(); b.cancel() } else { self.pass(a, b, listen: listen) }
            })
        }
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
