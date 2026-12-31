import XCTest
@testable import EmberKit

// Writing nights into Apple Health: what is decided from the server's answers, and what the list remembers. The cases
// are the Android app's (web/android/app/src/test/java/app/embertide/HealthWriteTest.kt), so both phones decide alike;
// the two answers are a simulated night as the server gives it (shortened: fewer stages and readings).

private let listingText = #"{"kinds":{"sleep":[{"id":"orion","label":"Orion's sleep stages"},{"id":"estimate","label":"Ember & Tide's estimate from your bed's sensors"},{"id":"bed","label":"Your bed: when you slept, without stages"}],"hr":[{"id":"bed","label":"Your Orion bed's sensors"}],"resp_rate":[{"id":"bed","label":"Your Orion bed's sensors"}]},"nights":[{"date":"2026-11-06","over":false,"revs":{}},{"date":"2026-11-05","over":true,"revs":{"sleep":{"orion":"59dcba3cb3db","estimate":"9fcdfcb9955c","bed":"0cafa5ea60f0"},"hr":{"bed":"99fa81eef2cc"},"resp_rate":{"bed":"1b7c30181dc0"}}},{"date":"2026-11-04","over":true,"revs":{"sleep":{"orion":"aaaa00000001","bed":"aaaa00000002"},"hr":{"bed":"aaaa00000003"},"resp_rate":{"bed":"aaaa00000004"}}},{"date":"2026-11-03","over":true,"revs":{}}]}"#

private let nightText = #"{"date":"2026-11-05","over":true,"tz":"America/Chicago","utc_offset_s":-21600,"span":{"start":1793932200,"end":1794021300},"sleep":{"orion":{"label":"Orion's sleep stages","rev":"59dcba3cb3db","start":1793940119,"end":1793969997,"in_bed":{"start":1793940000,"end":1793970006},"segments":[{"start":1793940119,"end":1793940587,"stage":"light"},{"start":1793940587,"end":1793940814,"stage":"awake"},{"start":1793940814,"end":1793950000,"stage":"deep"},{"start":1793950000,"end":1793969997,"stage":"rem"}]},"bed":{"label":"Your bed: when you slept, without stages","rev":"0cafa5ea60f0","start":1793940119,"end":1793969997,"in_bed":{"start":1793940000,"end":1793970006},"segments":[]}},"hr":{"bed":{"label":"Your Orion bed's sensors","rev":"99fa81eef2cc","unit":"bpm","points":[[1793940000,69],[1793940060,73],[1793940180,69],[1793943540,61],[1793943600,60],[1793943660,58]]}},"resp_rate":{"bed":{"label":"Your Orion bed's sensors","rev":"1b7c30181dc0","unit":"breaths/min","points":[[1793940000,17.0],[1793940060,16.0],[1793940180,15.5]]}}}"#

private let all: [HealthKind: String] = [.sleep: "orion", .hr: "bed", .respRate: "bed"]
private typealias Written = HealthWrite.Written

private func listing() throws -> HealthWrite.Listing { try HealthWrite.parseListing(Data(listingText.utf8)) }
private func night(_ text: String = nightText) throws -> HealthWrite.Night { try HealthWrite.parseNight(Data(text.utf8)) }

private func steps(_ choices: [HealthKind: String] = all, written: [String: Written] = [:], again: Bool = false) throws -> [String] {
    HealthWrite.plan(try listing(), choices: choices, written: written, again: again).map { step -> String in
        switch step {
        case .write(let date, let kind, _, _): return "write \(date) \(kind.rawValue)"
        case .remove(let date, let kind): return "remove \(date) \(kind.rawValue)"
        }
    }
}

/// The list after a run that wrote everything `plan` asked for.
private func afterWriting(_ choices: [HealthKind: String] = all, before: [String: Written] = [:]) throws -> [String: Written] {
    var w = before
    for step in HealthWrite.plan(try listing(), choices: choices, written: before) {
        switch step {
        case .write(let date, let kind, let source, let rev):
            let k = HealthWrite.key(date, kind)
            w = HealthWrite.finished(HealthWrite.started(w, k, source: source, range: HealthWrite.Stretch(100, 200), version: 1, records: 1), k, rev: rev)
        case .remove(let date, let kind):
            w[HealthWrite.key(date, kind)] = nil
        }
    }
    return w
}

private func nightWith(sleep: String = "{}", hr: String = "{}", rr: String = "{}", span: String = #"{"start":1000,"end":90000}"#) -> String {
    #"{"date":"2026-11-05","over":true,"tz":"UTC","utc_offset_s":0,"span":\#(span),"sleep":\#(sleep),"hr":\#(hr),"resp_rate":\#(rr)}"#
}

final class HealthWriteAnswersTests: XCTestCase {
    func testTheListSaysWhatCanBeWrittenAndWhatEachNightHas() throws {
        let l = try listing()
        XCTAssertEqual(l.kinds[.sleep]?.map(\.id), ["orion", "estimate", "bed"])
        XCTAssertEqual(l.kinds[.sleep]?.first?.label, "Orion's sleep stages")
        XCTAssertEqual(l.nights.map(\.date), ["2026-11-06", "2026-11-05", "2026-11-04", "2026-11-03"])
        XCTAssertFalse(l.nights[0].over)
        XCTAssertEqual(l.nights[1].revs[.sleep]?["orion"], "59dcba3cb3db")
        XCTAssertEqual(l.nights[1].revs[.hr]?["bed"], "99fa81eef2cc")
        XCTAssertTrue(l.nights[3].revs.isEmpty)
    }

    func testAListWithThingsThisVersionDoesNotKnowIsStillRead() throws {
        let l = try HealthWrite.parseListing(Data(#"""
            {"kinds":{"sleep":[{"id":"bed"},{"label":"no id"},7],"hrv":[{"id":"ring","label":"Ring"}]},
             "nights":[{"date":"2026-11-05","over":true,"revs":{"sleep":{"bed":"abc","x":5,"y":""},"hrv":{"ring":"def"}},"new":1},
                       {"date":"not a date","over":true,"revs":{}}, "junk"],"more":true}
            """#.utf8))
        XCTAssertEqual(Array(l.kinds.keys), [.sleep])
        XCTAssertEqual(l.kinds[.sleep]?.map(\.label), ["bed"])                       // no label: the id stands in
        XCTAssertEqual(l.nights.count, 1)
        XCTAssertEqual(l.nights[0].revs, [.sleep: ["bed": "abc"]])
    }

    func testSomethingThatIsNotTheListIsRefused() {
        for bad in ["", "<html>Sign in</html>", "[]", #"{"kinds":{}}"#, #"{"nights":[]}"#, #"{"kinds":{},"nights":[]} trailing"#] {
            XCTAssertThrowsError(try HealthWrite.parseListing(Data(bad.utf8)), "accepted: \(bad)")
        }
    }

    func testANightIsReadWithItsStagesAsAppleHealthNamesThem() throws {
        let n = try night()
        XCTAssertTrue(n.over)
        XCTAssertEqual(n.date, "2026-11-05")
        XCTAssertEqual(n.spanStart, 1_793_932_200)
        XCTAssertEqual(n.spanEnd, 1_794_021_300)
        XCTAssertEqual(n.tz, "America/Chicago")
        XCTAssertEqual(n.offsetS, -21600)
        let s = try XCTUnwrap(n.entries[.sleep]?["orion"])
        XCTAssertEqual(s.rev, "59dcba3cb3db")
        XCTAssertEqual(s.start, 1_793_940_119)
        XCTAssertEqual(s.end, 1_793_969_997)
        XCTAssertEqual(s.inBed, HealthWrite.Stretch(1_793_940_000, 1_793_970_006))
        XCTAssertEqual(s.stages.map(\.stage), [.light, .awake, .deep, .rem])
        XCTAssertEqual([HealthSleep.Stage.awake, .light, .deep, .rem].map { HealthWrite.value($0) }, [.awake, .core, .deep, .rem])
        XCTAssertEqual(n.entries[.sleep]?["bed"]?.stages, [])                       // a sleep without stages
        XCTAssertEqual(n.entries[.hr]?["bed"]?.points.map(\.v), [69, 73, 69, 61, 60, 58])
        XCTAssertEqual(n.entries[.respRate]?["bed"]?.points[2], HealthWrite.Point(1_793_940_180, 15.5))
    }

    func testStagesNeverOverlapAndNeverLeaveTheirSleep() throws {
        let n = try night(nightWith(sleep: #"""
            {"ring":{"label":"Ring","rev":"r1","start":2000,"end":9000,"segments":[
            {"start":5000,"end":7000,"stage":"deep"},{"start":1500,"end":3000,"stage":"light"},{"start":2500,"end":5200,"stage":"rem"},
            {"start":6000,"end":6500,"stage":"awake"},{"start":7000,"end":7000,"stage":"light"},{"start":7200,"end":7900,"stage":"dozing"},
            {"start":8000,"end":12000,"stage":"light"},{"start":"8100","end":8200,"stage":"rem"}]}}
            """#))
        let st = try XCTUnwrap(n.entries[.sleep]?["ring"]).stages
        XCTAssertEqual(st, [HealthWrite.Piece(2000, 3000, .light), HealthWrite.Piece(3000, 5200, .rem), HealthWrite.Piece(5200, 7000, .deep), HealthWrite.Piece(8000, 9000, .light)])
        for (a, b) in zip(st, st.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start) }
    }

    /// The bed's own estimate claims no sleep where the person marked a stretch as the pet: its stages need not touch.
    func testAGapBetweenStagesStaysAGap() throws {
        let n = try night(nightWith(sleep: #"""
            {"estimate":{"label":"Estimate","rev":"e1","start":2100,"end":8000,"in_bed":{"start":2000,"end":8600},"segments":[
            {"start":2100,"end":3000,"stage":"light"},{"start":3000,"end":4000,"stage":"deep"},
            {"start":5200,"end":6000,"stage":"rem"},{"start":6000,"end":8000,"stage":"light"}]}}
            """#))
        let entry = try XCTUnwrap(n.entries[.sleep]?["estimate"])
        XCTAssertEqual(entry.stages, [HealthWrite.Piece(2100, 3000, .light), HealthWrite.Piece(3000, 4000, .deep),
                                      HealthWrite.Piece(5200, 6000, .rem), HealthWrite.Piece(6000, 8000, .light)])
        XCTAssertEqual(entry.inBed, HealthWrite.Stretch(2000, 8600))               // the time in bed is the server's, not the first and last stage
        let samples = HealthWrite.samples(person: "p1", night: n, entry: entry)
        XCTAssertEqual(samples.map(\.start), [2000, 2100, 3000, 5200, 6000])
        XCTAssertEqual(samples.map(\.end), [8600, 3000, 4000, 6000, 8000])        // nothing from 4000 to 5200: not filled, not bridged
        XCTAssertEqual(samples.map(\.value), [0, 3, 4, 5, 3])
    }

    func testASleepOutsideItsNightIsNotWritten() throws {
        let early = #"{"bed":{"label":"Bed","rev":"r","start":900,"end":5000,"segments":[]}}"#
        let late = #"{"bed":{"label":"Bed","rev":"r","start":5000,"end":90001,"segments":[]}}"#
        let backwards = #"{"bed":{"label":"Bed","rev":"r","start":5000,"end":5000,"segments":[]}}"#
        let noRev = #"{"bed":{"label":"Bed","start":5000,"end":6000,"segments":[]}}"#
        for s in [early, late, backwards, noRev] { XCTAssertEqual(try night(nightWith(sleep: s)).entries[.sleep], [:], s) }
        // the time in bed is left out when it does not fit the night; the sleep itself stays
        let n = try night(nightWith(sleep: #"{"bed":{"label":"Bed","rev":"r","start":5000,"end":6000,"in_bed":{"start":900,"end":6100},"segments":[]}}"#))
        XCTAssertNil(n.entries[.sleep]?["bed"]?.inBed)
        XCTAssertEqual(n.entries[.sleep]?["bed"]?.start, 5000)
    }

    func testReadingsOutsideTheNightOrOutsideWhatAHeartCanDoAreLeftOut() throws {
        let n = try night(nightWith(
            hr: #"{"bed":{"label":"Bed","rev":"h","unit":"bpm","points":[[5060,61.4],[5000,60],[999,55],[90000,56],[5120,0],[5180,301],[5060,99],[5240,"62"],[5300]]}}"#,
            rr: #"{"bed":{"label":"Bed","rev":"b","unit":"breaths/min","points":[[5000,14.5],[5060,0],[5120,1001],[5180,-3]]}}"#))
        XCTAssertEqual(n.entries[.hr]?["bed"]?.points, [HealthWrite.Point(5000, 60), HealthWrite.Point(5060, 61)])     // in order, whole beats, each minute once
        XCTAssertEqual(n.entries[.respRate]?["bed"]?.points, [HealthWrite.Point(5000, 14.5)])
        // nothing usable left: the entry is not there at all, so nothing is marked written for it
        let none = try night(nightWith(hr: #"{"bed":{"label":"Bed","rev":"h","points":[[999,55]]}}"#))
        XCTAssertEqual(none.entries[.hr], [:])
    }

    func testANightWithoutAProperSpanIsRefused() {
        for span in ["null", #"{"start":1000}"#, #"{"start":5000,"end":5000}"#, #"{"start":1000,"end":999999}"#, #"{"start":0,"end":5000}"#] {
            XCTAssertThrowsError(try night(nightWith(span: span)), "accepted: \(span)")
        }
    }

    func testTheShortNameOfASourceIsWhatAppleHealthShowsAsTheDevice() throws {
        let named = nightText.replacingOccurrences(of: #""label":"Orion's sleep stages","rev""#, with: #""label":"Orion's sleep stages","name":"Orion","rev""#)
            .replacingOccurrences(of: #""label":"Your Orion bed's sensors","rev":"99fa81eef2cc""#, with: #""label":"Your Orion bed's sensors","name":"Orion bed","rev":"99fa81eef2cc""#)
        let n = try night(named)
        XCTAssertEqual(n.entries[.sleep]?["orion"]?.device, "Orion")
        XCTAssertEqual(n.entries[.hr]?["bed"]?.device, "Orion bed")
        XCTAssertEqual(n.entries[.sleep]?["orion"]?.label, "Orion's sleep stages")       // the sentence stays the label
        // a server from before it sent names: never the sentence
        XCTAssertEqual(try night().entries[.sleep]?["orion"]?.device, "Ember & Tide")
        let offers = try HealthWrite.parseListing(Data(#"{"kinds":{"sleep":[{"id":"orion","label":"Orion's sleep stages","name":"Orion"},{"id":"bed","label":"x"}]},"nights":[]}"#.utf8))
        XCTAssertEqual(offers.kinds[.sleep]?.map(\.name), ["Orion", ""])
    }

    func testOnlyAServerThatDoesNotKnowTheListIsAnOldServer() {
        XCTAssertEqual(HealthWrite.refusal(status: 404, message: "Not Found", list: true), .trouble(.serverOld))
        XCTAssertEqual(HealthWrite.refusal(status: 405, message: "Method Not Allowed", list: true), .trouble(.serverOld))
        XCTAssertEqual(HealthWrite.refusal(status: 404, message: "unknown person p9", list: true), .trouble(.person))     // it knows the route, not the person
        XCTAssertEqual(HealthWrite.refusal(status: 404, message: "unknown person p9", list: false), .trouble(.person))
        XCTAssertEqual(HealthWrite.refusal(status: 404, message: "no rhythm for that night", list: false), .noNight)      // passed over, no trouble
        XCTAssertEqual(HealthWrite.refusal(status: 405, message: "", list: false), .trouble(.server))
        XCTAssertEqual(HealthWrite.refusal(status: 401, message: "", list: true), .trouble(.signin))
        XCTAssertEqual(HealthWrite.refusal(status: 403, message: "", list: false), .trouble(.signin))
        XCTAssertEqual(HealthWrite.refusal(status: 500, message: "", list: true), .trouble(.server))
        XCTAssertEqual(HealthWrite.refusal(status: 502, message: "502", list: false), .trouble(.server))
        XCTAssertEqual(HealthWrite.refusal(status: nil, message: "can't reach your server right now", list: true), .trouble(.server))
    }

    func testTheReportSaysWhatTheChosenSourcesHave() throws {
        // the maker has not scored the newest finished night yet; the bed's heart rate for it is there
        let l = try HealthWrite.parseListing(Data(#"""
            {"kinds":{"sleep":[{"id":"orion","label":"Orion's sleep stages"},{"id":"bed","label":"x"}],"hr":[{"id":"bed","label":"y"}]},
             "nights":[{"date":"2026-11-06","over":false,"revs":{}},
                       {"date":"2026-11-05","over":true,"revs":{"sleep":{"bed":"b1"},"hr":{"bed":"h1"}}},
                       {"date":"2026-11-04","over":true,"revs":{"sleep":{"orion":"o1","bed":"b2"},"hr":{"bed":"h2"}}}]}
            """#.utf8))
        let o = HealthWrite.outlook(l, [.sleep: "orion", .hr: "bed"])
        XCTAssertEqual(o.have, [.sleep: 1, .hr: 2])
        XCTAssertEqual(o.late, [.sleep])
        // nothing late once it arrived, nor when the night has nothing from anyone (away), nor for a source that is gone
        XCTAssertEqual(HealthWrite.outlook(try listing(), all).late, [])
        XCTAssertEqual(HealthWrite.outlook(try listing(), all).have, [.sleep: 2, .hr: 2, .respRate: 2])
        let first = try HealthWrite.parseListing(Data(#"{"kinds":{"sleep":[{"id":"orion","label":"x"}]},"nights":[{"date":"2026-11-06","over":false,"revs":{}},{"date":"2026-11-05","over":true,"revs":{}}]}"#.utf8))
        XCTAssertEqual(HealthWrite.outlook(first, [.sleep: "orion"]).have, [.sleep: 0])          // no finished night to write yet
        XCTAssertEqual(HealthWrite.outlook(first, [.sleep: "orion"]).late, [])
        XCTAssertEqual(HealthWrite.outlook(l, [.sleep: "oura"]).late, [])
    }
}

final class HealthWriteSamplesTests: XCTestCase {
    func testASleepIsTheTimeInBedAndOneSampleForEachStage() throws {
        let n = try night()
        let sleep = HealthWrite.samples(person: "p1", night: n, entry: try XCTUnwrap(n.entries[.sleep]?["orion"]))
        XCTAssertEqual(sleep.map(\.id), ["et:p1:2026-11-05:sleep:inbed", "et:p1:2026-11-05:sleep:1793940119", "et:p1:2026-11-05:sleep:1793940587",
                                         "et:p1:2026-11-05:sleep:1793940814", "et:p1:2026-11-05:sleep:1793950000"])
        // Apple Health's own numbers: in bed 0, awake 2, core 3, deep 4, REM 5
        XCTAssertEqual(sleep.map(\.value), [0, 3, 2, 4, 5])
        XCTAssertEqual(sleep[0].start, 1_793_940_000)
        XCTAssertEqual(sleep[0].end, 1_793_970_006)
        XCTAssertEqual(sleep[1].end, sleep[2].start)
        XCTAssertEqual(sleep[4].end, 1_793_969_997)
        // another person's samples never share an id with these
        XCTAssertEqual(HealthWrite.samples(person: "p2", night: n, entry: try XCTUnwrap(n.entries[.sleep]?["orion"]))[1].id, "et:p2:2026-11-05:sleep:1793940119")
    }

    func testASourceWithoutStagesIsOneAsleepSampleFromStartToEnd() throws {
        let n = try night()
        let sleep = HealthWrite.samples(person: "p1", night: n, entry: try XCTUnwrap(n.entries[.sleep]?["bed"]))
        XCTAssertEqual(sleep, [HealthWrite.Sample(id: "et:p1:2026-11-05:sleep:inbed", start: 1_793_940_000, end: 1_793_970_006, value: 0),
                               HealthWrite.Sample(id: "et:p1:2026-11-05:sleep:1793940119", start: 1_793_940_119, end: 1_793_969_997, value: 1)])
        // no time in bed from the server: the sleep alone
        let bare = try night(nightWith(sleep: #"{"bed":{"label":"Bed","rev":"r","start":5000,"end":6000,"in_bed":null,"segments":[]}}"#))
        XCTAssertEqual(HealthWrite.samples(person: "p1", night: bare, entry: try XCTUnwrap(bare.entries[.sleep]?["bed"])).map(\.value), [1])
    }

    func testEveryReadingIsOneSampleOfItsMinute() throws {
        let n = try night()
        let hr = HealthWrite.samples(person: "p1", night: n, entry: try XCTUnwrap(n.entries[.hr]?["bed"]))
        XCTAssertEqual(hr.map(\.id), ["et:p1:2026-11-05:hr:1793940000", "et:p1:2026-11-05:hr:1793940060", "et:p1:2026-11-05:hr:1793940180",
                                      "et:p1:2026-11-05:hr:1793943540", "et:p1:2026-11-05:hr:1793943600", "et:p1:2026-11-05:hr:1793943660"])
        XCTAssertEqual(hr.map(\.value), [69, 73, 69, 61, 60, 58])
        XCTAssertEqual(hr.map { $0.end - $0.start }, [60, 60, 60, 60, 60, 60])
        let rr = HealthWrite.samples(person: "p1", night: n, entry: try XCTUnwrap(n.entries[.respRate]?["bed"]))
        XCTAssertEqual(rr.map(\.id), ["et:p1:2026-11-05:rr:1793940000", "et:p1:2026-11-05:rr:1793940060", "et:p1:2026-11-05:rr:1793940180"])
        XCTAssertEqual(rr[2].value, 15.5)
        XCTAssertEqual(HealthWrite.range(hr), HealthWrite.Stretch(1_793_940_000, 1_793_943_660))       // where the first and the last begin
        XCTAssertNil(HealthWrite.range([]))
    }

    func testSamplesNeverOverlapNeverLeaveTheNightAndComeOutTheSameEveryTime() throws {
        let points = (0..<500).map { "[\(1_793_940_000 + $0 * 45),\(55 + $0 % 9)]" }.joined(separator: ",")
        let n = try night(nightWith(hr: #"{"bed":{"label":"Bed","rev":"h","unit":"bpm","points":[\#(points)]}}"#, span: #"{"start":1793932200,"end":1793962470}"#))
        let e = try XCTUnwrap(n.entries[.hr]?["bed"])
        XCTAssertEqual(e.points.count, 500)
        let out = HealthWrite.samples(person: "p1", night: n, entry: e)
        XCTAssertEqual(out.count, 500)
        XCTAssertEqual(Set(out.map(\.id)).count, 500)
        for s in out {
            XCTAssertLessThan(s.start, s.end)
            XCTAssertGreaterThanOrEqual(s.start, n.spanStart)
            XCTAssertLessThanOrEqual(s.end, n.spanEnd)
        }
        for (a, b) in zip(out, out.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start) }     // 45 seconds apart: none reaches into the next
        XCTAssertEqual(out.last?.end, 1_793_962_470)                                             // the span's end, not a second more
        // the same night read again gives the same ids: Apple Health replaces instead of adding
        XCTAssertEqual(HealthWrite.samples(person: "p1", night: n, entry: e), out)
    }

    func testAReadingInTheNightsLastSecondIsStillASample() throws {
        let n = try night(nightWith(hr: #"{"bed":{"label":"Bed","rev":"h","points":[[89940,60],[89999,61]]}}"#))
        let out = HealthWrite.samples(person: "p1", night: n, entry: try XCTUnwrap(n.entries[.hr]?["bed"]))
        XCTAssertEqual(out.map(\.start), [89940, 89999])
        XCTAssertEqual(out.map(\.end), [89999, 90000])
    }

    func testSavesGoInPieces() {
        let all = Array(1...1001)
        let parts = HealthWrite.chunks(all)
        XCTAssertEqual(parts.flatMap { $0 }, all)
        XCTAssertTrue(parts.allSatisfy { $0.count <= 400 })
        XCTAssertEqual(parts.count, 3)
        XCTAssertTrue(HealthWrite.chunks([Int]()).isEmpty)
    }

    func testSamplesCarryTheHomesOwnTimeZone() {
        XCTAssertEqual(HealthWrite.zone("America/New_York", fallbackS: 0), "America/New_York")
        let made = HealthWrite.zone("Not/AZone", fallbackS: -21600)                               // the offset the server sent
        XCTAssertEqual(made.flatMap { TimeZone(identifier: $0) }?.secondsFromGMT(), -21600)
        XCTAssertEqual(HealthWrite.zone("", fallbackS: 0).flatMap { TimeZone(identifier: $0) }?.secondsFromGMT(), 0)
        XCTAssertNil(HealthWrite.zone("", fallbackS: 999_999))                                    // unknown rather than wrong
    }

    func testEveryWriteOfANightCarriesAHigherVersion() {
        XCTAssertEqual(HealthWrite.nextVersion(before: nil, now: 1_793_990_000), 1_793_990_000)
        XCTAssertEqual(HealthWrite.nextVersion(before: 1_793_990_000, now: 1_793_990_000), 1_793_990_001)     // twice in the same second
        XCTAssertEqual(HealthWrite.nextVersion(before: 1_793_990_000, now: 1_793_990_500), 1_793_990_500)
        XCTAssertEqual(HealthWrite.nextVersion(before: 1_900_000_000, now: 1_793_990_500), 1_900_000_001)     // the phone's clock went back
    }

    func testTheAppsOwnSamplesAreNeverReadBackExceptADebugBuildsTestData() {
        XCTAssertTrue(HealthMark.passOver(own: true, test: false, debug: false))        // a night the app wrote
        XCTAssertTrue(HealthMark.passOver(own: true, test: false, debug: true))
        XCTAssertTrue(HealthMark.passOver(own: true, test: true, debug: false))         // a release build knows no test data
        XCTAssertFalse(HealthMark.passOver(own: true, test: true, debug: true))         // the simulator's made-up watch
        XCTAssertFalse(HealthMark.passOver(own: false, test: false, debug: false))      // a watch, a ring, another app
        XCTAssertFalse(HealthMark.passOver(own: false, test: true, debug: true))
        XCTAssertNotEqual(HealthMark.night, HealthMark.test)
    }
}

final class HealthWritePlanTests: XCTestCase {
    func testTheFirstRunWritesEveryFinishedNightThatHasSomething() throws {
        XCTAssertEqual(try steps(), ["write 2026-11-05 sleep", "write 2026-11-05 hr", "write 2026-11-05 resp_rate",
                                     "write 2026-11-04 sleep", "write 2026-11-04 hr", "write 2026-11-04 resp_rate"])
        // tonight is not over and 11-03 has nothing: neither is touched
        XCTAssertEqual(HealthWrite.plan(try listing(), choices: all, written: [:]).first, HealthWrite.Step.write(date: "2026-11-05", kind: .sleep, source: "orion", rev: "59dcba3cb3db"))
    }

    func testNothingChosenNothingWritten() throws {
        XCTAssertEqual(try steps([:]), [])
        XCTAssertEqual(try steps([.hr: "bed"]), ["write 2026-11-05 hr", "write 2026-11-04 hr"])                      // only what is on
    }

    func testANightAlreadyWrittenIsNotWrittenAgain() throws {
        let w = try afterWriting()
        XCTAssertEqual(w.count, 6)
        XCTAssertEqual(try steps(written: w), [])
        var kept = HealthWriteLedger()                                                    // nor after the app restarted
        kept.owner = HealthOwner(address: "https://bed.home.example", server: "id-one", person: "p1")
        kept.written = w
        let back = try JSONDecoder().decode(HealthWriteLedger.self, from: JSONEncoder().encode(kept))
        XCTAssertEqual(back.written, w)
        XCTAssertEqual(try steps(written: back.written), [])
    }

    func testANightIsWrittenAgainWhenItsDataChangedOrTheSourceDid() throws {
        let w = try afterWriting()
        var changed = w
        changed["2026-11-05|sleep"] = Written(source: "orion", rev: "an older rev", from: 100, to: 200, version: 1, records: 1)
        XCTAssertEqual(try steps(written: changed), ["write 2026-11-05 sleep"])
        // the person now wants the bed's times instead of Orion's stages: both nights, sleep only
        var bed = all
        bed[.sleep] = "bed"
        XCTAssertEqual(try steps(bed, written: w), ["write 2026-11-05 sleep", "write 2026-11-04 sleep"])
    }

    func testANightThatWasOnlyStartedIsDoneAgain() throws {
        var w = try afterWriting()
        w = HealthWrite.started(w, "2026-11-04|hr", source: "bed", range: HealthWrite.Stretch(100, 200), version: 5, records: 9)       // the run stopped before the last save
        XCTAssertEqual(w["2026-11-04|hr"]?.done, false)
        XCTAssertEqual(try steps(written: w), ["write 2026-11-04 hr"])
        w = HealthWrite.finished(w, "2026-11-04|hr", rev: "aaaa00000003")
        XCTAssertEqual(try steps(written: w), [])
        XCTAssertEqual(Set(HealthWrite.finished(w, "2026-01-01|hr", rev: "x").keys), Set(w.keys))   // finishing what never started adds nothing
    }

    func testWhatTheSourceNoLongerHasIsTakenBack() throws {
        // 11-03 was written, then marked as a night away: the server has nothing for it any more
        var w = try afterWriting()
        w["2026-11-03|sleep"] = Written(source: "orion", rev: "old", from: 100, to: 200, version: 1, records: 1)
        XCTAssertEqual(try steps(written: w), ["remove 2026-11-03 sleep"])
        XCTAssertEqual(try steps(written: try afterWriting()), [])                         // nothing written there: nothing to take back
    }

    func testSwitchingAKindOffLeavesWhatWasWritten() throws {
        XCTAssertEqual(try steps([.sleep: "orion"], written: try afterWriting()), [])      // heart rate and breathing off: no removal
    }

    func testASourceThatIsNoLongerOfferedChangesNothing() throws {
        let w = try afterWriting([.sleep: "oura"], before: ["2026-11-05|sleep": Written(source: "oura", rev: "x", from: 100, to: 200, version: 1, records: 1)])
        XCTAssertEqual(HealthWrite.gone(try listing(), [.sleep: "oura", .hr: "bed"]), [.sleep])
        XCTAssertEqual(try steps([.sleep: "oura", .hr: "bed"], written: w), ["write 2026-11-05 hr", "write 2026-11-04 hr"])
        XCTAssertEqual(HealthWrite.gone(try listing(), all), [])
    }

    func testWriteAgainWritesEveryNightWhateverTheListSays() throws {
        let again = try steps(written: try afterWriting(), again: true)
        XCTAssertEqual(again.count, 6)
        XCTAssertFalse(again.contains { $0.hasPrefix("remove") })
    }

    func testWriteAgainThatIsCutShortLeavesTheRestToTheNextRun() throws {
        let w = try afterWriting()
        XCTAssertEqual(try steps(written: w), [])
        let asked = HealthWrite.plan(try listing(), choices: all, written: w, again: true)
        // every night it is about to write again goes back to "started" before the first one is touched
        let marked = HealthWrite.askedAgain(w, asked)
        for step in asked {
            guard case .write(let date, let kind, _, _) = step else { return XCTFail("\(step)") }
            XCTAssertEqual(marked[HealthWrite.key(date, kind)]?.started, true)
        }
        XCTAssertTrue(HealthWrite.unsettledAny(w, marked))
        // the run gets one night done and then the server is gone: the next run has no "again" and still writes the rest
        guard case .write(let date, let kind, _, let rev)? = asked.first else { return XCTFail("nothing asked") }
        let after = HealthWrite.finished(marked, HealthWrite.key(date, kind), rev: rev)
        let next = HealthWrite.plan(try listing(), choices: all, written: after)
        XCTAssertEqual(next.count, asked.count - 1)
        XCTAssertFalse(next.contains(HealthWrite.Step.write(date: date, kind: kind, source: "orion", rev: rev)))
        for step in next { if case .remove = step { XCTFail("\(step)") } }
        // and it keeps looking at 30 nights until they are done
        XCTAssertTrue(HealthWrite.fullNext(flag: false, ranFull: false, error: nil, sameChoices: true, written: after, today: "2026-11-06"))
        // a night Apple Health refused is asked for again too; what the plan does not name stays as it is
        let k = "2026-11-05|sleep"
        var refused = HealthWrite.refused(w, k, source: "orion", rev: try XCTUnwrap(w[k]).rev, version: 2)
        refused["2026-10-01|sleep"] = Written(source: "orion", rev: "old", from: 1, to: 2, version: 1, records: 1)
        let again = HealthWrite.askedAgain(refused, HealthWrite.plan(try listing(), choices: all, written: refused, again: true))
        XCTAssertEqual(again[k]?.started, true)
        XCTAssertEqual(again[k]?.refused, false)
        XCTAssertEqual(again["2026-10-01|sleep"]?.done, true)
        // a kind taken back in the same plan is not touched here
        XCTAssertEqual(HealthWrite.askedAgain(w, [HealthWrite.Step.remove(date: "2026-11-05", kind: .sleep)]), w)
    }

    func testARunWithNothingToDoDoesNotTakeTheWordsOfOneThatJustWrote() {
        let t = 1_798_000_000.0
        // A switch is turned on, Apple Health asks, the app comes back to the front: the page's run writes the nights
        // and a quiet run follows it within a second and finds nothing to do.
        XCTAssertTrue(HealthWrite.reportStands(lastTs: t, did: true, trouble: false, now: t + 0.07, idle: true))
        XCTAssertTrue(HealthWrite.reportStands(lastTs: t, did: true, trouble: false, now: t + HealthWrite.reportStandsFor - 1, idle: true))
        // later it is news again that nothing was missing
        XCTAssertFalse(HealthWrite.reportStands(lastTs: t, did: true, trouble: false, now: t + HealthWrite.reportStandsFor, idle: true))
        // a run that did something, or had trouble, always speaks for itself
        XCTAssertFalse(HealthWrite.reportStands(lastTs: t, did: true, trouble: false, now: t + 1, idle: false))
        // the last one did nothing either, or was cut short (the page must not keep saying "the rest wasn't written"), or the clock went back
        XCTAssertFalse(HealthWrite.reportStands(lastTs: t, did: false, trouble: false, now: t + 1, idle: true))
        XCTAssertFalse(HealthWrite.reportStands(lastTs: t, did: true, trouble: true, now: t + 1, idle: true))
        XCTAssertFalse(HealthWrite.reportStands(lastTs: t, did: true, trouble: false, now: t - 5, idle: true))
        XCTAssertFalse(HealthWrite.reportStands(lastTs: 0, did: false, trouble: false, now: t, idle: true))
    }

    func testANightAppleHealthRefusedIsLeftOutAndNotAskedForOnEveryRun() throws {
        let k = "2026-11-05|sleep"
        var w = try afterWriting()
        w = HealthWrite.refused(HealthWrite.started(w, k, source: "orion", range: HealthWrite.Stretch(100, 200), version: 7, records: 1), k, source: "orion", rev: "59dcba3cb3db", version: 7)
        XCTAssertEqual(w[k]?.refused, true)
        XCTAssertEqual(w[k]?.done, false)
        XCTAssertEqual(w[k]?.started, false)
        XCTAssertEqual(try steps(written: w), [])                                          // the same data: not tried again
        let back = try JSONDecoder().decode([String: Written].self, from: JSONEncoder().encode(w))       // nor after a restart
        XCTAssertEqual(back, w)
        XCTAssertEqual(HealthWrite.summary(w)[.sleep]?.nights, 1)                           // it is not counted as written
        XCTAssertEqual(HealthWrite.refusedNights(w, kinds: [.sleep, .hr]), 1)
        XCTAssertEqual(HealthWrite.refusedNights(w, kinds: [.hr]), 0)
        // its data changed, the source changed, or the person asked to write again: tried again
        var changed = w
        changed[k] = Written(source: "orion", rev: "an older rev", from: 0, to: 0, version: 7, records: 0, refused: true)
        XCTAssertEqual(try steps(written: changed), ["write 2026-11-05 sleep"])
        var bed = all
        bed[.sleep] = "bed"
        XCTAssertEqual(try steps(bed, written: w).filter { $0.hasPrefix("write 2026-11-05") }, ["write 2026-11-05 sleep"])
        XCTAssertTrue(try steps(written: w, again: true).contains("write 2026-11-05 sleep"))
        // it holds up neither the other nights nor the end of "look at 30 nights"
        XCTAssertFalse(HealthWrite.fullNext(flag: true, ranFull: true, error: nil, sameChoices: true, written: w, today: "2026-11-06"))
        // and a neighbour's delete has nothing of it to take
        XCTAssertEqual(HealthWrite.unsettled(w, kind: .sleep, spanStart: 0, spanEnd: .max, except: "x")[k]?.refused, true)
    }

    func testANightThatFailedIsNotTriedAgainInTheSameRunAndCountsOnce() throws {
        // the first look could not write 11-05; the second plans again and must leave it to the next run
        let w = HealthWrite.started([:], "2026-11-05|sleep", source: "orion", range: HealthWrite.Stretch(100, 200), version: 1, records: 1)
        let again = HealthWrite.plan(try listing(), choices: all, written: w, skip: ["2026-11-05"])
        XCTAssertFalse(again.contains { $0.date == "2026-11-05" })
        XCTAssertTrue(again.contains { $0.date == "2026-11-04" })
        XCTAssertTrue(HealthWrite.plan(try listing(), choices: all, written: w).contains { $0.date == "2026-11-05" })      // the next run does
        // a night written in the first look, set back and written once more in the second, is one night
        XCTAssertEqual(HealthWrite.counted(["2026-11-05|sleep", "2026-11-05|hr", "2026-11-04|sleep"]), [.sleep: 2, .hr: 1])
        XCTAssertEqual(HealthWrite.counted([]), [:])
    }

    func testLookingAtThirtyNightsEndsOnlyWhenARunDidItForTheSameChoices() throws {
        let today = "2026-11-06"
        let w = try afterWriting()
        func next(_ flag: Bool, _ ranFull: Bool, _ error: HealthWrite.Trouble?, _ same: Bool, _ list: [String: Written]) -> Bool {
            HealthWrite.fullNext(flag: flag, ranFull: ranFull, error: error, sameChoices: same, written: list, today: today)
        }
        XCTAssertFalse(next(true, true, nil, true, w))                 // done
        XCTAssertTrue(next(true, true, nil, false, w))                 // a choice changed while it ran: the new choice still needs its 30 nights
        XCTAssertTrue(next(true, true, .server, true, w))              // it did not get through
        XCTAssertTrue(next(true, false, nil, true, w))                 // the flag was set after this run began (it looked at 7)
        XCTAssertFalse(next(false, false, nil, true, w))
        // a night set back to "started" may be older than the week a usual run looks at: 30 next time
        var old = w
        old["2026-10-20|hr"] = Written(source: "bed", rev: "", from: 100, to: 200, version: 1, records: 3)
        XCTAssertTrue(next(false, false, nil, true, old))
        XCTAssertTrue(next(false, true, nil, true, old))
        // ... but not for one that no list reaches any more
        var ancient = w
        ancient["2026-09-20|hr"] = Written(source: "bed", rev: "", from: 100, to: 200, version: 1, records: 3)
        XCTAssertFalse(next(true, true, nil, true, ancient))
    }

    func testTakingANightBackAlsoSetsItsNeighbourBackWhenTheDeleteReachesIt() {
        // 11-04's heart rate was written when the evening began later: its samples reach into what 11-03's removal deletes
        let w = ["2026-11-03|hr": Written(source: "bed", rev: "a", from: 1000, to: 5000, version: 1, records: 3),
                 "2026-11-04|hr": Written(source: "bed", rev: "b", from: 4800, to: 9000, version: 1, records: 3),
                 "2026-11-05|hr": Written(source: "bed", rev: "c", from: 9500, to: 12000, version: 1, records: 3)]
        let marked = HealthWrite.unsettled(w, kind: .hr, spanStart: 1000, spanEnd: 5001, except: "2026-11-03|hr")
        XCTAssertTrue(HealthWrite.unsettledAny(w, marked))
        XCTAssertEqual(marked["2026-11-04|hr"]?.started, true)
        XCTAssertEqual(marked["2026-11-05|hr"]?.done, true)
        // side by side, as nights usually are: nothing is set back, and nothing asks for 30 nights
        var apart = w
        apart["2026-11-04|hr"] = Written(source: "bed", rev: "b", from: 5001, to: 9000, version: 1, records: 3)
        XCTAssertFalse(HealthWrite.unsettledAny(apart, HealthWrite.unsettled(apart, kind: .hr, spanStart: 1000, spanEnd: 5001, except: "2026-11-03|hr")))
    }

    func testANightWhoseSamplesADeleteMayHaveTakenIsWrittenAgain() {
        let w = ["2026-11-04|hr": Written(source: "bed", rev: "a", from: 1000, to: 5000, version: 1, records: 3),
                 "2026-11-05|hr": Written(source: "bed", rev: "b", from: 6000, to: 9000, version: 1, records: 3),
                 "2026-11-04|sleep": Written(source: "bed", rev: "c", from: 1000, to: 5000, version: 1, records: 1),
                 "2026-11-03|hr": Written(source: "bed", rev: "d", from: 100, to: 400, version: 1, records: 3)]
        // heart rate is deleted from 4500 to 9500 to write 11-05 again: 11-04's heart rate reaches into that
        let u = HealthWrite.unsettled(w, kind: .hr, spanStart: 4500, spanEnd: 9500, except: "2026-11-05|hr")
        XCTAssertEqual(u["2026-11-04|hr"]?.done, false)
        XCTAssertEqual(u["2026-11-05|hr"]?.done, true)             // the night being written is handled by its own "started"
        XCTAssertEqual(u["2026-11-04|sleep"]?.done, true)          // another kind is another type of sample: untouched
        XCTAssertEqual(u["2026-11-03|hr"]?.done, true)
        // the usual case, nights side by side: nothing is unsettled
        XCTAssertTrue(HealthWrite.unsettled(w, kind: .hr, spanStart: 5001, spanEnd: 9500, except: "2026-11-05|hr").values.allSatisfy(\.done))
    }

    func testRemovingSaysEveryKindItCouldNotDeleteOrLookAt() {
        // everything allowed: nothing to say
        var l = HealthWrite.leftover(allowed: [.sleep, .hr, .respRate], listed: [.sleep], everWritten: [.sleep])
        XCTAssertTrue(l.left.isEmpty && l.unchecked.isEmpty)
        // nothing is allowed any more. Sleep is on the list, heart rate was written once for someone else
        l = HealthWrite.leftover(allowed: [], listed: [.sleep], everWritten: [.hr])
        XCTAssertEqual(l.left, [.sleep, .hr])
        XCTAssertEqual(l.unchecked, [.respRate])                    // no note of it, no way to look: said, not passed over
        // only sleep was ever allowed and written
        l = HealthWrite.leftover(allowed: [.sleep], listed: [.sleep], everWritten: [.sleep])
        XCTAssertTrue(l.left.isEmpty)
        XCTAssertEqual(l.unchecked, [.hr, .respRate])
    }

    func testOldNightsLeaveTheList() {
        let one = Written(source: "bed", rev: "a", from: 1, to: 2, version: 1, records: 1)
        let w = ["2026-11-05|sleep": one, "2026-09-06|sleep": one, "2026-09-05|hr": one]
        XCTAssertEqual(Set(HealthWrite.prune(w, today: "2026-11-05").keys), ["2026-11-05|sleep", "2026-09-06|sleep"])
        XCTAssertEqual(HealthWrite.day("2026-03-01", minus: 1), "2026-02-28")
        XCTAssertEqual(HealthWrite.day(at: 1_793_990_000), "2026-11-06")
        XCTAssertFalse(HealthWrite.isDate("2026-02-30"))
        XCTAssertFalse(HealthWrite.isDate("yesterday"))
    }

    func testThePageHearsWhatWasWritten() throws {
        var w = try afterWriting()
        w = HealthWrite.started(w, "2026-11-05|hr", source: "bed", range: HealthWrite.Stretch(100, 200), version: 5, records: 9)
        let s = HealthWrite.summary(w)
        XCTAssertEqual(s[.sleep], HealthWrite.Sum(nights: 2, newest: "2026-11-05", source: "orion"))
        XCTAssertEqual(s[.hr]?.nights, 1)                           // a started night is not counted as written
        XCTAssertEqual(s[.hr]?.newest, "2026-11-04")
        XCTAssertTrue(HealthWrite.summary([:]).isEmpty)
        XCTAssertEqual(HealthWrite.lookBack(full: false), 7)
        XCTAssertEqual(HealthWrite.lookBack(full: true), 30)
    }
}

final class HealthWriteOwnerTests: XCTestCase {
    private let home = "http://192.168.1.20:8790"
    private let secure = "https://bed.home.example"

    private func hand(_ a: String, _ aId: String, _ aPerson: String, _ b: String, _ bId: String, _ bPerson: String) -> HealthWrite.Handover {
        HealthWrite.handover(from: HealthOwner(address: a, server: aId.isEmpty ? nil : aId, person: aPerson),
                             to: HealthOwner(address: b, server: bId.isEmpty ? nil : bId, person: bPerson))
    }

    func testMovingToTheServersSecureAddressKeepsTheChoicesAndTheList() {
        // the phone knows the server by its own id: the person accepts the https address
        let h = hand(home, "4f1d2c3b5a697887", "p1", secure, "4f1d2c3b5a697887", "p1")
        XCTAssertTrue(h.keep)
        XCTAssertEqual(h.owner, HealthOwner(address: secure, server: "4f1d2c3b5a697887", person: "p1"))
        // and back to the home address when the internet is down: still the same server
        XCTAssertTrue(hand(secure, "4f1d2c3b5a697887", "p1", home, "4f1d2c3b5a697887", "p1").keep)
    }

    func testOnlyAnotherServerOrAnotherPersonEndsTheWriting() {
        XCTAssertFalse(hand(home, "id-one", "p1", home, "id-two", "p1").keep)                 // another server behind the same address
        XCTAssertFalse(hand(home, "id-one", "p1", "https://other.example", "id-two", "p1").keep)
        XCTAssertFalse(hand(home, "id-one", "p1", home, "id-one", "p2").keep)                 // another person
        XCTAssertFalse(HealthWrite.handover(from: nil, to: HealthOwner(address: home, server: "id-one", person: "p1")).keep)     // the very first time: nothing to keep
        XCTAssertFalse(hand(home, "id-one", "p1", home, "id-one", "").keep)
        // an id that is not known on one side: the address decides, and another address may be another server
        XCTAssertFalse(hand(home, "", "p1", secure, "id-one", "p1").keep)
        XCTAssertFalse(hand(home, "id-one", "p1", secure, "", "p1").keep)
        XCTAssertNil(hand(home, "id-one", "p1", secure, "", "p1").owner.server)
        // the same address, the id not handed over this time (the server did not answer): the known id stays
        let quiet = hand(home, "id-one", "p1", home, "", "p1")
        XCTAssertTrue(quiet.keep)
        XCTAssertEqual(quiet.owner.server, "id-one")
    }

    func testWhenTheServersIdIsLearnedTheChoicesAndTheListGoAlong() {
        let h = hand(home, "", "p1", home, "id-one", "p1")
        XCTAssertTrue(h.keep)
        XCTAssertEqual(h.owner, HealthOwner(address: home, server: "id-one", person: "p1"))
    }

    func testWhatIsKeptComesBackAsItWasAndForNobodyElse() throws {
        var kept = HealthWriteLedger()
        kept.owner = HealthOwner(address: home, server: "id-one", person: "p1")
        kept.choose([.sleep: "my \"ring\" | v2\\\n", .hr: "bed", .steps: "x", .respRate: " "])       // a source's id is whatever the server calls it
        XCTAssertEqual(kept.choices, [.sleep: "my \"ring\" | v2\\\n", .hr: "bed"])
        XCTAssertTrue(kept.full)                                                                      // a new choice looks at 30 nights
        kept.written = ["2026-11-05|sleep": Written(source: "orion", rev: "59dcba3cb3db", from: 1_793_940_119, to: 1_793_969_997, version: 1_793_990_000, records: 5),
                        "2026-11-05|hr": Written(source: "bed", rev: "", from: 1_793_940_000, to: 1_793_970_000, version: 1_793_990_000, records: 9)]
        kept.wrote = [.sleep, .hr]
        var report = HealthWrite.Report(ts: 1_793_990_100)
        report.nights = [.sleep: 1]
        report.error = .server
        report.have = [.sleep: 3]
        report.late = [.sleep]
        report.gone = [.hr]
        kept.report = report
        let data = try JSONEncoder().encode(kept)
        let back = try JSONDecoder().decode(HealthWriteLedger.self, from: data)
        XCTAssertEqual(back, kept)
        XCTAssertEqual(back.written["2026-11-05|sleep"]?.done, true)
        XCTAssertEqual(back.written["2026-11-05|hr"]?.done, false)
        // for another person, or on another server, only the note of what this phone ever wrote is left
        let empty = back.emptied()
        XCTAssertNil(empty.owner)
        XCTAssertEqual(empty.choices, [:])
        XCTAssertEqual(empty.written, [:])
        XCTAssertNil(empty.report)
        XCTAssertFalse(empty.full)
        XCTAssertEqual(empty.wrote, [.sleep, .hr])
        // ... which is someone else's from then on, also after the app restarted and for whoever comes next
        XCTAssertEqual(empty.others, [.sleep, .hr])
        XCTAssertEqual(kept.others, [])
        let later = try JSONDecoder().decode(HealthWriteLedger.self, from: JSONEncoder().encode(empty))
        XCTAssertEqual(later, empty)
        XCTAssertEqual(later.emptied().others, [.sleep, .hr])
        XCTAssertEqual(HealthWriteLedger().emptied().others, [])                                      // a phone that never wrote
    }

    func testWhatThisPhoneWroteForSomeoneElseIsRememberedUntilItIsRemoved() {
        let none: Set<HealthKind> = []
        // still the same person on the same server: nothing in Apple Health is anyone else's
        XCTAssertEqual(HealthWrite.othersAfter(keep: true, others: none, everWritten: [.sleep, .hr]), [])
        // another person or another server, and this phone wrote before: those samples are the last person's
        XCTAssertEqual(HealthWrite.othersAfter(keep: false, others: none, everWritten: [.hr, .sleep]), [.sleep, .hr])
        // it never wrote: nothing to remember
        XCTAssertEqual(HealthWrite.othersAfter(keep: false, others: none, everWritten: none), [])
        // it stays through every later change: back to the first person too (their list is gone), and on every app start
        XCTAssertEqual(HealthWrite.othersAfter(keep: true, others: [.hr, .sleep], everWritten: [.sleep, .hr]), [.sleep, .hr])
        XCTAssertEqual(HealthWrite.othersAfter(keep: false, others: [.sleep], everWritten: [.hr, .respRate]), [.sleep, .hr, .respRate])
        XCTAssertEqual(HealthWrite.othersAfter(keep: false, others: none, everWritten: [.steps, .hr]), [.hr])      // only kinds this app writes
        // "Remove" ends it for the kinds it could delete; one it may no longer delete stays
        XCTAssertEqual(HealthWrite.othersLeft([.sleep, .hr], removed: [.sleep, .respRate]), [.hr])
        XCTAssertEqual(HealthWrite.othersLeft([.sleep, .hr], removed: [.sleep, .hr, .respRate]), [])
        // while anything of someone else's is left nothing can be chosen (switching everything off always works)
        XCTAssertFalse(HealthWrite.mayChoose(others: [.hr], [.sleep: "orion"]))
        XCTAssertTrue(HealthWrite.mayChoose(others: [.hr], [:]))
        XCTAssertTrue(HealthWrite.mayChoose(others: none, [.sleep: "orion"]))
        // as kept on the phone: nothing unknown comes back
        let read = try? JSONDecoder().decode(HealthWriteLedger.self, from: Data(#"{"wrote":["hr"],"others":["resp_rate","steps","sleep"]}"#.utf8))
        XCTAssertEqual(read?.others, [.sleep, .respRate])
    }

    func testWhatCannotBeTheListIsNotTaken() throws {
        func read(_ text: String) throws -> HealthWriteLedger { try JSONDecoder().decode(HealthWriteLedger.self, from: Data(text.utf8)) }
        let owner = #""owner":{"address":"http://192.168.1.20:8790","server":"id-one","person":"p1"}"#
        // entries that cannot be a night of a kind this app writes, or that end before they begin
        let odd = try read(#"{\#(owner),"choices":{"sleep":"bed","steps":"x","hr":""},"written":{"2026-11-05|steps":{"src":"a","from":1,"to":2},"yesterday|hr":{"src":"a","from":1,"to":2},"2026-11-05|hr":{"src":"a","from":9,"to":2},"2026-11-04|hr":{"src":"a","from":1,"to":2}},"wrote":["sleep","steps"],"report":{"ts":5,"error":"something new"}}"#)
        XCTAssertEqual(odd.choices, [.sleep: "bed"])
        XCTAssertEqual(Array(odd.written.keys), ["2026-11-04|hr"])
        XCTAssertEqual(odd.written["2026-11-04|hr"], Written(source: "a", rev: "", from: 1, to: 2, version: 0, records: 0))
        XCTAssertEqual(odd.wrote, [.sleep])
        XCTAssertEqual(odd.report?.error, .health)                  // a reason this version does not know yet still reads sensibly
        // a file from before a field existed, and one that belongs to nobody
        XCTAssertEqual(try read("{}"), HealthWriteLedger())
        let nobody = try read(#"{"choices":{"sleep":"bed"},"written":{"2026-11-04|hr":{"src":"a","from":1,"to":2}},"full":true,"wrote":["hr"]}"#)
        XCTAssertEqual(nobody.choices, [:])
        XCTAssertEqual(nobody.written, [:])
        XCTAssertFalse(nobody.full)
        XCTAssertEqual(nobody.wrote, [.hr])
    }

    func testSwitchingEverythingOffEndsTheLongLook() {
        var kept = HealthWriteLedger()
        kept.choose([.sleep: "bed"])
        XCTAssertTrue(kept.full)
        kept.full = false
        kept.choose([.sleep: "bed"])
        XCTAssertFalse(kept.full)                                   // the same choice again changes nothing
        kept.choose([.sleep: "orion"])
        XCTAssertTrue(kept.full)                                    // another source: the last 30 nights from it
        kept.choose([:])
        XCTAssertFalse(kept.full)
        XCTAssertEqual(kept.choices, [:])
    }
}
