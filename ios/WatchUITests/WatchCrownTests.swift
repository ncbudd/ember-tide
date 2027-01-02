import XCTest

/// The Digital Crown belongs to the page on the screen: the temperature on the first one, scrolling in the settings, and
/// nothing on the others. (WatchInBedTests and WatchSideTests turn the temperature with it and look at the server.)
final class WatchCrownTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        Bed.reachable()
        Bed.clean()
    }

    override func tearDown() {
        Bed.clean()
    }

    private func serverF() -> Double { (Bed.night("p1")["target_c"] as? Double ?? -100) * 9 / 5 + 32 }

    /// Turn it and wait until the page says something else; what it says then, and the server too.
    private func turn(_ app: XCUIApplication, _ delta: CGFloat, _ why: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let number = any(app, "watch-bed-temp")
        let before = number.label
        XCUIDevice.shared.rotateDigitalCrown(delta: delta, velocity: 1)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", before), object: number)
        XCTAssertEqual(XCTWaiter().wait(for: [moved], timeout: 20), .completed, "\(why) (it says \(number.label))", file: file, line: line)
        Thread.sleep(forTimeInterval: 1.5)
        let after = number.label
        let degrees = Double(after.prefix { $0.isNumber }) ?? -999
        Bed.until("\(after) at the server: \(why)", file: file, line: line) { abs(self.serverF() - degrees) < 0.7 }
        return after
    }

    func testTheCrownTurnsOnlyTheFirstPage() {
        Bed.asleep(from: "23:00")
        let app = watch()
        says(app, "watch-bed-temp", "label MATCHES '[0-9]+°'", timeout: 120)
        Thread.sleep(forTimeInterval: 1)
        let cooler = turn(app, -1, "the crown changes the temperature")

        // on the page with the flashes it does nothing
        let sent = serverF()
        nextPage(app)
        XCTAssertTrue(any(app, "watch-flash-hot").waitForExistence(timeout: 20))
        XCUIDevice.shared.rotateDigitalCrown(delta: 1, velocity: 1)
        Thread.sleep(forTimeInterval: 3)
        XCTAssertEqual(serverF(), sent, accuracy: 0.5, "nothing is sent from another page")   // the night itself drifts a little

        // back on the first page it turns the temperature again
        previousPage(app)
        says(app, "watch-bed-temp", "label == '\(cooler)'")
        _ = turn(app, 1, "the crown is the first page's again")
    }

    func testTheCrownScrollsTheSettings() {
        let app = watch(handed: nil, [], ["ET_WATCH_TEXT": "accessibility3"])
        XCTAssertTrue(any(app, "watch-standin-title").waitForExistence(timeout: 120))
        nextPage(app)
        nextPage(app)
        let version = any(app, "watch-version")
        // the first thing done in a simulator that has just started: a swipe can get lost there, and two in a row swipe
        // blindly. This is the last page, so one more does nothing if both arrived
        if !version.waitForExistence(timeout: 10) {
            shot("w18-not-in-the-settings-yet")
            nextPage(app)
        }
        XCTAssertTrue(version.waitForExistence(timeout: 20))
        let before = version.frame.minY
        XCUIDevice.shared.rotateDigitalCrown(delta: 2, velocity: 1)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertLessThan(version.frame.minY, before - 10, "the crown scrolls the settings page")
        XCTAssertLessThan(version.frame.maxY, app.frame.maxY, "down to its last line")
        shot("w18-settings-scrolled-large-text")
    }
}
