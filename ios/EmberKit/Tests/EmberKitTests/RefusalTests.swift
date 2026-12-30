import XCTest
@testable import EmberKit

/// A read the server refuses is told apart from one that failed. Mirrors `web/tests/refused.test.mjs`.
final class RefusalTests: XCTestCase {
    func testNightsKeptToTheirPersonGiveTheServersOwnSentence() {
        let e = APIError("That's their own sleep and phone data.", write: false, status: 403)
        XCTAssertEqual(Refusal.sentence(e), "That's their own sleep and phone data.")
    }

    func testAServerThatDidNotAnswerOrAnsweredWithAnErrorIsStillAFailure() {
        XCTAssertNil(Refusal.sentence(APIError("can't reach your server right now", write: false)))
        XCTAssertNil(Refusal.sentence(APIError("500", write: false, status: 500)))
        XCTAssertNil(Refusal.sentence(APIError("Not signed in", write: false, status: 401)))
        XCTAssertNil(Refusal.sentence(URLError(.timedOut)))
    }

    func testA403WithoutASentenceIsAFailureToo() {
        XCTAssertNil(Refusal.sentence(APIError("403", write: false, status: 403)))
        XCTAssertNil(Refusal.sentence(APIError("", write: false, status: 403)))
    }
}
