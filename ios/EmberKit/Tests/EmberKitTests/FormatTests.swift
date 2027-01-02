import XCTest
@testable import EmberKit

final class FormatTests: XCTestCase {
    func testTemperatures() {
        XCTAssertEqual(Fmt.temp(20, fahrenheit: true), "68°")
        XCTAssertEqual(Fmt.temp(18.89, fahrenheit: true), "66°")
        XCTAssertEqual(Fmt.temp(18.89, fahrenheit: false, digits: 1), "18.9°")
        XCTAssertEqual(Fmt.temp(20.5, fahrenheit: false), "20.5°")
        XCTAssertEqual(Fmt.temp(21, fahrenheit: false), "21°")             // no ".0"
        XCTAssertEqual(Fmt.temp(24.98, fahrenheit: false), "25°")
        XCTAssertEqual(Fmt.temp(21, fahrenheit: false, digits: 1), "21.0°")
        XCTAssertEqual(Fmt.temp(20.25, fahrenheit: true), "68°")           // 68.45
        XCTAssertEqual(Fmt.temp(nil, fahrenheit: true), "—")
        XCTAssertEqual(Fmt.tempNumber(23.89, fahrenheit: true), "75")
        XCTAssertEqual(Fmt.fixed(68.5), "69")
        XCTAssertEqual(Fmt.fixed(-0.2), "0")
        XCTAssertEqual(Fmt.fixed(2.25, 1), "2.3")
        XCTAssertEqual(Fmt.stepC(fahrenheit: true), 5.0 / 9.0, accuracy: 1e-9)
        XCTAssertEqual(Fmt.stepC(fahrenheit: false), 0.5)
    }

    func testDelta() {
        XCTAssertEqual(Fmt.delta(5.0 / 9.0, fahrenheit: true), "+1°")
        XCTAssertEqual(Fmt.delta(-10.0 / 9.0, fahrenheit: true), "-2°")
        XCTAssertEqual(Fmt.delta(0.5, fahrenheit: false), "+0.5°")
        XCTAssertEqual(Fmt.delta(0, fahrenheit: false), "0°")
    }

    func testClock() {
        let us = Locale(identifier: "en_US")
        let ts = 1798600500.0                                             // 2026-12-29 22:15 in New York
        XCTAssertEqual(Fmt.clock(ts, tz: "America/New_York", style: .auto, locale: us), "10:15 PM")
        XCTAssertEqual(Fmt.clock(ts, tz: "America/New_York", style: .twelve, locale: us), "10:15 PM")
        XCTAssertEqual(Fmt.clock(ts, tz: "America/New_York", style: .twentyFour, locale: us), "22:15")
        XCTAssertEqual(Fmt.clock(ts, tz: "Europe/Berlin", style: .twentyFour, locale: us), "04:15")
        XCTAssertEqual(Fmt.clock(nil, tz: "America/New_York"), "—")
        XCTAssertEqual(Fmt.Clock(setting: nil), .auto)
        XCTAssertEqual(Fmt.Clock(setting: "24"), .twentyFour)
        XCTAssertEqual(Fmt.Clock(setting: "something new"), .auto)
    }

    func testDurations() {
        XCTAssertEqual(Fmt.mins(45 * 60), "45 min")
        XCTAssertEqual(Fmt.mins(3600), "1 h")
        XCTAssertEqual(Fmt.mins(80 * 60), "1 h 20 min")
        XCTAssertEqual(Fmt.mins(-5), "0 min")
        XCTAssertEqual(Fmt.mmss(245), "4:05")
        XCTAssertEqual(Fmt.mmss(-3), "0:00")
        XCTAssertEqual(Fmt.ago(30), "just now")
        XCTAssertEqual(Fmt.ago(12 * 60), "12 min ago")
        XCTAssertEqual(Fmt.ago(3 * 3600), "3 h ago")
        XCTAssertEqual(Fmt.ago(2 * 86400), "2 days ago")
    }

    func testShownTemperatureAndStateWords() throws {
        let night = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-night"))
        XCTAssertEqual(try XCTUnwrap(Fmt.shownC(try XCTUnwrap(night.person("p1")))), 18.89, accuracy: 0.001)
        let day = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-day"))
        XCTAssertNil(Fmt.shownC(try XCTUnwrap(day.person("p1"))))
        XCTAssertEqual(Fmt.stateText["day"], "Off until wind-down")
        // a side that runs by hand never reads as off
        var n = NightView()
        n.state = "day"
        XCTAssertEqual(Fmt.stateWords(n), "Off until wind-down")
        n.targetC = 20
        n.override = NightOverride(tempC: 20, manual: true)
        XCTAssertEqual(Fmt.stateWords(n), "On by hand")
        n.override = NightOverride(tempC: 20, manual: true, back: true)
        XCTAssertEqual(Fmt.stateWords(n), "Back in bed")
        n.targetC = nil
        XCTAssertEqual(Fmt.stateWords(n), "Off until wind-down")
        XCTAssertEqual(Fmt.stateText["skipped"], "Off tonight")
    }
}
