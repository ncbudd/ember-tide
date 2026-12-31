import XCTest
@testable import EmberKit

// A whole run of writing nights into Apple Health, against a made-up Apple Health that behaves as the real one is
// documented to (a sample saved again under the same id is replaced when its version is higher, and ignored when it
// is not), a made-up server and a list kept in memory. What is in "Apple Health" afterwards is counted sample by
// sample: whatever happened on the way, a night is in there once or not at all.

/// What the writer saved, as Apple Health would hold it.
private final class Shelf: HealthWriteStore, @unchecked Sendable {
    struct Kept: Equatable {
        let kind: HealthKind
        let sample: HealthWrite.Sample
        let night: String
        let version: Int64
        let zone: String?
        let device: String
    }

    private let lock = NSLock()
    private var kept: [Kept] = []
    private var refusedKinds: Set<HealthKind> = []
    private var said: [String] = []
    /// What the next saves do instead of saving: nil saves.
    private var script: [HealthWriteProblem?] = []
    private var clearing: HealthWriteProblem?
    private var before: (@Sendable (String) -> Void)?

    var all: [Kept] { lock.withLock { kept } }
    var calls: [String] { lock.withLock { said } }
    func of(_ kind: HealthKind, night: String? = nil) -> [Kept] { all.filter { $0.kind == kind && (night == nil || $0.night == night) } }
    func forbid(_ kinds: Set<HealthKind>) { lock.withLock { refusedKinds = kinds } }
    func next(_ saves: [HealthWriteProblem?]) { lock.withLock { script = saves } }
    func failClearing(_ problem: HealthWriteProblem?) { lock.withLock { clearing = problem } }
    func forget() { lock.withLock { said = [] } }
    /// Called before every call that changes something, with its name.
    func watch(_ hook: @escaping @Sendable (String) -> Void) { lock.withLock { before = hook } }

    func allowed(_ kind: HealthKind) async -> Bool { lock.withLock { !refusedKinds.contains(kind) } }

    func clear(_ kind: HealthKind, from: Int64?, to: Int64?) async throws {
        let (hook, problem) = lock.withLock { (before, clearing) }
        hook?("clear \(kind.rawValue)")
        if let problem { throw problem }
        try lock.withLock {
            if refusedKinds.contains(kind) { throw HealthWriteProblem.notAllowed }
            said.append("clear \(kind.rawValue) \(from.map(String.init) ?? "-") \(to.map(String.init) ?? "-")")
            kept.removeAll { $0.kind == kind && $0.sample.start >= (from ?? .min) && $0.sample.start < (to ?? .max) }
        }
    }

    func clear(_ kind: HealthKind, night: String) async throws {
        let (hook, problem) = lock.withLock { (before, clearing) }
        hook?("clear \(kind.rawValue) of \(night)")
        if let problem { throw problem }
        try lock.withLock {
            if refusedKinds.contains(kind) { throw HealthWriteProblem.notAllowed }
            said.append("clear \(kind.rawValue) of \(night)")
            kept.removeAll { $0.kind == kind && $0.night == night }
        }
    }

    func save(_ kind: HealthKind, _ samples: [HealthWrite.Sample], night: String, version: Int64, zone: String?, device: String) async throws {
        let hook = lock.withLock { before }
        hook?("save \(kind.rawValue)")
        try lock.withLock {
            if refusedKinds.contains(kind) { throw HealthWriteProblem.notAllowed }
            if !script.isEmpty, let problem = script.removeFirst() {
                // Apple Health may have taken a part of it before it gave up
                if case .failed = problem { put(kind, Array(samples.prefix(samples.count / 2)), night, version, zone, device) }
                throw problem
            }
            said.append("save \(kind.rawValue) \(night) \(samples.count)")
            put(kind, samples, night, version, zone, device)
        }
    }

    private func put(_ kind: HealthKind, _ samples: [HealthWrite.Sample], _ night: String, _ version: Int64, _ zone: String?, _ device: String) {
        for s in samples {
            if let i = kept.firstIndex(where: { $0.kind == kind && $0.sample.id == s.id }) {
                if kept[i].version >= version { continue }                      // not newer: Apple Health keeps what it has
                kept.remove(at: i)
            }
            kept.append(Kept(kind: kind, sample: s, night: night, version: version, zone: zone, device: device))
        }
    }
}

/// The choices and the list, as the phone keeps them.
private final class Book: HealthWriteBook, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: HealthWriteLedger
    private var open = true
    private var changes = 0

    init(_ choices: [HealthKind: String], person: String = "p1") {
        kept = HealthWriteLedger()
        kept.owner = HealthOwner(address: "http://192.168.1.20:8790", server: "id-one", person: person)
        kept.choose(choices)
    }

    var now: HealthWriteLedger { lock.withLock { kept } }
    var written: [String: HealthWrite.Written] { now.written }
    var saves: Int { lock.withLock { changes } }
    /// The phone is somebody else's from here on.
    func close() { lock.withLock { open = false } }
    func set(_ edit: (inout HealthWriteLedger) -> Void) { lock.withLock { edit(&kept) } }

    func ledger() async -> HealthWriteLedger? { lock.withLock { open ? kept : nil } }
    func change(_ edit: @Sendable (inout HealthWriteLedger) -> Void) async -> Bool {
        lock.withLock {
            guard open else { return false }
            edit(&kept)
            changes += 1
            return true
        }
    }
}

/// The server: two finished nights of a simulated bed with a ring, and tonight.
private final class Home: @unchecked Sendable {
    struct Night {
        var sleep: [String: String]         // source -> rev
        var hr: String?
        var rr: String?
        var start: Int64
        /// How long after the night's start the person fell asleep.
        var after: Int64 = 7919
        var over = true
    }

    private let lock = NSLock()
    private var nights: [String: Night] = [
        "2026-11-05": Night(sleep: ["orion": "o5", "bed": "b5"], hr: "h5", rr: "r5", start: 1_793_932_200),
        "2026-11-04": Night(sleep: ["orion": "o4", "bed": "b4"], hr: "h4", rr: "r4", start: 1_793_845_800),
    ]
    private var failing: [String: APIError] = [:]
    private var answers: [String: String] = [:]
    private var seen: [String] = []
    private var offers: [String] = ["orion", "bed"]

    var asked: [String] { lock.withLock { seen } }
    func forget() { lock.withLock { seen = [] } }
    func change(_ date: String, _ edit: (inout Night) -> Void) { lock.withLock { if var n = nights[date] { edit(&n); nights[date] = n } } }
    func add(_ date: String, _ night: Night) { lock.withLock { nights[date] = night } }
    func drop(_ date: String) { lock.withLock { nights[date] = nil } }
    /// A path that starts like this is refused.
    func fail(_ path: String, _ error: APIError?) { lock.withLock { failing[path] = error } }
    func answer(_ path: String, _ text: String?) { lock.withLock { answers[path] = text } }
    func offer(_ sources: [String]) { lock.withLock { offers = sources } }

    var ask: HealthWriteEngine.Ask {
        { [self] path in
            try lock.withLock { () throws -> Data in
                seen.append(path)
                if let refused = failing.first(where: { path.hasPrefix($0.key) })?.value { throw refused }
                if let text = answers.first(where: { path.hasPrefix($0.key) })?.value { return Data(text.utf8) }
                if path.hasPrefix("/health-export?") { return try JSONSerialization.data(withJSONObject: listing()) }
                let date = String(path.suffix(10))
                guard let night = nights[date] else { throw APIError("no rhythm for that night", write: false, status: 404) }
                return try JSONSerialization.data(withJSONObject: body(date, night))
            }
        }
    }

    private func listing() -> [String: Any] {
        var list: [[String: Any]] = [["date": "2026-11-06", "over": false, "revs": [String: Any]()]]
        for (date, n) in nights.sorted(by: { $0.key > $1.key }) {
            var revs: [String: Any] = [:]
            if !n.sleep.isEmpty { revs["sleep"] = n.sleep }
            if let hr = n.hr { revs["hr"] = ["bed": hr] }
            if let rr = n.rr { revs["resp_rate"] = ["bed": rr] }
            list.append(["date": date, "over": n.over, "revs": revs])
        }
        let label = ["orion": "Orion's sleep stages", "bed": "Your bed: when you slept, without stages", "estimate": "Ember & Tide's estimate from your bed's sensors"]
        return ["kinds": ["sleep": offers.map { ["id": $0, "label": label[$0] ?? $0, "name": $0 == "orion" ? "Orion" : "Orion bed"] },
                          "hr": [["id": "bed", "label": "Your Orion bed's sensors", "name": "Orion bed"]],
                          "resp_rate": [["id": "bed", "label": "Your Orion bed's sensors", "name": "Orion bed"]]],
                "nights": list]
    }

    /// A night as the server gives it: in bed two minutes before falling asleep, four stages from the ring, six heart
    /// rates and three breathing rates from the bed.
    private func body(_ date: String, _ n: Night) -> [String: Any] {
        let lo = n.start, s = lo + n.after, e = s + 29878
        var sleep: [String: Any] = [:]
        for (source, rev) in n.sleep {
            let stages: [[String: Any]] = source == "bed" ? [] : [
                ["start": s, "end": s + 468, "stage": "light"], ["start": s + 468, "end": s + 695, "stage": "awake"],
                ["start": s + 695, "end": s + 9881, "stage": "deep"], ["start": s + 9881, "end": e, "stage": "rem"]]
            let entry: [String: Any] = ["label": source, "name": source == "orion" ? "Orion" : "Orion bed", "rev": rev, "start": s, "end": e,
                                        "in_bed": ["start": s - 119, "end": e + 9], "segments": stages]
            sleep[source] = entry
        }
        let span: [String: Int64] = ["start": lo, "end": lo + 86400]
        var out: [String: Any] = ["date": date, "over": n.over, "tz": "America/Chicago", "utc_offset_s": -21600, "span": span, "sleep": sleep]
        let beats: [[Int64]] = (0..<6).map { [s - 119 + Int64($0) * 60, Int64(60 + $0)] }
        let breaths: [[Double]] = (0..<3).map { [Double(s - 119 + Int64($0) * 60), 15.5] }
        var hr: [String: Any] = [:], rr: [String: Any] = [:]
        if let rev = n.hr { hr["bed"] = ["label": "bed", "name": "Orion bed", "rev": rev, "unit": "bpm", "points": beats] as [String: Any] }
        if let rev = n.rr { rr["bed"] = ["label": "bed", "name": "Orion bed", "rev": rev, "points": breaths] as [String: Any] }
        out["hr"] = hr
        out["resp_rate"] = rr
        return out
    }
}

private let everything: [HealthKind: String] = [.sleep: "orion", .hr: "bed", .respRate: "bed"]
private let clock = 1_794_000_000.0

final class HealthWriteRunTests: XCTestCase {
    private func engine(_ shelf: Shelf, _ book: Book, _ home: Home) -> HealthWriteEngine {
        HealthWriteEngine(store: shelf, book: book, person: "p1", ask: home.ask)
    }

    /// Nothing in Apple Health twice: every id once, and no two samples of a kind from the writer at the same moment.
    private func assertOnce(_ shelf: Shelf, file: StaticString = #filePath, line: UInt = #line) {
        for kind in HealthWrite.kinds {
            let stages = shelf.of(kind).filter { !$0.sample.id.hasSuffix(":inbed") }
            XCTAssertEqual(Set(stages.map(\.sample.id)).count, stages.count, "\(kind.rawValue): an id twice", file: file, line: line)
            XCTAssertEqual(Set(stages.map(\.sample.start)).count, stages.count, "\(kind.rawValue): two samples at one moment", file: file, line: line)
            let sorted = stages.sorted { $0.sample.start < $1.sample.start }
            for (a, b) in zip(sorted, sorted.dropFirst()) {
                XCTAssertLessThanOrEqual(a.sample.end, b.sample.start, "\(kind.rawValue): two samples over the same time", file: file, line: line)
            }
        }
        let inBed = shelf.of(.sleep).filter { $0.sample.id.hasSuffix(":inbed") }
        XCTAssertEqual(Set(inBed.map(\.night)).count, inBed.count, "the time in bed of a night twice", file: file, line: line)
    }

    func testTheFirstRunWritesEveryFinishedNightAndTheSecondHasNothingToDo() async throws {
        let shelf = Shelf(), book = Book(everything), home = Home()
        let report = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock))
        XCTAssertEqual(report.nights, [.sleep: 2, .hr: 2, .respRate: 2])
        XCTAssertNil(report.error)
        XCTAssertTrue(report.full)                                   // the choices are new: the last 30 nights
        XCTAssertEqual(report.have, [.sleep: 2, .hr: 2, .respRate: 2])
        XCTAssertEqual(home.asked.first, "/health-export?days=30")
        // a night of stages: the time in bed and four stages; six heart rates; three breathing rates
        XCTAssertEqual(shelf.of(.sleep, night: "2026-11-05").map(\.sample.value), [0, 3, 2, 4, 5])
        XCTAssertEqual(shelf.of(.sleep).count, 10)
        XCTAssertEqual(shelf.of(.hr).count, 12)
        XCTAssertEqual(shelf.of(.respRate).count, 6)
        XCTAssertEqual(shelf.of(.hr, night: "2026-11-05").map(\.sample.value), [60, 61, 62, 63, 64, 65])
        XCTAssertTrue(shelf.all.allSatisfy { $0.zone == "America/Chicago" && $0.version == Int64(clock) })
        XCTAssertEqual(Set(shelf.of(.sleep).map(\.device)), ["Orion"])
        XCTAssertEqual(Set(shelf.of(.hr).map(\.device)), ["Orion bed"])
        assertOnce(shelf)
        XCTAssertTrue(book.written.values.allSatisfy(\.done))
        XCTAssertEqual(book.written.count, 6)
        XCTAssertFalse(book.now.full)                                // done for these choices
        XCTAssertEqual(book.now.wrote, [.sleep, .hr, .respRate])
        XCTAssertEqual(book.now.report, report)

        // the next run looks at the last week and touches nothing
        shelf.forget()
        home.forget()
        let second = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock + 600))
        XCTAssertEqual(second.nights, [:])
        XCTAssertEqual(shelf.calls, [])
        XCTAssertEqual(home.asked, ["/health-export?days=7"])
        XCTAssertEqual(shelf.all.count, 28)
    }

    func testANightIsMarkedStartedOnDiskBeforeAnythingOfItIsDeleted() async {
        let shelf = Shelf(), book = Book([.hr: "bed"]), home = Home()
        let seen = Seen()
        shelf.watch { call in
            // at every delete and every save, the list already says which night is under way
            let under = book.written.filter { $0.value.started }.keys.sorted()
            seen.add("\(call): \(under.joined(separator: ","))")
        }
        _ = await engine(shelf, book, home).run(now: clock)
        XCTAssertEqual(seen.all, ["clear hr: 2026-11-05|hr", "clear hr of 2026-11-05: 2026-11-05|hr", "save hr: 2026-11-05|hr",
                                  "clear hr: 2026-11-04|hr", "clear hr of 2026-11-04: 2026-11-04|hr", "save hr: 2026-11-04|hr"])
    }

    func testWriteAgainLeavesTheSameSamplesWithAHigherVersion() async throws {
        let shelf = Shelf(), book = Book(everything), home = Home()
        _ = await engine(shelf, book, home).run(now: clock)
        let before = shelf.all
        let report = try await XCTUnwrapAsync(await engine(shelf, book, home).run(again: true, now: clock + 60))
        XCTAssertEqual(report.nights, [.sleep: 2, .hr: 2, .respRate: 2])
        XCTAssertEqual(shelf.all.map(\.sample).sorted { $0.id < $1.id }, before.map(\.sample).sorted { $0.id < $1.id })
        XCTAssertTrue(shelf.all.allSatisfy { $0.version == Int64(clock) + 60 })
        assertOnce(shelf)
        // twice within the same second: still a version of its own
        _ = await engine(shelf, book, home).run(again: true, now: clock + 60)
        XCTAssertTrue(shelf.all.allSatisfy { $0.version == Int64(clock) + 61 })
        XCTAssertEqual(shelf.all.count, before.count)
    }

    func testAnotherSourceReplacesTheNightAndASourceWithoutStagesIsOneSleep() async throws {
        let shelf = Shelf(), book = Book(everything), home = Home()
        _ = await engine(shelf, book, home).run(now: clock)
        book.set { $0.choose([.sleep: "bed", .hr: "bed", .respRate: "bed"]) }
        XCTAssertTrue(book.now.full)
        let report = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock + 600))
        XCTAssertEqual(report.nights, [.sleep: 2])                   // heart rate and breathing are as they were
        XCTAssertEqual(shelf.of(.sleep, night: "2026-11-05").map(\.sample.value), [0, 1])       // in bed, and one "asleep"
        XCTAssertEqual(shelf.of(.sleep).count, 4)
        XCTAssertEqual(Set(shelf.of(.sleep).map(\.device)), ["Orion bed"])
        XCTAssertEqual(shelf.of(.hr).count, 12)
        assertOnce(shelf)
        XCTAssertEqual(book.written["2026-11-05|sleep"]?.source, "bed")
        // and back: the stages again, nothing of the plain sleep left
        book.set { $0.choose(everything) }
        _ = await engine(shelf, book, home).run(now: clock + 1200)
        XCTAssertEqual(shelf.of(.sleep, night: "2026-11-04").map(\.sample.value), [0, 3, 2, 4, 5])
        XCTAssertEqual(shelf.of(.sleep).count, 10)
        assertOnce(shelf)
    }

    func testANightWhoseDataChangedIsWrittenAgainAndOnlyThatNight() async throws {
        let shelf = Shelf(), book = Book(everything), home = Home()
        _ = await engine(shelf, book, home).run(now: clock)
        home.change("2026-11-04") { $0.hr = "h4-corrected" }
        shelf.forget()
        let report = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock + 600))
        XCTAssertEqual(report.nights, [.hr: 1])
        XCTAssertEqual(shelf.calls, ["clear hr 1793845800 1793932200", "clear hr of 2026-11-04", "save hr 2026-11-04 6"])
        XCTAssertEqual(shelf.of(.hr).count, 12)
        assertOnce(shelf)
    }

    func testARunThatIsCutOffHalfWayIsDoneAgainWithoutLeavingAnythingTwice() async throws {
        let shelf = Shelf(), book = Book([.hr: "bed"]), home = Home()
        // Apple Health gives up in the middle of the first night's save, having taken half of it
        shelf.next([.failed("made up")])
        let first = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock))
        XCTAssertEqual(first.error, .health)
        XCTAssertEqual(first.failed, 1)
        XCTAssertEqual(first.nights, [.hr: 1])                       // the other night went in
        XCTAssertEqual(book.written["2026-11-05|hr"]?.started, true)
        XCTAssertEqual(book.written["2026-11-04|hr"]?.done, true)
        XCTAssertEqual(shelf.of(.hr, night: "2026-11-05").count, 3)  // half a night is in there
        XCTAssertTrue(book.now.full)
        let second = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock + 600))
        XCTAssertEqual(second.nights, [.hr: 1])
        XCTAssertNil(second.error)
        XCTAssertEqual(shelf.of(.hr, night: "2026-11-05").count, 6)
        XCTAssertEqual(shelf.of(.hr).count, 12)
        assertOnce(shelf)
        XCTAssertFalse(book.now.full)
    }

    func testAPhoneThatForgotItsListWritesTheNightsOnceMore() async {
        let shelf = Shelf(), home = Home()
        _ = await engine(shelf, Book(everything), home).run(now: clock)
        let had = shelf.all.map(\.sample).sorted { $0.id < $1.id }
        // the app was deleted and installed again: Apple Health still has the nights, the list is gone
        let fresh = Book([.sleep: "bed", .hr: "bed"])
        _ = await engine(shelf, fresh, home).run(now: clock + 3600)
        XCTAssertEqual(shelf.of(.sleep).count, 4)                    // the plain sleep, in place of the stages
        XCTAssertEqual(shelf.of(.hr).count, 12)
        XCTAssertEqual(shelf.of(.respRate).count, 6)                 // not chosen this time: left as it was
        assertOnce(shelf)
        // even with a clock that went back, so the versions are lower than what is in there
        let again = Book(everything)
        _ = await engine(shelf, again, home).run(now: clock - 86400)
        XCTAssertEqual(shelf.all.map(\.sample).sorted { $0.id < $1.id }, had)
        assertOnce(shelf)
    }

    func testANightAppleHealthRefusesIsLeftOutAndNotTriedOnEveryRun() async throws {
        let shelf = Shelf(), book = Book([.hr: "bed"]), home = Home()
        shelf.next([.refused("made up")])
        let first = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock))
        XCTAssertNil(first.error)                                    // not an alarm: the page says it calmly
        XCTAssertEqual(first.nights, [.hr: 1])
        XCTAssertEqual(book.written["2026-11-05|hr"]?.refused, true)
        XCTAssertEqual(shelf.of(.hr, night: "2026-11-05").count, 0)  // nothing of it is in there
        XCTAssertEqual(HealthWriteWords.Status(book.now, leave: [.hr: .allowed]).refused, 1)
        XCTAssertFalse(book.now.full)
        shelf.forget()
        _ = await engine(shelf, book, home).run(now: clock + 600)
        XCTAssertEqual(shelf.calls, [])                              // the same data: not tried again
        // the person asks to write again: this time Apple Health takes it
        _ = await engine(shelf, book, home).run(again: true, now: clock + 1200)
        XCTAssertEqual(shelf.of(.hr).count, 12)
        XCTAssertEqual(book.written["2026-11-05|hr"]?.done, true)
        assertOnce(shelf)
    }

    func testTwoNightsThatFailEndTheRun() async throws {
        let shelf = Shelf(), book = Book(everything), home = Home()
        shelf.next([.failed("made up"), .failed("made up")])
        let report = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock))
        XCTAssertEqual(report.error, .health)
        XCTAssertEqual(report.failed, 2)
        XCTAssertEqual(report.nights, [:])
        XCTAssertFalse(home.asked.contains { $0.contains("date=2026-11-03") })
        // a night that failed is not gone on with: its heart rate waits for the next run too
        XCTAssertEqual(shelf.of(.hr).count, 0)
        XCTAssertTrue(book.now.full)
    }

    func testAKindThatIsNotAllowedIsNotWrittenAndPermissionTakenAwayStopsTheRun() async throws {
        let shelf = Shelf(), book = Book(everything), home = Home()
        shelf.forbid([.hr])
        let first = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock))
        XCTAssertEqual(first.nights, [.sleep: 2, .respRate: 2])
        XCTAssertEqual(shelf.of(.hr).count, 0)
        XCTAssertTrue(book.now.full)                                 // heart rate still needs its 30 nights once it is allowed
        // nothing allowed: nothing to do at all, and no report
        shelf.forbid([.sleep, .hr, .respRate])
        let none = await engine(shelf, book, home).run(now: clock + 600)
        XCTAssertNil(none)
        // the person takes the permission away while a run is on its way
        let late = Shelf(), other = Book([.hr: "bed"])
        late.next([.notAllowed])
        let cut = try await XCTUnwrapAsync(await engine(late, other, home).run(now: clock))
        XCTAssertEqual(cut.error, .permission)
        XCTAssertEqual(other.written["2026-11-05|hr"]?.started, true)
    }

    func testALockedPhoneStopsTheRunAndSaysSo() async throws {
        let shelf = Shelf(), book = Book([.hr: "bed"]), home = Home()
        shelf.failClearing(.locked)
        let report = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock))
        XCTAssertEqual(report.error, .locked)
        XCTAssertEqual(shelf.all, [])
        XCTAssertEqual(book.written["2026-11-05|hr"]?.started, true) // done again once the phone is open
        shelf.failClearing(nil)
        _ = await engine(shelf, book, home).run(now: clock + 600)
        XCTAssertEqual(shelf.of(.hr).count, 12)
        assertOnce(shelf)
    }

    func testWhatTheServerNoLongerHasIsTakenBackAndNothingElse() async throws {
        let shelf = Shelf(), book = Book(everything), home = Home()
        _ = await engine(shelf, book, home).run(now: clock)
        // 11-04 was marked as a night away: the server has nothing for it any more
        home.change("2026-11-04") { n in
            n.sleep = [:]
            n.hr = nil
            n.rr = nil
        }
        let report = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock + 600))
        XCTAssertEqual(report.removed, 1)                            // one night, whatever kinds of it went
        XCTAssertEqual(report.nights, [:])
        XCTAssertEqual(Set(shelf.all.map(\.night)), ["2026-11-05"])
        XCTAssertEqual(shelf.all.count, 14)
        XCTAssertEqual(Set(book.written.keys), ["2026-11-05|sleep", "2026-11-05|hr", "2026-11-05|resp_rate"])
    }

    func testASourceThatIsNoLongerOfferedIsLeftAsItIsAndSaid() async throws {
        let shelf = Shelf(), book = Book(everything), home = Home()
        _ = await engine(shelf, book, home).run(now: clock)
        home.offer(["bed"])                                          // the ring was taken off for good
        home.change("2026-11-05") { $0.sleep = ["bed": "b5"] }
        shelf.forget()
        let report = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock + 600))
        XCTAssertEqual(report.gone, [.sleep])
        XCTAssertEqual(shelf.calls, [])                              // not taken back, not written from something else
        XCTAssertEqual(shelf.of(.sleep).count, 10)
    }

    func testTheServersTroublesEachHaveTheirName() async throws {
        func run(_ path: String, _ error: APIError) async throws -> (HealthWrite.Report, Shelf) {
            let shelf = Shelf(), home = Home()
            home.fail(path, error)
            return (try await XCTUnwrapAsync(await engine(shelf, Book(everything), home).run(now: clock)), shelf)
        }
        let old = try await run("/health-export?", APIError("Not Found", write: false, status: 404))
        XCTAssertEqual(old.0.error, .serverOld)
        XCTAssertEqual(old.1.calls, [])
        let method = try await run("/health-export?", APIError("Method Not Allowed", write: false, status: 405))
        XCTAssertEqual(method.0.error, .serverOld)
        let nobody = try await run("/health-export?", APIError("unknown person p1", write: false, status: 404))
        XCTAssertEqual(nobody.0.error, .person)
        let signedOut = try await run("/health-export?", APIError("sign in", write: false, status: 401))
        XCTAssertEqual(signedOut.0.error, .signin)
        let away = try await run("/health-export?", APIError("can't reach your server right now", write: false))
        XCTAssertEqual(away.0.error, .server)
        // away from home in the middle of a run: what went in stays, and the page says the rest was not written
        let cut = try await run("/health-export/night?date=2026-11-04", APIError("can't reach your server right now", write: false))
        XCTAssertEqual(cut.0.error, .server)
        XCTAssertEqual(cut.0.nights, [.sleep: 1, .hr: 1, .respRate: 1])
        XCTAssertEqual(Set(cut.1.all.map(\.night)), ["2026-11-05"])
        // a night that is no night any more is passed over: no trouble
        let gone = try await run("/health-export/night?date=2026-11-04", APIError("no rhythm for that night", write: false, status: 404))
        XCTAssertNil(gone.0.error)
        XCTAssertEqual(gone.0.nights, [.sleep: 1, .hr: 1, .respRate: 1])
    }

    func testAnAnswerThatIsNotANightFailsThatNightOnly() async throws {
        let shelf = Shelf(), book = Book([.hr: "bed"]), home = Home()
        home.answer("/health-export/night?date=2026-11-05", "<html>Sign in</html>")
        let report = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock))
        XCTAssertEqual(report.error, .health)
        XCTAssertEqual(report.failed, 1)
        XCTAssertEqual(report.nights, [.hr: 1])
        XCTAssertEqual(Set(shelf.all.map(\.night)), ["2026-11-04"])
        // a list that is no list: nothing is touched
        let broken = Home()
        broken.answer("/health-export?", "[]")
        let none = try await XCTUnwrapAsync(await engine(Shelf(), Book(everything), broken).run(now: clock))
        XCTAssertEqual(none.error, .server)
        // a night that is still going on by the time it is asked for is left alone
        let early = Home(), quiet = Shelf()
        early.answer("/health-export/night?date=2026-11-05", #"{"date":"2026-11-05","over":false,"span":{"start":1793932200,"end":1794018600},"sleep":{},"hr":{},"resp_rate":{}}"#)
        _ = await engine(quiet, Book([.hr: "bed"]), early).run(now: clock)
        XCTAssertEqual(Set(quiet.all.map(\.night)), ["2026-11-04"])
    }

    func testOnceThePhoneIsSomebodyElsesNothingMoreIsWritten() async {
        let shelf = Shelf(), book = Book(everything), home = Home()
        let seen = Seen()
        shelf.watch { call in
            seen.add(call)
            if seen.all.count == 3 { book.close() }                  // another person signs in while the run is on its way
        }
        let report = await engine(shelf, book, home).run(now: clock)
        XCTAssertNil(report)                                         // no report for a run that was not finished for its person
        XCTAssertEqual(seen.all.count, 3)                            // and not one more call to Apple Health
        XCTAssertEqual(shelf.of(.hr).count, 0)
        XCTAssertNil(book.now.report)
    }

    func testANightCutDifferentlySetsItsNeighbourBackAndBothAreWrittenOnce() async throws {
        let shelf = Shelf(), book = Book([.hr: "bed"]), home = Home()
        // 11-04 was a very late night: its readings lie in the last two hours of its span
        home.change("2026-11-04") { $0.after = 80000 }
        _ = await engine(shelf, book, home).run(now: clock)
        XCTAssertEqual(shelf.of(.hr).count, 12)
        // the evening start was moved two hours earlier: 11-05 now begins before those readings, and its own are at
        // the same moments as before
        home.change("2026-11-05") { n in
            n.start -= 7200
            n.after += 7200
            n.hr = "h5-moved"
        }
        shelf.forget()
        let report = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock + 600))
        XCTAssertEqual(report.nights, [.hr: 2])                      // 11-05 in its new span, and 11-04 once more
        XCTAssertNil(report.error)
        XCTAssertEqual(shelf.calls, ["clear hr 1793925000 1794011400", "clear hr of 2026-11-05", "save hr 2026-11-05 6",
                                     "clear hr 1793845800 1793932200", "clear hr of 2026-11-04", "save hr 2026-11-04 6"])
        XCTAssertEqual(shelf.of(.hr, night: "2026-11-05").count, 6)
        XCTAssertEqual(shelf.of(.hr, night: "2026-11-04").count, 6)
        XCTAssertTrue(book.written.values.allSatisfy(\.done))
        XCTAssertTrue(book.now.full)                                 // a night was set back: the next run looks at 30
        assertOnce(shelf)
    }

    func testWhatWasWrittenForANightOutsideTheSpanItHasNowIsTakenOutToo() async throws {
        let shelf = Shelf(), home = Home()
        _ = await engine(shelf, Book([.hr: "bed"]), home).run(now: clock)
        // the list is gone (the app was installed again) and the night is cut differently by now: its span begins
        // after the readings written for it then
        home.change("2026-11-05") { n in
            n.start += 10800
            n.hr = "h5-later"
        }
        let fresh = Book([.hr: "bed"])
        _ = await engine(shelf, fresh, home).run(now: clock + 3600)
        XCTAssertEqual(shelf.of(.hr, night: "2026-11-05").count, 6)  // the six of its new span, not twelve
        XCTAssertTrue(shelf.of(.hr, night: "2026-11-05").allSatisfy { $0.sample.start >= 1_793_932_200 + 10800 })
        XCTAssertEqual(shelf.of(.hr).count, 12)
        assertOnce(shelf)
    }

    func testRemoveTakesOutEverythingTheWriterSavedAndTurnsWritingOff() async {
        let shelf = Shelf(), book = Book(everything), home = Home()
        _ = await engine(shelf, book, home).run(now: clock)
        let removal = await engine(shelf, book, home).removeAll()
        XCTAssertEqual(removal, HealthWriteEngine.Removal(leftover: HealthWrite.Leftover(left: [], unchecked: []), failed: []))
        XCTAssertEqual(shelf.all, [])
        XCTAssertEqual(book.now.choices, [:])
        XCTAssertEqual(book.written, [:])
        XCTAssertEqual(book.now.wrote, [])
        XCTAssertNil(book.now.report)
        XCTAssertEqual(HealthWriteWords.removedText(removal), "Removed. Writing is off.")
        // and nothing is written again by a run that comes after
        let after = await engine(shelf, book, home).run(now: clock + 600)
        XCTAssertNil(after)
        XCTAssertEqual(shelf.all, [])
    }

    func testRemoveSaysWhatItCouldNotDelete() async {
        let shelf = Shelf(), book = Book(everything), home = Home()
        _ = await engine(shelf, book, home).run(now: clock)
        shelf.forbid([.hr])                                          // the person took heart rate back in the Health app
        let removal = await engine(shelf, book, home).removeAll()
        XCTAssertEqual(removal.leftover.left, [.hr])
        XCTAssertEqual(removal.leftover.unchecked, [])
        XCTAssertEqual(shelf.of(.hr).count, 12)                      // still there, and said
        XCTAssertEqual(shelf.of(.sleep).count + shelf.of(.respRate).count, 0)
        XCTAssertEqual(book.now.wrote, [.hr])
        XCTAssertEqual(Set(book.written.keys), ["2026-11-05|hr", "2026-11-04|hr"])
        XCTAssertEqual(book.now.choices, [:])
        XCTAssertTrue(HealthWriteWords.removedText(removal).hasPrefix("Writing is off. Apple Health doesn't let Ember & Tide change heart rate, so that part is still there."))
        // allowed again: the second Remove finishes it
        shelf.forbid([])
        let second = await engine(shelf, book, home).removeAll()
        XCTAssertEqual(HealthWriteWords.removedText(second), "Removed. Writing is off.")
        XCTAssertEqual(shelf.all, [])
        // Apple Health gives up while deleting: said, and the note of what was written stays
        let other = Shelf(), kept = Book([.hr: "bed"])
        _ = await engine(other, kept, home).run(now: clock)
        other.failClearing(.failed("made up"))
        let failed = await engine(other, kept, home).removeAll()
        XCTAssertEqual(failed.failed, [.sleep, .hr, .respRate])
        XCTAssertEqual(kept.now.wrote, [.hr])
        XCTAssertTrue(HealthWriteWords.removedText(failed).contains("may still be there"))
    }

    func testAWriteAgainThatIsCutShortIsFinishedByTheNextRun() async throws {
        let shelf = Shelf(), book = Book([.hr: "bed"]), home = Home()
        _ = await engine(shelf, book, home).run(now: clock)
        // the person deleted the readings in the Health app and asks to write again; the server goes away after the first night
        try await shelf.clear(.hr, from: nil, to: nil)
        home.fail("/health-export/night?date=2026-11-04", APIError("can't reach your server right now", write: false))
        let cut = try await XCTUnwrapAsync(await engine(shelf, book, home).run(again: true, now: clock + 600))
        XCTAssertEqual(cut.error, .server)
        XCTAssertEqual(cut.nights, [.hr: 1])
        XCTAssertEqual(book.written["2026-11-05|hr"]?.done, true)
        XCTAssertEqual(book.written["2026-11-04|hr"]?.started, true)     // not reached: the list no longer says it is in there
        XCTAssertTrue(book.now.full)
        XCTAssertEqual(shelf.of(.hr).count, 6)
        // the next run is an ordinary one, and finishes it as the page said
        home.fail("/health-export/night?date=2026-11-04", nil)
        let next = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock + 1200))
        XCTAssertEqual(next.nights, [.hr: 1])
        XCTAssertNil(next.error)
        XCTAssertEqual(shelf.of(.hr).count, 12)
        XCTAssertTrue(book.written.values.allSatisfy(\.done))
        XCTAssertFalse(book.now.full)
        assertOnce(shelf)
    }

    func testARunWithNothingToDoRightAfterOneThatWroteLeavesItsWords() async throws {
        let shelf = Shelf(), book = Book([.hr: "bed"]), home = Home()
        let wrote = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock))
        XCTAssertEqual(wrote.nights, [.hr: 2])
        let quiet = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock + 2))
        XCTAssertEqual(quiet, wrote)
        XCTAssertEqual(book.now.report, wrote)
        XCTAssertFalse(book.now.full)
        // a minute later it is news again that nothing was missing
        let later = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock + 61))
        XCTAssertEqual(later.nights, [:])
        XCTAssertEqual(book.now.report?.ts, clock + 61)
        // and nothing stands in front of a run that has something to say
        home.change("2026-11-04") { $0.hr = "h4-corrected" }
        let news = try await XCTUnwrapAsync(await engine(shelf, book, home).run(now: clock + 62))
        XCTAssertEqual(news.nights, [.hr: 1])
        XCTAssertEqual(book.now.report, news)
    }

    func testNothingIsWrittenNextToWhatThePhoneWroteForSomeoneElse() async throws {
        let shelf = Shelf(), book = Book(everything), home = Home()
        _ = await engine(shelf, book, home).run(now: clock)
        // the phone becomes another person's: the list is emptied, and what is in Apple Health is the first person's
        book.set { $0 = $0.emptied() }
        XCTAssertEqual(book.now.others, [.sleep, .hr, .respRate])
        // even if choices found their way in, a run does nothing
        book.set { ledger in
            ledger.owner = HealthOwner(address: "http://192.168.1.20:8790", server: "id-one", person: "p2")
            ledger.choose([.hr: "bed"])
        }
        shelf.forget()
        let none = await HealthWriteEngine(store: shelf, book: book, person: "p2", ask: home.ask).run(now: clock + 600)
        XCTAssertNil(none)
        XCTAssertEqual(shelf.calls, [])
        XCTAssertEqual(shelf.all.count, 28)
        // Remove takes out what it may: heart rate is no longer allowed, and stays someone else's
        shelf.forbid([.hr])
        let part = await engine(shelf, book, home).removeAll()
        XCTAssertEqual(part.others, [.hr])
        XCTAssertEqual(book.now.others, [.hr])
        XCTAssertEqual(book.now.choices, [:])
        XCTAssertEqual(HealthWriteWords.removedText(part), "Ember & Tide could not remove heart rate.")
        XCTAssertEqual(shelf.of(.hr).count, 12)
        XCTAssertEqual(shelf.all.count, 12)
        shelf.forbid([])
        let whole = await engine(shelf, book, home).removeAll()
        XCTAssertEqual(whole.others, [])
        XCTAssertEqual(book.now.others, [])
        XCTAssertEqual(HealthWriteWords.removedText(whole), "Removed. Writing is off.")
        XCTAssertEqual(shelf.all, [])
        // now the phone's own person can turn it on, and only their nights are in there
        book.set { $0.choose([.hr: "bed"]) }
        let mine = try await XCTUnwrapAsync(await HealthWriteEngine(store: shelf, book: book, person: "p2", ask: home.ask).run(now: clock + 1200))
        XCTAssertEqual(mine.nights, [.hr: 2])
        XCTAssertEqual(shelf.of(.hr).count, 12)
        XCTAssertTrue(shelf.all.allSatisfy { $0.sample.id.hasPrefix("et:p2:") })
    }
}

/// What a hook saw, in order.
private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    var all: [String] { lock.withLock { list } }
    func add(_ text: String) { lock.withLock { list.append(text) } }
}

/// `XCTUnwrap` for a value that was awaited.
private func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}
