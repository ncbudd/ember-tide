import XCTest
@testable import EmberKit

/// What "Delete account" says before it does anything. Mirrors `web/tests/deleteAccount.test.mjs`.
final class AccountWordsTests: XCTestCase {
    private func info(only: Bool = false, own: Bool = true, shared: Bool = false) -> DeleteAccountInfo {
        DeleteAccountInfo(onlyAccount: only, ownSide: own, sharedSide: shared)
    }
    private func said(_ info: DeleteAccountInfo, _ erase: Bool) -> String {
        AccountWords.deleting(info, erase: erase).joined(separator: " ")
    }

    func testTheServersAnswerIsRead() throws {
        let answer = Data(#"{"only_account": true, "blocked": null, "own_side": true, "shared_side": false}"#.utf8)
        XCTAssertEqual(try EmberJSON.decode(DeleteAccountInfo.self, from: answer), info(only: true))
    }

    func testWithTheSwitchOffTheNightsAndThePlanStay() {
        let words = said(info(), false)
        XCTAssertTrue(words.contains("nights and your plan stay on the server"))
        XCTAssertTrue(words.contains("bed keeps following your plan"))
        XCTAssertFalse(words.contains("can't be undone") || words.contains("switched off"))
    }

    func testWithTheSwitchOnItSaysWhatGoesAndWhatHappensToTheBed() {
        let words = said(info(), true)
        XCTAssertTrue(words.contains("nights, what was learned about you, your settings and your connected services are deleted too"))
        XCTAssertTrue(words.contains("can't be undone"))
        XCTAssertTrue(words.contains("switched off until someone sets it up"))
        XCTAssertFalse(words.contains("stay on the server"))
    }

    func testTheOnlyAccountHearsWhatBecomesOfTheServer() {
        for erase in [false, true] { XCTAssertTrue(said(info(only: true), erase).contains("first-time setup. That works only from home, with the setup code")) }
        XCTAssertFalse(said(info(), false).contains("first-time setup"))
    }

    func testNightsAreOnlyOfferedForDeletionWhereTheyAreThisAccountsAlone() {
        XCTAssertTrue(info().canErase)
        XCTAssertFalse(info(shared: true).canErase)
        XCTAssertFalse(info(own: false).canErase)
        XCTAssertFalse(DeleteAccountInfo().canErase, "a server that says nothing about it")
        let shared = said(info(shared: true), true)
        XCTAssertTrue(shared.contains("stay on the server") && shared.contains("Another account uses your side"))
        let without = said(info(own: false), true)
        XCTAssertFalse(without.contains("nights") || without.contains("plan"))
    }
}
