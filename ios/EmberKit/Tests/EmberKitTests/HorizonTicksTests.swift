import XCTest
@testable import EmberKit

/// The time labels under tonight's chart: the same cases as web/tests/horizonTicks.test.mjs.
final class HorizonTicksTests: XCTestCase {
    private let hour = 3600.0
    // a night from 21:00 to 07:30 drawn 330 points wide, as on a phone: about 31 points an hour
    private func x(_ t: Double) -> Double { (t - 21 * 3600) / (10.5 * 3600) * 330 }
    private var hours: [Double] { (0..<10).map { Double(22 + $0) * hour } }                  // 22:00 … 07:00
    private let room = 48.0

    private func clock(_ ticks: [Double]) -> [String] {
        ticks.map { t in
            let minutes = Int((t / 60).rounded()) % (24 * 60)
            return "\(minutes / 60):" + String(format: "%02d", minutes % 60)
        }
    }

    private func ticks(wake: Double, scale: Double = 1) -> [Double] {
        HorizonTicks.ticks(hours: hours, wake: wake * hour, x: { self.x($0) * scale }, room: room)
    }

    func testEverySecondHourThenTheWakeTime() {
        XCTAssertEqual(clock(ticks(wake: 30.5)), ["22:00", "0:00", "2:00", "4:00", "6:30"])
    }

    func testTheHourMarkJustBeforeTheWakeTimeIsLeftOut() {
        XCTAssertEqual(clock(ticks(wake: 30.75)), ["22:00", "0:00", "2:00", "4:00", "6:45"])
        XCTAssertEqual(clock(ticks(wake: 31.25)), ["22:00", "0:00", "2:00", "4:00", "7:15"])
        XCTAssertEqual(clock(ticks(wake: 31)), ["22:00", "0:00", "2:00", "4:00", "7:00"])
    }

    func testAMarkFarEnoughFromTheWakeTimeStays() {
        XCTAssertEqual(clock(ticks(wake: 31.25, scale: 3)), ["22:00", "0:00", "2:00", "4:00", "6:00", "7:15"])
        XCTAssertEqual(Array(clock(ticks(wake: 32)).suffix(2)), ["6:00", "8:00"])
    }

    func testWakeOnAnHourMarkIsPrintedOnce() {
        XCTAssertEqual(clock(ticks(wake: 30)), ["22:00", "0:00", "2:00", "4:00", "6:00"])
    }

    func testNoTwoLabelsAreCloserThanTheRoomOneNeeds() {
        for scale in [0.8, 1, 1.5, 3] {
            var wake = 28.0
            while wake <= 33 {
                let all = ticks(wake: wake, scale: scale)
                XCTAssertTrue(all.contains(wake * hour))
                for t in all where t != wake * hour {
                    XCTAssertGreaterThanOrEqual(abs(x(t) * scale - x(wake * hour) * scale), room, "\(clock([t])) and \(clock([wake * hour])) at \(scale)")
                }
                wake += 1.0 / 12
            }
        }
    }

    func testNoHoursAtAllStillShowsTheWakeTime() {
        XCTAssertEqual(HorizonTicks.ticks(hours: [], wake: 30 * hour, x: x, room: room), [30 * hour])
    }
}
