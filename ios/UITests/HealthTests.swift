import Network
import XCTest

/// Apple Health (HealthKit) UI tests using `-et-health fake` against the real test server.
/// Covers connecting, every night and day switch, verifying uploaded data with `Bed.get`,
/// refused permission, server down + recovery, disconnecting, and unavailable hardware.
final class HealthTests: XCTestCase {
    private var relay: HealthRelay?

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        relay?.stop()
        relay = nil
    }

    // MARK: - Turning on, syncing, and checking the server

    func testConnectSyncAndVerifyDataArrivedOnServer() throws {
        let app = openHealth()

        XCTAssertTrue(el(app, "health-intro").waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["health-connect"].label, "Connect Apple Health")
        XCTAssertTrue(app.buttons["health-connect"].isEnabled)
        shot("health-01-disconnected", app)

        // Connect Apple Health: requests access and runs the initial 7-day sync automatically.
        app.buttons["health-connect"].tap()
        XCTAssertTrue(el(app, "health-status-title").waitForExistence(timeout: 20))
        says(app, "health-status-title", "Apple Health")
        waitFor(el(app, "health-last-sync"), "label BEGINSWITH 'Synced '", timeout: 20)
        waitFor(el(app, "health-summary"), "label BEGINSWITH 'Added '", timeout: 20)
        shot("health-02-connected", app)

        // Expand Details and confirm read & per-app tallies are shown.
        app.buttons["health-details-toggle"].tap()
        XCTAssertTrue(el(app, "health-read-summary").waitForExistence(timeout: 5))
        XCTAssertTrue(el(app, "health-read-summary").label.hasPrefix("Read from Apple Health"))
        XCTAssertTrue(el(app, "health-detail-summary").exists)
        shot("health-03-details", app)
        app.buttons["health-details-toggle"].tap()

        // Verify on the server itself with Bed.get that metrics arrived with platform == "ios".
        let imports = try XCTUnwrap(Bed.get("/api/people/p1/imports") as? [[String: Any]])
        let iosImports = imports.filter { ($0["platform"] as? String) == "ios" }
        let metrics = Set(iosImports.compactMap { $0["metric"] as? String })
        XCTAssertTrue(metrics.contains("hr"), "expected hr in \(metrics)")
        XCTAssertTrue(metrics.contains("skin_temp"), "expected skin_temp in \(metrics)")
        XCTAssertTrue(metrics.contains("hrv"), "expected hrv in \(metrics)")
        XCTAssertTrue(metrics.contains("resp_rate"), "expected resp_rate in \(metrics)")
        XCTAssertTrue(metrics.contains("spo2"), "expected spo2 in \(metrics)")
        XCTAssertTrue(metrics.contains("resting_hr"), "expected resting_hr in \(metrics)")
        XCTAssertTrue(metrics.contains("body_temp"), "expected body_temp in \(metrics)")

        let wearables = try XCTUnwrap(Bed.get("/api/people/p1/wearables") as? [[String: Any]])
        XCTAssertTrue(wearables.contains { ($0["name"] as? String) == "Apple Watch" },
                      "expected Apple Watch in \(wearables)")

        // Verify sleep stages arrived for the Watch (and not duplicated by iPhone).
        let candidateDates = fixtureNightDates()
        var foundWatchStages: [String: Any]?
        var allStages: [[String: Any]] = []
        for date in candidateDates {
            if let stages = Bed.get("/api/people/p1/stages?date=\(date)") as? [[String: Any]] {
                allStages.append(contentsOf: stages)
                if let match = stages.first(where: { ($0["label"] as? String) == "Apple Watch · Apple Health" }) {
                    foundWatchStages = match
                    break
                }
            }
        }
        XCTAssertNotNil(foundWatchStages, "expected Apple Watch · Apple Health stages on \(candidateDates), got \(allStages)")
        XCTAssertFalse(allStages.contains { ($0["label"] as? String)?.contains("iPhone") == true },
                       "iPhone sleep should never double-count over Apple Watch")

        // Incremental Sync now: anchors + sent UUIDs mean nothing new is sent twice.
        app.buttons["health-sync-now"].tap()
        waitFor(el(app, "health-summary"), "label CONTAINS 'Nothing new since the last sync.'", timeout: 15)
        shot("health-04-sync-now", app)
    }

    // MARK: - Every night and day switch

    func testEachSwitchAndDayKinds() throws {
        let app = openHealth()
        app.buttons["health-connect"].tap()
        waitFor(el(app, "health-last-sync"), "label BEGINSWITH 'Synced '", timeout: 20)

        // Open "For the night" fold if closed and verify all 8 night switches are ON.
        let nightFold = el(app, "fold-health.night")
        reveal(app, "fold-health.night")
        if (nightFold.value as? String) == "closed" { nightFold.tap() }

        let nightKeys = ["skin_temp", "hr", "sleep", "hrv", "resp_rate", "spo2", "resting_hr", "body_temp"]
        for key in nightKeys {
            let id = "health-toggle-\(key)"
            reveal(app, id)
            let sw = app.switches[id].firstMatch
            XCTAssertTrue(sw.exists, "\(id) exists")
            XCTAssertEqual(sw.value as? String, "1", "\(id) starts on")
        }

        // Toggle one night switch off -> shows stop-reading message, then toggle back on.
        reveal(app, "health-toggle-spo2")
        tapSwitch(app.switches["health-toggle-spo2"].firstMatch)
        waitFor(app.switches["health-toggle-spo2"].firstMatch, "value == '0'", timeout: 10)
        reveal(app, "health-message")
        says(app, "health-message", "Ember & Tide has stopped reading it. To take the permission back as well, open Apple Health.")
        reveal(app, "health-toggle-spo2")
        tapSwitch(app.switches["health-toggle-spo2"].firstMatch)
        waitFor(app.switches["health-toggle-spo2"].firstMatch, "value == '1'", timeout: 15)

        // Open "Your day, for the tuning guide" fold and flip every day switch ON.
        reveal(app, "fold-health.day")
        let dayFold = el(app, "fold-health.day")
        if (dayFold.value as? String) == "closed" { dayFold.tap() }

        let dayKeys = ["exercise", "caffeine", "steps", "active_kcal", "weight"]
        for key in dayKeys {
            let id = "health-toggle-\(key)"
            reveal(app, id)
            let sw = app.switches[id].firstMatch
            XCTAssertEqual(sw.value as? String, "0", "\(id) starts off")
            tapSwitch(sw)
            waitFor(sw, "value == '1'", timeout: 15)
        }
        shot("health-05-day-switches", app)

        // Verify the newly enabled day kinds reached the test server.
        let imports = try XCTUnwrap(Bed.get("/api/people/p1/imports") as? [[String: Any]])
        let iosMetrics = Set(imports.filter { ($0["platform"] as? String) == "ios" }.compactMap { $0["metric"] as? String })
        XCTAssertTrue(iosMetrics.contains("exercise_min"), "expected exercise_min in \(iosMetrics)")
        XCTAssertTrue(iosMetrics.contains("caffeine_mg"), "expected caffeine_mg in \(iosMetrics)")
        XCTAssertTrue(iosMetrics.contains("steps"), "expected steps in \(iosMetrics)")
        XCTAssertTrue(iosMetrics.contains("active_kcal"), "expected active_kcal in \(iosMetrics)")
        XCTAssertTrue(iosMetrics.contains("weight_kg"), "expected weight_kg in \(iosMetrics)")

        // Re-import last 7 days runs cleanly.
        reveal(app, "health-reimport")
        app.buttons["health-reimport"].tap()
        waitFor(app.buttons["health-reimport"], "isEnabled == true", timeout: 20)
    }

    // MARK: - Refused permission (both HealthKit silent-empty and auth error)

    func testRefusedPermission() {
        // 1. HealthKit-realistic refusal: requestAuthorization succeeds, every read returns 0 samples.
        let app = openHealth(extraArgs: ["-et-health-deny"])
        app.buttons["health-connect"].tap()
        waitFor(el(app, "health-summary"), "label == 'Nothing new since the last sync.'", timeout: 20)
        app.buttons["health-details-toggle"].tap()
        XCTAssertTrue(el(app, "health-note-0").waitForExistence(timeout: 5))
        XCTAssertTrue(el(app, "health-note-0").label.contains("Apple Health doesn't tell apps whether access was allowed"))
        shot("health-06-denied-empty", app)
        app.terminate()

        // 2. Authorization error (e.g. restricted device / system refusal): stays disconnected with error message.
        let refused = openHealth(extraArgs: ["-et-health-refuse"])
        refused.buttons["health-connect"].tap()
        reveal(refused, "health-message")
        says(refused, "health-message", "Apple Health access wasn't allowed.")
        XCTAssertTrue(refused.buttons["health-connect"].exists, "stays disconnected after authorization failure")
        shot("health-07-refused-error", refused)
    }

    // MARK: - Server down during sync, then recovery

    func testServerDownDuringSyncPreservesCursorsAndRecovers() throws {
        let r = try HealthRelay(to: TestServer.address)
        relay = r
        r.rule = { req in
            if req.hasPrefix("POST ") && (req.contains("/wearable") || req.contains("/stages")) {
                return (500, #"{"detail":"server temporarily unavailable"}"#)
            }
            return nil
        }

        let app = openHealth(address: "127.0.0.1:\(r.port)")
        app.buttons["health-connect"].tap()

        // Sync fails: error is shown and lastSyncAt was NOT advanced.
        XCTAssertTrue(el(app, "health-status-title").waitForExistence(timeout: 20))
        reveal(app, "health-message")
        XCTAssertTrue(el(app, "health-message").waitForExistence(timeout: 15))
        XCTAssertTrue(el(app, "health-last-sync").label.hasPrefix("Not synced yet"), el(app, "health-last-sync").label)
        shot("health-08-server-down", app)

        // Bring the server back and tap Sync now -> cursors were preserved, so all samples now arrive.
        r.rule = { _ in nil }
        reveal(app, "health-sync-now")
        app.buttons["health-sync-now"].tap()
        waitFor(el(app, "health-last-sync"), "label BEGINSWITH 'Synced '", timeout: 20)
        waitFor(el(app, "health-summary"), "label BEGINSWITH 'Added '", timeout: 20)
        shot("health-09-recovered", app)

        let imports = try XCTUnwrap(Bed.get("/api/people/p1/imports") as? [[String: Any]])
        XCTAssertTrue(imports.contains { ($0["platform"] as? String) == "ios" && ($0["metric"] as? String) == "hr" })
    }

    // MARK: - Turning off & unavailable

    func testDisconnectAndUnavailable() {
        let app = openHealth()
        app.buttons["health-connect"].tap()
        waitFor(el(app, "health-last-sync"), "label BEGINSWITH 'Synced '", timeout: 20)

        reveal(app, "health-disconnect")
        app.buttons["health-disconnect"].tap()
        XCTAssertTrue(app.buttons["health-connect"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["health-sync-now"].exists)
        shot("health-10-disconnected-again", app)
        app.terminate()

        let unavailable = openHealth(extraArgs: ["-et-health-unavailable"])
        says(unavailable, "health-unavailable", "Apple Health isn't available on this phone.")
        XCTAssertFalse(unavailable.buttons["health-connect"].exists)
        shot("health-11-unavailable", unavailable)
    }

    // MARK: - Helpers

    private func openHealth(
        extraArgs: [String] = [],
        address: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "-et-health", "fake"] + extraArgs
        app.launch()

        if let address {
            typeServer(app, address, file: file, line: line)
            let who = app.buttons["who-p1"]
            XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone", file: file, line: line)
            who.tap()
            XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 20), "Tonight", file: file, line: line)
        } else {
            connect(app, file: file, line: line)
        }

        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 15), "Settings tab", file: file, line: line)
        settingsTab.tap()

        // Supports either a NavigationLink ("settings-health") or an embedded Fold ("fold-settings.health").
        let link = el(app, "settings-health")
        let fold = el(app, "fold-settings.health")
        if link.waitForExistence(timeout: 8) {
            link.tap()
        } else if fold.waitForExistence(timeout: 8) {
            if (fold.value as? String) == "closed" { fold.tap() }
        } else {
            XCTFail("Expected settings-health link or fold-settings.health in Settings (see ios/App/Health/SETUP.md)", file: file, line: line)
        }
        return app
    }

    private func el(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func says(_ app: XCUIApplication, _ id: String, _ text: String, timeout: TimeInterval = 15,
                      file: StaticString = #filePath, line: UInt = #line) {
        let e = el(app, id)
        let pred = NSPredicate(format: "exists == true AND label == %@", text)
        let exp = XCTNSPredicateExpectation(predicate: pred, object: e)
        if XCTWaiter().wait(for: [exp], timeout: timeout) != .completed {
            XCTFail("\(id) should say \"\(text)\" but \(e.exists ? "says \"\(e.label)\"" : "is missing")", file: file, line: line)
        }
    }

    private func tapSwitch(_ sw: XCUIElement) {
        sw.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    private func reveal(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let e = el(app, id)
        XCTAssertTrue(e.waitForExistence(timeout: 15), "\(id) exists", file: file, line: line)
        let screen = app.windows.firstMatch.frame
        for _ in 0..<20 {
            settle(e)
            let f = e.frame
            if f.midY > screen.height * 0.14 && f.midY < screen.height * 0.86 && e.isHittable { return }
            let up = f.midY > screen.height * 0.5
            let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: up ? 0.7 : 0.35))
            let b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: up ? 0.35 : 0.7))
            a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .default, thenHoldForDuration: 0.05)
        }
        XCTFail("\(id) could not be revealed: \(e.frame)", file: file, line: line)
    }

    /// Candidate night dates ("YYYY-MM-DD" in America/New_York) covering FakeHealth's sleep window (-32h..-25h).
    private func fixtureNightDates() -> [String] {
        let baseSec = floor(Date().timeIntervalSince1970 / 3600.0) * 3600.0
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/New_York")
        f.dateFormat = "yyyy-MM-dd"
        let offsets: [Double] = [-28.5, -32.0, -25.0]
        var seen = Set<String>()
        var out: [String] = []
        for h in offsets {
            let d = f.string(from: Date(timeIntervalSince1970: baseSec + h * 3600.0).addingTimeInterval(-12 * 3600))
            if seen.insert(d).inserted { out.append(d) }
        }
        return out
    }
}

/// Lightweight local TCP relay so UI tests can inject HTTP 500s on `/wearable` and `/stages` without touching the server.
private final class HealthRelay: @unchecked Sendable {
    private let queue = DispatchQueue(label: "health-relay")
    private let listener: NWListener
    private let host: NWEndpoint.Host
    private let to: NWEndpoint.Port
    private var answers: (String) -> (Int, String)? = { _ in nil }

    var rule: (String) -> (Int, String)? {
        get { queue.sync { answers } }
        set { queue.sync { answers = newValue } }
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
            guard let self else { return c.cancel() }
            c.start(queue: self.queue)
            self.read(c, Data())
        }
        listener.start(queue: queue)
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success, "relay listening")
    }

    func stop() { listener.cancel() }

    private func read(_ c: NWConnection, _ before: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return c.cancel() }
            let bytes = before + (data ?? Data())
            guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
                if done || error != nil || bytes.first == 0x16 { c.cancel() } else { self.read(c, bytes) }
                return
            }
            var head = String(decoding: bytes[..<end.lowerBound], as: UTF8.self)
            let what = head.split(separator: " ", maxSplits: 2).prefix(2).joined(separator: " ")
            head = head.replacingOccurrences(of: "\r\nConnection: keep-alive", with: "\r\nConnection: close", options: .caseInsensitive)
            if let (status, body) = self.answers(what) {
                let text = "HTTP/1.1 \(status) Answer\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                c.send(content: Data(text.utf8), completion: .contentProcessed { _ in c.cancel() })
            } else {
                let server = NWConnection(host: self.host, port: self.to, using: .tcp)
                server.start(queue: self.queue)
                server.send(content: Data(head.utf8) + bytes[end.lowerBound...], completion: .contentProcessed { _ in })
                self.pipe(c, server)
            }
        }
    }

    private func pipe(_ client: NWConnection, _ server: NWConnection) {
        func forward(_ from: NWConnection, _ to: NWConnection) {
            from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
                if let data, !data.isEmpty {
                    to.send(content: data, completion: .contentProcessed { _ in })
                }
                if done || error != nil {
                    from.cancel()
                    to.cancel()
                } else {
                    forward(from, to)
                }
            }
        }
        forward(client, server)
        forward(server, client)
    }
}
