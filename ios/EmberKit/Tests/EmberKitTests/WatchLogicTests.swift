import XCTest
@testable import EmberKit

/// Every case of the Wear OS app's `WatchLogicTest.kt`, with the same inputs and the same expected values.
final class WatchLogicTests: XCTestCase {
    private let now = 1_800_000_000.0   // a fixed "server now"

    /// What comes up next on a side: the Kotlin test's "Warm wake" in an hour unless a test says otherwise.
    private enum Coming {
        case usual
        case nothing
        case at(String, Double)
    }

    private func side(state: String = "rhythm", phase: String? = "Deep", target: Double? = 27.2, manual: Bool = false, f: Bool = true,
                      flash: WatchLogic.Flash? = nil, next: Coming = .usual, settle: Bool = false,
                      setpoint: Double? = 21.0, first: Double? = 22.0, name: String = "Left", color: String = "teal",
                      until: Double? = nil) -> WatchLogic.Side {
        let coming: (name: String, at: Double)?
        switch next {
        case .usual: coming = ("Warm wake", now + 3600)
        case .nothing: coming = nil
        case .at(let name, let at): coming = (name, at)
        }
        return WatchLogic.Side(id: "p1", name: name, zone: "left", color: color, fahrenheit: f, state: state, phaseName: phase,
                               targetC: target, measuredC: 25.0, setpointC: setpoint, manual: manual, manualUntilS: until, flash: flash,
                               nextName: coming?.name, nextAtS: coming?.at, nextWhenSettled: settle, firstPhaseC: first, awayKnown: false,
                               deltaC: nil)
    }

    private func snap(_ me: WatchLogic.Side? = nil, partner: WatchLogic.Side? = nil, min: Double = 12.0, max: Double = 35.0) -> WatchLogic.Snap {
        WatchLogic.Snap(nowS: now, tz: "UTC", minC: min, maxC: max, me: me ?? side(), partner: partner)
    }

    // MARK: Reading the snapshot

    /// The Kotlin test's snapshot. (The first phase carries an id here, as every phase the server sends does.)
    private var jsonText: String {
        """
        {"now": \(now), "tz": "UTC", "household": {"user_min_c": 13.0, "user_max_c": 33.0},
         "people": [
          {"id":"p1","name":"Left","zone":"left","settings":{"units":"C","color":"violet"},
           "night":{"state":"rhythm","phase_name":"Deep","target_c":27.2,"flash":null,"override":{"manual":false,"delta_c":0.5,"end_ts":null},"away":null},
           "bed":{"measured_c":26.0,"setpoint_c":27.2},"phases":[{"id":"deep","temp_c":22.5}],
           "next":{"name":"Warm wake","at":\(now + 3600),"phase":"wake"}},
          {"id":"p2","name":"Right","zone":"right","settings":{"units":"F"},
           "night":{"state":"skipped","phase_name":null,"target_c":null,"flash":null,"override":null},"bed":{},"phases":[],"next":null}
         ]}
        """
    }

    private func json() -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(jsonText.utf8))) as? [String: Any] ?? [:]
    }

    private func read(_ json: [String: Any], _ person: String) throws -> WatchLogic.Snap? {
        let snapshot = try EmberJSON.decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: json))
        return WatchLogic.snap(snapshot, personId: person)
    }

    /// The same snapshot with something changed in the first person.
    private func json(first change: (inout [String: Any]) -> Void) -> [String: Any] {
        var j = json()
        var people = j["people"] as? [[String: Any]] ?? []
        change(&people[0])
        j["people"] = people
        return j
    }

    func testReadsMySideAndThePartner() throws {
        let s = try XCTUnwrap(read(json(), "p1"))
        XCTAssertEqual(s.me.name, "Left"); XCTAssertEqual(s.me.color, "violet"); XCTAssertFalse(s.me.fahrenheit)
        XCTAssertEqual(s.minC, 13.0); XCTAssertEqual(s.maxC, 33.0)
        XCTAssertEqual(s.me.firstPhaseC, 22.5)
        XCTAssertEqual(s.partner?.name, "Right")
        XCTAssertEqual(s.partner?.color, "orange")      // right side default
        XCTAssertEqual(s.partner?.fahrenheit, true)
        // what the Kotlin test does not look at, but the pages use
        XCTAssertEqual(s.nowS, now); XCTAssertEqual(s.tz, "UTC")
        XCTAssertEqual(s.me.state, "rhythm"); XCTAssertEqual(s.me.phaseName, "Deep"); XCTAssertEqual(s.me.targetC, 27.2)
        XCTAssertEqual(s.me.measuredC, 26.0); XCTAssertEqual(s.me.setpointC, 27.2)
        XCTAssertFalse(s.me.manual); XCTAssertNil(s.me.manualUntilS); XCTAssertEqual(s.me.deltaC, 0.5); XCTAssertNil(s.me.flash)
        XCTAssertEqual(s.me.nextName, "Warm wake"); XCTAssertEqual(s.me.nextAtS, now + 3600); XCTAssertFalse(s.me.nextWhenSettled)
        XCTAssertTrue(s.me.clock24)                     // auto follows °C
        XCTAssertEqual(s.partner?.state, "skipped"); XCTAssertNil(s.partner?.targetC); XCTAssertNil(s.partner?.firstPhaseC)
    }

    func testNoPartnerWhenServerSendsNone() throws {
        var one = json()
        one["people"] = Array((one["people"] as? [[String: Any]] ?? []).prefix(1))
        XCTAssertNil(try XCTUnwrap(read(one, "p1")).partner)
    }

    func testReadsPresenceAndRedNightText() throws {
        let inBed = json { p in
            p["presence"] = ["present": true]
            var settings = p["settings"] as? [String: Any] ?? [:]
            settings["simple_red"] = true
            p["settings"] = settings
        }
        let me = try XCTUnwrap(read(inBed, "p1")).me
        XCTAssertEqual(me.inBed, true); XCTAssertTrue(me.simpleRed)
        let unknown = json { $0["presence"] = ["present": NSNull()] }
        XCTAssertNil(try XCTUnwrap(read(unknown, "p1")).me.inBed)
        XCTAssertNil(try XCTUnwrap(read(json(), "p1")).me.inBed)          // not sent
        XCTAssertFalse(try XCTUnwrap(read(json(), "p1")).me.simpleRed)
    }

    func testReadsAFlashWithWhatMoreTimeAdds() throws {
        let flashing = json { p in
            var night = p["night"] as? [String: Any] ?? [:]
            night["flash"] = ["kind": "hot", "end": self.now + 600, "ease_end": self.now + 900] as [String: Any]
            p["night"] = night
            var settings = p["settings"] as? [String: Any] ?? [:]
            settings["hot_flash"] = ["extend_min": 5]
            p["settings"] = settings
        }
        let me = try XCTUnwrap(read(flashing, "p1")).me
        XCTAssertEqual(me.flash, WatchLogic.Flash(kind: "hot", endS: now + 600, easeEndS: now + 900, extendMin: 5))
        // no "ease_end": it ends when the flash ends
        let short = json { p in
            var night = p["night"] as? [String: Any] ?? [:]
            night["flash"] = ["kind": "cold", "end": self.now + 60] as [String: Any]
            p["night"] = night
        }
        XCTAssertEqual(try XCTUnwrap(read(short, "p1")).me.flash, WatchLogic.Flash(kind: "cold", endS: now + 60, easeEndS: now + 60, extendMin: nil))
    }

    func testLayoutSwitchesInAtOnceAndOutAfterTheHold() {
        XCTAssertEqual(WatchLogic.layoutFor(previous: .full, inBed: true, absentMs: 0), .inBed)
        XCTAssertEqual(WatchLogic.layoutFor(previous: .inBed, inBed: true, absentMs: 0), .inBed)
        XCTAssertEqual(WatchLogic.layoutFor(previous: .inBed, inBed: false, absentMs: 0), .inBed)                       // a blip
        XCTAssertEqual(WatchLogic.layoutFor(previous: .inBed, inBed: false, absentMs: WatchLogic.outHoldMs - 1), .inBed)
        XCTAssertEqual(WatchLogic.layoutFor(previous: .inBed, inBed: false, absentMs: WatchLogic.outHoldMs), .full)
        XCTAssertEqual(WatchLogic.layoutFor(previous: .full, inBed: false, absentMs: 0), .full)
    }

    func testBedButtonWordsAndConfirm() {
        XCTAssertEqual(WatchLogic.bedPowerLabel(side()), "Off"); XCTAssertTrue(WatchLogic.needsOffConfirm(side()))
        XCTAssertEqual(WatchLogic.bedPowerLabel(side(manual: true)), "Off"); XCTAssertTrue(WatchLogic.needsOffConfirm(side(manual: true)))
        let skipped = side(state: "skipped", target: nil)
        XCTAssertEqual(WatchLogic.bedPowerLabel(skipped), "Resume"); XCTAssertFalse(WatchLogic.needsOffConfirm(skipped))
        let idle = side(state: "day", target: nil)
        XCTAssertEqual(WatchLogic.bedPowerLabel(idle), "On"); XCTAssertFalse(WatchLogic.needsOffConfirm(idle))
    }

    func testUnknownPersonIsNil() throws {
        XCTAssertNil(try read(json(), "nobody"))
    }

    // MARK: Words

    func testDegreesInBothUnits() {
        XCTAssertEqual(WatchLogic.degrees(27.2, fahrenheit: true), "81°")
        XCTAssertEqual(WatchLogic.degrees(27.2, fahrenheit: false), "27.2°")
    }

    func testStateLines() {
        let sn = snap()
        XCTAssertEqual(WatchLogic.stateLine(sn.me, sn), "Deep · 81°")
        XCTAssertEqual(WatchLogic.stateLine(side(state: "waiting"), snap(side(state: "waiting"))), "Pre-conditioning")
        XCTAssertEqual(WatchLogic.stateLine(side(state: "skipped", target: nil), sn), "Off tonight")
        XCTAssertEqual(WatchLogic.stateLine(side(state: "day", target: nil), sn), "Not in bed yet")
        XCTAssertEqual(WatchLogic.stateLine(side(state: "paused", target: nil), sn), "Paused")
        XCTAssertEqual(WatchLogic.stateLine(side(state: "out_of_bed_hold"), sn), "Ready while you're up")
        XCTAssertEqual(WatchLogic.stateLine(side(phase: nil), sn), "Following the rhythm")
    }

    /// The states the Kotlin test leaves out: every word the Wear OS app has for a side that is off.
    func testStateLinesForEverySideThatIsOff() {
        let sn = snap()
        let words = ["away": "Not home yet", "done": "Done for the night", "missed": "Waiting for you in bed", "no_rhythm": "No rhythm set",
                     "out_of_bed": "Out of bed · side off", "guest": "Off", "": "Off"]
        for (state, line) in words {
            XCTAssertEqual(WatchLogic.stateLine(side(state: state, target: nil), sn), line, state)
        }
        XCTAssertEqual(WatchLogic.stateLine(side(phase: "  "), sn), "Following the rhythm")
    }

    func testTimedByHandSessionSaysUntil() {
        let m = side(manual: true, until: now + 1800)
        let sn = snap(m)
        XCTAssertTrue(WatchLogic.stateLine(m, sn).hasPrefix("On until "))
        XCTAssertEqual(WatchLogic.stateLine(m, sn), "On until 8:30 AM")   // 2027-01-15 08:30 UTC
        XCTAssertEqual(WatchLogic.stateLine(side(manual: true), snap(side(manual: true))), "On by hand · 81°")
    }

    func testNextChangeLine() {
        let sn = snap()
        let t = WatchLogic.clock(now + 3600, tz: "UTC")
        XCTAssertEqual(WatchLogic.nextLine(sn.me, sn), "Warm wake at \(t)")
        XCTAssertEqual(WatchLogic.nextLine(side(settle: true), sn), "Warm wake when you settle")
        XCTAssertNil(WatchLogic.nextLine(side(next: .nothing), sn))
        XCTAssertNil(WatchLogic.nextLine(side(state: "skipped", target: nil), sn))
    }

    func testClockUsesTheServersZone() {
        XCTAssertEqual(WatchLogic.clock(1_798_761_600.0, tz: "UTC"), "12:00 AM")    // 2027-01-01 00:00 UTC
        XCTAssertEqual(WatchLogic.clock(1_798_761_600.0, tz: "America/New_York"), "7:00 PM")
        XCTAssertEqual(WatchLogic.clock(1_798_761_600.0, tz: "Nowhere/At_All"), "12:00 AM")   // a zone nobody knows: UTC
    }

    func testClockFollowsThePersonsSetting() {
        func set(_ clock: String?, _ units: String?) -> Bool {
            var s = PersonSettings()
            s.clock = clock
            s.units = units
            return WatchLogic.clock24(s)
        }
        XCTAssertTrue(set("24", "F"))
        XCTAssertTrue(set("auto", "C"))           // auto follows the units, like the server's texts
        XCTAssertFalse(set("12", "C"))
        XCTAssertFalse(set("auto", "F"))
        XCTAssertFalse(WatchLogic.clock24(nil))
        XCTAssertEqual(WatchLogic.clock(1_798_761_600.0, tz: "America/New_York", h24: true), "19:00")
        var s = side()
        s.nextAtS = 1_798_761_600.0
        s.clock24 = true
        var sn = snap(s)
        sn.tz = "UTC"
        XCTAssertEqual(WatchLogic.nextLine(s, sn), "Warm wake at 00:00")
    }

    func testPartnerLineIsJustWhatTheServerSent() {
        let p = side(state: "skipped", target: nil, name: "Right", color: "orange")
        XCTAssertEqual(WatchLogic.partnerLine(p, snap(partner: p)), "Right · Off tonight")
        let q = side(phase: "Deep", target: 26.0, name: "Right")
        XCTAssertEqual(WatchLogic.partnerLine(q, snap(partner: q)), "Right · Deep · 79°")
        // a line without the temperature in it gets it at the end
        let w = side(state: "waiting", target: 26.0, name: "Right")
        XCTAssertEqual(WatchLogic.partnerLine(w, snap(partner: w)), "Right · Pre-conditioning · 79°")
    }

    // MARK: Flash countdown

    func testMoreTimeFollowsTheSettings() {
        var st = PersonSettings()
        st.hotFlash = FlashSettings(extendMin: 10)
        st.coldFlash = FlashSettings(extendMin: 1)
        XCTAssertEqual(WatchLogic.extendMin(st, kind: "hot"), 10)
        XCTAssertEqual(WatchLogic.moreTime(WatchLogic.extendMin(st, kind: "cold")), "1 more minute")
        XCTAssertEqual(WatchLogic.moreTime(10), "10 more minutes")
        XCTAssertNil(WatchLogic.extendMin(PersonSettings(), kind: "hot"))
        XCTAssertEqual(WatchLogic.moreTime(nil), "More time")
        // nothing, or less than a minute, is not a number of minutes
        st.hotFlash = FlashSettings(extendMin: 0)
        XCTAssertNil(WatchLogic.extendMin(st, kind: "hot"))
        XCTAssertNil(WatchLogic.extendMin(nil, kind: "hot"))
    }

    func testFlashCountdown() {
        let f = WatchLogic.Flash(kind: "hot", endS: now + 600, easeEndS: now + 900)
        let s = side(flash: f)
        XCTAssertEqual(WatchLogic.flashLeftMs(s, nowS: now), 600_000)
        XCTAssertEqual(WatchLogic.flashLeftMs(s, nowS: now, sinceFetchMs: 60_000), 540_000)     // a minute passed on the watch since the fetch
        XCTAssertEqual(WatchLogic.flashLabel("hot", leftMs: 600_000), "Hot flash · 10 min")
        XCTAssertEqual(WatchLogic.flashLabel("cold", leftMs: 5_000), "Cold flash · 1 min")     // never "0 min" while running
        XCTAssertEqual(WatchLogic.stateLine(s, snap(s), sinceFetchMs: 30_000), "Hot flash · 10 min")
        XCTAssertTrue(WatchLogic.flashing(s, nowS: now, sinceFetchMs: 599_000))
        XCTAssertFalse(WatchLogic.flashing(s, nowS: now, sinceFetchMs: 600_000))
        XCTAssertEqual(WatchLogic.flashLeftMs(s, nowS: now + 700), 0)
        XCTAssertEqual(WatchLogic.stateLine(s, nowS: now + 700), "Easing back")
        XCTAssertEqual(WatchLogic.flashLeftMs(side(), nowS: now), 0)
    }

    /// A flash the server sent without an end is not counted down, and nothing crashes on it.
    func testAFlashWithoutAnEndNeverRuns() {
        let s = side(flash: WatchLogic.Flash(kind: "hot", endS: .nan, easeEndS: .nan))
        XCTAssertEqual(WatchLogic.flashLeftMs(s, nowS: now), 0)
        XCTAssertFalse(WatchLogic.flashing(s, nowS: now))
        XCTAssertEqual(WatchLogic.stateLine(s, nowS: now), "Deep · 81°")
        let endless = side(flash: WatchLogic.Flash(kind: "hot", endS: .infinity, easeEndS: .infinity))
        XCTAssertEqual(WatchLogic.flashLeftMs(endless, nowS: now), Int64.max)
    }

    // MARK: Temperature

    func testSteps() {
        XCTAssertEqual(WatchLogic.stepC(true), 5.0 / 9.0, accuracy: 1e-9)
        XCTAssertEqual(WatchLogic.stepC(false), 0.5, accuracy: 1e-9)
    }

    private func delta(_ a: WatchLogic.Adjust?, file: StaticString = #filePath, line: UInt = #line) -> Double {
        guard case .delta(let d)? = a else { XCTFail("not a change by some degrees: \(String(describing: a))", file: file, line: line); return .nan }
        return d
    }

    private func setTo(_ a: WatchLogic.Adjust?, file: StaticString = #filePath, line: UInt = #line) -> Double {
        guard case .setTo(let t)? = a else { XCTFail("not a temperature to set: \(String(describing: a))", file: file, line: line); return .nan }
        return t
    }

    func testAdjustSendsADeltaWhileRunning() throws {
        let sn = snap()
        let a = WatchLogic.adjustPlan(sn.me, sn, steps: 2)
        XCTAssertEqual(delta(a), 1.11, accuracy: 0.001)              // two degrees F
        let b = WatchLogic.adjustPlan(sn.me, sn, steps: -1)
        XCTAssertEqual(delta(b), -0.56, accuracy: 0.001)
        XCTAssertEqual(WatchLogic.adjustBody(try XCTUnwrap(b)), "{\"delta_c\":-0.56,\"until\":\"next_phase\",\"source\":\"watch\"}")
        XCTAssertNil(WatchLogic.adjustPlan(sn.me, sn, steps: 0))
    }

    func testAdjustRespectsTheServersLimits() {
        let hot = side(target: 34.8)
        let sn = snap(hot)
        XCTAssertFalse(WatchLogic.canStep(hot, sn, pendingSteps: 0, dir: 1))
        XCTAssertTrue(WatchLogic.canStep(hot, sn, pendingSteps: 0, dir: -1))
        XCTAssertEqual(delta(WatchLogic.adjustPlan(hot, sn, steps: 3)), 0.2, accuracy: 0.001)               // clamped to the 35 limit
        XCTAssertNil(WatchLogic.adjustPlan(side(target: 35.0), snap(side(target: 35.0)), steps: 1))
        let cold = side(target: 12.2)
        XCTAssertFalse(WatchLogic.canStep(cold, snap(cold), pendingSteps: -1, dir: -1))    // a tapped step not yet sent counts
        XCTAssertEqual(WatchLogic.bigTemp(hot, pendingSteps: 5, sn), "95°")          // shown as 95 F (35 C), never past the limit
    }

    func testAdjustWhenOffTonightResumesViaDelta_andIdleTurnsOnByHand() {
        let skipped = side(state: "skipped", target: nil)
        _ = delta(WatchLogic.adjustPlan(skipped, snap(skipped), steps: 1))
        let idle = side(state: "day", target: nil, setpoint: 21.0)
        XCTAssertEqual(setTo(WatchLogic.adjustPlan(idle, snap(idle), steps: 1)), 21.56, accuracy: 0.001)
        let noSetpoint = side(state: "day", target: nil, setpoint: nil, first: 22.0)
        XCTAssertEqual(setTo(WatchLogic.adjustPlan(noSetpoint, snap(noSetpoint), steps: 1)), 22.56, accuracy: 0.001)
        let nothing = side(state: "day", target: nil, setpoint: nil, first: nil)
        XCTAssertEqual(setTo(WatchLogic.adjustPlan(nothing, snap(nothing), steps: 1)), 21.66, accuracy: 0.001)
        XCTAssertEqual(WatchLogic.bigTemp(idle, pendingSteps: 1, snap(idle)), "Off")
        XCTAssertEqual(WatchLogic.adjustBody(.setTo(21.56)), "{\"temp_c\":21.56,\"until\":\"next_phase\",\"source\":\"watch\"}")
    }

    // MARK: The times line on the main page

    private func at(_ h: Int, _ m: Int) -> Double {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return utc.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: h, minute: m))!.timeIntervalSince1970
    }

    private func night(_ nowS: Double, _ state: String, _ target: Double?, _ next: (String, Double)?, settle: Bool = false,
                       first: Double? = nil, bed: Double? = nil) -> WatchLogic.Snap {
        var me = side(state: state, target: target, next: next.map { Coming.at($0.0, $0.1) } ?? Coming.nothing, settle: settle)
        me.bedtimeS = bed ?? at(23, 0)
        me.firstPhaseName = "Wind-down"
        me.firstPhaseStartS = first ?? at(22, 15)
        return WatchLogic.Snap(nowS: nowS, tz: "UTC", minC: 12.0, maxC: 35.0, me: me, partner: nil)
    }

    func testTimesBeforeWindDown() {
        let sn = night(at(19, 0), "day", nil, ("Wind-down", at(22, 15)))
        XCTAssertEqual(WatchLogic.timesLine(sn.me, sn), "Wind-down 10:15 PM · In bed 11:00 PM")
    }

    func testTimesDuringWindDownShowsTheNextChange() {
        let sn = night(at(22, 30), "rhythm", 21.0, ("Fall asleep", at(23, 0)))
        XCTAssertEqual(WatchLogic.timesLine(sn.me, sn), "Fall asleep at 11:00 PM")
    }

    func testTimesWhileWaitingForSleepKeepsTheSettleWording() {
        let sn = night(at(23, 30), "rhythm", 21.0, ("Fall asleep", at(23, 40)), settle: true)
        XCTAssertEqual(WatchLogic.timesLine(sn.me, sn), "Fall asleep when you settle")
    }

    func testTimesDuringTheNightAndAtWake() {
        let deep = night(at(2, 0), "rhythm", 27.0, ("Warm wake", at(7, 0)), first: at(22, 15) - 86400, bed: at(23, 0) - 86400)
        XCTAssertEqual(WatchLogic.timesLine(deep.me, deep), "Warm wake at 7:00 AM")
        let none = night(at(9, 0), "day", nil, nil, first: at(22, 15) - 86400, bed: at(23, 0) - 86400)
        XCTAssertNil(WatchLogic.timesLine(none.me, none))
    }

    func testTimesWhenOffTonightOrPaused() {
        let skipped = night(at(19, 0), "skipped", nil, ("Wind-down", at(22, 15)))
        XCTAssertNil(WatchLogic.timesLine(skipped.me, skipped))
        let paused = night(at(23, 30), "paused", nil, ("Deep", at(1, 0)))
        XCTAssertNil(WatchLogic.timesLine(paused.me, paused))
    }

    func testTimesIdleBeforeBedWithoutAWindDownAhead() {
        let sn = night(at(22, 40), "day", nil, ("Fall asleep", at(23, 0)), first: at(22, 15))
        XCTAssertEqual(WatchLogic.timesLine(sn.me, sn), "In bed 11:00 PM")
    }

    // MARK: Off sides: -/+ preset what "Turn on now" starts at

    func testPresetWhenIdle() {
        let idle = side(state: "day", target: nil, first: 22.0)
        let sn = snap(idle)
        XCTAssertTrue(WatchLogic.canPreset(idle))
        XCTAssertEqual(WatchLogic.startTemp(idle, sn, steps: 2), 22.0 + 2 * 5.0 / 9.0, accuracy: 0.001)
        XCTAssertEqual(WatchLogic.shownTemp(idle, pendingSteps: 0, presetSteps: 2, sn), "74°")      // 22 C is 71.6 F; two steps up is 73.6
        XCTAssertTrue(WatchLogic.canPresetStep(idle, sn, presetSteps: 0, dir: 1))
        let top = side(state: "day", target: nil, first: 35.0)
        XCTAssertFalse(WatchLogic.canPresetStep(top, snap(top), presetSteps: 0, dir: 1))
        XCTAssertFalse(WatchLogic.canStep(idle, sn, pendingSteps: 0, dir: 1))
    }

    func testNoPresetWhenOffTonightOrPaused() {
        let off = side(state: "skipped", target: nil, first: 22.0)
        XCTAssertFalse(WatchLogic.canPreset(off))
        XCTAssertFalse(WatchLogic.canPresetStep(off, snap(off), presetSteps: 0, dir: 1))
        XCTAssertEqual(WatchLogic.shownTemp(off, pendingSteps: 0, presetSteps: 3, snap(off)), "72°")   // the plan's temperature, unchanged
    }

    // MARK: The power button (the tile's rules)

    func testPowerRules() {
        XCTAssertEqual(WatchLogic.powerAction(side(manual: true)), .turnOffManual)
        XCTAssertEqual(WatchLogic.powerAction(side()), .offTonight)
        XCTAssertEqual(WatchLogic.powerAction(side(state: "waiting")), .offTonight)
        XCTAssertEqual(WatchLogic.powerAction(side(state: "skipped", target: nil)), .resume)
        XCTAssertEqual(WatchLogic.powerAction(side(state: "paused", target: nil)), .resume)
        XCTAssertEqual(WatchLogic.powerAction(side(state: "day", target: nil)), .turnOnNow)
        XCTAssertEqual(WatchLogic.powerAction(side(state: "done", target: nil)), .turnOnNow)
        XCTAssertEqual(WatchLogic.powerLabel(side()), "Off tonight")
        XCTAssertEqual(WatchLogic.powerLabel(side(state: "skipped", target: nil)), "Resume")
        XCTAssertEqual(WatchLogic.powerLabel(side(state: "day", target: nil)), "Turn on now")
        XCTAssertEqual(WatchLogic.powerLabel(side(manual: true)), "Turn off")
        XCTAssertEqual(WatchLogic.turnOnTemp(side(first: 22.0)), 22.0)
        XCTAssertEqual(WatchLogic.turnOnTemp(side(first: nil)), WatchLogic.fallbackStartC)
        // the words after the press, which the Kotlin test leaves to the screen
        XCTAssertEqual(WatchLogic.powerDoneText(.turnOffManual), "Turned off")
        XCTAssertEqual(WatchLogic.powerDoneText(.offTonight), "Off for tonight")
        XCTAssertEqual(WatchLogic.powerDoneText(.resume), "Back on")
        XCTAssertEqual(WatchLogic.powerDoneText(.turnOnNow), "On")
    }

    // MARK: Freshness and colour

    func testStaleness() {
        XCTAssertFalse(WatchLogic.isStale(60_000)); XCTAssertTrue(WatchLogic.isStale(120_000))
        XCTAssertEqual(WatchLogic.ageText(20_000), "Updated just now")
        XCTAssertEqual(WatchLogic.ageText(200_000), "Updated 3 min ago")
        XCTAssertEqual(WatchLogic.ageText(60_000), "Updated 1 min ago")
    }

    func testPersonColoursFollowTheServerPalette() {
        XCTAssertEqual(WatchLogic.colorArgb("teal"), 0xFF5F_B8B0)
        XCTAssertEqual(WatchLogic.colorArgb("orange"), 0xFFEE_8A55)
        XCTAssertEqual(WatchLogic.colorArgb("nonsense"), 0xFF5F_B8B0)
    }

    // MARK: The Wear OS app's own updates

    private let validUrl = "https://github.com/Ncbudd/ember-tide/releases/download/v0.1.18/embertide-wear.apk"
    private let validSha = "0123456789abcdef0123456789ABCDEF0123456789abcdef0123456789abcdef"

    func testValidWearEntryChecksUrlShaAndSize() {
        XCTAssertTrue(WatchLogic.validWearEntry(url: validUrl, sha256: validSha, size: 12_345_678))
        XCTAssertTrue(WatchLogic.validWearEntry(url: validUrl.uppercased(), sha256: validSha, size: 1))
        XCTAssertFalse(WatchLogic.validWearEntry(url: "http://github.com/Ncbudd/ember-tide/releases/download/v0.1.18/app.apk", sha256: validSha, size: 1000))
        XCTAssertFalse(WatchLogic.validWearEntry(url: "https://github.com/other/repo/releases/download/v0.1.18/app.apk", sha256: validSha, size: 1000))
        XCTAssertFalse(WatchLogic.validWearEntry(url: "\(validUrl) ", sha256: validSha, size: 1000))
        XCTAssertFalse(WatchLogic.validWearEntry(url: "https://github.com/Ncbudd/ember-tide/releases/download/v0.1.18/app\n.apk", sha256: validSha, size: 1000))
        XCTAssertFalse(WatchLogic.validWearEntry(url: validUrl + String(repeating: "a", count: 500), sha256: validSha, size: 1000))
        XCTAssertFalse(WatchLogic.validWearEntry(url: validUrl, sha256: "short", size: 1000))
        XCTAssertFalse(WatchLogic.validWearEntry(url: validUrl, sha256: String(repeating: "g", count: 64), size: 1000))
        XCTAssertFalse(WatchLogic.validWearEntry(url: validUrl, sha256: validSha, size: 0))
        XCTAssertFalse(WatchLogic.validWearEntry(url: validUrl, sha256: validSha, size: -1))
        XCTAssertFalse(WatchLogic.validWearEntry(url: validUrl, sha256: validSha, size: 200 * 1024 * 1024))
        XCTAssertFalse(WatchLogic.validWearEntry(url: nil, sha256: validSha, size: 1000))
        XCTAssertFalse(WatchLogic.validWearEntry(url: validUrl, sha256: nil, size: 1000))
    }

    func testOfferParsesNewerWearEntryAndRejectsOlderOrMissing() throws {
        let updateJson = """
            {"current":"0.1.17","enabled":true,"latest":"0.1.18","version_code":18,"available":true,
             "error":null,"android":{"wear":{"url":"\(validUrl)","sha256":"\(validSha)","size":12345678}}}
            """
        let offer = try XCTUnwrap(WatchLogic.offer(updateJson, installedVersionCode: 17))
        XCTAssertEqual(offer.version, "0.1.18")
        XCTAssertEqual(offer.versionCode, 18)
        XCTAssertEqual(offer.url, validUrl)
        XCTAssertEqual(offer.sha256, validSha)
        XCTAssertEqual(offer.size, 12_345_678)

        XCTAssertNil(WatchLogic.offer(updateJson, installedVersionCode: 18))
        XCTAssertNil(WatchLogic.offer(updateJson, installedVersionCode: 19))

        let noWear = #"{"current":"0.1.17","enabled":true,"latest":"0.1.18","version_code":18,"android":{}}"#
        XCTAssertNil(WatchLogic.offer(noWear, installedVersionCode: 17))
        XCTAssertNil(WatchLogic.offer(#"{"latest":"0.1.18","version_code":18}"#, installedVersionCode: 17))
        XCTAssertNil(WatchLogic.offer("not json", installedVersionCode: 17))
        XCTAssertNil(WatchLogic.offer("", installedVersionCode: 17))
    }

    func testIsUpToDateRequiresSuccessfulCheckWithNoNewerVersion() {
        let same = #"{"current":"0.1.18","enabled":true,"latest":"0.1.18","version_code":18,"error":null}"#
        XCTAssertTrue(WatchLogic.isUpToDate(same, installedVersionCode: 18))
        XCTAssertTrue(WatchLogic.isUpToDate(same, installedVersionCode: 19))
        XCTAssertFalse(WatchLogic.isUpToDate(same, installedVersionCode: 17))
        XCTAssertFalse(WatchLogic.isUpToDate(#"{"enabled":false,"version_code":18,"error":null}"#, installedVersionCode: 18))
        XCTAssertFalse(WatchLogic.isUpToDate(#"{"enabled":true,"version_code":18,"error":"boom"}"#, installedVersionCode: 18))
        XCTAssertFalse(WatchLogic.isUpToDate(#"{"enabled":true,"version_code":null}"#, installedVersionCode: 18))
        XCTAssertFalse(WatchLogic.isUpToDate("garbage", installedVersionCode: 18))
    }
}
