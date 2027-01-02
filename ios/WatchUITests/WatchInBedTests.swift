import XCTest

/// Page 1 while the server says you are in bed: the big temperature with − and +, the crown, one on/off that asks
/// twice before it switches off, the flash you can stop with a tap, red text, and the way back to the full page.
final class WatchInBedTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        Bed.reachable()
        Bed.clean()
    }

    override func tearDown() {
        Bed.clean()
    }

    private func temperature(_ app: XCUIApplication) -> Int {
        Int(any(app, "watch-bed-temp").label.prefix { $0.isNumber || $0 == "-" }) ?? -999
    }

    private func serverF() -> Double { (Bed.night("p1")["target_c"] as? Double ?? -100) * 9 / 5 + 32 }

    func testInBed() {
        Bed.asleep(from: "23:00")
        var app = watch()
        says(app, "watch-bed-temp", "label MATCHES '[0-9]+°'", timeout: 120)
        says(app, "watch-bed-power", "label == 'Off'")
        XCTAssertFalse(any(app, "watch-name").exists, "the in-bed page has no name on it")
        XCTAssertFalse(any(app, "watch-bed-status").exists, "and says nothing while all is well")
        XCTAssertFalse(any(app, "watch-bed-flash").exists)
        shot("w60-in-bed")

        // one step warmer: shown at once, sent a moment later
        let first = temperature(app)
        tap(app, "watch-bed-warmer")
        says(app, "watch-bed-temp", "label == '\(first + 1)°'")
        Bed.until("one degree warmer") { abs(self.serverF() - Double(first + 1)) < 0.7 }
        shot("w61-in-bed-warmer")

        // the crown works straight away here
        let before = temperature(app)
        XCUIDevice.shared.rotateDigitalCrown(delta: -2, velocity: 1)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", "\(before)°"), object: any(app, "watch-bed-temp"))
        XCTAssertEqual(XCTWaiter().wait(for: [moved], timeout: 20), .completed, "the crown changes the temperature (it says \(any(app, "watch-bed-temp").label))")
        Thread.sleep(forTimeInterval: 1.5)
        let turned = temperature(app)
        Bed.until("the crown's change at the server") { abs(self.serverF() - Double(turned)) < 0.7 }
        shot("w62-in-bed-crown-turned")

        // a flash started elsewhere shows up with its time; a tap stops it
        Bed.post("/api/people/p1/flash", ["kind": "hot"])
        says(app, "watch-bed-flash", "label BEGINSWITH 'Hot flash · 1'", timeout: 60)
        shot("w63-in-bed-flash")
        tap(app, "watch-bed-flash")
        gone(app, "watch-bed-flash", timeout: 30)
        Bed.until("the flash stopped") {
            let flash = Bed.night("p1")["flash"] as? [String: Any]
            return flash == nil || (flash?["end"] as? Double ?? 0) <= (Bed.snapshot()["now"] as? Double ?? 0)
        }

        // off asks once more
        tap(app, "watch-bed-power")
        says(app, "watch-bed-power", "label == 'Tap again'")
        XCTAssertNotEqual(Bed.state("p1"), "skipped", "not before the second tap")
        shot("w64-in-bed-tap-again")
        tap(app, "watch-bed-power")
        says(app, "watch-bed-power", "label == 'Resume'")
        XCTAssertEqual(Bed.state("p1"), "skipped")
        says(app, "watch-bed-temp", "label MATCHES '[0-9]+°'")
        shot("w65-in-bed-off")
        tap(app, "watch-bed-power")
        says(app, "watch-bed-power", "label == 'Off'")
        XCTAssertNotEqual(Bed.state("p1"), "skipped")
        app.terminate()

        // red text on the night screen, and the largest text
        Bed.patch("/api/people/p1/settings", ["simple_red": true])
        app = watch([], ["ET_WATCH_TEXT": "accessibility3"])
        says(app, "watch-bed-power", "label == 'Off'", timeout: 120)
        shot("w66-in-bed-red-large-text")
        app.terminate()
        Bed.patch("/api/people/p1/settings", ["simple_red": false])

        // out of bed: the full page comes back, but only after "not in bed" has held for a while
        app = watch()
        says(app, "watch-bed-power", "label == 'Off'", timeout: 120)
        Bed.post("/api/sim", ["presence": ["left": false]])
        says(app, "watch-name", "label == 'Left'", timeout: 150)
        says(app, "watch-state", "label == \"Ready while you're up\"")
        says(app, "watch-power", "label == 'Off tonight'")
        XCTAssertFalse(any(app, "watch-bed-power").exists)
        shot("w67-out-of-bed-again")
    }
}
