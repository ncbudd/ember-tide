import XCTest

/// What the tests are told about the server they run against (a simulated bed started next to the simulator; see
/// .github/workflows/ios.yml). Passed in through `TEST_RUNNER_…` environment variables.
enum TestServer {
    private static func env(_ key: String) -> String? {
        let v = ProcessInfo.processInfo.environment[key]
        return (v ?? "").isEmpty ? nil : v
    }
    /// The open server (no sign-in): what most tests use.
    static var address: String { env("ET_TEST_SERVER") ?? "127.0.0.1:8790" }
    /// A second server that asks for a sign-in, with one owner account made for this run.
    static var signInAddress: String { env("ET_TEST_AUTH_SERVER") ?? "127.0.0.1:8791" }
    /// The day the servers' clocks were started on (New York), "2026-12-30": the same for the whole run, also when the
    /// run goes past midnight.
    static let day: String = env("ET_TEST_DAY") ?? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "America/New_York")
        return f.string(from: Date())
    }()
    static var username: String { env("ET_TEST_USER") ?? "" }
    static var password: String { env("ET_TEST_PASSWORD") ?? "" }
    /// A server nobody has set up yet, its one-time setup code, and the file it logs to.
    static var newAddress: String { env("ET_TEST_SETUP_SERVER") ?? "127.0.0.1:8793" }
    static var setupCode: String { env("ET_TEST_SETUP_CODE") ?? "" }
    static var newLog: String { env("ET_TEST_SETUP_LOG") ?? "" }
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

    /// From the first screen to the tabs on the open server, as the person on the left side (or `person`).
    func connect(_ app: XCUIApplication, person: String = "p1", file: StaticString = #filePath, line: UInt = #line) {
        typeServer(app, TestServer.address, file: file, line: line)
        let who = app.buttons["who-\(person)"]
        if !who.waitForExistence(timeout: 25), app.staticTexts["form-error"].exists {
            app.buttons["server-continue"].tap()     // a runner that stalls for many seconds: try again, as anyone would
        }
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone", file: file, line: line)
        who.tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 20), "Tonight", file: file, line: line)
    }

    /// The first screen: type an address and continue.
    func typeServer(_ app: XCUIApplication, _ address: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields["server-address"]
        XCTAssertTrue(field.waitForExistence(timeout: 30), "first screen", file: file, line: line)
        field.tap()
        // the first keyboard of a simulator that just started takes its time, and the tap before it is lost
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { field.tap() }
        field.typeText(address)
        app.buttons["server-continue"].tap()
    }

    /// Wait until something stays where it is. A tap on a list that is still sliding only stops the slide, and one
    /// made while a section is opening lands on whatever is passing by.
    func settle(_ element: XCUIElement) {
        var last = element.frame
        for _ in 0..<25 {
            Thread.sleep(forTimeInterval: 0.12)
            let now = element.frame
            if now == last { return }
            last = now
        }
    }

    /// After a choice in a menu: wait until the menu is gone and the page under it is back. For a moment that page is
    /// nowhere (its frames are at infinity), and only asking whether something there can be tapped would end the test.
    func menuClosed(_ item: XCUIElement, page row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(item.waitForNonExistence(timeout: 10), "the menu is gone", file: file, line: line)
        for _ in 0..<40 {
            if row.exists, case let f = row.frame, f.width > 0, f.minX.isFinite, f.minY.isFinite { return }
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTFail("the page is back after the menu", file: file, line: line)
    }

    /// Wait until an element's label satisfies a predicate format such as "label BEGINSWITH 'Hot flash'".
    func waitFor(_ element: XCUIElement, _ format: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) {
        let asked = NSPredicate(format: format)
        let e = XCTNSPredicateExpectation(predicate: asked, object: element)
        if XCTWaiter().wait(for: [e], timeout: timeout) == .completed { return }
        // XCTest looks less and less often while it waits (measured: a change was seen up to five seconds late), so look once more at the end
        XCTAssertTrue(element.exists && asked.evaluate(with: element), "waited for \(format)", file: file, line: line)
    }

    /// To one of the tabs. In a simulator that has only just started, a tap on iOS's own tab bar now and then does
    /// nothing: then once more, and never silently: it leaves a picture called "lost-tab-tap-…".
    func openTab(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let tab = app.tabBars.buttons[name]
        func there() -> Bool {
            let open = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
            return XCTWaiter().wait(for: [open], timeout: 8) == .completed
        }
        tab.tap()
        if there() { return }
        shot("lost-tab-tap-\(name.lowercased())", app)
        tab.tap()
        XCTAssertTrue(there(), "the tab \(name) opens", file: file, line: line)
    }
}

/// Talking to the test server directly, to put the simulated bed where a test needs it before looking at the app.
enum Bed {
    /// Until the server can be reached: a simulator that just started can lose its first requests for a minute or two.
    static func reachable() {
        guard let url = URL(string: "http://\(TestServer.address)/healthz") else { return }
        for _ in 0..<20 {
            var ok = false
            let done = DispatchSemaphore(value: 0)
            let session = URLSession(configuration: .ephemeral)
            session.dataTask(with: URLRequest(url: url, timeoutInterval: 10)) { _, answer, _ in
                ok = (answer as? HTTPURLResponse)?.statusCode == 200
                done.signal()
            }.resume()
            done.wait()
            session.finishTasksAndInvalidate()
            if ok { return }
            Thread.sleep(forTimeInterval: 1)
        }
    }

    /// POST to the open test server; fails the test when the server says no.
    @discardableResult
    static func post(_ path: String, _ body: [String: Any] = [:], file: StaticString = #filePath, line: UInt = #line) -> Any? {
        send("POST", path, body, file: file, line: line)
    }

    static func get(_ path: String, file: StaticString = #filePath, line: UInt = #line) -> Any? {
        send("GET", path, nil, file: file, line: line)
    }

    static func patch(_ path: String, _ body: [String: Any], file: StaticString = #filePath, line: UInt = #line) -> Any? {
        send("PATCH", path, body, file: file, line: line)
    }

    @discardableResult
    static func put(_ path: String, _ body: [String: Any], file: StaticString = #filePath, line: UInt = #line) -> Any? {
        send("PUT", path, body, file: file, line: line)
    }

    @discardableResult
    static func delete(_ path: String, file: StaticString = #filePath, line: UInt = #line) -> Any? {
        send("DELETE", path, nil, file: file, line: line)
    }

    /// The simulated bed's clock and who is in it. `time` is the server's local time, "22:20" for tonight.
    static func sim(time: String? = nil, left: Bool? = nil, right: Bool? = nil, speed: Double = 1,
                    file: StaticString = #filePath, line: UInt = #line) {
        var body: [String: Any] = ["speed": speed]
        if let time {
            body["jump_to"] = "\(TestServer.day)T\(time)"
        }
        var presence: [String: Bool] = [:]
        if let left { presence["left"] = left }
        if let right { presence["right"] = right }
        if !presence.isEmpty { body["presence"] = presence }
        post("/api/sim", body, file: file, line: line)
    }

    /// The night screen opens by itself once someone is in bed for the night ("simple_at_night", on for everybody on a
    /// new server), and most tests here look at Tonight itself at night. So before the first request of a run it is
    /// switched off for both people; SimpleTests switches it on where it looks at it, and off again.
    private static var nightScreenOff = false
    static func keepTonightAtNight() {
        guard !nightScreenOff else { return }
        nightScreenOff = true
        for person in ["p1", "p2"] {
            if ask("PATCH", "/api/people/\(person)/settings", ["simple_at_night": false]).problem != nil { nightScreenOff = false }
        }
    }

    private static func send(_ method: String, _ path: String, _ body: [String: Any]?, file: StaticString, line: UInt) -> Any? {
        keepTonightAtNight()
        let (answer, problem) = ask(method, path, body)
        if let problem { XCTFail("\(method) \(path): \(problem)", file: file, line: line) }
        return answer
    }

    private static func ask(_ method: String, _ path: String, _ body: [String: Any]?) -> (answer: Any?, problem: String?) {
        var r = URLRequest(url: URL(string: "http://\(TestServer.address)\(path)")!)
        r.httpMethod = method
        r.timeoutInterval = 60                 // a busy runner can stall for many seconds while the simulator starts
        r.setValue("1", forHTTPHeaderField: "X-Embertide")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        let done = DispatchSemaphore(value: 0)
        var answer: Any?
        var problem: String?
        // a connection of its own for every request: the server closes one that has been quiet for 5 seconds, and
        // a request sent into it at that moment is lost ("The network connection was lost")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        session.dataTask(with: r) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error { problem = error.localizedDescription }
            else if !(200..<300).contains(status) { problem = "\(status) \(String(data: data ?? Data(), encoding: .utf8) ?? "")" }
            else { answer = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } }
            done.signal()
        }.resume()
        done.wait()
        return (answer, problem)
    }
}
