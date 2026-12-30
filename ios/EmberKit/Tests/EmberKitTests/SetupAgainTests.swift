import XCTest
@testable import EmberKit

/// "Run first-time setup again" starts on the person's own unit. Mirrors `web/tests/welcomeUnits.test.mjs`.
final class SetupAgainTests: XCTestCase {
    func testANewPersonStartsOnTheirRegionsUnit() {
        XCTAssertEqual(SetupAgain.startUnits(welcomed: false, units: "F", steps: [], region: "C"), "C")
        XCTAssertEqual(SetupAgain.startUnits(welcomed: nil, units: "F", steps: nil, region: "C"), "C")
    }

    func testSetupRunAgainStartsOnTheUnitThePersonUses() {
        XCTAssertEqual(SetupAgain.startUnits(welcomed: false, units: "C", steps: [SetupAgain.mark], region: "F"), "C")
        XCTAssertEqual(SetupAgain.startUnits(welcomed: false, units: "F", steps: [SetupAgain.mark], region: "C"), "F")
    }

    func testSomeoneWhoHasBeenThroughSetupKeepsTheirUnit() {
        XCTAssertEqual(SetupAgain.startUnits(welcomed: true, units: "C", steps: ["you"], region: "F"), "C")
    }

    func testTheMarkIsNotAStep() {
        XCTAssertEqual(SetupAgain.stepsDone([SetupAgain.mark]), [])
        XCTAssertEqual(SetupAgain.stepsDone(["you", SetupAgain.mark, "nights"]), ["you", "nights"])
        XCTAssertEqual(SetupAgain.stepsDone(nil), [])
    }
}
