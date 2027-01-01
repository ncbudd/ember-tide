import XCTest

/// The icon as the Home Screen shows it: kept as a picture to look at, and there is one to tap.
final class AppIconTests: XCTestCase {
    func testTheAppIsOnTheHomeScreen() {
        XCUIApplication().launch()
        XCUIDevice.shared.press(.home)
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = board.icons["Ember & Tide"].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 20))
        for _ in 0..<4 where !icon.isHittable { board.swipeLeft() }          // it may sit on a later page
        XCTAssertTrue(icon.isHittable)
        shot("00-home-screen", board)
    }
}
