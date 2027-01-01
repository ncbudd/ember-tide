import XCTest
@testable import EmberKit

final class HealthAskingTests: XCTestCase {
    private struct Slow: LocalizedError { var errorDescription: String? { "Authorization session timed out" } }
    private struct Closed: Error {}

    /// Asks with these outcomes one after the other; gives back how often it asked and what the person gets to hear.
    private func ask(_ outcomes: [Error?]) async -> (times: Int, said: Error?) {
        var times = 0
        do {
            try await HealthAsking.patiently(pause: .milliseconds(1), closed: { $0 is Closed }) {
                times += 1
                if let e = outcomes[times - 1] { throw e }
            }
            return (times, nil)
        } catch { return (times, error) }
    }

    func testAnAnswerAtOnce() async {
        let r = await ask([nil])
        XCTAssertEqual(r.times, 1)
        XCTAssertNil(r.said)
    }

    func testASlowPhoneIsAskedOnceMore() async {
        let r = await ask([Slow(), nil])
        XCTAssertEqual(r.times, 2)
        XCTAssertNil(r.said, "nothing to tell")
    }

    func testStillNoAnswer() async {
        let r = await ask([Slow(), Slow()])
        XCTAssertEqual(r.times, 2, "twice is enough")
        XCTAssertEqual(r.said?.localizedDescription, "Apple Health didn't answer. Try again in a moment. (Authorization session timed out)")
    }

    func testClosingTheSheetIsAnAnswer() async {
        let first = await ask([Closed()])
        XCTAssertEqual(first.times, 1, "it does not come back")
        XCTAssertTrue(first.said is Closed)
        let second = await ask([Slow(), Closed()])
        XCTAssertEqual(second.times, 2)
        XCTAssertTrue(second.said is Closed)
    }

    func testLeavingThePageStopsIt() async {
        let r = await ask([CancellationError()])
        XCTAssertEqual(r.times, 1)
        XCTAssertTrue(r.said is CancellationError)
    }
}
