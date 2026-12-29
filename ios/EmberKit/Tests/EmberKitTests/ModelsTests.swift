import XCTest
@testable import EmberKit

final class ModelsTests: XCTestCase {
    func testEverySnapshotFixtureDecodes() throws {
        for name in ["snapshot-day", "snapshot-night", "snapshot-flash", "snapshot-skip"] {
            let s = try EmberJSON.decode(Snapshot.self, from: try fixture(name))
            XCTAssertEqual(s.people.count, 2, name)
            XCTAssertEqual(s.tz, "America/New_York", name)
            XCTAssertEqual(s.system?.driver, "sim", name)
            XCTAssertEqual(s.system?.online, true, name)
            XCTAssertEqual(s.household?.userMinC, 10, name)
            XCTAssertEqual(s.layout?.usual, "sides", name)
        }
    }

    func testDaySnapshot() throws {
        let s = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-day"))
        let p = try XCTUnwrap(s.person("p1"))
        XCTAssertEqual(p.name, "Left")
        XCTAssertEqual(p.zone, "left")
        XCTAssertEqual(p.night.state, "day")
        XCTAssertNil(p.night.targetC)
        XCTAssertNil(p.night.flash)
        XCTAssertEqual(p.settings.units, "F")
        XCTAssertTrue(p.settings.fahrenheit)
        XCTAssertEqual(p.settings.hotFlash?.durationMin, 15)
        XCTAssertEqual(p.settings.workDays, [0, 1, 2, 3, 4])
        XCTAssertNotNil(p.schedule?.bedtime)
        XCTAssertNil(s.person("nobody"))
        XCTAssertNil(s.person(nil))
    }

    func testNightSnapshot() throws {
        let s = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-night"))
        let p = try XCTUnwrap(s.person("p1"))
        XCTAssertEqual(p.night.state, "rhythm")
        XCTAssertEqual(p.night.phaseName, "Fall asleep")
        XCTAssertEqual(try XCTUnwrap(p.night.targetC), 18.89, accuracy: 0.001)
        XCTAssertEqual(p.presence?.present, true)
        XCTAssertEqual(p.presence?.statusText, "in bed")
        XCTAssertEqual(p.presence?.fusion?.votes?.count, 3)
        XCTAssertEqual(p.next?.name, "Deep")
        XCTAssertEqual(p.phases?.first?.id, "wind_down")
        XCTAssertEqual(p.phases?.first?.name, "Wind-down")
        XCTAssertEqual(p.schedule?.rhythmId, "weeknights")
        XCTAssertEqual(p.schedule?.onPresence, true)
        let curve = try XCTUnwrap(p.curve)
        XCTAssertGreaterThan(curve.count, 10)
        XCTAssertEqual(curve[0].c, 20.0)
        XCTAssertEqual(s.zones?["left"]?.bedPresent, true)
    }

    func testFlashAndSkip() throws {
        let flash = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-flash"))
        let f = try XCTUnwrap(flash.person("p1")?.night.flash)
        XCTAssertEqual(f.kind, "hot")
        XCTAssertEqual(f.source, "app")
        XCTAssertEqual(try XCTUnwrap(f.end) - (try XCTUnwrap(f.start)), 900, accuracy: 0.01)
        let skip = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-skip"))
        let p2 = try XCTUnwrap(skip.person("p2"))
        XCTAssertEqual(p2.night.state, "skipped")
        XCTAssertEqual(p2.night.skip, true)
        XCTAssertNil(p2.night.targetC)
    }

    func testFieldsThisAppDoesNotKnowAreIgnoredAndMissingOnesAreNil() throws {
        let json = #"{"now": 10, "people": [{"id": "p9", "name": "Sam", "settings": {"brand_new": [1, 2]}, "night": {}, "later": {"a": 1}}], "added_in_a_newer_server": true}"#
        let s = try EmberJSON.decode(Snapshot.self, from: Data(json.utf8))
        XCTAssertEqual(s.people[0].name, "Sam")
        XCTAssertNil(s.people[0].night.state)
        XCTAssertNil(s.system)
        XCTAssertTrue(s.people[0].settings.fahrenheit)
    }

    func testCurvePointWithoutATemperature() throws {
        let pts = try EmberJSON.decode([CurvePoint].self, from: Data("[[5, 20.5], [6, null], [7]]".utf8))
        XCTAssertEqual(pts.map(\.t), [5, 6, 7])
        XCTAssertEqual(pts.map(\.c), [20.5, nil, nil])
    }

    func testAuthStateAndHealth() throws {
        let a = try EmberJSON.decode(AuthState.self, from: try fixture("auth-open"))
        XCTAssertEqual(a.enabled, false)
        XCTAssertEqual(a.setupNeeded, false)
        XCTAssertEqual(a.me?.role, "owner")
        XCTAssertTrue(a.isOwner)
        XCTAssertNil(a.me?.person)
        let h = try EmberJSON.decode(Health.self, from: try fixture("healthz"))
        XCTAssertEqual(h.ok, true)
        XCTAssertEqual(h.version?.isEmpty, false)
        XCTAssertEqual(h.id?.isEmpty, false)
    }

    func testJSONValueKeepsKeysAndTypes() throws {
        let v = try JSONValue(data: Data(#"{"a_b": 1, "t": true, "n": null, "list": [1.5, "x"], "o": {"k": 2}}"#.utf8))
        XCTAssertEqual(v["a_b"].int, 1)
        XCTAssertEqual(v["t"].bool, true)
        XCTAssertNil(v["t"].double)
        XCTAssertTrue(v["n"].isNull)
        XCTAssertTrue(v["missing"]["deeper"].isNull)
        XCTAssertEqual(v["list"][0].double, 1.5)
        XCTAssertEqual(v["list"][1].string, "x")
        XCTAssertEqual(v["o"]["k"].int, 2)
        let body: JSONValue = ["kind": "hot", "minutes": 5, "on": true, "half": 0.5, "none": nil]
        let text = String(data: try body.data(), encoding: .utf8)
        XCTAssertEqual(text, #"{"half":0.5,"kind":"hot","minutes":5,"none":null,"on":true}"#)
    }

    func testAnUnreadableAnswerSaysWhichField() {
        func why(_ json: String) -> String {
            do { _ = try EmberJSON.decode(Snapshot.self, from: Data(json.utf8)); return "" } catch { return EmberJSON.explain(error) }
        }
        XCTAssertEqual(why(#"{"now": 1, "people": "nobody"}"#), "people: not the kind of value expected")
        XCTAssertEqual(why(#"{"people": []}"#), "the answer: no now")
        XCTAssertEqual(why(#"{"now": 1, "people": [{"id": "p1", "name": "A", "settings": {}, "night": {"target_c": "warm"}}]}"#),
                       "people.[0].night.targetC: not the kind of value expected")
        XCTAssertEqual(why("not json"), "the answer: not readable")
    }

    func testARoomNoteIsAnObject() throws {
        let json = #"{"now": 1, "people": [{"id": "p1", "name": "A", "settings": {}, "night": {"room_note": {"text": "The room is cold", "room_c": 14.5}}}]}"#
        let s = try EmberJSON.decode(Snapshot.self, from: Data(json.utf8))
        XCTAssertEqual(s.people[0].night.roomNote?.text, "The room is cold")
    }
}
