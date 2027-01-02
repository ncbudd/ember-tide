import XCTest
@testable import EmberKit

// Apple Health: what is made of its samples, what is sent, and how far the marks move. The request bodies in
// Fixtures/health-bodies.json were all sent to a real server, which stored every point as it is written there.

private let hour = 3600.0
private let day = 86400.0
/// 23:00 in New York on 2026-12-29: the night of the examples.
private let bedtime = 1_798_603_200.0
/// 09:00 the next morning.
private let morning = bedtime + 10 * hour

private let watch = HealthSource(id: "com.apple.health.1A2B", name: "Left's Apple Watch", product: "Watch7,5")
private let phone = HealthSource(id: "com.apple.health.3C4D", name: "Left's iPhone", product: "iPhone17,1")
private let ring = HealthSource(id: "com.ouraring.oura", name: "Oura", product: "iPhone17,1")
private let scale = HealthSource(id: "com.withings.wiScaleNG", name: "Withings", product: "iPhone17,1")
private let pillow = HealthSource(id: "com.example.sleepapp", name: "A sleep app", product: "iPhone17,1")

private func at(_ start: Double, _ end: Double? = nil, _ value: Double = 0, _ source: HealthSource = watch, id: String? = nil) -> HealthSample {
    HealthSample(id: id ?? "\(source.id)-\(start)-\(end ?? start)-\(value)", start: start, end: end, value: value, source: source)
}
private func slept(_ from: Double, _ to: Double, _ value: HealthSleep.Value, _ source: HealthSource = watch) -> HealthSample {
    at(bedtime + from * 60, bedtime + to * 60, Double(value.rawValue), source)
}
private func piece(_ from: Double, _ to: Double, _ stage: HealthSleep.Stage) -> HealthSleep.Piece {
    .init(bedtime + from * 60, bedtime + to * 60, stage)
}

/// An Apple Health of made-up samples. The mark is how many of a kind have been handed over.
private final class Samples: HealthReader, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [HealthKind: [HealthSample]] = [:]
    private var totals: [HealthKind: [HealthHour]] = [:]
    private var problem: Error?

    func add(_ kind: HealthKind, _ samples: [HealthSample]) { lock.withLock { stored[kind, default: []] += samples } }
    func set(_ kind: HealthKind, _ hours: [HealthHour]) { lock.withLock { totals[kind] = hours } }
    func fail(_ error: Error?) { lock.withLock { problem = error } }

    func page(_ kind: HealthKind, since mark: Data?, from: Double, limit: Int) async throws -> HealthPage {
        try lock.withLock {
            if let problem { throw problem }
            let all = stored[kind] ?? []
            let done = mark.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
            var out: [HealthSample] = [], i = done
            while i < all.count, out.count < limit {
                if all[i].end >= from { out.append(all[i]) }
                i += 1
            }
            return HealthPage(out, next: Data("\(i)".utf8))
        }
    }
    func all(_ kind: HealthKind, from: Double, to: Double) async throws -> [HealthSample] {
        try lock.withLock {
            if let problem { throw problem }
            return (stored[kind] ?? []).filter { $0.end > from && $0.start < to }
        }
    }
    func hours(_ kind: HealthKind, from: Double, to: Double) async throws -> [HealthHour] {
        try lock.withLock {
            if let problem { throw problem }
            return (totals[kind] ?? []).filter { $0.start >= from && $0.start < to }
        }
    }
}

/// A server that takes everything, or says no when it is told to.
private final class Server: @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [(path: String, body: JSONValue)] = []
    private var rule: (String, JSONValue) -> Int? = { _, _ in nil }

    func refuse(_ rule: @escaping (String, JSONValue) -> Int?) { lock.withLock { self.rule = rule } }
    func forget() { lock.withLock { bodies = [] } }
    var all: [JSONValue] { lock.withLock { bodies.map(\.body) } }
    var paths: [String] { lock.withLock { bodies.map(\.path) } }
    /// Every point of one metric that was taken, in the order it came.
    func points(_ metric: String) -> [[Double]] {
        all.filter { $0["metric"].string == metric }.flatMap { $0["points"].array ?? [] }.map { ($0.array ?? []).compactMap(\.double) }
    }
    var nights: [JSONValue] { all.filter { !$0["segments"].isNull } }

    func take(_ path: String, _ body: JSONValue) throws -> JSONValue {
        try lock.withLock {
            if let status = rule(path, body) {
                throw APIError("no", write: true, status: status == 0 ? nil : status)
            }
            bodies.append((path, body))
            return ["ok": true, "stored": .number(Double(body["points"].array?.count ?? 0)), "rejected": [:], "warnings": [], "notes": [],
                    "rechecked": body["metric"].string == "hr" ? [["date": "2026-12-29"]] : []]
        }
    }
}

private final class Kept: @unchecked Sendable {
    private let lock = NSLock()
    private var value = HealthProgress()
    var progress: HealthProgress {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

final class HealthTests: XCTestCase {
    private let samples = Samples()
    private let server = Server()
    private let kept = Kept()

    @discardableResult
    private func sync(_ kinds: [HealthKind], now: Double = morning, again: Bool = false, asked: Bool = true) async -> HealthEngine.End {
        let server = self.server, kept = self.kept
        let engine = HealthEngine(reader: samples, send: { try server.take($0, $1) })
        let (after, end) = await engine.sync(kinds, for: "p1", from: kept.progress, now: now, again: again, asked: asked) { kept.progress = $0 }
        XCTAssertEqual(after, kept.progress, "what is kept is how things are")
        return end
    }
    private var report: HealthReport { kept.progress.report ?? HealthReport(at: 0) }

    // MARK: The bodies

    func testEveryKindSendsWhatTheServerTook() async throws {
        let wanted = try JSONValue(data: try fixture("health-bodies"))
        let t = bedtime
        samples.add(.hr, [at(t, nil, 58), at(t + 300.4, nil, 57.04), at(t + 600, t + 660, 60.26)])
        samples.add(.respRate, [at(t + 1800, nil, 14.5)])
        samples.add(.spo2, [at(t + 2400, nil, 0.97), at(t + 4200, nil, 0.955)])
        samples.add(.restingHr, [at(t - 23 * hour, t - 2 * hour, 54), at(t + hour, t + 9 * hour, 52)])
        samples.add(.bodyTemp, [at(t + 8 * hour, nil, 36.7801, scale)])
        samples.add(.exercise, [at(t - 2.75 * hour, t - 2 * hour, 30)])
        samples.add(.caffeine, [at(t - 7 * hour, nil, 80, byHandNoProduct), at(t - 6 * hour, nil, 0, byHandNoProduct)])
        samples.add(.weight, [at(t - 16 * hour, nil, 72.46, scale)])
        samples.set(.steps, [HealthHour(start: t - 9 * hour, total: 1203.7), HealthHour(start: t - 8 * hour, total: 377), HealthHour(start: t - 7 * hour, total: 0)])
        samples.set(.activeKcal, [HealthHour(start: t - 9 * hour, total: 63.38)])
        samples.add(.skinTemp, (1...5).map { at(t - Double($0) * day, t - Double($0) * day + 8 * hour, 35 + Double($0) / 100) } + [at(t, t + 8 * hour, 35.38)])
        samples.add(.sleep, [slept(10, 40, .core), slept(40, 90, .deep), slept(90, 95, .awake), slept(95, 155, .rem), slept(155, 480, .core),
                             slept(-30, 485, .inBed, phone)])
        for (name, want) in try XCTUnwrap(wanted.object) {
            let kind = try XCTUnwrap(HealthKind(rawValue: name))
            server.forget()
            let end = await sync([kind])
            XCTAssertEqual(end, .done)
            XCTAssertEqual(server.paths, ["/api/people/p1/\(want["route"].string ?? "")"], name)
            XCTAssertEqual(server.all, [want["body"]], name)
        }
        XCTAssertEqual(wanted.object?.count, HealthKind.allCases.filter(\.canShare).count, "every kind that is shared has its example")
    }
    private let byHandNoProduct = HealthSource(id: "com.apple.Health", name: "Health")

    func testHeartRateVariabilityStaysOnThePhone() async {
        samples.add(.hrv, [at(bedtime, nil, 80)])
        await sync([.hrv])
        XCTAssertEqual(server.all, [])
        XCTAssertFalse(HealthKind.usual.contains(.hrv))
        var choices = HealthChoices()
        choices.on.insert(.hrv)
        XCTAssertFalse(choices.shared.contains(.hrv), "also when an old choice says so")
        XCTAssertEqual(HealthKind.usual.count, 7)
        XCTAssertTrue(HealthKind.usual.isDisjoint(with: HealthKind.day))
    }

    func testNoPersonalDeviceNameLeavesThePhone() {
        XCTAssertEqual(watch.device, "Apple Watch")
        XCTAssertEqual(phone.device, "iPhone")
        XCTAssertEqual(HealthSource(id: "com.apple.health.9", name: "Left's Watch").device, "Apple Watch")
        XCTAssertEqual(HealthSource(id: "com.apple.Health", name: "Health").device, "Apple Health")
        XCTAssertEqual(ring.device, "Oura")
        XCTAssertEqual(HealthSource(id: "com.garmin.connect.mobile", name: "Connect").device, "Garmin")
        XCTAssertEqual(pillow.device, "A sleep app")
        XCTAssertEqual(HealthSource(id: "org.example.app", name: "  ").device, "Another app")
        XCTAssertEqual(HealthSource(id: "org.example.app", name: String(repeating: "x", count: 80)).device.count, 60)
        XCTAssertEqual([watch, ring, pillow, phone].map(\.rank), [0, 0, 1, 2])
    }

    /// The server takes 60 code points, and one emoji can be several of them.
    func testALongNameFitsTheServer() {
        func device(_ name: String) -> String { HealthSource(id: "org.example.app", name: name).device }
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"      // seven code points, one character
        XCTAssertEqual(family.count, 1)
        XCTAssertEqual(device(String(repeating: family, count: 12)), String(repeating: family, count: 8))
        XCTAssertEqual(device(String(repeating: "e\u{301}", count: 40)), String(repeating: "e\u{301}", count: 30))
        XCTAssertEqual(device(String(repeating: "x", count: 57) + family), String(repeating: "x", count: 57), "never half a character")
        XCTAssertEqual(device("a" + String(repeating: "\u{301}", count: 80)), "Another app", "not even the first one fits")
    }

    func testOnePointForEachSecond() {
        let p = HealthBodies.points(.hr, [at(bedtime + 0.2, nil, 60, id: "b"), at(bedtime, nil, 61, id: "a"), at(bedtime + 2, nil, .nan)])
        XCTAssertEqual(p.map(\.t), [bedtime])
        XCTAssertEqual(p.map(\.v), [60])
    }

    func testManyReadingsGoInSeveralRequests() {
        let points = (0..<45_000).map { (t: bedtime + Double($0), v: 60.0) }
        XCTAssertEqual(HealthBodies.readings(.hr, device: "Apple Watch", points).map { $0["points"].array?.count }, [20_000, 20_000, 5_000])
        XCTAssertEqual(HealthBodies.readings(.hr, device: "Apple Watch", []).count, 0)
    }

    // MARK: Marks

    func testNothingIsSentTwice() async {
        samples.add(.hr, [at(bedtime, nil, 58), at(bedtime + 300, nil, 57)])
        await sync([.hr])
        XCTAssertEqual(server.points("hr").count, 2)
        XCTAssertEqual(report.stored["hr"], 2)
        XCTAssertEqual(report.rechecked, ["2026-12-29"])
        server.forget()
        await sync([.hr], now: morning + hour)
        XCTAssertEqual(server.all, [])
        // one that was measured in the night but only arrives now
        samples.add(.hr, [at(bedtime + 150, nil, 59)])
        await sync([.hr], now: morning + 2 * hour)
        XCTAssertEqual(server.points("hr"), [[bedtime + 150, 59]])
    }

    func testMarksWaitForTheServer() async throws {
        samples.add(.hr, [at(bedtime, nil, 58)])
        server.refuse { _, _ in 0 }
        var end = await sync([.hr, .respRate])
        XCTAssertEqual(end, .away)
        XCTAssertNil(kept.progress.cursors[.hr]?.anchor, "the mark did not move")
        XCTAssertNil(kept.progress.cursors[.respRate], "and the rest was not tried")
        XCTAssertNil(kept.progress.synced)
        XCTAssertEqual(kept.progress.trouble, "Couldn't reach your server. The rest goes with the next sync.")
        XCTAssertEqual(kept.progress.newest, [:], "nothing has arrived")
        for status in [500, 503, 429] {
            server.refuse { _, _ in status }
            end = await sync([.hr])
            XCTAssertEqual(end, .away, "\(status)")
        }
        // three days later the server is back: the first week still counts from when it was switched on
        samples.add(.hr, [at(bedtime - 6 * day, nil, 61)])
        server.refuse { _, _ in nil }
        end = await sync([.hr], now: morning + 3 * day)
        XCTAssertEqual(end, .done)
        XCTAssertEqual(server.points("hr"), [[bedtime - 6 * day, 61], [bedtime, 58]])
        XCTAssertNil(kept.progress.trouble)
        XCTAssertEqual(kept.progress.synced, morning + 3 * day)
    }

    func testAPhoneThatWasOffCatchesUpPageByPage() async {
        let many = (0..<12_000).map { at(bedtime - 4 * day + Double($0) * 20, nil, 60, id: "\($0)") }
        samples.add(.hr, many)
        // the server goes away after two pages
        let asked = Counter()
        server.refuse { _, _ in asked.next() > 2 ? 0 : nil }
        var end = await sync([.hr])
        XCTAssertEqual(end, .away)
        XCTAssertEqual(server.all.map { $0["points"].array?.count }, [5000, 5000])
        XCTAssertEqual(report.stored["hr"], 10_000, "what did arrive is reported")
        server.refuse { _, _ in nil }
        end = await sync([.hr], now: morning + hour)
        XCTAssertEqual(end, .done)
        XCTAssertEqual(server.all.map { $0["points"].array?.count }, [5000, 5000, 2000])
        XCTAssertEqual(server.points("hr").map { $0[0] }, many.map(\.start), "all of them, once each, in order")
    }

    func testOneDeviceTakenAndTheOtherNot() async {
        samples.add(.hr, [at(bedtime, nil, 58), at(bedtime + 60, nil, 55, ring)])
        server.refuse { _, body in body["device"].string == "Oura" ? 0 : nil }
        await sync([.hr])
        XCTAssertEqual(server.all.map { $0["device"].string }, ["Apple Watch"])
        XCTAssertEqual(kept.progress.cursors[.hr]?.taken.count, 1)
        server.forget()
        server.refuse { _, _ in nil }
        samples.add(.hr, [at(bedtime + 120, nil, 59)])
        await sync([.hr])
        XCTAssertEqual(server.points("hr"), [[bedtime + 120, 59], [bedtime + 60, 55]], "the watch's first one is not sent again")
        XCTAssertEqual(kept.progress.cursors[.hr]?.taken, [])
    }

    func testAKindTheServerCannotTakeDoesNotHoldUpTheOthers() async {
        samples.add(.hr, [at(bedtime, nil, 58)])
        samples.add(.respRate, [at(bedtime, nil, 14)])
        server.refuse { _, body in body["metric"].string == "hr" ? 422 : nil }
        let end = await sync([.hr, .respRate])
        XCTAssertEqual(end, .done)
        XCTAssertEqual(server.points("resp_rate").count, 1)
        XCTAssertEqual(report.warnings, ["Heart rate: your server couldn't take it (no)."])
        XCTAssertNil(kept.progress.cursors[.hr]?.anchor)
    }

    func testSignedOutAndNotAllowed() async {
        samples.add(.hr, [at(bedtime, nil, 58)])
        server.refuse { _, _ in 401 }
        var end = await sync([.hr])
        XCTAssertEqual(end, .signedOut)
        XCTAssertEqual(kept.progress.trouble, "Sign in again to go on sharing.")
        server.refuse { _, _ in 403 }
        end = await sync([.hr])
        XCTAssertEqual(end, .refused("no"))
        XCTAssertEqual(kept.progress.trouble, "Your server didn't take it: no.")
    }

    /// What the server says about who is there is heard before the first reading leaves the phone.
    func testNothingLeavesThePhoneWhenSignedOutOrInTheDemo() async {
        samples.add(.hr, [at(bedtime, nil, 58)])
        let closed: [(String, HealthEngine.End)] = [
            (#"{"enabled":true,"me":null}"#, .signedOut),
            (#"{"enabled":false,"demo":true,"me":{"role":"viewer","person":null}}"#, .refused("this is the demo")),
        ]
        for (state, wanted) in closed {
            let there = FakeTransport { r in (200, r.httpMethod == "POST" ? #"{"stored":1}"# : state) }
            let engine = HealthEngine(reader: samples, send: HealthEngine.sender(APIClient(session: makeSession(), transport: there)))
            let (after, end) = await engine.sync([.hr, .sleep], for: "p1", from: HealthProgress(), now: morning) { _ in }
            XCTAssertEqual(end, wanted)
            XCTAssertEqual(there.asked, ["GET https://sleep.example.com/api/auth/state"], state)
            XCTAssertNil(after.cursors[.hr]?.anchor, "it all still has to go")
            XCTAssertNil(after.synced)
        }
        for state in [#"{"enabled":true,"me":{"role":"owner","person":"p1"}}"#, #"{"enabled":false,"demo":false,"me":{"role":"owner","person":null}}"#] {
            let there = FakeTransport { r in (200, r.httpMethod == "POST" ? #"{"stored":1}"# : state) }
            let engine = HealthEngine(reader: samples, send: HealthEngine.sender(APIClient(session: makeSession(), transport: there)))
            let (_, end) = await engine.sync([.hr], for: "p1", from: HealthProgress(), now: morning) { _ in }
            XCTAssertEqual(end, .done)
            XCTAssertTrue(there.asked.contains("POST https://sleep.example.com/api/people/p1/wearable"), state)
        }
    }

    /// Signed out, or off to another server, while a sync is on its way: the rest of it stays on the phone.
    func testASyncEndsWithTheSignInItBeganWith() async throws {
        func sent(_ meanwhile: @escaping (Session) -> Void) async throws -> [String] {
            let session = makeSession()
            session.serverId = "one"
            let there = FakeTransport { r in
                if r.httpMethod == "POST" { meanwhile(session) }
                return (200, "{}")
            }
            let send = HealthEngine.sender(APIClient(session: session, transport: there))
            _ = try await send("/first", [:])
            do { _ = try await send("/second", [:]) } catch is CancellationError {}
            return there.asked.filter { $0.hasPrefix("POST ") }
        }
        let first = "POST https://sleep.example.com/first"
        var posts = try await sent { _ in }
        XCTAssertEqual(posts, [first, "POST https://sleep.example.com/second"])
        posts = try await sent { $0.token = "" }
        XCTAssertEqual(posts, [first], "signed out")
        posts = try await sent { $0.token = "someone-else" }
        XCTAssertEqual(posts, [first], "signed in as somebody else")
        posts = try await sent { $0.server = "https://demo.example.com"; $0.serverId = "two" }
        XCTAssertEqual(posts, [first], "another server")
        posts = try await sent { $0.server = "https://bed.example.com" }
        XCTAssertEqual(posts, [first, "POST https://bed.example.com/second"], "the same server at another address")
    }

    func testALockedPhoneIsNoTrouble() async {
        samples.add(.hr, [at(bedtime, nil, 58)])
        samples.fail(HealthReadProblem.locked)
        var end = await sync([.hr], asked: false)
        XCTAssertEqual(end, .locked)
        XCTAssertNil(kept.progress.trouble)
        XCTAssertNil(kept.progress.report)
        samples.fail(HealthReadProblem.failed("a reason"))
        end = await sync([.hr])
        XCTAssertEqual(end, .done)
        XCTAssertEqual(report.warnings, ["Heart rate: couldn't be read from Apple Health (a reason)."])
        samples.fail(nil)
        await sync([.hr])
        XCTAssertEqual(server.points("hr").count, 1)
    }

    func testAQuietSyncWithNothingNewKeepsTheLastReport() async {
        samples.add(.hr, [at(bedtime, nil, 58)])
        await sync([.hr])
        let first = report
        await sync([.hr], now: morning + 3 * hour, asked: false)
        XCTAssertEqual(report, first)
        XCTAssertEqual(kept.progress.synced, morning + 3 * hour)
        await sync([.hr], now: morning + 4 * hour)
        XCTAssertEqual(HealthWords.summary(report), "Nothing new since the last sync.")
    }

    func testTheLastSevenDaysAgain() async {
        samples.add(.hr, [at(bedtime - 6.5 * day, nil, 61), at(bedtime, nil, 58)])
        samples.set(.steps, [HealthHour(start: bedtime - 9 * hour, total: 500)])
        await sync([.hr, .steps])
        let mark = kept.progress.cursors[.hr]
        XCTAssertEqual(server.points("hr").count, 2)
        server.forget()
        await sync([.hr, .steps], now: morning + day, again: true)
        XCTAssertEqual(server.points("hr"), [[bedtime, 58]], "seven days, not eight")
        XCTAssertEqual(server.points("steps"), [[bedtime - 8 * hour, 500]])
        XCTAssertEqual(kept.progress.cursors[.hr], mark, "the mark stays where it is")
        server.forget()
        await sync([.hr, .steps], now: morning + day + hour)
        XCTAssertEqual(server.all, [])
    }

    func testHowFarBack() {
        XCTAssertEqual(HealthPlan.from(now: morning, last: nil, again: false), morning - 7 * day)
        XCTAssertEqual(HealthPlan.from(now: morning, last: morning - hour, again: false), morning - 2 * day)
        XCTAssertEqual(HealthPlan.from(now: morning, last: morning - 5 * day, again: false), morning - 5 * day - 2 * hour)
        XCTAssertEqual(HealthPlan.from(now: morning, last: morning - 90 * day, again: false), morning - 30 * day)
        XCTAssertEqual(HealthPlan.from(now: morning, last: morning - 5 * day, again: true), morning - 7 * day)
    }

    func testReadingsOlderThanAMonthAreLeftAlone() async {
        await sync([.hr])
        samples.add(.hr, [at(bedtime - 200 * day, nil, 61), at(bedtime + 40 * day, nil, 58)])
        await sync([.hr], now: morning + 40 * day)
        XCTAssertEqual(server.points("hr"), [[bedtime + 40 * day, 58]])
    }

    // MARK: Hours

    func testAnHourThatGrewGoesAgain() async {
        let first = bedtime - 9 * hour
        samples.set(.steps, [HealthHour(start: first, total: 500), HealthHour(start: morning - hour, total: 80), HealthHour(start: morning, total: 12)])
        await sync([.steps], now: morning + 600)
        XCTAssertEqual(server.points("steps"), [[first + hour, 500], [morning, 80]], "not the hour that is still going on")
        server.forget()
        await sync([.steps], now: morning + 1200)
        XCTAssertEqual(server.all, [])
        samples.set(.steps, [HealthHour(start: first, total: 900), HealthHour(start: morning - hour, total: 80), HealthHour(start: morning, total: 30)])
        await sync([.steps], now: morning + hour + 60)
        XCTAssertEqual(server.points("steps"), [[first + hour, 900], [morning + hour, 30]])
        XCTAssertEqual(server.all.first?["device"].string, "Apple Health")
        server.forget()
        samples.set(.steps, [HealthHour(start: first, total: 0)])
        await sync([.steps], now: morning + hour + 120)
        XCTAssertEqual(server.points("steps"), [[first + hour, 0]], "taken back in Apple Health")
    }

    // MARK: Sleep

    func testOneNightOnceHoweverManyWatched() {
        let watchNight = [slept(0, 60, .core), slept(60, 120, .deep), slept(120, 420, .rem)]
        let ringNight = [slept(-20, 200, .core, ring), slept(200, 440, .deep, ring)]
        let app = [slept(-10, 430, .deep, pillow)]
        let bed = [slept(-60, 470, .inBed, phone), slept(-15, 430, .asleep, phone)]
        let (staged, plain) = HealthSleep.nights(bed + app + ringNight + watchNight)
        XCTAssertEqual(Set(staged.map(\.device)), ["Apple Watch", "Oura", "A sleep app"])
        XCTAssertEqual(plain, [HealthSleep.Span(bedtime - 15 * 60, bedtime + 430 * 60)])
        // two that both wear a watch and a ring: the one that saw more sleep
        XCTAssertEqual(HealthSleep.chosen(staged).map(\.device), ["Oura"])
        let two = HealthSleep.nights(bed + app + watchNight).staged
        let kept = HealthSleep.chosen(two)
        XCTAssertEqual(kept.map(\.device), ["Apple Watch"], "a watch before another app, also when that saw more")
        XCTAssertEqual(kept[0].pieces, [piece(0, 60, .light), piece(60, 120, .deep), piece(120, 420, .rem)])
        XCTAssertEqual(HealthSleep.bare(plain, kept), [], "the phone's own guess lies under the watch's night")
        XCTAssertEqual(HealthSleep.bare(plain, []).count, 1)
    }

    func testAWatchThatRanEmpty() {
        let (staged, _) = HealthSleep.nights([slept(0, 60, .core), slept(60, 150, .deep), slept(5, 100, .core, ring), slept(100, 480, .rem, ring)])
        let kept = HealthSleep.chosen(staged)
        // the ring saw more sleep, so it is the one, and the watch lies under it
        XCTAssertEqual(kept.map(\.device), ["Oura"])
        let (other, _) = HealthSleep.nights([slept(0, 60, .core), slept(60, 150, .deep), slept(5, 100, .core, pillow), slept(100, 480, .rem, pillow)])
        let filled = HealthSleep.chosen(other)
        XCTAssertEqual(filled.map(\.device), ["Apple Watch", "A sleep app"])
        XCTAssertEqual(filled[1].pieces, [piece(150, 480, .rem)], "only from where the watch stopped")
        noOverlap(filled)
    }

    private func noOverlap(_ nights: [HealthSleep.Night], file: StaticString = #filePath, line: UInt = #line) {
        let all = nights.flatMap(\.pieces).sorted { $0.start < $1.start }
        for (a, b) in zip(all, all.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start, file: file, line: line) }
    }

    func testOverlapsWithinOneDevice() {
        let (staged, plain) = HealthSleep.nights([slept(0, 400, .asleep, pillow), slept(30, 90, .deep, pillow), slept(80, 120, .rem, pillow), slept(200, 210, .awake, pillow)])
        XCTAssertEqual(plain, [])
        XCTAssertEqual(staged.first?.pieces, [piece(0, 30, .light), piece(30, 80, .deep), piece(80, 120, .rem), piece(120, 200, .light),
                                              piece(200, 210, .awake), piece(210, 400, .light)])
    }

    func testANapIsASleepOfItsOwn() {
        let (staged, _) = HealthSleep.nights([slept(0, 400, .core), slept(521, 560, .core), slept(600, 640, .rem)])
        XCTAssertEqual(staged.sorted { $0.start < $1.start }.map(\.pieces.count), [1, 2])
        XCTAssertEqual(HealthSleep.nights([slept(0, 400, .inBed), slept(0, 5, .awake)]).staged, [])
        XCTAssertEqual(HealthSleep.nights([slept(0, 400, .inBed), slept(0, 5, .awake)]).plain, [])
    }

    func testANightIsSentOnceAndAgainWhenItGrew() async {
        samples.add(.sleep, [slept(0, 200, .core)])
        await sync([.sleep], now: bedtime + 4 * hour)
        XCTAssertEqual(server.nights.count, 1)
        XCTAssertEqual(report.stored["sleep_sessions"], 1)
        await sync([.sleep], now: bedtime + 5 * hour)
        XCTAssertEqual(server.nights.count, 1)
        samples.add(.sleep, [slept(200, 480, .rem)])
        await sync([.sleep])
        XCTAssertEqual(server.nights.count, 2)
        XCTAssertEqual(server.nights.last?["segments"].array?.count, 2)
        // two days on it is out of sight, and still not sent again
        for d in 1...4 { await sync([.sleep], now: morning + Double(d) * day) }
        XCTAssertEqual(server.nights.count, 2)
        XCTAssertEqual(kept.progress.nights.count, 1)
    }

    func testTheWatchsNightArrivesAfterTheRings() async throws {
        samples.add(.sleep, [slept(-20, 20, .core, pillow), slept(20, 495, .deep, pillow)])
        await sync([.sleep])
        samples.add(.sleep, [slept(0, 60, .core), slept(60, 480, .rem)])
        await sync([.sleep], now: morning + hour)
        XCTAssertEqual(server.nights.count, 2)
        let second = try XCTUnwrap(server.nights.last)
        XCTAssertEqual(second["label"].string, "Apple Watch · Apple Health")
        let pieces = (second["segments"].array ?? []).map { s -> [Double] in
            [((s["start"].double ?? 0) - bedtime) / 60, ((s["end"].double ?? 0) - bedtime) / 60]
        }
        XCTAssertEqual(pieces, [[-20, 0], [0, 60], [60, 480], [480, 495]], "over all of the first one, so nothing of it stays behind")
        await sync([.sleep], now: morning + 2 * hour)
        XCTAssertEqual(server.nights.count, 2, "and then it is settled")
    }

    func testNightsWithoutStages() async {
        samples.add(.sleep, [slept(0, 400, .asleep, phone), slept(-1440, -1000, .asleep, phone), slept(-1430, -1010, .asleep, pillow)])
        await sync([.sleep])
        XCTAssertEqual(server.all, [])
        XCTAssertEqual(report.notes, ["2 nights of sleep came without sleep stages, so the bed's estimate is used for those nights."])
    }

    func testANightTheServerCannotUse() async {
        samples.add(.sleep, [slept(0, 400, .core)])
        let asked = Counter()
        server.refuse { _, _ in _ = asked.next(); return 400 }
        let end = await sync([.sleep])
        XCTAssertEqual(end, .done)
        XCTAssertEqual(report.notes, ["A night of sleep from Apple Watch couldn't be used, so the bed's estimate is shown for it."])
        await sync([.sleep], now: morning + hour)
        XCTAssertEqual(asked.count, 1, "not offered again")
        // a server that is only away gets it later
        server.refuse { _, _ in _ = asked.next(); return 502 }
        samples.add(.sleep, [slept(400, 420, .rem)])
        await sync([.sleep], now: morning + 2 * hour)
        server.refuse { _, _ in nil }
        await sync([.sleep], now: morning + 3 * hour)
        XCTAssertEqual(server.nights.count, 1)
    }

    /// The night the clocks go back has an hour twice; seconds since 1970 have no such hour.
    func testTheNightTheClocksChange() {
        let night = 1_793_502_000.0          // 23:00 in New York on 2026-10-31
        let (staged, _) = HealthSleep.nights([at(night, night + 9 * hour, 3)])
        XCTAssertEqual(staged.first.map { $0.end - $0.start }, 9 * hour)
    }

    // MARK: Wrist temperature

    func testWristTemperatureAgainstTheNightsBefore() async {
        func night(_ i: Int, _ c: Double, _ source: HealthSource = watch) -> HealthSample { at(bedtime + Double(i) * day, bedtime + Double(i) * day + 8 * hour, c, source) }
        samples.add(.skinTemp, (0..<4).map { night(-4 + $0, 35 + Double($0) / 10) })
        await sync([.skinTemp], now: morning - day)
        XCTAssertEqual(server.all, [])
        XCTAssertEqual(report.notes, ["Skin temperature: 4 of 5 nights so far. After that each new night is compared with them."])
        samples.add(.skinTemp, [night(0, 35.4), night(1, 36.6)])
        await sync([.skinTemp], now: morning + day)
        XCTAssertEqual(server.points("temp_dev"), [[bedtime + day + 8 * hour, 1.4]], "35.2 is the middle of the five before")
        XCTAssertEqual(server.all.first?["device"].string, "Apple Watch")
        await sync([.skinTemp], now: morning + day + hour)
        XCTAssertEqual(server.all.count, 1)
        // another watch reads at another level: it starts from its own nights
        let other = HealthSource(id: "com.apple.health.77", name: "New", product: "Watch8,1")
        samples.add(.skinTemp, [night(2, 33.9, other)])
        await sync([.skinTemp], now: morning + 2 * day)
        XCTAssertEqual(server.all.count, 1)
    }

    func testANapDoesNotCountAsANight() {
        let nights = HealthTemps.nights([at(bedtime, bedtime + 8 * hour, 35), at(bedtime + 14 * hour, bedtime + 15 * hour, 33)])
        XCTAssertEqual(nights.first?.map(\.value), [35])
    }

    // MARK: Who and where

    func testTheOwner() {
        let home = HealthOwner(address: "http://192.168.1.20:8790", server: "abc", person: "p1")
        XCTAssertTrue(home.isSame(as: HealthOwner(address: "https://sleep.example.com", server: "abc", person: "p1")), "only the address changed")
        XCTAssertTrue(home.isSame(as: HealthOwner(address: "http://192.168.1.20:8790", server: nil, person: "p1")))
        XCTAssertFalse(home.isSame(as: HealthOwner(address: "https://sleep.example.com", server: nil, person: "p1")))
        XCTAssertFalse(home.isSame(as: HealthOwner(address: "https://sleep.example.com", server: "xyz", person: "p1")))
        XCTAssertFalse(home.isSame(as: HealthOwner(address: "http://192.168.1.20:8790", server: "abc", person: "p2")))
    }

    /// Whose readings these are, whichever side of the bed the app shows; and what stands in for the button.
    func testForWhomAppleHealthIsRead() {
        typealias Words = HealthWords
        // sign-in on: the account's own, also while the owner looks at the other side
        XCTAssertEqual(Words.reader(signInOn: true, role: "owner", account: "p1", me: "p1", demo: false), .mine("p1"))
        XCTAssertEqual(Words.reader(signInOn: true, role: "owner", account: "p1", me: "p2", demo: false), .mine("p1"))
        XCTAssertEqual(Words.reader(signInOn: true, role: "sleeper", account: "p2", me: "p2", demo: false), .mine("p2"))
        // on the way out the app lets go of the person first
        XCTAssertEqual(Words.reader(signInOn: true, role: "owner", account: "p1", me: nil, demo: false), .signedOut)
        XCTAssertEqual(Words.reader(signInOn: true, role: nil, account: nil, me: "p1", demo: false), .signedOut)
        // an owner without a side may send for either; the server takes nothing from these other two
        XCTAssertEqual(Words.reader(signInOn: true, role: "owner", account: nil, me: "p2", demo: false), .mine("p2"))
        XCTAssertEqual(Words.reader(signInOn: true, role: "owner", account: "", me: nil, demo: false), .unknown)
        XCTAssertEqual(Words.reader(signInOn: true, role: "sleeper", account: nil, me: "p1", demo: false), .noSide)
        XCTAssertEqual(Words.reader(signInOn: true, role: "viewer", account: "p1", me: "p1", demo: false), .viewer)
        // sign-in off: the person this phone was said to be used by
        XCTAssertEqual(Words.reader(signInOn: false, role: "owner", account: nil, me: "p2", demo: false), .mine("p2"))
        XCTAssertEqual(Words.reader(signInOn: false, role: "owner", account: nil, me: "", demo: false), .unknown)
        // the server has not said yet, and the demo
        XCTAssertEqual(Words.reader(signInOn: nil, role: nil, account: nil, me: "p1", demo: false), .unknown)
        XCTAssertEqual(Words.reader(signInOn: false, role: "viewer", account: nil, me: "p1", demo: true), .demo)

        XCTAssertNil(Words.blocked(.mine("p1"), showing: "p1"))
        XCTAssertNil(Words.blocked(.unknown, showing: "p1"))
        XCTAssertNil(Words.blocked(.signedOut, showing: nil))
        XCTAssertEqual(Words.blocked(.mine("p1"), showing: "p2"),
                       "You are looking at the other side of the bed. This phone's Apple Health is shared only with your own side.")
        XCTAssertEqual(Words.blocked(.viewer, showing: "p1"), "This account can only look, so it can't share readings from Apple Health.")
        XCTAssertEqual(Words.blocked(.noSide, showing: "p1"), "Your account has no side of the bed, so there is no side to share your readings with.")
        XCTAssertEqual(Words.blocked(.demo, showing: "p1"), "This is the demo. Your own readings don't belong here, so nothing is read from Apple Health.")
    }

    /// Another app that copies what this one wrote is no watch.
    func testCopiesOfWhatThisAppWrote() {
        let us = HealthSource(id: "app.embertide", name: "Ember & Tide")
        func by(_ source: HealthSource, _ all: [HealthSample], later: Double = 0) -> [HealthSample] {
            all.map { at($0.start + later, $0.end + later, $0.value, source) }
        }
        func left(_ kind: HealthKind, _ all: [HealthSample], _ own: [HealthSample]) -> [HealthSample] { HealthMark.withoutCopies(kind, all, of: own) }

        let night = [slept(0, 480, .inBed, us), slept(0, 90, .core, us), slept(90, 150, .deep, us), slept(150, 480, .core, us)]
        let watched = [slept(4, 80, .core), slept(80, 150, .deep), slept(150, 470, .core)]
        XCTAssertEqual(left(.sleep, by(pillow, night) + watched, night), watched, "the watch's night stays")
        XCTAssertEqual(left(.sleep, by(pillow, night), []).count, 4, "nothing was written: nothing is a copy")
        XCTAssertEqual(left(.sleep, by(pillow, night) + [slept(200, 210, .awake, pillow)], night), [], "no night with holes is left")
        XCTAssertEqual(left(.sleep, by(pillow, night, later: 120), night).count, 4, "other times: its own")
        XCTAssertEqual(left(.sleep, by(pillow, night, later: day), night).count, 4, "another night")

        // (spelled out: in one line these take the compiler longer than it is willing to spend)
        func every(_ seconds: Double, _ count: Int, from first: Double, _ one: (Double, Int) -> HealthSample) -> [HealthSample] {
            (0..<count).map { (i: Int) -> HealthSample in one(first + Double(i) * seconds, i) }
        }
        func rate(_ i: Int) -> Double { Double(52 + (i * 7) % 9) }
        let beats = every(60, 60, from: bedtime) { start, i in at(start, start + 60, rate(i), us) }
        let measured = every(300, 12, from: bedtime) { start, i in at(start, nil, rate(i * 5)) }
        XCTAssertEqual(left(.hr, by(pillow, beats) + measured, beats), measured)
        let itsOwn = every(600, 5, from: bedtime + 30) { start, _ in at(start, nil, 61, pillow) }
        XCTAssertEqual(left(.hr, by(pillow, beats) + itsOwn, beats), itsOwn, "what it measured itself stays")
        XCTAssertEqual(left(.hr, by(pillow, Array(beats.prefix(9))), beats).count, 9, "a few the same can be chance")
        let others = every(60, 20, from: bedtime + 30) { start, _ in at(start, nil, 70, ring) }
        let mixed = by(ring, Array(beats.prefix(20))) + others
        XCTAssertEqual(left(.hr, mixed, beats).count, 40, "so can half of them")
        // night by night: one it copied does not touch what it measured in another
        let before = every(60, 40, from: bedtime - day) { start, _ in at(start, nil, 66, pillow) }
        XCTAssertEqual(left(.hr, before + by(pillow, beats), beats + by(us, beats, later: -day)), before)
    }

    func testEverythingIsKept() async throws {
        samples.add(.hr, [at(bedtime, nil, 58)])
        samples.add(.sleep, [slept(0, 400, .core)])
        samples.set(.steps, [HealthHour(start: bedtime - 9 * hour, total: 500)])
        await sync([.hr, .sleep, .steps])
        let back = try JSONDecoder().decode(HealthProgress.self, from: JSONEncoder().encode(kept.progress))
        XCTAssertEqual(back, kept.progress)
        var choices = HealthChoices()
        choices.connected = true
        choices.asked = [.hr]
        choices.owner = HealthOwner(address: "http://192.168.1.20:8790", server: nil, person: "p1")
        XCTAssertEqual(try JSONDecoder().decode(HealthChoices.self, from: JSONEncoder().encode(choices)), choices)
        XCTAssertEqual(choices.notAsked, [.skinTemp, .sleep, .respRate, .spo2, .restingHr, .bodyTemp])
    }

    /// Out of the house: that is found out in the usual time, not after minutes; and a server that is there is asked once.
    func testTheServerIsLookedForFirst() async throws {
        let there = FakeTransport { _ in (200, #"{"ok":true,"stored":1}"#) }
        let send = HealthEngine.sender(APIClient(session: makeSession(), transport: there))
        _ = try await send("/api/people/p1/wearable", ["metric": "hr"])
        _ = try await send("/api/people/p1/stages", ["source": "apple-health"])
        XCTAssertEqual(there.asked, ["GET https://sleep.example.com/api/auth/state", "POST https://sleep.example.com/api/people/p1/wearable",
                                     "POST https://sleep.example.com/api/people/p1/stages"])
        let gone = FakeTransport { _ in throw URLError(.cannotConnectToHost) }
        let other = HealthEngine.sender(APIClient(session: makeSession(), transport: gone))
        do {
            _ = try await other("/api/people/p1/wearable", [:])
            XCTFail("nobody there")
        } catch let e as APIError { XCTAssertNil(e.status) }
        XCTAssertEqual(gone.asked, ["GET https://sleep.example.com/api/auth/state"])
    }

    /// A connection that breaks under a request: once more, after another look whether the server is there.
    func testALostConnectionIsTriedOnceMore() async throws {
        let door = "GET https://sleep.example.com/api/auth/state", post = "POST https://sleep.example.com/api/people/p1/wearable"
        let lost = Flag()
        let once = FakeTransport { r in
            if r.httpMethod == "POST", !lost.isSet {
                lost.set()
                throw URLError(.networkConnectionLost)
            }
            return (200, #"{"ok":true,"stored":1}"#)
        }
        let answer = try await HealthEngine.sender(APIClient(session: makeSession(), transport: once))("/api/people/p1/wearable", ["metric": "hr"])
        XCTAssertEqual(answer["stored"].int, 1)
        XCTAssertEqual(once.asked, [door, post, door, post])

        let never = FakeTransport { r in
            if r.httpMethod == "POST" { throw URLError(.networkConnectionLost) }
            return (200, "{}")
        }
        do {
            _ = try await HealthEngine.sender(APIClient(session: makeSession(), transport: never))("/api/people/p1/wearable", [:])
            XCTFail("it never arrives")
        } catch let e as APIError { XCTAssertNil(e.status) }
        XCTAssertEqual(never.asked, [door, post, door, post])

        // an answer is an answer
        let no = FakeTransport { r in r.httpMethod == "POST" ? (500, "{}") : (200, "{}") }
        do {
            _ = try await HealthEngine.sender(APIClient(session: makeSession(), transport: no))("/api/people/p1/wearable", [:])
            XCTFail("a server in trouble")
        } catch let e as APIError { XCTAssertEqual(e.status, 500) }
        XCTAssertEqual(no.asked, [door, post])
    }

    // MARK: Words

    func testTheSummary() {
        let us = Locale(identifier: "en_US")
        var r = HealthReport(at: morning)
        XCTAssertEqual(HealthWords.summary(r, locale: us), "Nothing new since the last sync.")
        XCTAssertEqual(HealthWords.sources(r, locale: us), "Read from Apple Health: nothing")
        r.stored = ["hr": 1204, "sleep_sessions": 1, "steps": 1, "exercise_min": 2, "temp_dev": 3]
        r.already = 1
        XCTAssertEqual(HealthWords.summary(r, locale: us),
                       "Added 3 nights of skin temperature, 1,204 heart rate, 1 sleep night, 2 workouts, 1 hour of steps. 1 reading was already here.")
        r.stored = ["sleep_sessions": 2]
        r.already = 1500
        r.warnings = ["a", "b"]
        XCTAssertEqual(HealthWords.summary(r, locale: us), "Added 2 sleep nights. 1,500 readings were already here. 2 things to check.")
        r.count(.hr, "Apple Watch", 1204)
        r.count(.sleep, "Oura", 1)
        XCTAssertEqual(HealthWords.sources(r, locale: us), "Read from Apple Health: heart rate from Apple Watch 1,204 · sleep stages from Oura 1")
        r.rechecked = ["2026-12-29", "2026-12-28"]
        XCTAssertEqual(HealthWords.rechecked(r), "Autopilot re-checked 2 nights with the new data.")
    }

    func testWhatIsKnownAboutAKind() {
        let us = Locale(identifier: "en_US"), tz = "America/New_York"
        func says(_ at: Double?) -> String { HealthWords.newest(at, now: morning, tz: tz, style: .twentyFour, locale: us) }
        XCTAssertEqual(says(nil), "Nothing yet")
        XCTAssertEqual(says(bedtime + 8.2 * hour), "Last reading 07:12")
        XCTAssertEqual(says(bedtime), "Last reading Tue 23:00")
        XCTAssertEqual(says(bedtime - 20 * day), "Last reading Dec 9")
    }

    func testTheOtherWords() {
        XCTAssertEqual(HealthWords.status(synced: nil, background: false, now: morning), "Not synced yet · when you open the app")
        XCTAssertEqual(HealthWords.status(synced: morning - 300, background: true, now: morning), "Synced 5 min ago · also in the background")
        XCTAssertEqual(HealthWords.row(available: false, connected: false, synced: nil, now: morning), "Not on this phone")
        XCTAssertEqual(HealthWords.row(available: true, connected: false, synced: morning, now: morning), "Not connected")
        XCTAssertEqual(HealthWords.row(available: true, connected: true, synced: morning - 7200, now: morning), "Synced 2 h ago")
        XCTAssertEqual(HealthWords.night("2026-12-28", locale: Locale(identifier: "en_US")), "Mon, Dec 28")
        XCTAssertEqual(HealthWords.night("soon"), "soon")
        XCTAssertEqual(HealthWords.here("once it reaches Health Connect."), "once it reaches Apple Health.")
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.withLock { n += 1; return n } }
    var count: Int { lock.withLock { n } }
}
