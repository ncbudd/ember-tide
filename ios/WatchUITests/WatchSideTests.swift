import XCTest

/// Page 1 with a bed on it, the flashes, the other side and the settings page: every state of the side, and every
/// action, against the test server's simulated bed.
final class WatchSideTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        Bed.reachable()
        Bed.clean()
    }

    override func tearDown() {
        Bed.clean()
    }

    private func temperature(_ app: XCUIApplication, _ id: String = "watch-temp") -> Int {
        Int(any(app, id).label.prefix { $0.isNumber || $0 == "-" }) ?? -999
    }

    /// By day the side is off: − and + choose where "Turn on now" starts, the crown changes it once it is on.
    func testByDayOnByHandAndOff() {
        Bed.jump("12:30", left: false, right: false)
        let app = watch()
        says(app, "watch-name", "label == 'Left'", timeout: 120)
        says(app, "watch-state", "label == 'Not in bed yet'")
        says(app, "watch-info", "label BEGINSWITH 'Wind-down 9:30 PM' AND label ENDSWITH 'In bed 10:15 PM'")
        says(app, "watch-temp", "label == '68°, Off'")
        says(app, "watch-power", "label == 'Turn on now'")
        shot("w20-day")

        // off: the steps only choose where it starts
        tap(app, "watch-warmer")
        tap(app, "watch-warmer")
        says(app, "watch-temp", "label == '70°, Off'")
        XCTAssertEqual(Bed.state("p1"), "day")
        XCTAssertTrue(Bed.night("p1")["target_c"] is NSNull || Bed.night("p1")["target_c"] == nil, "nothing was sent")
        shot("w21-day-start-chosen")
        tap(app, "watch-power")
        says(app, "watch-info", "label == 'On'")
        says(app, "watch-temp", "label == '70°'")
        says(app, "watch-state", "label == 'On by hand · 70°'")
        says(app, "watch-power", "label == 'Turn off'")
        XCTAssertEqual(Bed.night("p1")["target_c"] as? Double ?? 0, 21.11, accuracy: 0.001)
        shot("w22-on-by-hand")

        // one step cooler, sent a moment after the tap
        tap(app, "watch-cooler")
        says(app, "watch-temp", "label == '69°'")
        says(app, "watch-info", "label == 'Set'")
        Bed.until("one degree cooler") { abs((Bed.night("p1")["target_c"] as? Double ?? 0) - 20.56) < 0.02 }
        shot("w23-set")

        // tap the number: now the crown changes it
        let before = temperature(app)
        tap(app, "watch-temp")
        says(app, "watch-temp", "value == 'Turn the crown'")
        shot("w24-turn-the-crown")
        XCUIDevice.shared.rotateDigitalCrown(delta: 2, velocity: 1)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "NOT (label BEGINSWITH %@)", "\(before)°"), object: any(app, "watch-temp"))
        XCTAssertEqual(XCTWaiter().wait(for: [moved], timeout: 20), .completed, "the crown changes the temperature (it says \(any(app, "watch-temp").label))")
        shot("w25-crown-turned")
        Thread.sleep(forTimeInterval: 1.5)
        let turned = temperature(app)
        Bed.until("the crown's change at the server") {
            let f = (Bed.night("p1")["target_c"] as? Double ?? 0) * 9 / 5 + 32
            return abs(f - Double(turned)) < 0.6
        }

        tap(app, "watch-power")
        says(app, "watch-info", "label == 'Turned off'")
        says(app, "watch-state", "label == 'Not in bed yet'")
        says(app, "watch-power", "label == 'Turn on now'")
        shot("w26-turned-off")

        nextPage(app)
        says(app, "watch-flash-title", "label == 'Flash relief'")
        says(app, "watch-flash-hot", "label == 'Hot flash'")
        says(app, "watch-flash-cold", "label == 'Cold flash'")
        shot("w27-flashes")
        nextPage(app)
        says(app, "watch-partner-name", "label == 'Right'")
        says(app, "watch-partner-state", "label == 'Not in bed yet'")
        says(app, "watch-partner-next", "label == 'Wind-down at 9:30 PM'")
        says(app, "watch-partner-note", "label == 'Their side, view only'")
        XCTAssertFalse(any(app, "watch-partner-temp").exists)
        shot("w28-other-side-by-day")
        nextPage(app)
        says(app, "watch-settings-title", "label == 'Settings'")
        says(app, "watch-signed-in", "label == 'Signed in as Left'")
        says(app, "watch-host", "label == '127.0.0.1'")
        says(app, "watch-version", "label BEGINSWITH 'Version 0.'")
        XCTAssertFalse(any(app, "watch-sign-in-hint").exists)
        shot("w29-settings")
    }

    /// In the evening the side is on: steps are sent, flashes start, run longer and stop, and the side goes off for
    /// tonight and comes back.
    func testEveningStepsFlashesAndOffTonight() {
        Bed.jump("22:20", left: false, right: false)
        Bed.until("the evening") { Bed.state("p1") == "waiting" }
        let app = watch()
        says(app, "watch-name", "label == 'Left'", timeout: 120)
        says(app, "watch-state", "label == 'Pre-conditioning'")
        says(app, "watch-temp", "label == '68°'")
        says(app, "watch-power", "label == 'Off tonight'")
        shot("w30-evening")

        tap(app, "watch-cooler")
        tap(app, "watch-cooler")
        says(app, "watch-temp", "label == '66°'")
        says(app, "watch-info", "label == 'Set'")
        Bed.until("two degrees cooler") { abs((Bed.night("p1")["target_c"] as? Double ?? 0) - 18.89) < 0.02 }
        says(app, "watch-temp", "label == '66°'")
        shot("w31-two-cooler")

        // a hot flash
        nextPage(app)
        tap(app, "watch-flash-hot")
        says(app, "watch-flash-label", "label == 'Hot flash · 15 min'")
        says(app, "watch-flash-doing", "label == 'Cooling you down'")
        says(app, "watch-flash-more", "label == '5 more minutes'")
        says(app, "watch-flash-stop", "label == 'Stop the flash'")
        XCTAssertTrue(Bed.flashing("p1"))
        XCTAssertEqual((Bed.night("p1")["flash"] as? [String: Any])?["source"] as? String, "watch")
        shot("w32-hot-flash")
        previousPage(app)
        says(app, "watch-state", "label BEGINSWITH 'Hot flash · 1'")
        shot("w33-hot-flash-on-the-first-page")
        nextPage(app)
        tap(app, "watch-flash-more")
        says(app, "watch-flash-label", "label IN {'Hot flash · 20 min', 'Hot flash · 19 min'}")
        shot("w34-more-time")
        tap(app, "watch-flash-stop")
        says(app, "watch-flash-toast", "label == 'Flash stopped'")
        says(app, "watch-flash-hot", "label == 'Hot flash'")
        shot("w35-flash-stopped")
        previousPage(app)
        says(app, "watch-state", "label == 'Easing back'")
        shot("w36-easing-back")

        // a cold one
        nextPage(app)
        tap(app, "watch-flash-cold")
        says(app, "watch-flash-label", "label == 'Cold flash · 15 min'")
        says(app, "watch-flash-doing", "label == 'Warming you up'")
        shot("w37-cold-flash")
        tap(app, "watch-flash-stop")
        says(app, "watch-flash-cold", "label == 'Cold flash'")
        previousPage(app)

        // off for tonight asks once more
        says(app, "watch-power", "label == 'Off tonight'")
        tap(app, "watch-power")
        says(app, "watch-power", "label == 'Tap to confirm'")
        XCTAssertNotEqual(Bed.state("p1"), "skipped", "not before the second tap")
        shot("w38-tap-to-confirm")
        tap(app, "watch-power")
        says(app, "watch-info", "label == 'Off for tonight'")
        says(app, "watch-state", "label == 'Off tonight'")
        says(app, "watch-power", "label == 'Resume'")
        XCTAssertEqual(Bed.state("p1"), "skipped")
        shot("w39-off-tonight")
        tap(app, "watch-power")
        says(app, "watch-info", "label == 'Back on'")
        says(app, "watch-state", "label == 'Pre-conditioning'")
        XCTAssertEqual(Bed.state("p1"), "waiting")
        shot("w40-back-on")

        // the other side, running
        nextPage(app)
        nextPage(app)
        says(app, "watch-partner-name", "label == 'Right'")
        says(app, "watch-partner-state", "label == 'Pre-conditioning'")
        says(app, "watch-partner-temp", "label == '78°'")
        shot("w41-other-side-in-the-evening")
    }

    /// Away, paused, and a side set to °C with a 24-hour clock.
    func testAwayPausedAndCelsius() {
        Bed.jump("12:30", left: false, right: false)
        Bed.post("/api/people/p1/away", ["away": true])
        var app = watch()
        says(app, "watch-name", "label == 'Left'", timeout: 120)
        says(app, "watch-state", "label == 'Not home yet'")
        says(app, "watch-power", "label == 'Turn on now'")
        shot("w42-away")
        app.terminate()

        Bed.post("/api/people/p1/away", ["away": false])
        Bed.post("/api/people/p1/tonight", ["action": "pause", "minutes": 60])
        app = watch()
        says(app, "watch-state", "label == 'Paused'", timeout: 120)
        says(app, "watch-power", "label == 'Resume'")
        XCTAssertFalse(any(app, "watch-info").exists, "no times while it is paused")
        shot("w43-paused")
        app.terminate()

        Bed.post("/api/people/p1/tonight", ["action": "resume"])
        Bed.patch("/api/people/p1/settings", ["units": "C", "clock": "24", "color": "violet"])
        app = watch()
        says(app, "watch-temp", "label == '20.0°, Off'", timeout: 120)
        says(app, "watch-info", "label BEGINSWITH 'Wind-down 21:30' AND label ENDSWITH 'In bed 22:15'")
        tap(app, "watch-warmer")
        says(app, "watch-temp", "label == '20.5°, Off'")
        shot("w44-celsius-24-hour-own-colour")
    }

    /// The pages at the watch's smallest and largest text sizes.
    func testTextSizes() {
        Bed.jump("22:20", left: false, right: false)
        Bed.until("the evening") { Bed.state("p1") == "waiting" }
        for size in ["xSmall", "accessibility3"] {
            let app = watch([], ["ET_WATCH_TEXT": size])
            says(app, "watch-name", "label == 'Left'", timeout: 120)
            shot("w50-\(size)-first-page")
            nextPage(app)
            says(app, "watch-flash-title", "label == 'Flash relief'")
            shot("w51-\(size)-flashes")
            tap(app, "watch-flash-hot")
            says(app, "watch-flash-label", "label BEGINSWITH 'Hot flash · '")
            shot("w52-\(size)-flash-running")
            tap(app, "watch-flash-stop")
            says(app, "watch-flash-hot", "label == 'Hot flash'")
            nextPage(app)
            says(app, "watch-partner-name", "label == 'Right'")
            shot("w53-\(size)-other-side")
            nextPage(app)
            says(app, "watch-signed-in", "label == 'Signed in as Left'")
            shot("w54-\(size)-settings")
            app.terminate()
            Bed.clean()
        }
    }
}
