import XCTest

/// The Smart Stack widget and the complications. A UI test cannot open the Smart Stack or a watch face, so the app's
/// test builds draw the same views on a page of their own (`--et-watch-gallery`): first the bed as the server reports
/// it, with buttons that really press, then every other thing they can say.
final class WatchWidgetTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        Bed.reachable()
        Bed.clean()
    }

    override func tearDown() {
        Bed.clean()
    }

    /// One press on the live widget, answered with `words`. Now and then the simulator shows a tap and then drops it:
    /// the button lights up and nothing follows, no request and no words (the iPhone's tests see the same, also in
    /// Apple's own Settings). A press that came through is always answered, if only with "Couldn't reach it", so only
    /// after ten seconds without any answer once more, and never silently: it leaves a picture called "lost-tap-...".
    private func press(_ app: XCUIApplication, _ id: String, says words: String, file: StaticString = #filePath, line: UInt = #line) {
        let face = any(app, "gallery-face-live"), before = face.label
        tap(app, id, file: file, line: line)
        let end = Date().addingTimeInterval(10)
        while Date() < end, face.label == before { Thread.sleep(forTimeInterval: 0.5) }
        if face.label == before {
            shot("lost-tap-\(id)")
            tap(app, id, file: file, line: line)
        }
        says(app, "gallery-face-live", "label CONTAINS '\(words)'", file: file, line: line)
    }

    func testTheWidgetsAndTheirButtons() {
        Bed.jump("22:20", left: false, right: false)
        Bed.until("the evening") { Bed.state("p1") == "waiting" }
        let app = watch(["--et-watch-gallery"])
        // the bed as it is: the side's name, its temperature, and a word for what it does
        says(app, "gallery-face-live", "label BEGINSWITH 'Left: 68°, '", timeout: 120)
        shot("w70-widget-live")

        // Hot flash
        press(app, "watch-widget-hot", says: "Hot flash started")
        Bed.until("a flash from the widget") { Bed.flashing("p1") }
        XCTAssertEqual((Bed.night("p1")["flash"] as? [String: Any])?["source"] as? String, "watch")
        says(app, "gallery-face-live", "label CONTAINS 'Hot flash · 15 min'")
        shot("w71-widget-hot-flash")
        // while it runs the buttons are "+5" and stop
        press(app, "watch-widget-extend", says: "5 more minutes")
        says(app, "gallery-face-live", "label CONTAINS 'Hot flash · 20 min' OR label CONTAINS 'Hot flash · 19 min'")
        shot("w72-widget-more-time")
        press(app, "watch-widget-stop", says: "Flash stopped")
        Bed.until("the flash stopped") {
            ((Bed.night("p1")["flash"] as? [String: Any])?["end"] as? Double ?? 0) <= (Bed.snapshot()["now"] as? Double ?? 0)
        }
        shot("w73-widget-flash-stopped")

        // the power button: off for tonight, and back on
        press(app, "watch-widget-power", says: "Off for tonight")
        XCTAssertEqual(Bed.state("p1"), "skipped")
        says(app, "gallery-face-live", "label BEGINSWITH 'Left: Off, Off tonight'")
        shot("w74-widget-off-tonight")
        press(app, "watch-widget-power", says: "Back on")
        XCTAssertEqual(Bed.state("p1"), "waiting")
        shot("w75-widget-back-on")

        // everything else they can say, one to a page
        for (index, name) in ["preview", "off", "off-tonight", "paused", "warming", "hot-flash", "cold-flash", "flash-over", "old",
                              "very-old", "said", "failed", "sign-in", "sign-in-again", "no-side", "unreachable"].enumerated() {
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.8)
            let page = any(app, "gallery-face-\(name)")
            XCTAssertTrue(page.waitForExistence(timeout: 20), "the page for \(name)")
            XCTAssertFalse(page.label.isEmpty)
            shot("w\(76 + index)-widget-\(name)")
        }
    }

    /// Not signed in: the widget says where to sign in, and has no buttons.
    func testTheWidgetsWhenNotSignedIn() {
        let app = watch(handed: nil, ["--et-watch-gallery"])
        says(app, "gallery-face-live", "label BEGINSWITH 'Ember & Tide: –, Open the app on your phone to sign in'", timeout: 120)
        XCTAssertFalse(any(app, "watch-widget-hot").exists)
        XCTAssertFalse(any(app, "watch-widget-power").exists)
        shot("w95-widget-not-signed-in")
    }
}
