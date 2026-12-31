import XCTest

/// Which ways of taking the Digital Crown work on a simulator.
final class WatchCrownTests: XCTestCase {
    func testWays() {
        continueAfterFailure = true
        var found: [String] = []
        for way in ["tap", "tab-tap", "tab-scroll", "tab-next-scroll", "tab-select", "tab-ticks", "tab-fixed", "tab-button"] {
            let app = watch(handed: nil, ["--et-watch-crown"], ["ET_WATCH_CROWN": way])
            let out = any(app, "crown-out")
            guard out.waitForExistence(timeout: 60) else { found.append("\(way): no page"); continue }
            Thread.sleep(forTimeInterval: 2)
            var said = [out.label]
            if way == "tab-button" { app.staticTexts["Number"].firstMatch.tap(); Thread.sleep(forTimeInterval: 1) }
            XCUIDevice.shared.rotateDigitalCrown(delta: 2, velocity: 1)
            Thread.sleep(forTimeInterval: 2)
            said.append(out.label)
            app.buttons["A"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1.5)
            XCUIDevice.shared.rotateDigitalCrown(delta: 2, velocity: 1)
            Thread.sleep(forTimeInterval: 2)
            said.append("tapped A " + out.label)
            found.append("\(way): \(said)")
        }
        XCTFail("crown ways: " + found.joined(separator: " | "))
    }

    func testInTheApp() {
        continueAfterFailure = true
        Bed.reachable()
        Bed.clean()
        Bed.asleep(from: "23:00")
        var found: [String] = []
        for (name, more) in [("all pages", [:]), ("no settings page", ["ET_WATCH_NO_SETTINGS": "1"])] as [(String, [String: String])] {
            let app = watch(["--et-watch-crown-look"], more)
            says(app, "watch-bed-temp", "label MATCHES '[0-9]+°'", timeout: 120)
            func now(_ what: String) { found.append("\(name), \(what): \(any(app, "crown-state").label) / \(any(app, "watch-bed-temp").label)") }
            Thread.sleep(forTimeInterval: 2)
            now("start")
            XCUIDevice.shared.rotateDigitalCrown(delta: -1, velocity: 1)
            now("turned")
            Thread.sleep(forTimeInterval: 4)
            now("later")
            tap(app, "watch-bed-warmer")
            Thread.sleep(forTimeInterval: 5)
            now("after a tap")
            XCUIDevice.shared.rotateDigitalCrown(delta: 1, velocity: 1)
            now("turned again")
            Thread.sleep(forTimeInterval: 4)
            now("later")
            shot("w98-\(name)")
        }
        Bed.clean()
        XCTFail("crown in the app: " + found.joined(separator: " | "))
    }
}
