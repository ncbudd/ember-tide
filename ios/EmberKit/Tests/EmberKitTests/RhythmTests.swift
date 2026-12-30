import XCTest
@testable import EmberKit

/// A rhythm as the server keeps it, and the words for it.
final class RhythmTests: XCTestCase {
    private let sent: JSONValue = [
        "id": "weeknights", "name": "Weeknights", "days": [0, 1, 2, 3, 6], "nights": "work",
        "schedule": ["bedtime": "22:15", "wake": "06:30", "window_start": "21:00", "window_end": "01:30", "precool_lead_min": 45,
                     "confirm_min": 3, "after_wake_min": 15, "absent_hold_min": 30, "start_on_presence": true, "wait_for_sleep": false],
        "phases": [
            ["id": "wind_down", "name": "Wind-down", "temp_c": 20, "ramp_min": 15, "autopilot": false, "fan_pct": nil,
             "start": ["kind": "bedtime", "offset_min": -45, "time": nil]],
            ["id": "late", "name": "Late night", "temp_c": 18.33, "ramp_min": 30, "autopilot": true, "fan_pct": 40,
             "start": ["kind": "clock", "offset_min": 0, "time": "03:00"], "something_new": "kept"],
        ],
        "added_later": ["a": 1],
    ]

    func testItReadsWhatTheServerSends() throws {
        let r = try XCTUnwrap(Rhythm(sent))
        XCTAssertEqual([r.id, r.name, r.nights], ["weeknights", "Weeknights", "work"])
        XCTAssertEqual(r.days, [0, 1, 2, 3, 6])
        XCTAssertEqual([r.schedule.bedtime, r.schedule.wake, r.schedule.windowStart, r.schedule.windowEnd], ["22:15", "06:30", "21:00", "01:30"])
        XCTAssertEqual(r.schedule.precoolLeadMin, 45)
        XCTAssertEqual([r.schedule.startOnPresence, r.schedule.waitForSleep], [true, false])
        XCTAssertEqual(r.phases.map(\.id), ["wind_down", "late"])
        XCTAssertEqual(r.phases.map(\.tempC), [20, 18.33])
        XCTAssertEqual(r.phases.map(\.rampMin), [15, 30])
        XCTAssertEqual(r.phases.map(\.start.offsetMin), [-45, 0])
        XCTAssertEqual(r.phases[1].start.time, "03:00")
        XCTAssertNil(Rhythm(["name": "no id"]))
        XCTAssertNil(Rhythm(nil))
    }

    func testAnEditChangesOnlyItsOwnFieldAndKeepsWhatThisAppDoesNotKnow() throws {
        var r = try XCTUnwrap(Rhythm(sent))
        r.schedule.wake = "06:45"
        r.schedule.waitForSleep = true
        r.phases[1].tempC = 19
        r.phases[1].start.time = "03:15"
        r.phases[0].start.offsetMin -= 15
        r.phases[0].rampMin = 0
        XCTAssertEqual(r.json["schedule"]["wake"], "06:45")
        XCTAssertEqual(r.json["schedule"]["wait_for_sleep"], true)
        XCTAssertEqual(r.json["schedule"]["after_wake_min"], 15)
        XCTAssertEqual(r.json["added_later"], ["a": 1])
        XCTAssertEqual(r.json["phases"][1], [
            "id": "late", "name": "Late night", "temp_c": 19, "ramp_min": 30, "autopilot": true, "fan_pct": 40,
            "start": ["kind": "clock", "offset_min": 0, "time": "03:15"], "something_new": "kept",
        ])
        XCTAssertEqual(r.json["phases"][0]["start"], ["kind": "bedtime", "offset_min": -60, "time": nil])
        XCTAssertEqual(r.json["phases"][0]["ramp_min"], 0)
        XCTAssertEqual(r.json["nights"], "work")

        // undone again, it is the same rhythm as before
        r.schedule.wake = "06:30"
        r.schedule.waitForSleep = false
        r.phases[1].tempC = 18.33
        r.phases[1].start.time = "03:00"
        r.phases[0].start.offsetMin += 15
        r.phases[0].rampMin = 15
        XCTAssertEqual(r, Rhythm(sent))
    }

    func testAnOlderServersRhythmStillShows() throws {
        let r = try XCTUnwrap(Rhythm(["id": "a", "phases": [["id": "p"]]]))
        XCTAssertEqual(r.name, "a")
        XCTAssertNil(r.nights)
        XCTAssertTrue(r.schedule.waitForSleep)
        XCTAssertEqual(r.phases.first?.name, "p")
    }

    func testTimesGoRoundAtMidnight() {
        XCTAssertEqual(Rhythm.shifted("22:15", by: 15), "22:30")
        XCTAssertEqual(Rhythm.shifted("23:50", by: 15), "00:05")
        XCTAssertEqual(Rhythm.shifted("00:05", by: -15), "23:50")
        XCTAssertEqual(Rhythm.shifted("later", by: 15), "later")
    }

    func testLeadChoices() {
        XCTAssertEqual(Rhythm.leadChoices(45), [15, 30, 45, 60])
        XCTAssertEqual(Rhythm.leadChoices(20), [15, 20, 30, 45, 60])
        XCTAssertEqual(Rhythm.leadChoices(90), [15, 30, 45, 60, 90])
    }

    func testTheTimingLine() throws {
        var s = try XCTUnwrap(Rhythm(sent)).schedule
        XCTAssertEqual(s.summary(), "Starts when you get in · ready 45 min before")
        XCTAssertEqual(s.summary(canFeel: false), "Ready 45 min before")
        s.startOnPresence = false
        s.precoolLeadMin = 30
        XCTAssertEqual(s.summary(), "Starts at bedtime · ready 30 min before")
    }

    func testWhenAPhaseStarts() {
        func start(_ kind: String, _ offset: Int, _ time: String? = nil) -> Rhythm.Start {
            Rhythm.Start(json: ["kind": .string(kind), "offset_min": .number(Double(offset)), "time": time.map { .string($0) } ?? .null])
        }
        XCTAssertEqual(start("clock", 0, "03:00").text(clock: .twelve), "at 3:00 AM")
        XCTAssertEqual(start("clock", 0, "03:00").text(clock: .twentyFour), "at 03:00")
        XCTAssertEqual(start("bedtime", -45).text(), "45 min before bedtime")
        XCTAssertEqual(start("bedtime", 0).text(), "at bedtime")
        XCTAssertEqual(start("in_bed", 0).text(), "when you get in bed")
        XCTAssertEqual(start("in_bed", 0).text(feels: false), "when your night starts")
        XCTAssertEqual(start("in_bed", 40).text(), "40 min after getting in bed")
        XCTAssertEqual(start("in_bed", 40).text(feels: false), "40 min after your night starts")
        XCTAssertEqual(start("wake", -30).text(), "30 min before wake")
        XCTAssertEqual(start("wake", 0).text(), "at wake")

        XCTAssertEqual(start("in_bed", 40).stepText(), "40 min after in bed")
        XCTAssertEqual(start("in_bed", 0).stepText(feels: false), "at the start")
        XCTAssertEqual(start("bedtime", -45).stepText(), "45 min before bedtime")
        XCTAssertEqual(start("wake", 15).stepText(), "15 min after wake")
    }
}
