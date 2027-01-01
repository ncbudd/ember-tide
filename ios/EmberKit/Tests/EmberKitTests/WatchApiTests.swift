import Network
import XCTest
@testable import EmberKit

// The watch's requests, one by one, as the server gets them: the Wear OS app's `WearApi.call` sends the same method,
// path, body and headers. And what the Smart Stack widget and the complications say (the tile's and the
// complication's words on Wear OS).

private let watchAccess = WatchAccess(server: "http://192.168.1.20:8790", token: "et_d_watchkey", person: "p1")

private func text(_ name: String) throws -> String { String(decoding: try fixture(name), as: UTF8.self) }

/// A fixture with something changed in one person's night.
private func changed(_ name: String, person index: Int = 0, night values: [String: Any] = [:], settings: [String: Any] = [:],
                     bed: [String: Any]? = nil) throws -> String {
    var root = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixture(name)) as? [String: Any])
    var people = root["people"] as? [[String: Any]] ?? []
    var n = people[index]["night"] as? [String: Any] ?? [:]
    for (k, v) in values { n[k] = v }
    people[index]["night"] = n
    var s = people[index]["settings"] as? [String: Any] ?? [:]
    for (k, v) in settings { s[k] = v }
    people[index]["settings"] = s
    if let bed { people[index]["bed"] = bed }
    root["people"] = people
    return String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
}

/// Milliseconds a test moves forward by hand.
final class HandClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64
    init(_ start: Int64 = 1_000_000) { value = start }
    var now: Int64 { lock.withLock { value } }
    func move(_ ms: Int64) { lock.withLock { value += ms } }
}

final class WatchApiTests: XCTestCase {
    private func api(_ transport: FakeTransport, access: WatchAccess = watchAccess, clock: HandClock = HandClock()) -> WatchApi {
        WatchApi(access: { access }, transport: transport, clock: { clock.now })
    }

    private func bodyText(_ r: URLRequest) -> String? { r.httpBody.map { String(decoding: $0, as: UTF8.self) } }

    /// Every header the app sets itself, as the Wear OS app does.
    private func assertHeaders(_ r: URLRequest, body: Bool, file: StaticString = #filePath, line: UInt = #line) {
        var want = ["Authorization": "Bearer et_d_watchkey", "X-Embertide": "1", "X-Embertide-Client": "app"]
        if body { want["Content-Type"] = "application/json" }
        XCTAssertEqual(r.allHTTPHeaderFields ?? [:], want, file: file, line: line)
    }

    func testAPlainHomeAddressIsLookedAtBeforeTheKeyGoesThere() async throws {
        let night = try text("snapshot-night")
        let known = WatchAccess(server: watchAccess.server, token: watchAccess.token, person: "p1", serverId: "abc123")
        let ours = FakeTransport { r in (200, r.url!.path == "/healthz" ? #"{"ok": true, "id": "abc123"}"# : night) }
        let bed = api(ours, access: known)
        _ = try await bed.snapshotWithAge()
        _ = try await bed.call("POST", "/api/people/p1/flash", body: "{}")
        XCTAssertEqual(ours.asked, ["GET http://192.168.1.20:8790/healthz", "GET http://192.168.1.20:8790/api/snapshot",
                                    "POST http://192.168.1.20:8790/api/people/p1/flash"])
        XCTAssertNil(ours.requests[0].value(forHTTPHeaderField: "Authorization"))

        for answer in [#"{"ok": true, "id": "other"}"#, #"{"ok": true}"#, "<html></html>"] {
            let stranger = FakeTransport { _ in (200, answer) }
            do { _ = try await api(stranger, access: known).call("GET", "/api/snapshot"); XCTFail(answer) } catch {
                XCTAssertEqual(error as? WatchApi.Failure, .unreachable, answer)
            }
            XCTAssertEqual(stranger.asked, ["GET http://192.168.1.20:8790/healthz"], answer)
        }
    }

    func testTheSnapshotIsAskedForWithTheWatchKey() async throws {
        let night = try text("snapshot-night")
        let transport = FakeTransport { _ in (200, night) }
        let hit = try await api(transport).snapshotWithAge()
        XCTAssertEqual(hit.ageMs, 0)
        XCTAssertEqual(hit.snapshot.people.map(\.id), ["p1", "p2"])
        XCTAssertEqual(transport.asked, ["GET http://192.168.1.20:8790/api/snapshot"])
        let r = try XCTUnwrap(transport.requests.first)
        assertHeaders(r, body: false)
        XCTAssertNil(r.httpBody)
        XCTAssertEqual(r.timeoutInterval, 10)
    }

    func testEveryChangeIsTheWearAppsRequest() async throws {
        let night = try text("snapshot-night")
        let transport = FakeTransport { _ in (200, night) }
        let a = api(transport)
        try await WatchActions.flash(a, kind: "hot")
        try await WatchActions.flash(a, kind: "cold")
        try await WatchActions.extendFlash(a)
        try await WatchActions.stopFlash(a)
        try await WatchActions.adjust(a, .delta(-0.56))
        try await WatchActions.adjust(a, .setTo(21.56))
        try await WatchActions.turnOn(a, tempC: 20.0)
        XCTAssertEqual(transport.asked, [
            "POST http://192.168.1.20:8790/api/people/p1/flash",
            "POST http://192.168.1.20:8790/api/people/p1/flash",
            "POST http://192.168.1.20:8790/api/people/p1/flash/extend?source=watch",
            "POST http://192.168.1.20:8790/api/people/p1/flash/stop?source=watch",
            "POST http://192.168.1.20:8790/api/people/p1/adjust",
            "POST http://192.168.1.20:8790/api/people/p1/adjust",
            "POST http://192.168.1.20:8790/api/people/p1/adjust",
        ])
        XCTAssertEqual(transport.requests.map(bodyText), [
            #"{"kind":"hot","source":"watch"}"#,
            #"{"kind":"cold","source":"watch"}"#,
            nil,
            nil,
            #"{"delta_c":-0.56,"until":"next_phase","source":"watch"}"#,
            #"{"temp_c":21.56,"until":"next_phase","source":"watch"}"#,
            #"{"temp_c":20.0,"until":"next_phase","source":"watch"}"#,
        ])
        for r in transport.requests { assertHeaders(r, body: r.httpBody != nil) }
    }

    /// The app's power button: one request each, and resuming a night that leaves the side off turns it on by hand.
    func testThePowerButtonOfTheApp() async throws {
        let night = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-night"))
        let nightSnap = try XCTUnwrap(WatchLogic.snap(night, personId: "p1"))
        let nightText = try text("snapshot-night")
        let transport = FakeTransport { _ in (200, nightText) }
        let a = api(transport)
        try await WatchActions.power(a, .turnOffManual, snap: nightSnap, preset: 0, person: "p1")
        try await WatchActions.power(a, .offTonight, snap: nightSnap, preset: 0, person: "p1")
        XCTAssertEqual(transport.asked, ["POST http://192.168.1.20:8790/api/people/p1/adjust/clear?source=watch",
                                         "POST http://192.168.1.20:8790/api/people/p1/tonight"])
        XCTAssertNil(transport.requests[0].httpBody)
        XCTAssertEqual(bodyText(transport.requests[1]), #"{"action":"skip","source":"watch"}"#)

        // off during the day: on by hand at the first phase's temperature, moved by the steps chosen with - and +
        let day = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-day"))
        let daySnap = try XCTUnwrap(WatchLogic.snap(day, personId: "p1"))
        let dayText = try text("snapshot-day")
        let second = FakeTransport { _ in (200, dayText) }
        let b = api(second)
        try await WatchActions.power(b, .turnOnNow, snap: daySnap, preset: 0, person: "p1")
        try await WatchActions.power(b, .turnOnNow, snap: daySnap, preset: 2, person: "p1")
        XCTAssertEqual(second.asked, ["POST http://192.168.1.20:8790/api/people/p1/adjust", "POST http://192.168.1.20:8790/api/people/p1/adjust"])
        XCTAssertEqual(second.requests.map(bodyText), [#"{"temp_c":20.0,"until":"next_phase","source":"watch"}"#,
                                                        #"{"temp_c":21.11,"until":"next_phase","source":"watch"}"#])

        // resume while the night runs: the server puts the plan back, and nothing more is sent
        let third = FakeTransport { _ in (200, nightText) }
        let c = api(third)
        try await WatchActions.power(c, .resume, snap: nightSnap, preset: 0, person: "p1")
        XCTAssertEqual(third.asked, ["POST http://192.168.1.20:8790/api/people/p1/tonight", "GET http://192.168.1.20:8790/api/snapshot"])
        XCTAssertEqual(bodyText(third.requests[0]), #"{"action":"resume","source":"watch"}"#)

        // resume during the day: still off afterwards, so it is turned on by hand
        let fourth = FakeTransport { _ in (200, dayText) }
        let d = api(fourth)
        try await WatchActions.power(d, .resume, snap: daySnap, preset: 3, person: "p1")
        XCTAssertEqual(fourth.asked, ["POST http://192.168.1.20:8790/api/people/p1/tonight", "GET http://192.168.1.20:8790/api/snapshot",
                                      "POST http://192.168.1.20:8790/api/people/p1/adjust"])
        XCTAssertEqual(bodyText(fourth.requests[2]), #"{"temp_c":20.0,"until":"next_phase","source":"watch"}"#, "the steps chosen with - and + do not count after a resume")
    }

    /// The widget's power button decides from what the server says at that moment.
    func testThePowerButtonOfTheWidget() async throws {
        func run(_ snapshot: String, after: String? = nil) async throws -> (said: String, asked: [String], bodies: [String?]) {
            let gets = Counter()
            let transport = FakeTransport { r in
                guard r.httpMethod == "GET" else { return (200, "{}") }
                return (200, gets.next() == 1 ? snapshot : (after ?? snapshot))
            }
            let said = try await WatchActions.togglePower(api(transport), person: "p1")
            return (said, transport.asked.map { $0.replacingOccurrences(of: "http://192.168.1.20:8790", with: "") }, transport.requests.map(bodyText))
        }
        // on by hand: off
        var out = try await run(try changed("snapshot-night", night: ["override": ["manual": true]]))
        XCTAssertEqual(out.said, "Turned off")
        XCTAssertEqual(out.asked, ["GET /api/snapshot", "POST /api/people/p1/adjust/clear?source=watch"])
        XCTAssertEqual(out.bodies, [nil, nil])
        // a night that is running: off for tonight
        out = try await run(try text("snapshot-night"))
        XCTAssertEqual(out.said, "Off for tonight")
        XCTAssertEqual(out.asked, ["GET /api/snapshot", "POST /api/people/p1/tonight"])
        XCTAssertEqual(out.bodies[1], #"{"action":"skip","source":"watch"}"#)
        // off tonight, at night: back on
        out = try await run(try changed("snapshot-night", night: ["state": "skipped", "target_c": NSNull()]), after: try text("snapshot-night"))
        XCTAssertEqual(out.said, "Back on")
        XCTAssertEqual(out.asked, ["GET /api/snapshot", "POST /api/people/p1/tonight", "GET /api/snapshot"])
        XCTAssertEqual(out.bodies[1], #"{"action":"resume","source":"watch"}"#)
        // off tonight, during the day: the plan is back, and the side is turned on by hand
        out = try await run(try changed("snapshot-day", night: ["state": "skipped"]), after: try text("snapshot-day"))
        XCTAssertEqual(out.said, "On")
        XCTAssertEqual(out.asked, ["GET /api/snapshot", "POST /api/people/p1/tonight", "GET /api/snapshot", "POST /api/people/p1/adjust"])
        XCTAssertEqual(out.bodies[3], #"{"temp_c":20.0,"until":"next_phase","source":"watch"}"#)
        // off during the day: on by hand at the first phase's temperature
        out = try await run(try text("snapshot-day"))
        XCTAssertEqual(out.said, "On")
        XCTAssertEqual(out.asked, ["GET /api/snapshot", "POST /api/people/p1/adjust"])
        XCTAssertEqual(out.bodies[1], #"{"temp_c":20.0,"until":"next_phase","source":"watch"}"#)
    }

    /// The widget's four buttons: the tile's requests and the tile's words.
    func testAPressOnTheWidget() async throws {
        let flashing = try text("snapshot-flash")
        let transport = FakeTransport { r in (200, r.httpMethod == "GET" ? flashing : "{}") }
        let a = api(transport)
        func asked() -> [String] { transport.asked.map { $0.replacingOccurrences(of: "http://192.168.1.20:8790", with: "") } }
        var out = await WatchActions.press(.hot, api: a, access: watchAccess)
        XCTAssertEqual(out?.note, "Hot flash started"); XCTAssertEqual(out?.ok, true)
        XCTAssertEqual(asked(), ["POST /api/people/p1/flash"])
        XCTAssertEqual(bodyText(transport.requests[0]), #"{"kind":"hot","source":"watch"}"#)
        out = await WatchActions.press(.extend, api: a, access: watchAccess)
        XCTAssertEqual(out?.note, "5 more minutes", "what it added, from the person's settings")
        XCTAssertEqual(Array(asked()[1...]), ["POST /api/people/p1/flash/extend?source=watch", "GET /api/snapshot"])
        out = await WatchActions.press(.stop, api: a, access: watchAccess)
        XCTAssertEqual(out?.note, "Flash stopped")
        XCTAssertEqual(asked().last, "POST /api/people/p1/flash/stop?source=watch")
        out = await WatchActions.press(.power, api: a, access: watchAccess)
        XCTAssertEqual(out?.note, "Off for tonight")
        XCTAssertEqual(Array(asked().suffix(2)), ["GET /api/snapshot", "POST /api/people/p1/tonight"])
        for r in transport.requests { assertHeaders(r, body: r.httpBody != nil) }

        // it didn't get through
        let silent = FakeTransport { _ in throw URLError(.cannotConnectToHost) }
        for button in WatchPress.allCases {
            let failed = await WatchActions.press(button, api: api(silent), access: watchAccess)
            XCTAssertEqual(failed?.note, "Couldn't reach it", button.rawValue); XCTAssertEqual(failed?.ok, false)
        }
        // the server answered and said no; something in front of a server that is down did
        for (status, words) in [(409, "Not now. See the app"), (401, "Sign in on your phone"), (502, "Couldn't reach it")] {
            let no = await WatchActions.press(.hot, api: api(FakeTransport { _ in (status, #"{"detail":"no"}"#) }), access: watchAccess)
            XCTAssertEqual(no?.note, words); XCTAssertEqual(no?.ok, false)
        }
        // more time, but the reading after it failed: just "More time"
        let once = FakeTransport { r in
            if r.httpMethod == "GET" { throw URLError(.timedOut) }
            return (200, "{}")
        }
        let more = await WatchActions.press(.extend, api: api(once), access: watchAccess)
        XCTAssertEqual(more?.note, "More time"); XCTAssertEqual(more?.ok, true)
        // not signed in: nothing is sent
        let nobody = FakeTransport { _ in (200, "{}") }
        let nothing = await WatchActions.press(.hot, api: api(nobody, access: .none), access: .none)
        XCTAssertNil(nothing)
        XCTAssertTrue(nobody.asked.isEmpty)
    }

    func testOneSnapshotIsSharedForFifteenSeconds() async throws {
        let night = try text("snapshot-night")
        let transport = FakeTransport { _ in (200, night) }
        let clock = HandClock()
        let a = api(transport, clock: clock)
        _ = try await a.snapshotWithAge()
        clock.move(4_000)
        let again = try await a.snapshotWithAge()
        XCTAssertEqual(again.ageMs, 4_000)
        XCTAssertEqual(transport.asked.count, 1, "asked once")
        clock.move(11_000)                                             // 15 s old: not shared any more
        let third = try await a.snapshotWithAge()
        XCTAssertEqual(third.ageMs, 0)
        XCTAssertEqual(transport.asked.count, 2)
        // any change drops it, so what is shown after a tap is what the server said after it
        try await WatchActions.stopFlash(a)
        _ = try await a.snapshotWithAge()
        XCTAssertEqual(transport.asked.count, 4)
        // and it is never shown to somebody else
        let other = WatchApi(access: { Switching.access }, transport: transport, clock: { clock.now })
        Switching.access = watchAccess
        _ = try await other.snapshotWithAge()
        Switching.access = WatchAccess(server: watchAccess.server, token: "et_d_other", person: "p2")
        _ = try await other.snapshotWithAge()
        XCTAssertEqual(transport.asked.count, 6)
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer et_d_other")
    }

    /// The widget's reading and the app's change can pass each other: a reading asked for before a change may be from
    /// before it, so it is shown but not shared.
    func testAReadingFromBeforeAChangeIsNotShared() async throws {
        let night = try text("snapshot-night")
        let gate = Gate(night)
        let a = WatchApi(access: { watchAccess }, transport: gate, clock: { 0 })
        let slow = Task { try await a.snapshotWithAge() }
        await gate.asked()
        try await WatchActions.stopFlash(a)                              // answered while the reading is on its way
        await gate.answer()
        _ = try await slow.value
        XCTAssertEqual(gate.gets, 1)
        _ = try await a.snapshotWithAge()
        XCTAssertEqual(gate.gets, 2, "asked again after the change")
        _ = try await a.snapshotWithAge()
        XCTAssertEqual(gate.gets, 2, "and that one is shared")
    }

    /// Against a real connection: the server gets a change and the way back is cut. It arrived, so it is not sent again,
    /// however often the connection was used before.
    func testAChangeIsNeverSentTwice() async throws {
        let server = try CutServer()
        defer { server.stop() }
        let access = WatchAccess(server: "http://127.0.0.1:\(server.port)", token: "et_d_watchkey", person: "p1")
        let a = WatchApi(access: { access }, clock: { 0 })
        for _ in 0..<2 { _ = try? await a.call("GET", "/healthz") }           // a connection that is open and in use
        XCTAssertEqual(server.count("GET"), 2)
        do {
            try await WatchActions.extendFlash(a)
            XCTFail("nobody answered")
        } catch {
            XCTAssertEqual(error as? WatchApi.Failure, .unreachable)
        }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(server.count("POST"), 1, "sent once: five more minutes, not ten")
        // and the next reading goes through as before
        try await a.call("GET", "/healthz")
        XCTAssertEqual(server.count("GET"), 3)
    }

    func testOnePressAtATime() async {
        let line = WatchPressLine()
        let gate = Gate("")
        let first = Task { await line.alone { await gate.hold(); return "first" } }
        await gate.asked()
        let second = await line.alone { "second" }
        XCTAssertNil(second, "the first is still on its way")
        await gate.answer()
        let done = await first.value
        XCTAssertEqual(done, "first")
        let third = await line.alone { "third" }
        XCTAssertEqual(third, "third")
    }

    func testWhatGoesWrongIsToldApart() async throws {
        let refused = FakeTransport { _ in (401, #"{"detail":"Please sign in."}"#) }
        do { _ = try await api(refused).snapshotWithAge(); XCTFail("401") } catch { XCTAssertEqual(error as? WatchApi.Failure, .http(401)) }
        let forbidden = FakeTransport { _ in (403, #"{"detail":"This device key can't do that. Open the app instead."}"#) }
        do { try await WatchActions.stopFlash(api(forbidden)); XCTFail("403") } catch { XCTAssertEqual(error as? WatchApi.Failure, .http(403)) }
        let silent = FakeTransport { _ in throw URLError(.cannotConnectToHost) }
        do { _ = try await api(silent).snapshotWithAge(); XCTFail("no answer") } catch { XCTAssertEqual(error as? WatchApi.Failure, .unreachable) }
        let nonsense = FakeTransport { _ in (200, "<html>a sign-in page</html>") }
        do { _ = try await api(nonsense).snapshotWithAge(); XCTFail("not the server") } catch { XCTAssertEqual(error as? WatchApi.Failure, .unreachable) }
        // a redirect is not followed, and not taken for a yes
        let elsewhere = FakeTransport { _ in (302, "") }
        do { try await WatchActions.flash(api(elsewhere), kind: "hot"); XCTFail("redirect") } catch { XCTAssertEqual(error as? WatchApi.Failure, .unreachable) }
        XCTAssertEqual(elsewhere.asked.count, 1)
    }

    func testAccessIsKeptAndForgotten() {
        let store = WatchAccessStore(MemoryStore())
        XCTAssertEqual(store.read(), .none)
        XCTAssertFalse(store.read().ready)
        XCTAssertTrue(store.save(watchAccess))
        XCTAssertEqual(store.read(), watchAccess)
        XCTAssertTrue(store.read().ready)
        XCTAssertEqual(store.read().host, "192.168.1.20")
        XCTAssertTrue(store.save(.none))
        XCTAssertEqual(store.read(), .none)
        // two of the three are not enough
        XCTAssertFalse(WatchAccess(server: "http://192.168.1.20:8790", token: "", person: "p1").ready)
        XCTAssertFalse(WatchAccess(server: "http://192.168.1.20:8790", token: "k", person: "").ready)
        XCTAssertFalse(WatchAccess(server: "", token: "k", person: "p1").ready)
        XCTAssertEqual(WatchAccess(server: "https://sleep.example.com", token: "k", person: "p1").host, "sleep.example.com")
    }
}

/// Holds the first reading until the test lets it go; everything else is answered at once.
private final class Gate: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let text: String
    private var waiting: CheckedContinuation<Void, Never>?
    private var count = 0
    private var open = false

    init(_ text: String) { self.text = text }

    var gets: Int { lock.withLock { count } }

    func hold() async {
        await withCheckedContinuation { c in lock.withLock { waiting = c } }
    }

    /// Until something waits here.
    func asked() async {
        while lock.withLock({ waiting == nil }) { try? await Task.sleep(nanoseconds: 1_000_000) }
    }

    func answer() async {
        let go = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            defer { waiting = nil }
            return waiting
        }
        go?.resume()
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let first = lock.withLock { () -> Bool in
            guard request.httpMethod == "GET" else { return false }
            count += 1
            return count == 1
        }
        if first { await hold() }
        return (Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }
}

/// A small server on this machine: answers a GET and keeps the connection open; takes a POST and hangs up without a word.
private final class CutServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "cut-server")
    private let listener: NWListener
    private var seen: [String] = []

    var port: UInt16 { listener.port?.rawValue ?? 0 }
    func count(_ method: String) -> Int { queue.sync { seen.filter { $0 == method }.count } }
    func stop() { listener.cancel() }

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            c.start(queue: self.queue)
            self.read(c, Data())
        }
        listener.start(queue: queue)
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success, "the server is listening")
    }

    private func read(_ c: NWConnection, _ before: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, !done, error == nil else { return c.cancel() }
            let bytes = before + (data ?? Data())
            guard bytes.range(of: Data("\r\n\r\n".utf8)) != nil else { return self.read(c, bytes) }
            let method = String(String(decoding: bytes, as: UTF8.self).prefix { $0 != " " })
            self.seen.append(method)
            guard method == "GET" else { return c.cancel() }
            let answer = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}"
            c.send(content: Data(answer.utf8), completion: .contentProcessed { _ in self.read(c, Data()) })
        }
    }
}

/// Counts the calls of one test's transport.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.withLock { n += 1; return n } }
}

/// What a test's watch has been handed, changed while the test runs.
private enum Switching {
    nonisolated(unsafe) static var access = WatchAccess.none
}

final class WatchFaceTests: XCTestCase {
    private func face(_ json: String, person: String = "p1", ageMs: Int64 = 0) throws -> WatchFace {
        WatchFace.of(try EmberJSON.decode(Snapshot.self, from: Data(json.utf8)), person: person, ageMs: ageMs)
    }

    func testARunningNight() throws {
        let f = try face(try text("snapshot-night"))
        XCTAssertEqual(f, WatchFace(name: "Left", temp: "66°", state: "Cooling", short: "Cooling", on: true, changesInS: f.changesInS))
        XCTAssertEqual(f.changesInS ?? 0, 2_005.17, accuracy: 0.01, "Deep at 11:09 PM")
        XCTAssertEqual(f.main, "66°")
        XCTAssertEqual(f.long, "66° · Cooling")
        XCTAssertEqual(f.described, "Left: 66°, Cooling")
        XCTAssertEqual(f.freshForS, 600)
        XCTAssertEqual(try face(try text("snapshot-night"), person: "p2").temp, "75°")
    }

    func testWarmingHoldingAndABedThatDoesNotSay() throws {
        XCTAssertEqual(try face(try changed("snapshot-night", bed: ["measured_c": 17.0])).state, "Warming")
        XCTAssertEqual(try face(try changed("snapshot-night", bed: ["measured_c": 19.2])).state, "Holding")
        XCTAssertEqual(try face(try changed("snapshot-night", bed: ["measured_c": 18.6])).state, "Holding")
        XCTAssertEqual(try face(try changed("snapshot-night", bed: [:])).state, "On")
        XCTAssertEqual(try face(try changed("snapshot-night", settings: ["units": "C"])).temp, "18.9°")
    }

    func testASideThatIsOff() throws {
        let day = try face(try text("snapshot-day"))
        XCTAssertEqual(day, WatchFace(name: "Left", temp: "Off", state: "Tap power to turn on", short: "Off", on: false, changesInS: day.changesInS))
        XCTAssertEqual(day.main, "Off")
        XCTAssertEqual(day.freshForS, 1800)
        let skipped = try face(try text("snapshot-skip"), person: "p2")
        XCTAssertEqual(skipped.state, "Off tonight"); XCTAssertEqual(skipped.short, "Off"); XCTAssertEqual(skipped.temp, "Off")
        let paused = try face(try changed("snapshot-day", night: ["state": "paused"]))
        XCTAssertEqual(paused.state, "Paused"); XCTAssertEqual(paused.short, "Paused")
    }

    func testAFlashCountsDownOnTheServersClock() throws {
        let f = try face(try text("snapshot-flash"))
        XCTAssertEqual(f.name, "Left")
        XCTAssertEqual(f.temp, "55°")
        XCTAssertEqual(f.state, "Hot flash · 15 min")
        XCTAssertEqual(f.short, "Hot 15m")
        XCTAssertEqual(f.main, "Hot 15m")
        XCTAssertEqual(f.flashKind, "hot")
        XCTAssertEqual(f.extendMin, 5)
        XCTAssertEqual(Double(f.flashLeftMs), 899_998, accuracy: 2)
        XCTAssertEqual(f.freshForS, 600, "not later than ten minutes from now")
        // four seconds old: four seconds less
        XCTAssertEqual(Double(try face(try text("snapshot-flash"), ageMs: 4_000).flashLeftMs), 895_998, accuracy: 2)
        // a cold one, about to end
        let cold = try face(try changed("snapshot-flash", night: ["flash": ["kind": "cold", "end": 1798601770.2393231 + 20] as [String: Any]]))
        XCTAssertEqual(cold.state, "Cold flash · 1 min"); XCTAssertEqual(cold.short, "Cold 1m")
        XCTAssertEqual(cold.extendMin, 5, "from the cold flash's own setting")
        XCTAssertNil(try face(try changed("snapshot-flash", settings: ["hot_flash": [String: Any]()])).extendMin, "the server didn't say")
        XCTAssertEqual(cold.freshForS, 30, "not sooner than half a minute")
        // over: no flash any more
        let over = try face(try text("snapshot-flash"), ageMs: 900_000)
        XCTAssertNil(over.flashKind); XCTAssertEqual(over.flashLeftMs, 0); XCTAssertEqual(over.state, "Cooling")
    }

    func testTheCountdownCanBeDrawnAheadOfTime() throws {
        let f = try face(try text("snapshot-flash"))
        XCTAssertEqual(f.later(byMs: 60_000)?.state, "Hot flash · 14 min")
        XCTAssertEqual(f.later(byMs: 60_000)?.short, "Hot 14m")
        XCTAssertEqual(f.later(byMs: 840_000)?.state, "Hot flash · 1 min")
        XCTAssertNil(f.later(byMs: 900_000), "over by then")
        XCTAssertNil(try face(try text("snapshot-night")).later(byMs: 60_000), "nothing to count down")
    }

    func testTheFramesOfATimeline() throws {
        // nothing running: as it is, for half an hour
        let night = try face(try text("snapshot-night"))
        let quiet = night.frames()
        XCTAssertEqual(quiet[0], WatchFace.Frame(afterS: 0, face: night, note: nil))
        XCTAssertEqual(quiet[1].afterS, 1800)
        XCTAssertTrue(quiet[1].face.old)
        // the words after a press stay for a few seconds
        let said = night.frames(note: "Off for tonight")
        XCTAssertEqual(Array(said[0...1]), [WatchFace.Frame(afterS: 0, face: night, note: "Off for tonight"), WatchFace.Frame(afterS: 8, face: night, note: nil)])
        XCTAssertEqual(Array(said[2...]), Array(quiet[1...]))
        // a flash counts down by itself: one frame for each minute less
        let flash = try face(try text("snapshot-flash"))
        let frames = flash.frames()
        let counting = frames.filter { $0.face.flashLeftMs > 0 }
        XCTAssertEqual(counting.map(\.face.short), (1...15).reversed().map { "Hot \($0)m" })
        XCTAssertEqual(counting, Array(frames[0..<15]))
        XCTAssertEqual(frames[0].afterS, 0)
        XCTAssertEqual(frames[1].afterS, 59.997, accuracy: 0.002, "when 14 minutes are left")
        XCTAssertEqual(frames[14].afterS, 839.997, accuracy: 0.002, "when one minute is left")
        XCTAssertTrue(frames.allSatisfy { $0.note == nil })
        // both at once: the words go first
        let both = flash.frames(note: "Hot flash started")
        XCTAssertEqual(both.count, frames.count + 1)
        XCTAssertEqual(both[0].note, "Hot flash started"); XCTAssertEqual(both[1].afterS, 8); XCTAssertNil(both[1].note)
        XCTAssertEqual(both[1].face.short, "Hot 15m")
        XCTAssertEqual(both[2].face.short, "Hot 14m")
        // a page that stands in for the bed says the same as long as it is there
        XCTAssertEqual(WatchFace.signIn.frames().count, 1)
        XCTAssertEqual(WatchFace.unreachable.frames().count, 1)
    }

    /// A flash that ends while the watch does not let the widget ask: not "1 min" for good.
    func testAFlashThatEndsBeforeTheNextReading() throws {
        let frames = try face(try text("snapshot-flash")).frames()
        let over = frames[15]
        XCTAssertEqual(over.afterS, 899.997, accuracy: 0.002)
        XCTAssertEqual(over.face.state, "Easing back")
        XCTAssertEqual(over.face.temp, "–", "what it is easing back to was not said")
        XCTAssertEqual(over.face.main, "–")
        XCTAssertEqual(over.face.flashLeftMs, 0); XCTAssertNil(over.face.flashKind); XCTAssertNil(over.face.extendMin)
        XCTAssertFalse(over.face.old)
        // eased back five minutes later: from then on it only says how old it is
        XCTAssertEqual(frames[16].afterS, 1199.997, accuracy: 0.002)
        XCTAssertEqual(frames[16].face.state, "Updated 20 min ago")
        XCTAssertEqual(frames[16].face.temp, "–")
        // its last seconds
        let ending = try face(try text("snapshot-flash"), ageMs: 880_000)
        XCTAssertEqual(ending.short, "Hot 1m")
        XCTAssertEqual(ending.frames()[1].afterS, 20, accuracy: 0.01)
        XCTAssertEqual(ending.frames()[1].face.state, "Easing back")
        // a flash without an easing: the side is on, and no more is known
        let short = try face(try changed("snapshot-flash", night: ["flash": ["kind": "cold", "end": 1798601770.2393231 + 20] as [String: Any]]))
        XCTAssertEqual(short.frames()[1].face.state, "On")
    }

    /// The watch may leave a widget alone for hours: an old reading is not shown as how the bed is now.
    func testAnOldReadingSaysHowOldItIs() throws {
        let night = try face(try text("snapshot-night"))
        func at(_ s: Double, _ f: WatchFace) -> WatchFace { f.frames().last { $0.afterS <= s }!.face }
        XCTAssertEqual(at(1799, night), night)
        let old = at(1800, night)
        XCTAssertEqual(old.temp, "66°"); XCTAssertEqual(old.state, "Updated 30 min ago")
        XCTAssertEqual(old.described, "Left: 66°, Updated 30 min ago")
        XCTAssertEqual(old.main, "–", "no room to say how old it is, so nothing is said")
        XCTAssertEqual(old.short, "30 min ago")
        XCTAssertFalse(old.on, "not in the colour of a side that is on")
        // Deep began after 33 minutes: the temperature is surely another one now
        XCTAssertEqual(at(2_004, night).temp, "66°")
        XCTAssertEqual(at(2_006, night).temp, "–")
        XCTAssertEqual(at(2_101, night).state, "Updated 35 min ago")
        XCTAssertEqual(at(5_400, night).state, "Updated 2 h ago")
        XCTAssertEqual(at(3 * 3600, night).state, "Updated 3 h ago")
        XCTAssertEqual(at(40 * 3600, night).state, "Updated 24 h ago")
        // off: an hour, then the same, and after two hours not even that
        let day = try face(try text("snapshot-day"))
        XCTAssertEqual(at(3_599, day), day)
        XCTAssertEqual(at(3_600, day).temp, "Off"); XCTAssertEqual(at(3_600, day).state, "Updated 60 min ago"); XCTAssertEqual(at(3_600, day).main, "–")
        XCTAssertEqual(at(7_199, day).temp, "Off")
        XCTAssertEqual(at(7_200, day).temp, "–")
        // a change that is near: asked just after it, and old ten minutes later
        let soon = WatchFace(name: "Left", temp: "66°", state: "Cooling", short: "Cooling", on: true, changesInS: 120)
        XCTAssertEqual(soon.freshForS, 130)
        XCTAssertEqual(soon.oldAfterS, 720)
        XCTAssertEqual(at(719, soon), soon)
        XCTAssertEqual(at(720, soon).temp, "–"); XCTAssertEqual(at(720, soon).state, "Updated 12 min ago")
        // the frames come one after the other, and not too many for the watch
        for f in [night, day, soon, try face(try text("snapshot-flash"))] {
            let times = f.frames(note: "x").map(\.afterS)
            XCTAssertEqual(times, times.sorted()); XCTAssertEqual(Set(times).count, times.count)
            XCTAssertLessThan(times.count, 80)
        }
    }

    /// A key the server refused is not tried every half hour, day and night.
    func testNotSignedInIsNotAskedForOverAndOver() {
        XCTAssertEqual(WatchFace.signIn.freshForS, 21_600)
        XCTAssertEqual(WatchFace.signInAgain.freshForS, 21_600)
        XCTAssertEqual(WatchFace.unreachable.freshForS, 1800)
    }

    /// The line above the time has room for about twenty letters.
    func testTheShortestLine() throws {
        XCTAssertEqual(try face(try text("snapshot-night")).brief, "66° · Cooling")
        XCTAssertEqual(try face(try text("snapshot-flash")).brief, "55° · Hot 15m")
        XCTAssertEqual(try face(try text("snapshot-day")).brief, "Off")
        XCTAssertEqual(try face(try changed("snapshot-day", night: ["state": "paused"])).brief, "Off · Paused")
        XCTAssertEqual(try face(try text("snapshot-night")).aged(2_100).brief, "35 min ago")
        XCTAssertEqual(try face(try text("snapshot-night")).aged(3 * 3_600).long, "Updated 3 h ago", "no dash in front of it")
        XCTAssertEqual(try face(try text("snapshot-flash")).flashOver().long, try face(try text("snapshot-flash")).flashOver().state)
        XCTAssertEqual(try face(try text("snapshot-flash")).flashOver().brief, try face(try text("snapshot-flash")).flashOver().state)
        XCTAssertEqual(WatchFace.signIn.brief, "Sign in")
        XCTAssertEqual(WatchFace.unreachable.brief, "–")
    }

    func testWhatStandsInForTheBed() async throws {
        let night = try text("snapshot-night")
        let ok = FakeTransport { _ in (200, night) }
        func api(_ t: FakeTransport, _ a: WatchAccess) -> WatchApi { WatchApi(access: { a }, transport: t, clock: { 0 }) }
        let none = await WatchFace.load(api(ok, .none), access: .none)
        XCTAssertEqual(none, WatchFace(name: "Ember & Tide", temp: "–", state: "Open the app on your phone to sign in", short: "Sign in", on: false, ok: false))
        XCTAssertTrue(ok.asked.isEmpty, "nothing is asked without a key")
        let fine = await WatchFace.load(api(ok, watchAccess), access: watchAccess)
        XCTAssertEqual(fine.temp, "66°"); XCTAssertTrue(fine.ok)
        let stranger = WatchAccess(server: watchAccess.server, token: watchAccess.token, person: "p9")
        let nobody = await WatchFace.load(api(ok, stranger), access: stranger)
        XCTAssertEqual(nobody, WatchFace(name: "Ember & Tide", temp: "–", state: "This account has no side", short: "–", on: false, ok: false))
        let refused = FakeTransport { _ in (401, "{}") }
        let out = await WatchFace.load(api(refused, watchAccess), access: watchAccess)
        XCTAssertEqual(out, WatchFace(name: "Ember & Tide", temp: "–", state: "Open the app on your phone to sign in again", short: "Sign in", on: false, ok: false))
        let silent = FakeTransport { _ in throw URLError(.timedOut) }
        let away = await WatchFace.load(api(silent, watchAccess), access: watchAccess)
        XCTAssertEqual(away, WatchFace(name: "Ember & Tide", temp: "–", state: "Can't reach your server", short: "–", on: false, ok: false))
    }
}
