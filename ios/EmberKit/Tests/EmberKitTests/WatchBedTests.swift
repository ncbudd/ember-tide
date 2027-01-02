import XCTest
@testable import EmberKit

// The watch app's model: what it shows while loading, signed out and out of reach, what one tap sends and says, how
// taps and crown turns on the temperature are gathered, and when page 1 changes its layout.

private let access = WatchAccess(server: "http://192.168.1.20:8790", token: "et_d_watchkey", person: "p1")
private let base = "http://192.168.1.20:8790"

private func text(_ name: String) throws -> String { String(decoding: try fixture(name), as: UTF8.self) }

/// A fixture with the first person changed: `changed("snapshot-night") { $0["presence"] = ["present": false] }`.
private func changed(_ name: String, _ change: (inout [String: Any]) -> Void) throws -> String {
    var root = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixture(name)) as? [String: Any])
    var people = root["people"] as? [[String: Any]] ?? []
    change(&people[0])
    root["people"] = people
    return String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
}

/// What the test's server answers, changed while the test runs. A status of 0 means no answer at all.
private final class Script: @unchecked Sendable {
    private let lock = NSLock()
    private var reads: (Int, String)
    private var writes: (Int, String) = (200, "{}")
    init(_ snapshot: String) { reads = (200, snapshot) }
    func snapshot(_ status: Int, _ body: String = "{}") { lock.withLock { reads = (status, body) } }
    func change(_ status: Int, _ body: String = "{}") { lock.withLock { writes = (status, body) } }
    func answer(_ r: URLRequest) throws -> (Int, String) {
        let a = lock.withLock { r.httpMethod == "GET" ? reads : writes }
        if a.0 == 0 { throw URLError(.cannotConnectToHost) }
        return a
    }
}

/// Waits that a test ends by hand, so nothing here depends on how fast the machine is. A wait that is given up
/// (its task was cancelled) ends at once and is not counted.
private final class Pauses: @unchecked Sendable {
    private struct Waiting {
        let id: UUID
        let ms: Int64
        let go: CheckedContinuation<Void, Never>
    }
    private let lock = NSLock()
    private var waiting: [Waiting] = []

    private func take(_ id: UUID) -> CheckedContinuation<Void, Never>? {
        lock.withLock {
            guard let i = waiting.firstIndex(where: { $0.id == id }) else { return nil }
            return waiting.remove(at: i).go
        }
    }

    func wait(_ ms: Int64) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                lock.withLock { waiting.append(Waiting(id: id, ms: ms, go: c)) }
                if Task.isCancelled { take(id)?.resume() }
            }
        } onCancel: {
            take(id)?.resume()
        }
    }

    func count(_ ms: Int64) -> Int { lock.withLock { waiting.filter { $0.ms == ms }.count } }

    /// Ends every wait of that length.
    func end(_ ms: Int64) {
        let go = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            let ready = waiting.filter { $0.ms == ms }.map(\.go)
            waiting.removeAll { $0.ms == ms }
            return ready
        }
        for c in go { c.resume() }
    }
}

@MainActor
final class WatchBedTests: XCTestCase {
    private var transport: FakeTransport!
    private var script: Script!
    private var clock: HandClock!
    private var pauses: Pauses!
    private var buzzes: [Bool] = []
    private var redrawn = 0

    private func model(_ snapshot: String, access handed: WatchAccess = access) -> WatchBed {
        let script = Script(snapshot)
        let transport = FakeTransport { try script.answer($0) }
        let clock = HandClock()
        let pauses = Pauses()
        self.script = script
        self.transport = transport
        self.clock = clock
        self.pauses = pauses
        buzzes = []
        redrawn = 0
        let api = WatchApi(access: { handed }, transport: transport, clock: { clock.now })
        let bed = WatchBed(api: api, access: { handed }, clock: { clock.now }, pause: { await pauses.wait($0) })
        bed.onBuzz = { [weak self] ok in self?.buzzes.append(ok) }
        bed.onChanged = { [weak self] in self?.redrawn += 1 }
        return bed
    }

    private var asked: [String] { transport.asked.map { $0.replacingOccurrences(of: base, with: "") } }
    private var bodies: [String?] { transport.requests.map { r in r.httpBody.map { String(decoding: $0, as: UTF8.self) } } }

    private func until(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ ok: () -> Bool) async {
        for _ in 0..<3000 {
            if ok() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("waited for: \(what)", file: file, line: line)
    }

    // MARK: Loading, and what stands in for the bed

    func testLoadsTheBed() async throws {
        let bed = model(try text("snapshot-night"))
        XCTAssertTrue(bed.loading)
        XCTAssertNil(bed.snap)
        XCTAssertEqual(bed.standIn.title, "Ember & Tide"); XCTAssertEqual(bed.standIn.body, "Loading…"); XCTAssertFalse(bed.standIn.retry)
        bed.refresh()
        await bed.settled()
        XCTAssertFalse(bed.loading)
        XCTAssertNil(bed.problem)
        XCTAssertEqual(bed.snap?.me.name, "Left")
        XCTAssertEqual(bed.snap?.partner?.name, "Right")
        XCTAssertEqual(bed.fetchedAt, clock.now)
        XCTAssertEqual(asked, ["GET /api/snapshot"])
        XCTAssertEqual(bed.signedInLine, "Signed in as Left")
        XCTAssertEqual(bed.hostLine, "192.168.1.20")
        XCTAssertNil(bed.signInHint)
        XCTAssertEqual(bed.infoLine(since: 0), WatchBed.Line(text: "Deep at 11:09 PM", tone: .quiet))
        XCTAssertNil(bed.bedLine(since: 0))
        XCTAssertEqual(bed.infoLine(since: 0, crown: true), WatchBed.Line(text: "Turn the crown", tone: .quiet))
        // a snapshot that is a few seconds old counts from when it was fetched
        clock.move(6_000)
        XCTAssertEqual(bed.sinceFetch(), 6_000)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(asked.count, 1, "shared for 15 s")
        XCTAssertEqual(bed.sinceFetch(), 6_000)
        clock.move(30_000)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(asked.count, 2)
        XCTAssertEqual(bed.sinceFetch(), 0)
    }

    func testTheTimesBeforeBedAreTwoShortLines() async throws {
        let bed = model(try text("snapshot-day"))
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.infoLine(since: 0), WatchBed.Line(text: "Wind-down 9:30 PM\nIn bed 10:15 PM", tone: .quiet))
        XCTAssertEqual(bed.layout, .full)
        XCTAssertFalse(bed.bedMode)
    }

    func testNotSignedIn() async throws {
        let bed = model(try text("snapshot-night"), access: .none)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.problem, .notSignedIn)
        XCTAssertNil(bed.snap)
        XCTAssertFalse(bed.loading)
        XCTAssertTrue(asked.isEmpty, "nothing is asked without a key")
        XCTAssertEqual(bed.standIn.title, "Sign in on your phone")
        XCTAssertEqual(bed.standIn.body, "Open Ember & Tide on your phone. It hands your bed to this watch by itself.")
        XCTAssertFalse(bed.standIn.retry)
        XCTAssertEqual(bed.signedInLine, "Not signed in")
        XCTAssertNil(bed.hostLine)
        XCTAssertEqual(bed.signInHint, "Sign in on your phone. Open Ember & Tide there and this watch follows.")
        XCTAssertNil(bed.infoLine(since: 0))
        // nothing to turn or tap
        bed.nudge(1)
        bed.power()
        await bed.settled()
        XCTAssertTrue(asked.isEmpty)
    }

    func testSignedOutByThePhoneOrARevokedKey() async throws {
        let bed = model(try text("snapshot-night"))
        bed.refresh()
        await bed.settled()
        XCTAssertNotNil(bed.snap)
        script.snapshot(401, #"{"detail":"Please sign in."}"#)
        clock.move(20_000)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.problem, .signedOut)
        XCTAssertNil(bed.snap, "what was shown is not kept")
        XCTAssertEqual(bed.standIn.title, "Sign in on your phone")
        XCTAssertEqual(bed.standIn.body, "This watch was signed out. Open Ember & Tide on your phone to sign it in again.")
        XCTAssertEqual(bed.signedInLine, "Not signed in")
        XCTAssertEqual(bed.hostLine, "192.168.1.20")
        XCTAssertNotNil(bed.signInHint)
        // the same key is not tried every 30 seconds
        let so = asked.count
        for _ in 0..<3 {
            clock.move(30_000)
            bed.refresh()
            await bed.settled()
        }
        XCTAssertEqual(asked.count, so, "nothing is asked with a key that was refused")
        XCTAssertEqual(bed.problem, .signedOut)
        // only when the app is opened again
        bed.refresh(opened: true)
        await bed.settled()
        XCTAssertEqual(asked.count, so + 1)
        XCTAssertEqual(bed.problem, .signedOut)
        clock.move(30_000)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(asked.count, so + 1)
    }

    func testAnAccountWithoutASide() async throws {
        let bed = model(try text("snapshot-night"), access: WatchAccess(server: access.server, token: access.token, person: "p9"))
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.problem, .noSide)
        XCTAssertEqual(bed.standIn.title, "No side found")
        XCTAssertEqual(bed.standIn.body, "This account has no side of the bed.")
        XCTAssertFalse(bed.standIn.retry)
    }

    func testOutOfReachWithNothingToShow() async throws {
        let bed = model(try text("snapshot-night"))
        script.snapshot(0)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.problem, .unreachable)
        XCTAssertNil(bed.snap)
        XCTAssertEqual(bed.standIn.title, "Can't reach your bed right now")
        XCTAssertEqual(bed.standIn.body, "Check that your phone or Wi-Fi can reach your server.")
        XCTAssertTrue(bed.standIn.retry, "Try again")
        XCTAssertEqual(bed.signedInLine, "Signed in")
        XCTAssertNil(bed.signInHint)
        // "Try again"
        script.snapshot(200, try text("snapshot-night"))
        bed.refresh(opened: true)
        await bed.settled()
        XCTAssertNil(bed.problem)
        XCTAssertEqual(bed.snap?.me.name, "Left")
    }

    func testOutOfReachKeepsWhatWasShownAndSaysHowOldItIs() async throws {
        let bed = model(try text("snapshot-night"))
        bed.refresh()
        await bed.settled()
        script.snapshot(0)
        clock.move(30_000)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.problem, .unreachable)
        XCTAssertEqual(bed.snap?.me.name, "Left", "still shown")
        XCTAssertEqual(bed.infoLine(since: bed.sinceFetch()), WatchBed.Line(text: "Can't reach your bed right now · updated just now", tone: .problem))
        XCTAssertEqual(bed.bedLine(since: bed.sinceFetch()), WatchBed.Line(text: "Can't reach your bed", tone: .problem))
        XCTAssertEqual(bed.signedInLine, "Signed in as Left")
        clock.move(120_000)
        XCTAssertEqual(bed.infoLine(since: bed.sinceFetch())?.text, "Can't reach your bed right now · updated 2 min ago")
        // back: the problem is gone, and an old reading says so quietly until the next one is in
        script.snapshot(200, try text("snapshot-night"))
        bed.refresh()
        await bed.settled()
        XCTAssertNil(bed.problem)
        XCTAssertEqual(bed.infoLine(since: 100_000), WatchBed.Line(text: "Updated 1 min ago", tone: .quiet))
        XCTAssertEqual(bed.bedLine(since: 100_000), WatchBed.Line(text: "Updated 1 min ago", tone: .quiet))
        XCTAssertNil(bed.bedLine(since: 90_000))
    }

    // MARK: One tap

    func testAFlashIsStartedOnceAndSaidOnce() async throws {
        let bed = model(try text("snapshot-night"))
        bed.refresh()
        await bed.settled()
        script.snapshot(200, try text("snapshot-flash"))
        bed.flash("hot")
        XCTAssertTrue(bed.busy)
        bed.flash("hot")                                   // a second tap before the first is answered
        bed.power()
        await bed.settled()
        XCTAssertFalse(bed.busy)
        XCTAssertEqual(asked, ["GET /api/snapshot", "POST /api/people/p1/flash", "GET /api/snapshot"])
        XCTAssertEqual(bodies[1], #"{"kind":"hot","source":"watch"}"#)
        XCTAssertEqual(bed.toast, WatchBed.Toast(text: "Hot flash started", ok: true))
        XCTAssertEqual(buzzes, [true])
        XCTAssertEqual(redrawn, 1, "the widgets follow")
        XCTAssertEqual(bed.infoLine(since: 0), WatchBed.Line(text: "Hot flash started", tone: .accent))
        XCTAssertNil(bed.bedLine(since: 0), "the in-bed layout only speaks up when something is wrong")
        XCTAssertEqual(bed.snap.map { WatchLogic.stateLine($0.me, $0) }, "Hot flash · 15 min")
        // the words go away by themselves
        await until("the wait before they go") { self.pauses.count(3500) == 1 }
        pauses.end(3500)
        await until("the words to go") { bed.toast == nil }
    }

    func testAColdFlashMoreTimeAndStop() async throws {
        let bed = model(try text("snapshot-flash"))
        bed.refresh()
        await bed.settled()
        bed.extendFlash()
        await bed.settled()
        XCTAssertEqual(bed.toast?.text, "5 more minutes")
        bed.stopFlash()
        await bed.settled()
        XCTAssertEqual(bed.toast?.text, "Flash stopped")
        bed.flash("cold")
        await bed.settled()
        XCTAssertEqual(bed.toast?.text, "Cold flash started")
        XCTAssertEqual(asked, ["GET /api/snapshot", "POST /api/people/p1/flash/extend?source=watch", "GET /api/snapshot",
                               "POST /api/people/p1/flash/stop?source=watch", "GET /api/snapshot", "POST /api/people/p1/flash", "GET /api/snapshot"])
        XCTAssertNil(bodies[1])
        XCTAssertNil(bodies[3])
        XCTAssertEqual(bodies[5], #"{"kind":"cold","source":"watch"}"#)
        XCTAssertEqual(buzzes, [true, true, true])
    }

    func testATapThatDoesNotGetThroughSaysSo() async throws {
        let bed = model(try text("snapshot-night"))
        bed.refresh()
        await bed.settled()
        script.change(0)
        bed.flash("hot")
        await bed.settled()
        XCTAssertEqual(bed.toast, WatchBed.Toast(text: "Couldn't reach it", ok: false))
        XCTAssertEqual(buzzes, [false])
        XCTAssertEqual(bed.infoLine(since: 0), WatchBed.Line(text: "Couldn't reach it", tone: .problem))
        XCTAssertEqual(bed.infoLine(since: 0, crown: true)?.text, "Couldn't reach it", "that comes first")
        XCTAssertEqual(bed.bedLine(since: 0), WatchBed.Line(text: "Couldn't reach it", tone: .problem))
        XCTAssertFalse(bed.busy)
        // the server answered and said no (a leak sensor keeps the bed off; a view-only account's watch): not "unreachable"
        script.change(403, #"{"detail":"This account can only look."}"#)
        bed.stopFlash()
        await bed.settled()
        XCTAssertEqual(bed.toast?.text, "Not now. See the app")
        XCTAssertEqual(buzzes, [false, false])
    }

    func testThePowerButtonFollowsWhatTheSideIsDoing() async throws {
        // a night that is running: off tonight
        var bed = model(try text("snapshot-night"))
        bed.refresh()
        await bed.settled()
        bed.power()
        await bed.settled()
        XCTAssertEqual(bed.toast?.text, "Off for tonight")
        XCTAssertEqual(asked[1], "POST /api/people/p1/tonight"); XCTAssertEqual(bodies[1], #"{"action":"skip","source":"watch"}"#)

        // on by hand: off
        bed = model(try changed("snapshot-night") { p in
            var n = p["night"] as? [String: Any] ?? [:]
            n["override"] = ["manual": true]
            p["night"] = n
        })
        bed.refresh()
        await bed.settled()
        bed.power()
        await bed.settled()
        XCTAssertEqual(bed.toast?.text, "Turned off")
        XCTAssertEqual(asked[1], "POST /api/people/p1/adjust/clear?source=watch"); XCTAssertNil(bodies[1])

        // off tonight: back on
        bed = model(try changed("snapshot-night") { p in
            var n = p["night"] as? [String: Any] ?? [:]
            n["state"] = "skipped"
            n["target_c"] = NSNull()
            p["night"] = n
        })
        bed.refresh()
        await bed.settled()
        script.snapshot(200, try text("snapshot-night"))
        bed.power()
        await bed.settled()
        XCTAssertEqual(bed.toast?.text, "Back on")
        XCTAssertEqual(Array(asked[1...]), ["POST /api/people/p1/tonight", "GET /api/snapshot"], "one fetch serves the check and the screen")
        XCTAssertEqual(bodies[1], #"{"action":"resume","source":"watch"}"#)

        // off during the day: on now
        bed = model(try text("snapshot-day"))
        bed.refresh()
        await bed.settled()
        bed.power()
        await bed.settled()
        XCTAssertEqual(bed.toast?.text, "On")
        XCTAssertEqual(asked[1], "POST /api/people/p1/adjust")
        XCTAssertEqual(bodies[1], #"{"temp_c":20.0,"until":"next_phase","source":"watch"}"#)
    }

    // MARK: Temperature

    func testTapsAndCrownTurnsAreGatheredAndSentOnce() async throws {
        let bed = model(try text("snapshot-night"))
        bed.refresh()
        await bed.settled()
        let snap = try XCTUnwrap(bed.snap)
        XCTAssertEqual(WatchLogic.shownTemp(snap.me, pendingSteps: bed.pending, presetSteps: bed.preset, snap), "66°")
        bed.nudge(1)
        bed.nudge(1)
        bed.nudge(1)
        XCTAssertEqual(bed.pending, 3)
        XCTAssertEqual(WatchLogic.shownTemp(snap.me, pendingSteps: bed.pending, presetSteps: bed.preset, snap), "69°", "shown at once")
        XCTAssertEqual(asked.count, 1, "nothing is sent while the taps come")
        await until("one wait for the last tap") { self.pauses.count(600) == 1 }
        pauses.end(600)
        await until("the change to be sent") { bed.pending == 0 }
        XCTAssertEqual(asked, ["GET /api/snapshot", "POST /api/people/p1/adjust", "GET /api/snapshot"])
        XCTAssertEqual(bodies[1], #"{"delta_c":1.67,"until":"next_phase","source":"watch"}"#)
        XCTAssertEqual(bed.toast, WatchBed.Toast(text: "Set", ok: true))
        XCTAssertEqual(buzzes, [true])
        XCTAssertEqual(redrawn, 1)
    }

    func testStepsTakenWhileOneIsOnItsWayFollowIt() async throws {
        let bed = model(try text("snapshot-night"))
        bed.refresh()
        await bed.settled()
        bed.nudge(-1)
        await until("the wait") { self.pauses.count(600) == 1 }
        pauses.end(600)
        await until("the first change to be sent") { self.asked.contains("POST /api/people/p1/adjust") }
        bed.nudge(-1)                                       // may arrive while the first is still on its way, or just after
        bed.nudge(-1)
        await until("the second change to be sent") {
            self.pauses.end(300)
            self.pauses.end(600)
            return bed.pending == 0 && self.asked.filter { $0.hasPrefix("POST") }.count == 2
        }
        let sent = bodies.compactMap { $0 }
        XCTAssertEqual(sent, [#"{"delta_c":-0.56,"until":"next_phase","source":"watch"}"#, #"{"delta_c":-1.11,"until":"next_phase","source":"watch"}"#])
    }

    func testTheLimitsHoldForStepsNotSentYet() async throws {
        let bed = model(try changed("snapshot-night") { p in
            var n = p["night"] as? [String: Any] ?? [:]
            n["target_c"] = 44.6
            p["night"] = n
        })
        bed.refresh()
        await bed.settled()
        bed.nudge(1)
        XCTAssertEqual(bed.pending, 0, "45 °C is as far as it goes; a step of 1 °F would pass it")
        bed.nudge(-1)
        XCTAssertEqual(bed.pending, -1)
        bed.nudge(0)
        XCTAssertEqual(bed.pending, -1)
    }

    /// "Off" right after a step: the server takes a step on a side that is off for tonight as "back on".
    func testStepsNotSentYetGoWithOff() async throws {
        let bed = model(try text("snapshot-night"))
        bed.refresh()
        await bed.settled()
        bed.nudge(1)
        await until("the wait") { self.pauses.count(600) == 1 }
        bed.power()
        XCTAssertEqual(bed.pending, 0)
        XCTAssertEqual(pauses.count(600), 0, "given up")
        await bed.settled()
        try? await Task.sleep(nanoseconds: 20_000_000)
        await bed.settled()
        XCTAssertEqual(asked, ["GET /api/snapshot", "POST /api/people/p1/tonight", "GET /api/snapshot"])
        XCTAssertEqual(bed.toast?.text, "Off for tonight")
    }

    /// A step whose turn comes when the side has gone off meanwhile (from the phone, say).
    func testAStepForASideThatWentOffIsNotSent() async throws {
        let bed = model(try text("snapshot-night"))
        bed.refresh()
        await bed.settled()
        bed.nudge(1)
        await until("the wait") { self.pauses.count(600) == 1 }
        script.snapshot(200, try changed("snapshot-night") { p in
            var n = p["night"] as? [String: Any] ?? [:]
            n["state"] = "skipped"
            n["target_c"] = NSNull()
            p["night"] = n
        })
        clock.move(20_000)
        bed.refresh()
        pauses.end(600)
        await until("the step to be dropped") { bed.pending == 0 }
        await bed.settled()
        XCTAssertEqual(asked, ["GET /api/snapshot", "GET /api/snapshot"])
    }

    func testWhileOffTheStepsChooseWhereItStartsAndNothingIsSent() async throws {
        let bed = model(try text("snapshot-day"))
        bed.refresh()
        await bed.settled()
        let snap = try XCTUnwrap(bed.snap)
        XCTAssertEqual(WatchLogic.shownTemp(snap.me, pendingSteps: bed.pending, presetSteps: bed.preset, snap), "68°")
        bed.nudge(1)
        bed.nudge(1)
        XCTAssertEqual(bed.preset, 2)
        XCTAssertEqual(bed.pending, 0)
        XCTAssertEqual(WatchLogic.shownTemp(snap.me, pendingSteps: bed.pending, presetSteps: bed.preset, snap), "70°")
        XCTAssertEqual(pauses.count(600), 0)
        XCTAssertEqual(asked.count, 1)
        // "Turn on now" starts there
        script.snapshot(200, try text("snapshot-night"))
        bed.power()
        await bed.settled()
        XCTAssertEqual(bodies[1], #"{"temp_c":21.11,"until":"next_phase","source":"watch"}"#)
        XCTAssertEqual(bed.preset, 0, "the side is on: nothing chosen ahead any more")
    }

    // MARK: Page 1's two layouts

    func testInBedSwitchesAtOnceAndBackOnlyAfterTheHold() async throws {
        let bed = model(try text("snapshot-day"))
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.layout, .full)
        // in bed
        script.snapshot(200, try text("snapshot-night"))
        clock.move(30_000)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.layout, .inBed)
        XCTAssertTrue(bed.bedMode)
        XCTAssertEqual(pauses.count(25_000), 0)
        // a blip: the signal says "not in bed" once
        let up = try changed("snapshot-night") { $0["presence"] = ["present": false] }
        script.snapshot(200, up)
        clock.move(30_000)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.layout, .inBed, "not yet")
        await until("the hold") { self.pauses.count(25_000) == 1 }
        // back in bed before the hold is over: it stays
        script.snapshot(200, try text("snapshot-night"))
        clock.move(20_000)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.layout, .inBed)
        pauses.end(25_000)                                  // the hold that was given up: it changes nothing
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(bed.layout, .inBed)
        // really up: after the hold the full layout is back
        script.snapshot(200, up)
        clock.move(30_000)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.layout, .inBed)
        await until("the hold") { self.pauses.count(25_000) == 1 }
        clock.move(25_000)
        pauses.end(25_000)
        await until("the full layout") { bed.layout == .full }
        XCTAssertFalse(bed.bedMode)
        // and with the next reading it stays there
        clock.move(30_000)
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.layout, .full)
    }

    func testPresenceNobodyKnowsCountsAsNotInBed() async throws {
        let bed = model(try changed("snapshot-night") { $0["presence"] = ["present": NSNull()] })
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.layout, .full)
    }

    // MARK: The phone hands over something new

    func testANewKeyFromThePhoneIsUsedAtOnce() async throws {
        let handed = Handed(.none)
        let script = Script(try text("snapshot-night"))
        let transport = FakeTransport { try script.answer($0) }
        let api = WatchApi(access: { handed.value }, transport: transport, clock: { 0 })
        let bed = WatchBed(api: api, access: { handed.value }, clock: { 0 }, pause: { _ in })
        var redrawn = 0
        bed.onChanged = { redrawn += 1 }
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.problem, .notSignedIn)
        handed.value = access
        bed.accessChanged()
        await bed.settled()
        XCTAssertNil(bed.problem)
        XCTAssertEqual(bed.snap?.me.name, "Left")
        XCTAssertEqual(bed.access, access)
        XCTAssertEqual(redrawn, 1)
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer et_d_watchkey")
        // and taken back: signed out
        handed.value = .none
        bed.accessChanged()
        await bed.settled()
        XCTAssertEqual(bed.problem, .notSignedIn)
        XCTAssertNil(bed.snap)
        XCTAssertEqual(transport.requests.count, 1, "nothing more is asked")
    }

    /// The phone hands over the other side just after a tap: the tap was not meant for that one.
    func testATapIsNotMadeForSomebodyElse() async throws {
        let handed = Handed(access)
        let script = Script(try text("snapshot-night"))
        let transport = FakeTransport { try script.answer($0) }
        let api = WatchApi(access: { handed.value }, transport: transport, clock: { 0 })
        let bed = WatchBed(api: api, access: { handed.value }, clock: { 0 })
        bed.refresh()
        await bed.settled()
        bed.power()
        handed.value = WatchAccess(server: access.server, token: "et_d_other", person: "p2")
        bed.accessChanged()
        await bed.settled()
        XCTAssertFalse(transport.asked.contains { $0.hasPrefix("POST") }, "nothing was changed")
        XCTAssertEqual(bed.toast, WatchBed.Toast(text: "Couldn't reach it", ok: false))
        XCTAssertEqual(bed.snap?.me.name, "Right")
    }

    /// A key that was refused, then another from the phone: used at once.
    func testANewKeyAfterARefusedOne() async throws {
        let handed = Handed(access)
        let night = try text("snapshot-night")
        let transport = FakeTransport { r in
            r.value(forHTTPHeaderField: "Authorization") == "Bearer et_d_fresh" ? (200, night) : (401, #"{"detail":"Please sign in."}"#)
        }
        let bed = WatchBed(api: WatchApi(access: { handed.value }, transport: transport, clock: { 0 }), access: { handed.value }, clock: { 0 }, pause: { _ in })
        bed.refresh()
        await bed.settled()
        XCTAssertEqual(bed.problem, .signedOut)
        handed.value = WatchAccess(server: access.server, token: "et_d_fresh", person: "p1")
        bed.accessChanged()
        await bed.settled()
        XCTAssertNil(bed.problem)
        XCTAssertEqual(bed.snap?.me.name, "Left")
    }
}

private final class Handed: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: WatchAccess
    init(_ access: WatchAccess) { kept = access }
    var value: WatchAccess {
        get { lock.withLock { kept } }
        set { lock.withLock { kept = newValue } }
    }
}
