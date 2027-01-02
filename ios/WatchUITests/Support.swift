import XCTest

/// What the watch's UI tests are told about the server they run against: one with sign-in, started next to the
/// simulator with a simulated bed and one owner account made for this run (see the `watch` job in
/// .github/workflows/ios.yml). Passed in through `TEST_RUNNER_…` environment variables.
enum WatchServer {
    private static func env(_ key: String) -> String { ProcessInfo.processInfo.environment[key] ?? "" }

    static var address: String { env("ET_WATCH_TEST_SERVER").isEmpty ? "127.0.0.1:8795" : env("ET_WATCH_TEST_SERVER") }
    static var url: String { "http://\(address)" }
    static var username: String { env("ET_WATCH_TEST_USER") }
    static var password: String { env("ET_WATCH_TEST_PASSWORD") }
    /// The owner's side: the left one.
    static let me = "p1"

    /// The owner signed in "on the phone": the tests use this session to put the simulated bed where they need it.
    static let session: String = signIn()
    /// The watch key that phone would hand over: asked for the way the phone app asks (`WatchHandoff` in EmberKit).
    static let key: String = watchKey(session)

    /// A sign-in of its own (each one is another phone, as far as the server knows).
    static func signIn() -> String {
        for _ in 0..<3 {
            let out = Http.ask("POST", "/api/auth/login", ["username": username, "password": password], bearer: nil)
            if let token = (out.answer as? [String: Any])?["token"] as? String, !token.isEmpty { return token }
            Thread.sleep(forTimeInterval: 2)
        }
        XCTFail("could not sign in on the test server")
        return ""
    }

    /// A watch key for that sign-in. The server keeps one watch key for each sign-in: asking again replaces it.
    static func watchKey(_ session: String) -> String {
        let out = Http.ask("POST", "/api/auth/me/device-tokens", ["scope": "watch", "label": "Apple Watch"], bearer: session)
        let token = (out.answer as? [String: Any])?["token"] as? String ?? ""
        if token.isEmpty { XCTFail("no watch key: \(out.problem ?? "")") }
        return token
    }

    /// That phone signs out: its watch key stops working with it.
    static func signOut(_ session: String) {
        _ = Http.ask("POST", "/api/auth/logout", [:], bearer: session)
    }
}

enum Http {
    static func ask(_ method: String, _ path: String, _ body: [String: Any]?, bearer: String?) -> (answer: Any?, problem: String?) {
        var r = URLRequest(url: URL(string: WatchServer.url + path)!)
        r.httpMethod = method
        r.timeoutInterval = 60                 // a busy runner can stall for many seconds while the simulator starts
        r.setValue("1", forHTTPHeaderField: "X-Embertide")
        r.setValue("app", forHTTPHeaderField: "X-Embertide-Client")
        if let bearer, !bearer.isEmpty { r.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        let done = DispatchSemaphore(value: 0)
        var answer: Any?
        var problem: String?
        // a connection of its own for every request: the server closes one that has been quiet for a few seconds,
        // and a request sent into it at that moment is lost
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

/// Talking to the test server directly, as the owner, to put the simulated bed where a test needs it.
enum Bed {
    @discardableResult
    static func post(_ path: String, _ body: [String: Any] = [:], file: StaticString = #filePath, line: UInt = #line) -> Any? {
        send("POST", path, body, file: file, line: line)
    }

    static func get(_ path: String, file: StaticString = #filePath, line: UInt = #line) -> Any? {
        send("GET", path, nil, file: file, line: line)
    }

    @discardableResult
    static func patch(_ path: String, _ body: [String: Any], file: StaticString = #filePath, line: UInt = #line) -> Any? {
        send("PATCH", path, body, file: file, line: line)
    }

    /// Until the server can be reached: a simulator that just started can lose its first requests for a while.
    static func reachable() {
        for _ in 0..<40 {
            if ask("GET", "/healthz", nil).problem == nil { return }
            Thread.sleep(forTimeInterval: 1)
        }
    }

    static func snapshot() -> [String: Any] { ask("GET", "/api/snapshot", nil).answer as? [String: Any] ?? [:] }

    static func side(_ id: String) -> [String: Any] {
        (snapshot()["people"] as? [[String: Any]])?.first { $0["id"] as? String == id } ?? [:]
    }

    static func night(_ id: String) -> [String: Any] { side(id)["night"] as? [String: Any] ?? [:] }
    static func state(_ id: String) -> String { night(id)["state"] as? String ?? "" }
    static func flashing(_ id: String) -> Bool { night(id)["flash"] is [String: Any] }
    static func present(_ id: String) -> Bool { (side(id)["presence"] as? [String: Any])?["present"] as? Bool == true }

    /// In bed, and the bed's scale says so too: a radar alone can change its mind.
    static func surelyPresent(_ id: String) -> Bool {
        let fusion = (side(id)["presence"] as? [String: Any])?["fusion"] as? [String: Any]
        let scale = (fusion?["votes"] as? [[String: Any]])?.first { ($0["signal"] as? String)?.hasPrefix("weight:") == true }
        return present(id) && scale?["value"] as? Double == 1
    }

    static func until(_ what: String, within: TimeInterval = 40, file: StaticString = #filePath, line: UInt = #line, _ ready: () -> Bool) {
        let end = Date().addingTimeInterval(within)
        while Date() < end {
            if ready() { return }
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTFail("the bed never got to: \(what)", file: file, line: line)
    }

    private static let newYork: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }()

    /// The simulated bed's clock to this time on the next work night (or, before noon, the morning after one), always
    /// forward, with these people in bed. The day comes from the server's own clock.
    static func jump(_ time: String, left: Bool, right: Bool, speed: Double = 1, file: StaticString = #filePath, line: UInt = #line) {
        let hm = time.split(separator: ":").compactMap { Int($0) }
        if !left && !right && hm[0] >= 4 && ["p1", "p2"].contains(where: { present($0) }) {
            // the radar keeps seeing someone for a while after they left: up a few hours earlier
            go(to: hm[0] - 4, hm[1], left: false, right: false, speed: 1, file: file, line: line)
            Thread.sleep(forTimeInterval: 2)
        }
        go(to: hm[0], hm[1], left: left, right: right, speed: speed, file: file, line: line)
    }

    private static func go(to hour: Int, _ minute: Int, left: Bool, right: Bool, speed: Double, file: StaticString, line: UInt) {
        let cal = newYork
        let from = Date(timeIntervalSince1970: snapshot()["now"] as? Double ?? 0)
        let work = hour < 12 ? 3...6 : 2...5                   // Tuesday to Friday morning, Monday to Thursday evening
        var day = cal.startOfDay(for: from)
        var at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        while at <= from || !work.contains(cal.component(.weekday, from: at)) {
            day = cal.date(byAdding: .day, value: 1, to: day)!
            at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = cal.timeZone
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        post("/api/sim", ["jump_to": f.string(from: at), "speed": speed, "presence": ["left": left, "right": right]], file: file, line: line)
    }

    /// Both in bed with the night running, from `time` on.
    static func asleep(from time: String, file: StaticString = #filePath, line: UInt = #line) {
        jump(time, left: true, right: true, speed: 30, file: file, line: line)
        until("both seen in bed", file: file, line: line) { ["p1", "p2"].allSatisfy(surelyPresent) }
        for person in ["p1", "p2"] { post("/api/people/\(person)/tonight", ["action": "start_now"], file: file, line: line) }
        post("/api/sim", ["speed": 1], file: file, line: line)
        until("the night running", file: file, line: line) { ["p1", "p2"].allSatisfy { state($0) == "rhythm" } }
    }

    /// Everything a test may have left behind: flashes, changes by hand, away, off tonight, and the left side's
    /// settings that the watch shows.
    static func clean(file: StaticString = #filePath, line: UInt = #line) {
        post("/api/sim", ["speed": 1], file: file, line: line)
        for person in ["p1", "p2"] {
            post("/api/people/\(person)/flash/stop", file: file, line: line)
            post("/api/people/\(person)/adjust/clear", file: file, line: line)
            post("/api/people/\(person)/away", ["away": false], file: file, line: line)
            post("/api/people/\(person)/tonight", ["action": "resume"], file: file, line: line)
        }
        patch("/api/people/p1/settings", ["units": "F", "clock": "auto", "simple_red": false, "color": ""], file: file, line: line)
    }

    static func names(_ left: String, _ right: String, file: StaticString = #filePath, line: UInt = #line) {
        for (person, name) in [("p1", left), ("p2", right)] {
            _ = send("PUT", "/api/people/\(person)/profile", ["name": name], file: file, line: line)
        }
    }

    private static func send(_ method: String, _ path: String, _ body: [String: Any]?, file: StaticString, line: UInt) -> Any? {
        let (answer, problem) = ask(method, path, body)
        if let problem { XCTFail("\(method) \(path): \(problem)", file: file, line: line) }
        return answer
    }

    private static func ask(_ method: String, _ path: String, _ body: [String: Any]?) -> (answer: Any?, problem: String?) {
        Http.ask(method, path, body, bearer: path == "/healthz" ? nil : WatchServer.session)
    }
}

extension XCTestCase {
    /// A screenshot kept with the test results, named so it sorts in the order it was taken.
    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// The watch app as a test wants it. `handed`: what the phone has handed over (the left side's watch key unless
    /// the test says otherwise; nil: nothing, the watch is not signed in).
    func watch(handed: (server: String, key: String, person: String)? = (WatchServer.url, WatchServer.key, WatchServer.me),
               _ arguments: [String] = [], _ environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--et-watch-test"] + arguments
        if let handed {
            app.launchEnvironment["ET_WATCH_SERVER"] = handed.server
            app.launchEnvironment["ET_WATCH_TOKEN"] = handed.key
            app.launchEnvironment["ET_WATCH_PERSON"] = handed.person
        }
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launch()
        return app
    }

    /// Anything with this identifier, whatever kind of thing it is.
    func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// Wait until something with this identifier says what the predicate asks for, e.g. "label == 'Left'".
    func says(_ app: XCUIApplication, _ id: String, _ format: String, timeout: TimeInterval = 40,
              file: StaticString = #filePath, line: UInt = #line) {
        let element = any(app, id)
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(id) is on the screen", file: file, line: line)
        let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        if XCTWaiter().wait(for: [e], timeout: timeout) != .completed {
            XCTFail("\(id) says \"\(element.label)\", waited for: \(format)", file: file, line: line)
        }
    }

    func gone(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: any(app, id))
        XCTAssertEqual(XCTWaiter().wait(for: [e], timeout: timeout), .completed, "\(id) is gone", file: file, line: line)
    }

    /// Tap a button once it is there and can be tapped.
    func tap(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) {
        let button = any(app, id)
        XCTAssertTrue(button.waitForExistence(timeout: timeout), "\(id) is on the screen", file: file, line: line)
        let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true AND isHittable == true"), object: button)
        XCTAssertEqual(XCTWaiter().wait(for: [e], timeout: timeout), .completed, "\(id) can be tapped", file: file, line: line)
        button.tap()
    }

    /// To the next page (to the left of this one) or back.
    func nextPage(_ app: XCUIApplication) {
        app.swipeLeft()
        Thread.sleep(forTimeInterval: 0.8)
    }

    func previousPage(_ app: XCUIApplication) {
        app.swipeRight()
        Thread.sleep(forTimeInterval: 0.8)
    }
}
