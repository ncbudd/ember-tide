import XCTest

/// The icon as the Home Screen shows it: kept as a picture to look at, and there is one to tap.
final class AppIconTests: XCTestCase {
    func testTheAppIsOnTheHomeScreen() {
        let app = XCUIApplication()
        app.launch()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {                                                     // a simulator that has just started can lose the press
            XCUIDevice.shared.press(.home)
            let end = Date(timeIntervalSinceNow: 10)
            while app.state == .runningForeground, Date() < end { usleep(300_000) }
            if app.state != .runningForeground { break }
        }
        let icon = board.icons["Ember & Tide"].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 20))
        for _ in 0..<4 where !icon.isHittable { board.swipeLeft() }          // it may sit on a later page
        XCTAssertTrue(icon.isHittable)
        shot("00-home-screen", board)
    }
}
