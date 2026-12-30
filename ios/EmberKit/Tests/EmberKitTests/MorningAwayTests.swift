import XCTest
@testable import EmberKit

/// Morning cards put away on Tonight: kept by the server at home, on the device in the public demo. The cases of the
/// web app's morningAway.test.mjs.
final class MorningAwayTests: XCTestCase {
    private let night = "night-2026-11-05", review = "review-2026-11-05"

    private func suggestion(_ to: String) throws -> ReviewSuggestion {
        let json = try JSONValue(data: Data(#"{"id":"guide-bedtime","proposal":{"to":\#(to)}}"#.utf8))
        return try XCTUnwrap(ReviewSuggestion(json))
    }

    func testInTheDemoItStaysAwayOnThisDevice() {
        let mine = MemoryStore()
        var open = MorningAway(mine)
        XCTAssertFalse(open.isAway(night, "p1", run: "run1"))
        open.putAway([night], "p1", run: "run1")
        for app in [open, MorningAway(mine)] {                 // and after the app was opened again
            XCTAssertTrue(app.isAway(night, "p1", run: "run1"))
            XCTAssertFalse(app.isAway(night, "p2", run: "run1"), "that person's only")
            XCTAssertFalse(app.isAway(review, "p1", run: "run1"), "that card only")
            XCTAssertFalse(app.isAway("night-2026-11-06", "p1", run: "run1"), "the next night's shows")
        }
        XCTAssertFalse(MorningAway(MemoryStore()).isAway(night, "p1", run: "run1"), "another device has its own")
    }

    func testAResetOfTheDemoBringsTheCardsBackAndForgetsTheOldOnes() {
        let mine = MemoryStore()
        var open = MorningAway(mine)
        open.putAway([night], "p1", run: "run1")
        open.putAway([review], "p1", run: "run1")
        XCTAssertTrue(MorningAway(mine).isAway(night, "p1", run: "run1") && MorningAway(mine).isAway(review, "p1", run: "run1"))
        XCTAssertFalse(open.isAway(night, "p1", run: "run2"))
        XCTAssertFalse(MorningAway(mine).isAway(night, "p1", run: "run2"))
        open.putAway([night], "p1", run: "run2")
        XCTAssertTrue(MorningAway(mine).isAway(night, "p1", run: "run2"))
        XCTAssertFalse(MorningAway(mine).isAway(review, "p1", run: "run1"), "it does not grow with every reset")
    }

    func testWhatCannotBeReadOnTheDeviceIsLeftAside() {
        for text in ["not json", #"{"run":"run1"}"#] {
            var open = MorningAway(MemoryStore(["demo-away": text]))
            XCTAssertFalse(open.isAway(night, "p1", run: "run1"))
            open.putAway([night], "p1", run: "run1")
            XCTAssertTrue(open.isAway(night, "p1", run: "run1"))
        }
    }

    func testAtHomeNothingIsKeptOnTheDeviceAndItCanComeBack() {
        let mine = MemoryStore()
        var open = MorningAway(mine)
        open.putAway([night, review], "p1", run: nil)
        XCTAssertTrue(open.isAway(night, "p1", run: nil) && open.isAway(review, "p1", run: nil))
        XCTAssertFalse(MorningAway(mine).isAway(night, "p1", run: nil), "the server's word counts after a restart")
        open.bringBack([night], "p1")
        XCTAssertFalse(open.isAway(night, "p1", run: nil))
        XCTAssertTrue(open.isAway(review, "p1", run: nil))
    }

    func testTheSameSuggestionWithAnotherTimeIsANewOne() throws {
        let card = "sugg-2026-11-05"
        let early = try MorningAway.suggestion(suggestion(#""23:15""#), on: card)
        let late = try MorningAway.suggestion(suggestion(#""23:30""#), on: card)
        let warm = try MorningAway.suggestion(suggestion("22"), on: card)
        XCTAssertEqual(early, "sugg-2026-11-05 guide-bedtime 23:15")
        XCTAssertEqual(warm, "sugg-2026-11-05 guide-bedtime 22")
        var open = MorningAway(MemoryStore())
        open.putAway([early], "p1", run: nil)
        XCTAssertTrue(open.isAway(early, "p1", run: nil))
        XCTAssertFalse(open.isAway(late, "p1", run: nil))
        XCTAssertFalse(open.isAway(card, "p1", run: nil), "the card stays for the others")
    }
}
