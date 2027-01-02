import Observation
import XCTest
@testable import EmberKit

/// No edit is lost or undone by leaving the Rhythm tab, a slow connection or a failed save. The same cases as the web
/// app's `tests/rhythmEdits.test.mjs`, then the ones only this app has.
@MainActor
final class RhythmEditsTests: XCTestCase {
    func testAnEditAQuickLookAtAnotherTabAndASecondEditAreBothSaved() async throws {
        let w = World()
        try await w.open()
        w.change(warmer)
        await w.pass(0.12)
        w.leave()
        try await w.open()
        XCTAssertEqual(w.shows()?.phases[0].tempC, 21)
        await w.pass(1)
        w.change(wake("06:15"))
        await w.pass(1)
        XCTAssertEqual(w.stored()?.schedule.wake, "06:15")
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
    }

    func testComingBackWhileTheSaveIsStillOnItsWayWaitsForIt() async throws {
        let w = World(), slow = Gate()
        try await w.open()
        w.answer = { _ in try await slow.wait() }
        w.change(warmer)
        w.leave()
        let back = Task { try await w.open() }
        await w.pass(1)
        XCTAssertEqual(w.reads, 1, "not read before the save has ended")
        XCTAssertEqual(w.shows()?.phases[0].tempC, 21, "and shown meanwhile")
        slow.open()
        try await back.value
        XCTAssertEqual(w.shows()?.phases[0].tempC, 21)
        XCTAssertEqual(w.reads, 2)
    }

    func testRapidPressesAreOneSaveWithTheLastValueAlsoWhenTheTabWasLeftInBetween() async throws {
        let w = World()
        try await w.open()
        for _ in 0..<5 { w.change(warmer); await w.pass(0.1) }
        await w.pass(1)
        XCTAssertEqual(w.puts.map { $0.phases[0].tempC }, [25])
        for _ in 0..<2 { w.change(warmer) }
        w.leave()
        try await w.open()
        for _ in 0..<3 { w.change(warmer) }
        await w.pass(1)
        XCTAssertEqual(w.stored()?.phases[0].tempC, 30)
        XCTAssertEqual(w.puts.count, 3)
    }

    func testTwoRhythmsAndAnotherSleepersWithTheSameIdKeepTheirOwnEdits() async throws {
        let w = World()
        try await w.open()
        w.change(warmer)
        w.change(wake("08:00"), "weekends")
        w.leave()                                                           // on to the other sleeper
        try await w.open("p2")
        w.change(wake("05:00"), of: "p2")
        w.leave("p2")
        try await w.open()
        w.change(wake("06:15"))
        w.change(warmer, "weekends")
        await w.pass(1)
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        XCTAssertEqual(w.stored()?.schedule.wake, "06:15")
        XCTAssertEqual(w.stored("weekends")?.phases[0].tempC, 21)
        XCTAssertEqual(w.stored("weekends")?.schedule.wake, "08:00")
        XCTAssertEqual(w.stored(of: "p2")?.phases[0].tempC, 20)
        XCTAssertEqual(w.stored(of: "p2")?.schedule.wake, "05:00")
    }

    func testAnEditMadeWhileASaveIsOnItsWayGoesOutAfterItAndHasBoth() async throws {
        let w = World(), slow = Gate()
        try await w.open()
        w.answer = { _ in try await slow.wait() }
        w.change(warmer)
        await w.pass(0.7)
        w.change(wake("06:15"))
        await w.pass(0.7)
        XCTAssertEqual(w.puts.count, 1, "the first has no answer yet")
        slow.open()
        await w.rest()
        XCTAssertEqual(w.most, 1)
        XCTAssertEqual(w.puts.count, 2)
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        XCTAssertEqual(w.stored()?.schedule.wake, "06:15")
        XCTAssertEqual(w.said, ["Saved"], "once, when all of it is")
    }

    func testAFailedSaveIsSaidAndTheEditIsInTheNextSave() async throws {
        let w = World()
        try await w.open()
        w.answer = offline
        w.change(warmer)
        await w.pass(1)
        XCTAssertEqual(w.said, ["Couldn't save: can't reach your server right now"])
        XCTAssertTrue(w.edits.unsaved("p1"))
        XCTAssertEqual(w.edits.problem("p1", "weeknights"), .init(why: "can't reach your server right now", refused: false))
        XCTAssertEqual(w.shows()?.phases[0].tempC, 21, "still on the screen")
        w.answer = nil
        w.change(wake("06:15"))
        XCTAssertNil(w.edits.problem("p1", "weeknights"), "it is being tried again")
        await w.pass(1)
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        XCTAssertEqual(w.stored()?.schedule.wake, "06:15")
        XCTAssertFalse(w.edits.unsaved("p1"))
    }

    func testAFailedSaveSurvivesLeavingTheTabAndIsTriedAgainOnTheWayBack() async throws {
        let w = World()
        try await w.open()
        w.answer = offline
        w.change(warmer)
        await w.pass(1)
        w.leave()
        await w.rest()
        XCTAssertEqual(w.puts.count, 2, "tried once more on leaving")
        w.answer = nil
        try await w.open()
        XCTAssertEqual(w.shows()?.phases[0].tempC, 21)
        await w.rest()
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        XCTAssertEqual(w.said.last, "Saved")
    }

    func testAnEditThatFailedEarlierDoesNotUndoWhatWasChangedElsewhereSince() async throws {
        let w = World()
        try await w.open()
        w.answer = offline
        w.change(warmer)
        w.change { $0.phases[1].tempC = 28 }
        await w.pass(1)
        w.db["p1"]?[0].schedule.wake = "07:00"                             // in Studio, on a computer
        w.db["p1"]?[0].phases[1].tempC = 24
        let moved = try XCTUnwrap(Rhythm(try XCTUnwrap(w.stored()).json.with("days", [2, 3])))
        w.db["p1"]?[0] = moved
        w.answer = nil
        try await w.open()
        await w.rest()
        for r in [w.shows(), w.stored()] {
            XCTAssertEqual(r?.phases.map(\.tempC), [21, 24])
            XCTAssertEqual(r?.schedule.wake, "07:00")
            XCTAssertEqual(r?.days, [2, 3])
        }
    }

    func testANewerEditOutlivesASaveThatArrivedWithoutAnAnswer() async throws {
        let w = World()
        try await w.open()
        w.answerLost = true
        w.change(wake("06:15"))
        w.change(warmer)
        await w.pass(1)
        XCTAssertEqual(w.stored()?.schedule.wake, "06:15", "it did arrive, only nobody knows")
        XCTAssertTrue(w.edits.unsaved("p1"))
        w.answerLost = false
        w.answer = offline
        w.change(wake("06:30"))
        w.change(warmer)
        await w.pass(1)
        w.change(wake("06:45"))                                             // and once more, still out of reach
        await w.pass(1)
        XCTAssertEqual(w.stored()?.schedule.wake, "06:15")
        w.answer = nil
        try await w.edits.load("p1", keepRefused: true)                     // in touch again
        XCTAssertEqual(w.shows()?.schedule.wake, "06:45", "the 06:15 there is their own, not somebody else's")
        await w.rest()
        for r in [w.shows(), w.stored()] {
            XCTAssertEqual(r?.schedule.wake, "06:45")
            XCTAssertEqual(r?.phases.map(\.tempC), [22, 26])
        }
        XCTAssertEqual(w.said.last, "Saved")
        XCTAssertFalse(w.edits.unsaved("p1"))
    }

    func testGoingBackToHowItWasAlsoOutlivesASaveThatArrivedWithoutAnAnswer() async throws {
        let w = World()
        try await w.open()
        w.answerLost = true
        w.change(wake("06:15"))
        w.change(warmer)
        await w.pass(1)
        w.answerLost = false
        w.answer = offline
        w.change(wake("06:00"))
        w.change { $0.phases[0].tempC -= 1 }
        await w.pass(1)
        w.answer = nil
        try await w.open()
        await w.rest()
        for r in [w.shows(), w.stored()] {
            XCTAssertEqual(r?.schedule.wake, "06:00")
            XCTAssertEqual(r?.phases[0].tempC, 20)
        }
        XCTAssertFalse(w.edits.unsaved("p1"))
    }

    func testAChangeMadeElsewhereStillWinsOverAnEditWhoseSaveGotNoAnswer() async throws {
        let w = World()
        try await w.open()
        w.answerLost = true
        w.change(wake("06:15"))
        w.change(warmer)
        await w.pass(1)
        w.db["p1"]?[0].schedule.wake = "07:00"                             // in Studio, after it had arrived
        w.db["p1"]?[0].phases[1].tempC = 24
        w.answerLost = false
        w.answer = offline
        w.change(wake("06:30"))
        w.change(warmer)
        await w.pass(1)
        w.answer = nil
        try await w.open()
        await w.rest()
        for r in [w.shows(), w.stored()] {
            XCTAssertEqual(r?.schedule.wake, "07:00")
            XCTAssertEqual(r?.phases.map(\.tempC), [22, 24], "and what only was changed here is kept")
        }
    }

    func testWhatWasSentIsForgottenOnceASaveHasWorked() async throws {
        let w = World()
        try await w.open()
        w.answerLost = true
        w.change(wake("06:15"))
        await w.pass(1)
        w.answerLost = false
        w.change(wake("06:30"))
        await w.pass(1)
        XCTAssertEqual(w.stored()?.schedule.wake, "06:30")
        XCTAssertFalse(w.edits.unsaved("p1"))
        w.answer = offline
        w.change(wake("06:45"))
        await w.pass(1)
        w.db["p1"]?[0].schedule.wake = "06:15"                             // somebody else likes that one
        w.answer = nil
        try await w.open()
        await w.rest()
        XCTAssertEqual(w.shows()?.schedule.wake, "06:15")
        XCTAssertEqual(w.stored()?.schedule.wake, "06:15")
    }

    func testARhythmTheServerRefusesStaysToBePutRightAndIsGoneWhenTheTabIsOpenedAgain() async throws {
        let w = World()
        try await w.open()
        w.answer = { r in if r.schedule.wake > "12:00" { throw Fault("the wake time has to be in the morning", refused: true) } }
        w.change(warmer)
        w.change(wake("12:15"))
        await w.pass(1)
        XCTAssertEqual(w.said, ["Couldn't save: the wake time has to be in the morning"])
        XCTAssertEqual(w.edits.problem("p1", "weeknights"), .init(why: "the wake time has to be in the morning", refused: true))
        XCTAssertEqual(w.shows()?.schedule.wake, "12:15")
        w.change(wake("11:45"))
        await w.pass(1)
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        XCTAssertEqual(w.stored()?.schedule.wake, "11:45")
        w.change(wake("12:15"))
        await w.pass(1)
        w.leave()
        await w.rest()
        XCTAssertEqual(w.puts.count, 3, "the same no isn't asked for again")
        try await w.open()
        XCTAssertEqual(w.shows()?.schedule.wake, "11:45")
        XCTAssertNil(w.edits.problem("p1", "weeknights"))
    }

    func testLeavingWithAnEditStillInItsPauseSavesItAtOnce() async throws {
        let w = World()
        try await w.open()
        w.change(warmer)
        w.leave()
        await w.rest()                                                      // no time passes: a closing app may not have any
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        await w.pass(5)
        XCTAssertEqual(w.puts.count, 1)
    }

    func testNothingIsSentWhenNothingChanged() async throws {
        let w = World()
        try await w.open()
        w.leave()
        try await w.open()
        await w.pass(5)
        w.change(warmer)
        w.change { $0.phases[0].tempC -= 1 }
        await w.pass(5)
        w.leave()
        await w.pass(5)
        XCTAssertEqual(w.puts.count, 0)
        XCTAssertFalse(w.edits.unsaved("p1"))
    }

    func testAReadFromBeforeASaveIsReadAgain() async throws {
        let w = World(), slow = Gate()
        try await w.open()
        w.readGate = slow
        let old = Task { try await w.open() }
        await w.rest()
        w.readGate = nil
        try await w.open()                                                  // asked again (back in touch), and answered first
        w.change(warmer)
        await w.pass(1)                                                     // saved, while the first answer without it is still on its way
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        slow.open()
        try await old.value
        XCTAssertEqual(w.shows()?.phases[0].tempC, 21)
        XCTAssertEqual(w.reads, 4)
    }

    func testAnEditToARhythmThatWasDeletedMeanwhileDoesNotBringItBack() async throws {
        let w = World()
        try await w.open()
        w.answer = offline
        w.change(warmer, "weekends")
        await w.pass(1)
        w.answer = nil
        w.db["p1"]?.removeLast()
        try await w.open()
        await w.pass(1)
        XCTAssertEqual(w.db["p1"]?.map(\.id), ["weeknights"])
        XCTAssertEqual(w.edits.rhythms("p1")?.map(\.id), ["weeknights"])
        w.change(warmer, "weekends")                                        // a late tap on it does nothing
        await w.pass(1)
        XCTAssertEqual(w.db["p1"]?.map(\.id), ["weeknights"])
    }

    func testAnotherEditorCanWaitForTheSavesOnTheirWay() async throws {
        let w = World(), slow = Gate()
        try await w.open()
        w.answer = { _ in try await slow.wait() }
        w.change(warmer)
        await w.pass(0.7)
        w.change(wake("06:15"))
        w.leave()                                                           // the second save waits behind the first
        var ready = false
        let wait = Task { await w.edits.settled("p1"); ready = true }
        await w.rest()
        XCTAssertFalse(ready)
        slow.open()
        await wait.value
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        XCTAssertEqual(w.stored()?.schedule.wake, "06:15")
    }

    // MARK: Only here

    func testWithAReadOnItsWayEditsStayAndGoOnTopOfTheAnswer() async throws {
        let w = World(), slow = Gate()
        try await w.open()
        w.db["p1"]?[0].schedule.wake = "07:00"                             // changed elsewhere since
        w.readGate = slow
        let reading = Task { try await w.open() }
        await w.rest()
        w.change(warmer)
        slow.open()
        try await reading.value                                             // the edit is still in its pause
        XCTAssertEqual(w.shows()?.phases[0].tempC, 21)
        XCTAssertEqual(w.shows()?.schedule.wake, "07:00")
        XCTAssertEqual(w.puts.count, 0)
        await w.pass(1)
        XCTAssertEqual(w.puts.count, 1)
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        XCTAssertEqual(w.stored()?.schedule.wake, "07:00")
    }

    func testNothingIsSavedOnTopOfACopyThatIsBeingReadAgain() async throws {
        let w = World(), slow = Gate()
        try await w.open()
        w.db["p1"]?[0].schedule.wake = "07:00"                             // changed elsewhere since
        w.readGate = slow
        let back = Task { try await w.open() }
        await w.rest()
        w.change(warmer)
        await w.pass(5)                                                     // a slow answer: the edit's pause is long over
        XCTAssertEqual(w.puts.count, 0, "it would undo the 07:00")
        XCTAssertEqual(w.shows()?.phases[0].tempC, 21)
        slow.open()
        try await back.value
        await w.rest()
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        XCTAssertEqual(w.stored()?.schedule.wake, "07:00")
        XCTAssertEqual(w.puts.count, 1)
        XCTAssertEqual(w.said, ["Saved"])
    }

    func testAnEditOnACopyThatCouldNotBeReadAgainReadsItFirst() async throws {
        let w = World()
        try await w.open()
        w.readFault = Fault("can't reach your server right now", refused: false)
        do { try await w.open(); XCTFail("should have failed") } catch {}
        XCTAssertEqual(w.said, [], "nothing was waiting for it")
        w.db["p1"]?[0].schedule.wake = "07:00"
        w.change(warmer)
        await w.pass(1)                                                     // still no luck
        XCTAssertEqual(w.puts.count, 0)
        XCTAssertEqual(w.said, ["Couldn't save: can't reach your server right now"])
        XCTAssertEqual(w.edits.problem("p1", "weeknights")?.refused, false)
        w.readFault = nil
        w.leave()                                                           // tried again
        await w.rest()
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        XCTAssertEqual(w.stored()?.schedule.wake, "07:00")
        XCTAssertEqual(w.said.last, "Saved")
        XCTAssertNil(w.edits.problem("p1", "weeknights"))
    }

    func testLeavingTheTabDoesNotCutOffTheReadAnEditIsWaitingFor() async throws {
        let w = World(), slow = Gate()
        try await w.open()
        w.readGate = slow
        let back = Task { try await w.open() }
        await w.rest()
        w.change(warmer)
        w.leave()
        back.cancel()                                                       // what SwiftUI does to a view's task
        slow.open()
        await w.rest()
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        XCTAssertEqual(w.said, ["Saved"])
        XCTAssertEqual(w.reads, 2)
    }

    func testAnotherEditorAlsoWaitsForAnEditThatWaitsForARead() async throws {
        let w = World(), slow = Gate()
        try await w.open()
        w.readGate = slow
        let back = Task { try await w.open() }
        await w.rest()
        w.change(warmer)
        w.leave()
        var ready = false
        let other = Task { await w.edits.settled("p1"); ready = true }
        await w.rest()
        XCTAssertFalse(ready)
        slow.open()
        await other.value
        XCTAssertEqual(w.stored()?.phases[0].tempC, 21)
        try await back.value
    }

    func testAReconnectLeavesARefusedEditOnTheScreen() async throws {
        let w = World()
        try await w.open()
        w.answer = { r in if r.schedule.wake > "12:00" { throw Fault("no", refused: true) } }
        w.change(wake("12:15"))
        await w.pass(1)
        w.db["p1"]?[0].phases[0].tempC = 23
        try await w.edits.load("p1", keepRefused: true)
        await w.rest()
        XCTAssertEqual(w.shows()?.schedule.wake, "12:15")
        XCTAssertEqual(w.shows()?.phases[0].tempC, 23, "with what changed elsewhere")
        XCTAssertEqual(w.edits.problem("p1", "weeknights")?.refused, true)
        XCTAssertEqual(w.puts.count, 1)
    }

    func testAReadThatFailsKeepsWhatIsShown() async throws {
        let w = World()
        w.readFault = Fault("can't reach your server right now", refused: false)
        do { try await w.open(); XCTFail("should have failed") } catch {}
        XCTAssertNil(w.edits.rhythms("p1"))
        w.readFault = nil
        try await w.open()
        w.answer = offline
        w.change(warmer)
        await w.pass(1)
        w.readFault = Fault("can't reach your server right now", refused: false)
        do { try await w.open(); XCTFail("should have failed") } catch {}
        XCTAssertEqual(w.shows()?.phases[0].tempC, 21)
        XCTAssertTrue(w.edits.unsaved("p1"))
        XCTAssertNotNil(w.edits.problem("p1", "weeknights"))
    }

    func testNothingCrossesOverToAnotherSignIn() async throws {
        let w = World(), slow = Gate()
        try await w.open()
        w.answer = { _ in try await slow.wait() }
        w.change(warmer)
        w.leave()                                                           // on its way
        await w.rest()
        w.change(wake("06:15"), "weekends")                                 // still in its pause
        w.edits.forget()
        XCTAssertNil(w.edits.rhythms("p1"))
        XCTAssertFalse(w.edits.unsaved("p1"))
        try await w.open()                                                  // someone else, before the old save has ended
        slow.open()
        await w.pass(5)
        XCTAssertEqual(w.puts.count, 1)
        XCTAssertEqual(w.said, [], "and no word about it")
        XCTAssertFalse(w.edits.unsaved("p1"))
        XCTAssertEqual(w.stored("weekends")?.schedule.wake, "06:00")
    }

    func testAnEditIsSeenByTheScreenAtOnce() async throws {
        let w = World()
        try await w.open()
        let seen = expectation(description: "told about the change")
        withObservationTracking { _ = w.edits.rhythms("p1") } onChange: { seen.fulfill() }
        w.change(warmer)
        await fulfillment(of: [seen], timeout: 1)
    }

    func testTheRealTimerRunsOnceAndCanBeCancelled() async {
        var ran = 0
        let ends = expectation(description: "ran")
        _ = RhythmEdits.timer(0.02) { ran += 1; ends.fulfill() }
        let cancel = RhythmEdits.timer(0.01) { ran += 10 }
        cancel()
        await fulfillment(of: [ends], timeout: 5)
        XCTAssertEqual(ran, 1)
    }
}

// MARK: The other side of it

private func rhythm(_ id: String, _ name: String) -> Rhythm {
    Rhythm([
        "id": .string(id), "name": .string(name), "days": [0, 1], "nights": "",
        "schedule": ["bedtime": "22:30", "wake": "06:00", "precool_lead_min": 30],
        "phases": [
            ["id": "deep", "name": "Deep", "temp_c": 20, "ramp_min": 10, "start": ["kind": "bedtime", "offset_min": 60]],
            ["id": "wake", "name": "Wake", "temp_c": 26, "ramp_min": 20, "start": ["kind": "wake", "offset_min": -30]],
        ],
    ])!
}

private struct Fault: LocalizedError {
    let text: String
    let refused: Bool
    init(_ text: String, refused: Bool) { self.text = text; self.refused = refused }
    var errorDescription: String? { text }
}

private func warmer(_ r: inout Rhythm) { r.phases[0].tempC += 1 }
private func wake(_ time: String) -> (inout Rhythm) -> Void { { $0.schedule.wake = time } }
private func offline(_ r: Rhythm) async throws { throw Fault("can't reach your server right now", refused: false) }

/// Holds whoever waits until it is opened.
@MainActor private final class Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func wait() async throws { if !isOpen { await withCheckedContinuation { waiting.append($0) } } }
    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// A server that keeps whole rhythms, a clock moved by hand, the messages the person sees, and the Rhythm tab as far
/// as saving goes.
@MainActor private final class World {
    var db: [String: [Rhythm]] = ["p1": [rhythm("weeknights", "Weeknights"), rhythm("weekends", "Weekends")],
                                  "p2": [rhythm("weeknights", "Weeknights")]]
    var puts: [Rhythm] = []
    var said: [String] = []
    var reads = 0
    var most = 0
    var answer: ((Rhythm) async throws -> Void)?
    var answerLost = false                                                  // saves arrive, and nobody hears of it
    var readGate: Gate?
    var readFault: Fault?
    private(set) var edits: RhythmEdits!
    private var busy = 0
    private var now: TimeInterval = 0
    private var timers: [Int: (at: TimeInterval, run: @MainActor () -> Void)] = [:]
    private var timerCount = 0

    init() {
        edits = RhythmEdits(link: .init(
            read: { [unowned self] person in
                reads += 1
                if let readFault { throw readFault }
                let seen = db[person] ?? []
                try await readGate?.wait()
                return seen
            },
            save: { [unowned self] person, r in
                puts.append(r)
                busy += 1
                most = max(most, busy)
                defer { busy -= 1 }
                try await answer?(r)
                var all = db[person] ?? []
                if let i = all.firstIndex(where: { $0.id == r.id }) { all[i] = r } else { all.append(r) }
                db[person] = all
                if answerLost { try await offline(r) }
            },
            refused: { ($0 as? Fault)?.refused == true },
            saved: { [unowned self] in said.append("Saved") },
            failed: { [unowned self] _, why in said.append("Couldn't save: \(why)") },
            later: { [unowned self] seconds, run in
                timerCount += 1
                let id = timerCount
                timers[id] = (now + seconds, run)
                return { [unowned self] in timers[id] = nil }
            }))
    }

    func stored(_ id: String = "weeknights", of person: String = "p1") -> Rhythm? { db[person]?.first { $0.id == id } }
    func shows(_ id: String = "weeknights", of person: String = "p1") -> Rhythm? { edits.rhythm(person, id) }

    func open(_ person: String = "p1") async throws { try await edits.load(person) }
    func leave(_ person: String = "p1") { edits.flush(person) }
    func change(_ edit: (inout Rhythm) -> Void, _ id: String = "weeknights", of person: String = "p1") { edits.edit(person, id, edit) }

    /// Everything that can go on without time passing has gone on.
    func rest() async { for _ in 0..<60 { await Task.yield() } }

    func pass(_ seconds: TimeInterval) async {
        now += seconds + 0.000_001
        for (id, t) in timers.sorted(by: { $0.key < $1.key }) where t.at <= now {
            timers[id] = nil
            t.run()
        }
        await rest()
    }
}
