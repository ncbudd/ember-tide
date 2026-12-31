import XCTest

/// Which ways of taking the Digital Crown work on a simulator.
final class WatchCrownTests: XCTestCase {
    private func keep(_ found: [String], _ name: String) {
        let a = XCTAttachment(string: found.joined(separator: "\n"))
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        XCTFail(name + ": " + found.joined(separator: " | "))
    }

    func testWays() {
        continueAfterFailure = true
        var found: [String] = []
        for way in ["late", "tab-late", "tab-late-scroll", "tab-armed", "tab-button", "tab-root"] {
            let app = watch(handed: nil, ["--et-watch-crown"], ["ET_WATCH_CROWN": way])
            let out = any(app, "crown-out")
            guard out.waitForExistence(timeout: 60) else { found.append("\(way): no page"); continue }
            Thread.sleep(forTimeInterval: 7)
            var said = [out.label]
            if way == "tab-button" {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
                Thread.sleep(forTimeInterval: 2)
            }
            XCUIDevice.shared.rotateDigitalCrown(delta: 2, velocity: 1)
            Thread.sleep(forTimeInterval: 2)
            said.append(out.label)
            found.append("\(way): \(said)")
        }
        keep(found, "crown ways")
    }

    func testInTheApp() {
        continueAfterFailure = true
        Bed.reachable()
        Bed.clean()
        Bed.asleep(from: "23:00")
        var found: [String] = []
        for what in ["", "first-only", "plain-standin", "no-night", "no-animation", "only-number", "number", "root", "always", "no-edit", "no-hand-over"] {
            let app = watch(["--et-watch-crown-look"], ["ET_WATCH_TRY": what])
            let temp = any(app, "watch-bed-temp")
            guard temp.waitForExistence(timeout: 60) else { found.append("\(what): no page"); continue }
            Thread.sleep(forTimeInterval: 3)
            func now() -> String { "\(app.staticTexts.matching(identifier: "crown-state").allElementsBoundByIndex.map(\.label)) \(temp.label)" }
            let first = now()
            XCUIDevice.shared.rotateDigitalCrown(delta: what.count % 2 == 0 ? -1 : 1, velocity: 1)
            Thread.sleep(forTimeInterval: 1)
            found.append("\(what): \(first) -> \(now())")
        }
        Bed.clean()
        keep(found, "crown in the app")
    }
}
