import XCTest

/// UI tests for the Siri & Shortcuts surface and the server endpoints driven by App Intents, widgets, Control
/// Center, and Live Activities.
///
/// The app does not currently include a debug launch hook to invoke `AppIntent.perform()` directly from XCUITest,
/// so intent execution itself is covered by `EmberKitTests/ShortcutsTests.swift` (`BedActionRunner` +
/// `BedCommand`), while this suite checks the in-app Siri & Shortcuts guide page (once wired per
/// `ios/Intents/SETUP.md`) and verifies that every out-of-app API request reflects live on the Tonight screen.
final class ShortcutsTests: XCTestCase {
    private static var connected = false

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        clean()
    }

    override func tearDown() {
        clean()
        super.tearDown()
    }

    override class func tearDown() {
        Bed.sim(time: "22:20", left: true, right: true)
        super.tearDown()
    }

    private func clean() {
        Bed.sim(speed: 1)
        for person in ["p1", "p2"] {
            Bed.post("/api/people/\(person)/flash/stop")
            Bed.post("/api/people/\(person)/adjust/clear")
            Bed.post("/api/people/\(person)/away", ["away": false])
            Bed.post("/api/people/\(person)/tonight", ["action": "resume"])
        }
    }

    private func open(file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        if !Self.connected {
            let first = freshApp()
            connect(first, file: file, line: line)
            first.terminate()
            Self.connected = true
        }
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["tonight-clock"].waitForExistence(timeout: 30), "Tonight", file: file, line: line)
        return app
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    // MARK: In-app Siri & Shortcuts guide page

    func testSiriPhrasesPageInSettings() throws {
        Bed.sim(time: "22:20", left: true, right: true)
        let app = open()
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["screen-title"].waitForExistence(timeout: 15))

        let row = app.buttons["settings-shortcuts"]
        for _ in 0..<6 where !row.exists {
            app.swipeUp(velocity: .slow)
        }
        try XCTSkipUnless(
            row.exists,
            "Siri & Shortcuts row is not yet wired into SettingsView; see ios/Intents/SETUP.md section 5."
        )

        settle(row)
        row.tap()

        XCTAssertTrue(any(app, "siri-guide-intro").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "shortcuts-app-link").exists)
        XCTAssertTrue(any(app, "siri-phrases-list").exists)
        shot("s01-siri-shortcuts", app)

        let expectedIds = [
            "siri-phrase-hot-flash",
            "siri-phrase-cold-flash",
            "siri-phrase-extend-flash",
            "siri-phrase-stop-flash",
            "siri-phrase-warmer",
            "siri-phrase-cooler",
            "siri-phrase-off-tonight",
            "siri-phrase-turn-on",
            "siri-phrase-status",
            "siri-phrase-night-screen",
            "siri-phrase-pause",
        ]
        for id in expectedIds {
            let item = any(app, id)
            for _ in 0..<4 where !item.exists {
                app.swipeUp(velocity: .slow)
            }
            XCTAssertTrue(item.exists, "Missing Siri phrase row \(id)")
        }
        shot("s02-siri-shortcuts-bottom", app)
    }

    // MARK: Out-of-app API actions reflected on Tonight

    func testVoiceWidgetAndControlCenterRoutesReflectOnTonight() {
        Bed.sim(time: "22:20", left: true, right: true)
        Bed.post("/api/people/p1/tonight", ["action": "start_now"])
        let app = open()
        let state = any(app, "tonight-state")
        XCTAssertTrue(state.waitForExistence(timeout: 20))

        // Hot flash by voice, extended by voice, stopped from Live Activity
        Bed.post("/api/people/p1/flash", ["kind": "hot", "source": "voice"])
        waitFor(state, "label == 'Hot flash'")
        shot("s03-voice-hot-flash", app)

        Bed.post("/api/people/p1/flash/extend?source=voice")
        waitFor(any(app, "flash-countdown"), "label MATCHES '(19|20):[0-9]{2} left'")

        Bed.post("/api/people/p1/flash/stop?source=notification")
        waitFor(any(app, "tonight-next"), "label == 'Easing back after the flash'")

        // Cold flash from Control Center tile, stopped from widget
        Bed.post("/api/people/p1/flash", ["kind": "cold", "source": "tile"])
        waitFor(state, "label == 'Cold flash'")
        Bed.post("/api/people/p1/flash/stop?source=widget")
        waitFor(any(app, "tonight-next"), "label == 'Easing back after the flash'")

        // Warmer by voice (+1 °F)
        Bed.post("/api/people/p1/adjust", ["delta_c": 5.0 / 9.0, "until": "next_phase", "source": "voice"])
        waitFor(any(app, "tonight-next"), "label == '+1° from your rhythm · until the next phase'")

        // Pause for an hour by voice, Off tonight from widget, Back on by voice
        Bed.post("/api/people/p1/tonight", ["action": "pause", "minutes": 60, "source": "voice"])
        waitFor(state, "label BEGINSWITH 'Paused until'")

        Bed.post("/api/people/p1/tonight", ["action": "skip", "source": "widget"])
        waitFor(state, "label == 'Off tonight'")

        Bed.post("/api/people/p1/tonight", ["action": "resume", "source": "voice"])
        waitFor(any(app, "tonight-temp"), "label != 'Off'")
    }
}
