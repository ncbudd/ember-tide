import XCTest

/// The pictures for the App Store, of the demo's made-up household: not a test of anything, and only run when asked for
/// (`[only:Shots]`, the `shots` job of .github/workflows/ios.yml), on the largest iPhone and the largest iPad.
/// The server behind them has two weeks of nights (scripts/seed-review.py).
final class StoreShots: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        Bed.sim(time: "22:30", left: true, right: true)
    }

    /// The app in its light or dark look: the person's own choice in Settings (the simulator's own switch does nothing).
    private func at(_ look: String) -> XCUIApplication {
        _ = Bed.patch("/api/people/p1/settings", ["appearance": look])
        let app = freshApp()
        connect(app)
        live(app)
        return app
    }

    /// Connected, so nothing is faded: a runner that stalls loses the connection for a moment.
    private func live(_ app: XCUIApplication) {
        waitFor(app.buttons["hot-flash"], "isEnabled == true", timeout: 60)
        Thread.sleep(forTimeInterval: 2)
    }

    private func tab(_ name: String, _ app: XCUIApplication) {
        let button = app.tabBars.buttons[name].exists ? app.tabBars.buttons[name] : app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), name)
        button.tap()
        Thread.sleep(forTimeInterval: 3)
    }

    /// Sleep, at the night before this one: the one that has just begun has nothing to show yet.
    private func lastNight(_ app: XCUIApplication) {
        tab("Sleep", app)
        let older = app.buttons["night-older"]
        XCTAssertTrue(older.waitForExistence(timeout: 20))
        older.tap()
        Thread.sleep(forTimeInterval: 3)
    }

    func testPictures() {
        var app = at("dark")
        shot("store-7-tonight-dark", app)
        lastNight(app)
        shot("store-8-sleep-dark", app)
        app.terminate()

        app = at("light")
        shot("store-1-tonight", app)
        tab("Rhythm", app)
        shot("store-3-rhythm", app)
        lastNight(app)
        shot("store-4-sleep", app)
        app.swipeUp()
        Thread.sleep(forTimeInterval: 2)
        shot("store-4-sleep-lower", app)
        app.swipeDown()
        app.swipeDown()
        let history = app.buttons["History"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 20))
        history.tap()
        Thread.sleep(forTimeInterval: 3)
        shot("store-5-history", app)
        tab("Settings", app)
        shot("store-6-settings", app)
        tab("Tonight", app)
        live(app)
        app.buttons["hot-flash"].tap()
        waitFor(app.staticTexts["tonight-state"], "label BEGINSWITH 'Hot flash'")
        live(app)
        shot("store-2-flash", app)
    }
}
