import XCTest
@testable import EmberKit

/// The Sleep tab's wording and time maths against the web app's own answers (Fixtures/sleep-vectors.json, written by
/// ios/scripts/sleep-vectors.cjs from SleepScreen.tsx and its cards).
final class SleepVectorTests: XCTestCase {
    private let us = Locale(identifier: "en_US")

    func testEveryVectorMatchesTheWebApp() throws {
        let vectors = try JSONValue(data: fixture("sleep-vectors")).array ?? []
        XCTAssertGreaterThan(vectors.count, 1400)
        var misses: [String] = []
        var seen = Set<String>()
        for v in vectors {
            let f = v["f"].string ?? "", a = v["a"].array ?? [], want = v["o"]
            seen.insert(f)
            guard let got = try answer(f, a) else { XCTFail("no Swift side for \(f)"); continue }
            if got != want { misses.append("\(f)\(show(.array(a)))\n   web:   \(show(want))\n   swift: \(show(got))") }
        }
        for m in misses.prefix(40) { print("MISS \(m)") }
        XCTAssertEqual(misses.count, 0, "\(misses.count) of \(vectors.count) differ")
        XCTAssertEqual(seen, ["hours", "hoursShort", "hoursHistory", "nap", "moment", "stageTotal", "stageLabel", "story", "change", "seconds", "hm"])
    }

    private func show(_ v: JSONValue) -> String { String(decoding: (try? v.data()) ?? Data(), as: UTF8.self) }
    private func text(_ s: String?) -> JSONValue { s.map(JSONValue.string) ?? .null }
    private func model<T: Decodable>(_ type: T.Type, _ v: JSONValue) throws -> T { try EmberJSON.decode(type, from: v.data()) }

    private func answer(_ f: String, _ a: [JSONValue]) throws -> JSONValue? {
        func arg(_ i: Int) -> JSONValue { i < a.count ? a[i] : .null }
        func style(_ v: JSONValue) -> Fmt.Clock { v.string == "24" ? .twentyFour : .twelve }
        switch f {
        case "hours": return .string(SleepWords.hours(arg(0).double))
        case "hoursShort": return .string(SleepWords.hoursShort(arg(0).double))
        case "hoursHistory": return .string(SleepWords.hoursHistory(arg(0).double))
        case "nap": return .string(SleepWords.nap(arg(0).double ?? 0))
        case "moment":
            let m = SleepWords.moment(try model(SleepMoment.self, arg(0)), fahrenheit: arg(1).string == "F")
            return [.string(m.title), text(m.detail)]
        case "stageTotal": return .number(arg(0).isNull ? 0 : try model(StageTotals.self, arg(0)).sum)
        case "stageLabel": return .string(SleepWords.stageLabel(try model(StageTotals.self, arg(0)), from: arg(1).string))
        case "story": return .string(SleepWords.story(try model(SleepNight.self, arg(0)), tz: arg(1).string, style: style(arg(2)), locale: us))
        case "change": return text(SleepWords.change(arg(0), fahrenheit: arg(1).string == "F", style: style(arg(2)), locale: us))
        case "seconds":
            let ts = SleepTimes.seconds(arg(0).string ?? "", arg(1).string ?? "", tz: arg(2).string, morning: arg(3).bool ?? false)
            return ts.map(JSONValue.number) ?? .null
        case "hm": return .string(SleepTimes.hm(arg(0).double, tz: arg(1).string))
        default: return nil
        }
    }
}

/// What the server really answers (fixtures from a server with two weeks of simulated nights), and what is made of it.
final class SleepNightTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let ny = "America/New_York"

    private func nights() throws -> [SleepNight] { try EmberJSON.decode([SleepNight].self, from: fixture("sleep-nights")) }
    private func night(_ change: (inout SleepNight) -> Void = { _ in }) -> SleepNight {
        var n = SleepNight(date: "2026-12-28")
        change(&n)
        return n
    }

    /// The Simple app's "How did you sleep?" (tests/askNight.test.mjs on the web).
    func testTheNightTheSimpleAppAsksAbout() {
        let before = night { $0.date = "2026-12-27"; $0.hasData = true; $0.inBedMin = 480 }
        func asks(_ change: (inout SleepNight) -> Void) -> String? {
            SleepNight.toAskAbout([night { $0.hasData = true; $0.inBedMin = 460; change(&$0) }, before])?.date
        }
        XCTAssertEqual(asks { _ in }, "2026-12-28")
        XCTAssertEqual(asks { $0.inBedMin = 30 }, "2026-12-28")
        XCTAssertNil(asks { $0.inProgress = true }, "not over yet, and never the one before")
        XCTAssertNil(asks { $0.hasData = false })
        XCTAssertNil(SleepNight.toAskAbout([]))
        XCTAssertNil(asks { $0.inBedMin = 29 }, "a few minutes in bed")
        XCTAssertNil(asks { $0.inBedMin = 1 })
        XCTAssertNil(asks { $0.sleptAway = true })
        XCTAssertNil(asks { $0.inBedMin = 0; $0.idle = true }, "the bed never ran")
        XCTAssertEqual(asks { $0.inBedMin = 0 }, "2026-12-28", "a bed that can't tell who is in it")
        XCTAssertEqual(asks { $0.inBedMin = nil }, "2026-12-28")
    }

    func testTheListOfNights() throws {
        let all = try nights()
        XCTAssertEqual(all.count, 14)
        XCTAssertEqual(all.map(SleepWords.historyLine).prefix(6),
                       ["8 h 06 in bed · settled 10 min · up 1×", "8 h 15 in bed", "8 h 15 in bed", "Away", "Slept away · 8 h 10", "Nothing recorded"])
        XCTAssertEqual(all.map(\.canOpen).prefix(6), [true, true, true, false, true, false])
        XCTAssertEqual(SleepNight.opening(all), "2026-12-28")
        XCTAssertEqual(all[2].stageTotalsFrom, "WHOOP")
        XCTAssertEqual(SleepWords.weekLabel(all[2], minutes: all[2].inBedMin),
                       "Sat, Dec 26 · 8½ h in bed · WHOOP stage totals: Deep 71 min, Light 231 min, REM 102 min, Awake 19 min")
        XCTAssertEqual(SleepWords.weekLabel(all[4], minutes: all[4].inBedMin), "Thu, Dec 24 · 8 h slept away")
        XCTAssertEqual(SleepWords.weekLabel(all[3], minutes: nil), "Fri, Dec 25")
        XCTAssertEqual(SleepWords.historyAverage(all), "Last 4 nights: 8 h 13 in bed on average.")
        XCTAssertNil(SleepWords.historyAverage([]))
    }

    func testTonightOpensOnLastNightUntilThereIsSomething() {
        let tonight = night { $0.inProgress = true; $0.hasData = false }
        var last = SleepNight(date: "2026-12-27")
        last.hasData = true
        XCTAssertEqual(SleepNight.opening([tonight, last]), "2026-12-27")
        last.hasData = false
        XCTAssertEqual(SleepNight.opening([tonight, last]), "2026-12-28")
        XCTAssertEqual(SleepNight.opening([tonight]), "2026-12-28")
        XCTAssertNil(SleepNight.opening([]))
    }

    func testOneNightInFull() throws {
        let n = try EmberJSON.decode(SleepNight.self, from: fixture("sleep-night"))
        XCTAssertEqual(n.timesFrom, "watch")
        XCTAssertEqual(SleepWords.asleepTip(n), "From your watch or ring's sleep stages, not a medical measurement.")
        XCTAssertEqual(n.moments?.map(\.kind), ["rhythm_started", "sleep", "hot_flash", "pet", "adjust", "out_of_bed"])
        XCTAssertEqual(n.ring?.device, "Oura")
        XCTAssertEqual(n.ring?.lines?.first { $0.key == "temp_dev" }.map { SleepWords.ringValue($0, fahrenheit: true) }, "+0.4 °F")
        XCTAssertEqual(n.naps?.count, 1)
        XCTAssertEqual(SleepWords.napsTotal(n.naps ?? [], night: n.nightAsleepMin), "Asleep that day and night: 7 h 49 min (7 h 11 min night + 38 min nap)")
        XCTAssertEqual(SleepWords.napsTotal([], night: nil), "A long or late nap can make it harder to fall asleep that night.")

        let c = try XCTUnwrap(NightCurves(n.series))
        XCTAssertEqual(c.points.count, n.series?.count)
        XCTAssertEqual(c.inBed.count, 2, "out of bed once splits the night in two")
        XCTAssertLessThan(c.lowest, c.highest)
        let spoken = c.spoken(fahrenheit: true)
        XCTAssertTrue(spoken.hasPrefix("plan ") && spoken.contains(", bed ") && spoken.contains(", heart rate "), spoken)
        XCTAssertEqual(c.near(c.start - 5000)?.ts, c.start)
        XCTAssertEqual(c.near(c.end + 5000)?.ts, c.end)
    }

    func testCurvesNeedThreePointsAndATemperature() {
        func p(_ ts: Double, _ target: Double?, _ occupied: Double = 1) -> SleepPoint { SleepPoint(ts: ts, target: target, measured: nil, hr: nil, occupied: occupied) }
        XCTAssertNil(NightCurves(nil))
        XCTAssertNil(NightCurves([p(0, 20), p(300, 20)]))
        XCTAssertNil(NightCurves([p(0, nil), p(300, nil), p(600, nil)]))
        let c = NightCurves([p(0, 20, 0), p(300, 21), p(600, nil), p(900, 22, 0), p(1200, 22)])
        XCTAssertEqual(c?.inBed, [NightSpan(start: 300, end: 900), NightSpan(start: 1200, end: 1200)])
        XCTAssertEqual(c?.plan.count, 4)
        XCTAssertEqual(c?.spoken(fahrenheit: false), "plan 20° to 22°")
    }

    func testOnceUpIsOneTime() {
        XCTAssertEqual(SleepWords.timesUp(1), "time up")
        XCTAssertEqual(SleepWords.timesUp(0), "times up")
        XCTAssertEqual(SleepWords.timesUp(2), "times up")
        XCTAssertEqual(SleepWords.timesUp(1, away: true), "time awake")
    }

    func testStageSources() throws {
        func s(_ id: String, _ label: String, _ kind: String, _ agree: Double? = nil) -> StageSource {
            StageSource(id: id, label: label, kind: kind, segments: [], totals: nil, agreeWithFirst: agree)
        }
        let all = [s("a", "WHOOP · stage totals", "summary"), s("b", "whoop · app", "wearable"), s("c", "Simulated bed", "estimate", 0.834), s("d", "Oura · ring", "wearable")]
        let unique = StageSource.unique(all)
        XCTAssertEqual(unique.map(\.id), ["a", "c", "d"])
        XCTAssertEqual(unique.map(\.shortName), ["WHOOP", "Bed estimate", "Oura"])
        XCTAssertEqual(StageSource.shown(unique, picked: nil, night: nil)?.id, "c", "the first with a timeline")
        XCTAssertEqual(StageSource.shown(unique, picked: nil, night: "a")?.id, "a")
        XCTAssertEqual(StageSource.shown(unique, picked: "d", night: "a")?.id, "d")
        XCTAssertEqual(StageSource.shown(unique, picked: "gone", night: "gone")?.id, "c")
        XCTAssertNil(StageSource.shown([], picked: nil, night: nil))
        XCTAssertEqual(SleepWords.stagesFrom(all[2], first: all[0]), "From Simulated bed · agrees 83% with WHOOP")
        XCTAssertEqual(SleepWords.stagesFrom(all[0], first: all[0]), "From WHOOP · stage totals")
        XCTAssertEqual(SleepWords.wearableNote(all[3]), "From your ring (Oura)")
        XCTAssertEqual(SleepWords.wearableNote(all[1]), "From your watch (whoop)")
    }

    func testTicksFollowTheHomesClock() {
        // 22:30 to 06:40 in New York, and in a zone with a half hour
        let a = SleepTimes.seconds("2026-12-28", "22:30", tz: ny) ?? 0, b = SleepTimes.seconds("2026-12-28", "06:40", tz: ny) ?? 0
        XCTAssertEqual(SleepTimes.ticks(from: a, to: b, tz: ny).map { SleepTimes.hm($0, tz: ny) }, ["00:00", "02:00", "04:00", "06:00"])
        XCTAssertEqual(SleepTimes.ticks(from: a, to: b, tz: ny).map { SleepTimes.hour($0, tz: ny, style: .twelve, locale: us) }, ["12 AM", "2 AM", "4 AM", "6 AM"])
        let k = "Asia/Kolkata"
        let c = SleepTimes.seconds("2026-12-28", "22:30", tz: k) ?? 0
        XCTAssertEqual(SleepTimes.ticks(from: c, to: c + 14400, tz: k).map { SleepTimes.hm($0, tz: k) }, ["00:00", "02:00"])
        XCTAssertEqual(SleepTimes.ticks(from: b, to: a, tz: ny), [])
    }

    func testDaysOfANight() {
        XCTAssertEqual(SleepTimes.weekdayLetter("2026-12-28", locale: us), "M")
        XCTAssertEqual(SleepTimes.weekday("2026-12-28", locale: us), "Mon")
        XCTAssertEqual(SleepTimes.day("2026-12-28", locale: us), "Mon, Dec 28")
        XCTAssertEqual(SleepTimes.dayNumber("2026-12-08"), "8")
        XCTAssertEqual(SleepTimes.day("not a date", locale: us), "not a date")
    }

    func testTheClockChangeNightsReadBack() {
        for date in ["2026-10-31", "2027-03-13"] {
            for hm in ["22:05", "00:30", "05:15", "11:59"] {
                XCTAssertEqual(SleepTimes.hm(SleepTimes.seconds(date, hm, tz: ny), tz: ny), hm, "\(date) \(hm)")
            }
        }
    }

    // MARK: The review

    func testReviewPage() throws {
        let page = try XCTUnwrap(ReviewPage(JSONValue(data: fixture("sleep-review"))))
        XCTAssertTrue(page.last && page.hasData)
        XCTAssertFalse(page.reviewing)
        XCTAssertEqual(page.writtenBy, "a test model")
        XCTAssertEqual(page.basis.count, 4)
        XCTAssertEqual(page.suggestions.map(\.source), ["suggestion", "guide"])
        XCTAssertEqual(page.suggestions.map { SleepWords.change($0.proposal, fahrenheit: true, style: .twelve, locale: us) }, ["72° → 70°", "Bedtime 11:15 PM → 10:30 PM"])
        XCTAssertEqual(page.suggestions.map { SleepWords.signature($0.proposal) }, ["21.1", "22:30"])
        XCTAssertEqual(page.suggestions[0].proposal["phase_id"].string, "late", "kept in the server's own spelling")
        XCTAssertEqual(SleepWords.putAway(page.suggestions[0], forever: false), "Okay, not tonight")
        XCTAssertEqual(SleepWords.putAway(page.suggestions[0], forever: true), "Won't suggest your own changes again. Turn it back on in Studio → Autopilot.")
        XCTAssertEqual(SleepWords.putAway(page.suggestions[1], forever: true), "Won't suggest this again")
        XCTAssertNil(ReviewPage(["detail": "nope"]))
        let bare = try XCTUnwrap(ReviewPage(["date": "2026-12-28", "review": nil, "applied": [["id": "x", "change": nil, "can_undo": true]]]))
        XCTAssertNil(bare.answer)
        XCTAssertEqual(bare.applied, [ReviewApplied(id: "x", change: nil, canUndo: true)])
    }

    func testPets() throws {
        let pets = try EmberJSON.decode(SleepPets.self, from: Data(#"{"pets":[{"id":"a","name":"Milo","kind":"cat"},{"id":"b"}]}"#.utf8))
        XCTAssertEqual(pets.pets, [SleepPet(id: "a", name: "Milo"), SleepPet(id: "b", name: nil)])
    }

    // MARK: Fixing a night

    private func compare(_ fix: NightFix? = nil) throws -> NightCompare {
        var c = try EmberJSON.decode(NightCompare.self, from: fixture("sleep-compare"))
        c.fix = fix
        return c
    }

    func testCompare() throws {
        let c = try compare()
        XCTAssertEqual(c.available, true)
        XCTAssertEqual(SleepWords.compareTitle(c), "Bed and watch")
        XCTAssertEqual(c.stageAgreement, 90)
        var other = NightCompare()
        XCTAssertEqual(SleepWords.compareTitle(other), "Your night's times")
        other.hasWearable = true
        XCTAssertEqual(SleepWords.compareTitle(other), "Bed and watch")
        other.sleptAway = true
        XCTAssertEqual(SleepWords.compareTitle(other), "Slept away · Watch")
    }

    func testAFixSendsOnlyWhatWasChanged() throws {
        var e = NightFixEdit(try compare(), tz: ny)
        XCTAssertEqual(e.times, [.inBed: "22:24", .asleep: "22:35", .woke: "06:35", .out: "06:40"])
        XCTAssertEqual(NightFixEdit.Time.allCases.map { e.from($0) }, ["from watch", "from watch", "from watch", "from bed"])
        XCTAssertEqual(e.body(date: "2026-12-28"), ["date": "2026-12-28", "ups_wrong": [], "ups_added": [], "stretches": []])
        e.times[.woke] = "12:30"
        XCTAssertEqual(NightFixEdit.Time.allCases.filter(e.isOwn), [.woke])
        e.times[.inBed] = ""
        let body = e.body(date: "2026-12-28")
        XCTAssertNil(body.object?["in_bed_at"], "an emptied time is left as recorded")
        XCTAssertEqual(SleepTimes.hm(body["woke_at"].double, tz: ny), "12:30")
        XCTAssertEqual(body["woke_at"].double, SleepTimes.seconds("2026-12-29", "12:30", tz: ny), "a lie-in is the next day")
        e.takeBack(.woke)
        e.takeBack(.inBed)
        XCTAssertEqual(e.times, [.inBed: "22:24", .asleep: "22:35", .woke: "06:35", .out: "06:40"])
    }

    func testAnEarlierFixIsKeptAndCanBeTakenBack() throws {
        var fix = NightFix()
        fix.asleepAt = SleepTimes.seconds("2026-12-28", "23:10", tz: ny)
        fix.upsWrong = [NightSpan(start: 1000, end: 1600)]
        var c = try compare(fix)
        c.times?.asleepAt = NightTime(ts: fix.asleepAt, source: "you")
        var e = NightFixEdit(c, tz: ny)
        XCTAssertEqual(e.times[.asleep], "23:10")
        XCTAssertEqual(e.from(.asleep), "from your fix")
        XCTAssertEqual(e.body(date: "2026-12-28")["asleep_at"].double, fix.asleepAt)
        XCTAssertEqual(e.body(date: "2026-12-28")["ups_wrong"], [["start": 1000, "end": 1600]])
        XCTAssertTrue(e.isOwn(.asleep))
        e.takeBack(.asleep)
        XCTAssertEqual(e.times[.asleep], "")
        XCTAssertFalse(e.isOwn(.asleep))
        XCTAssertNil(e.body(date: "2026-12-28").object?["asleep_at"])
        // the moment is gone from the night, so it is listed to take back
        XCTAssertEqual(e.goneUps([]), [NightSpan(start: 1000, end: 1600)])
        XCTAssertEqual(e.goneUps([SleepMoment(kind: "out_of_bed", ts: 1200)]), [])
        e.wasUp(NightSpan(start: 1000, end: 1600))
        XCTAssertEqual(e.wrong, [])
    }

    func testUpsAndStretches() throws {
        var e = NightFixEdit(try compare(), tz: ny)
        let up = SleepMoment(kind: "out_of_bed", ts: 5000, minutes: 10)
        e.setWrong(up, true)
        e.setWrong(up, true)
        XCTAssertEqual(e.wrong, [NightSpan(start: 5000, end: 5600)])
        XCTAssertTrue(e.isWrong(5000))
        e.setWrong(up, false)
        XCTAssertEqual(e.wrong, [])

        XCTAssertEqual(e.add(.up, from: "", to: "03:00", pet: nil, date: "2026-12-28"), "Pick a start and an end after it.")
        XCTAssertEqual(e.add(.up, from: "03:00", to: "02:00", pet: nil, date: "2026-12-28"), "Pick a start and an end after it.")
        XCTAssertNil(e.add(.up, from: "23:50", to: "00:10", pet: nil, date: "2026-12-28"))
        XCTAssertNil(e.add(.pet, from: "02:00", to: "02:30", pet: "cat", date: "2026-12-28"))
        XCTAssertNil(e.add(.me, from: "03:00", to: "03:30", pet: "cat", date: "2026-12-28"))
        XCTAssertEqual(e.added.map { $0.end - $0.start }, [1200])
        XCTAssertEqual(e.stretches.map(\.who), ["pet", "me"])
        XCTAssertEqual(e.stretches.map(\.pet), ["cat", nil])
        XCTAssertEqual(e.body(date: "2026-12-28")["stretches"][0]["pet"].string, "cat")
        XCTAssertTrue(e.body(date: "2026-12-28")["stretches"][1]["pet"].isNull)
        e.remove(e.stretches[0])
        e.remove(e.added[0])
        XCTAssertEqual(e.stretches.count, 1)
        XCTAssertTrue(e.added.isEmpty)
    }
}
