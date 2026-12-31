import XCTest

/// Which ways of taking the Digital Crown work on a simulator.
final class WatchCrownTests: XCTestCase {
    func testWays() {
        continueAfterFailure = true
        var found: [String] = []
        for way in ["scroll", "plain", "plain-asked", "range", "huge", "edit", "edit-first", "steps", "tab-range", "tab-steps", "tab-steps-buttons"] {
            let app = watch(handed: nil, ["--et-watch-crown"], ["ET_WATCH_CROWN": way])
            let out = any(app, "crown-out")
            guard out.waitForExistence(timeout: 60) else { found.append("\(way): no page"); continue }
            Thread.sleep(forTimeInterval: 3)
            let first = out.label
            XCUIDevice.shared.rotateDigitalCrown(delta: 2, velocity: 1)
            Thread.sleep(forTimeInterval: 2)
            let turned = out.label
            XCUIDevice.shared.rotateDigitalCrown(delta: -1)
            Thread.sleep(forTimeInterval: 2)
            let back = out.label
            let number = app.staticTexts["Number"].firstMatch
            if number.exists { number.tap() }
            Thread.sleep(forTimeInterval: 1)
            XCUIDevice.shared.rotateDigitalCrown(delta: 1)
            Thread.sleep(forTimeInterval: 2)
            found.append("\(way): [\(first)] [\(turned)] [\(back)] tapped [\(out.label)]")
            shot("w99-crown-\(way)")
        }
        XCTFail("crown ways: " + found.joined(separator: " | "))
    }
}
