import XCTest
@testable import EmberKit

/// What was learned about a pet, in the words of the web app's PetLearned.tsx.
final class PetsLearnedTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let ny = "America/New_York"

    /// A Friday morning.
    private var now: Double { at("2026-11-06T10:00") }

    private func at(_ s: String) -> Double {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: ny)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f.date(from: s)!.timeIntervalSince1970
    }

    func testTheServersAnswerIsRead() throws {
        let answer = """
        {"pets":[{"id":"a1","name":"Biscuit","distinct":false,"partial":false,
          "learned":{"hr":92,"hr_sd":4.1,"br":24,"br_sd":1.2,"readings":180,"minutes":90,"stays":3,"updated":1794000000.5},
          "visits":[{"start":1793990000.0,"end":1793991260.0,"zone":"left","seconds":1260}],"waiting":{"count":2,"next_at":1794100000.0}},
         {"id":"b2","name":"Milo","learned":null,"distinct":null,"visits":[],"waiting":{"count":0,"next_at":null},"partial":false}]}
        """
        let pets = try EmberJSON.decode(PetsLearned.self, from: Data(answer.utf8)).pets
        XCTAssertEqual(pets.map(\.name), ["Biscuit", "Milo"])
        XCTAssertEqual(pets[0].learned, PetSignature(hr: 92, br: 24, minutes: 90, stays: 3, updated: 1_794_000_000.5))
        XCTAssertEqual(pets[0].distinct, false)
        XCTAssertEqual(pets[0].visits, [PetVisit(start: 1_793_990_000, zone: "left", seconds: 1260)])
        XCTAssertEqual(pets[0].waiting, PetWaiting(count: 2, nextAt: 1_794_100_000))
        XCTAssertNil(pets[1].learned)
        XCTAssertNil(pets[1].distinct)
        XCTAssertNil(PetWords.waiting(pets[1].waiting, now: now, tz: ny, locale: us))
    }

    func testWhatWasLearned() {
        func said(_ l: PetSignature) -> String { PetWords.learned(l, now: now, tz: ny, locale: us) }
        XCTAssertEqual(said(PetSignature(hr: 92, br: 24, minutes: 90, stays: 3, updated: at("2026-11-05T23:30"))),
                       "Heart rate around 92, breathing around 24 · learned from 3 visits · last updated yesterday")
        XCTAssertEqual(said(PetSignature(hr: 92, minutes: 90, stays: 1, updated: nil)), "Heart rate around 92 · learned from 1 visit")
        XCTAssertEqual(said(PetSignature(br: 24, minutes: 90, updated: at("2026-11-06T00:10"))),
                       "breathing around 24 · learned from about 90 minutes of readings · last updated today")
        XCTAssertEqual(said(PetSignature(hr: 92, minutes: 0, stays: 0)), "Heart rate around 92 · learned from about 1 minutes of readings")
    }

    func testWhen() {
        func day(_ s: String) -> String { PetWords.day(at(s), now: now, tz: ny, locale: us) }
        XCTAssertEqual(day("2026-11-07T09:00"), "today")
        XCTAssertEqual(day("2026-11-04T23:59"), "Wednesday")
        XCTAssertEqual(day("2026-10-31T12:00"), "Saturday")            // the clocks changed in between
        XCTAssertEqual(day("2026-10-30T12:00"), "Oct 30")
        func visit(_ s: String) -> String { PetWords.visit(at(s), tz: ny, locale: us) }
        XCTAssertEqual(visit("2026-11-02T23:00"), "Mon night")
        XCTAssertEqual(visit("2026-11-03T05:59"), "Mon night")
        XCTAssertEqual(visit("2026-11-03T06:00"), "Tue daytime")
        XCTAssertEqual(visit("2026-11-03T18:00"), "Tue night")
    }

    func testWaiting() {
        func said(_ count: Double, _ next: Double?) -> String? {
            PetWords.waiting(PetWaiting(count: count, nextAt: next), now: now, tz: ny, style: .twentyFour, locale: us)
        }
        XCTAssertNil(said(0, nil))
        XCTAssertEqual(said(1, nil), "1 visit waiting to be learned")
        XCTAssertEqual(said(2, at("2026-11-06T09:00")), "2 visits waiting to be learned · the first is learned shortly")
        XCTAssertEqual(said(2, at("2026-11-06T14:10")), "2 visits waiting to be learned · the first is learned today around 14:10")
    }
}
