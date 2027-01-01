import XCTest

/// The pictures for the App Store, of a made-up household: not a test of anything, and only run when asked for
/// (`[only:Shots]`, the `shots` job of .github/workflows/ios.yml), on the largest iPhone and the largest iPad.
/// The server behind them has two weeks of nights (scripts/seed-nights.py).
final class StoreShots: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        for (id, name) in [("p1", "Alex"), ("p2", "Sam")] { _ = Bed.put("/api/people/\(id)/profile", ["name": name]) }
        Bed.post("/api/people/p1/flash/stop")
        Bed.post("/api/people/p1/tonight", ["action": "resume"])
        Bed.sim(time: "22:30", left: true, right: true)
    }

    /// The app in its light or dark look: the person's own choice in Settings (the simulator's own switch does nothing).
    private func at(_ look: String) -> XCUIApplication {
        _ = Bed.patch("/api/people/p1/settings", ["appearance": look])
        let app = freshApp()
        connect(app)
        Thread.sleep(forTimeInterval: 2)
        return app
    }

    private func tab(_ name: String, _ app: XCUIApplication) {
        let button = app.tabBars.buttons[name].exists ? app.tabBars.buttons[name] : app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), name)
        button.tap()
        Thread.sleep(forTimeInterval: 3)
    }

    func testPictures() {
        var app = at("light")
        shot("store-1-tonight", app)
        app.buttons["hot-flash"].tap()
        waitFor(app.staticTexts["tonight-state"], "label BEGINSWITH 'Hot flash'")
        Thread.sleep(forTimeInterval: 2)
        shot("store-2-flash", app)
        app.buttons["flash-stop"].tap()
        XCTAssertTrue(app.buttons["hot-flash"].waitForExistence(timeout: 15))
        tab("Rhythm", app)
        shot("store-3-rhythm", app)
        tab("Sleep", app)
        shot("store-4-sleep", app)
        let history = app.buttons["History"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 20))
        history.tap()
        Thread.sleep(forTimeInterval: 3)
        shot("store-5-history", app)
        tab("Settings", app)
        shot("store-6-settings", app)
        app.terminate()

        app = at("dark")
        shot("store-7-tonight-dark", app)
        tab("Sleep", app)
        shot("store-8-sleep-dark", app)
    }
}
