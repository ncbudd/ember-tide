import XCTest
@testable import EmberKit

// "Write to Apple Health" on the Settings page: every sentence is true in the state it is shown in. The cases are the
// web page's (web/tests/healthWrite.test.mjs), in the iPhone's words.

private typealias Words = HealthWriteWords
private typealias Status = HealthWriteWords.Status

private let offers: Words.Offers = [
    .sleep: [.init(id: "orion", label: "Orion's sleep stages", name: "Orion"),
             .init(id: "estimate", label: "Ember & Tide's estimate from your bed's sensors", name: "Ember & Tide"),
             .init(id: "bed", label: "Your bed: when you slept, without stages", name: "Orion bed")],
    .hr: [.init(id: "bed", label: "Your Orion bed's sensors", name: "Orion bed")],
    .respRate: [],
]
private let allowed: [HealthKind: Words.Leave] = [.sleep: .allowed, .hr: .allowed, .respRate: .allowed]
private let now = 1_794_000_000.0

private func report(_ edit: (inout HealthWrite.Report) -> Void = { _ in }) -> HealthWrite.Report {
    var r = HealthWrite.Report(ts: now - 300)
    edit(&r)
    return r
}

final class HealthWriteWordsTests: XCTestCase {
    func testOnlyAPersonsOwnNightsGoIntoTheirPhone() {
        // sign-in on: the account's own side, and nobody else's
        XCTAssertEqual(Words.standing(signInOn: true, role: "owner", account: "p1", me: "p1", demo: false), .mine("p1"))
        XCTAssertEqual(Words.standing(signInOn: true, role: "member", account: "p2", me: "p2", demo: false), .mine("p2"))
        XCTAssertEqual(Words.standing(signInOn: true, role: "owner", account: "p1", me: "p2", demo: false), .other)
        XCTAssertEqual(Words.standing(signInOn: true, role: "viewer", account: "p1", me: "p1", demo: false), .viewer)
        XCTAssertEqual(Words.standing(signInOn: true, role: "owner", account: nil, me: "p1", demo: false), .noSide)
        XCTAssertEqual(Words.standing(signInOn: true, role: "owner", account: "", me: "p1", demo: false), .noSide)
        XCTAssertEqual(Words.standing(signInOn: true, role: nil, account: nil, me: "p1", demo: false), .signedOut)
        XCTAssertEqual(Words.standing(signInOn: true, role: "owner", account: "p1", me: nil, demo: false), .unknown)
        // sign-in off: the person this phone was said to be used by
        XCTAssertEqual(Words.standing(signInOn: false, role: "owner", account: nil, me: "p2", demo: false), .mine("p2"))
        XCTAssertEqual(Words.standing(signInOn: false, role: "owner", account: nil, me: nil, demo: false), .unknown)
        XCTAssertEqual(Words.standing(signInOn: false, role: "owner", account: nil, me: "", demo: false), .unknown)
        // the server has not said yet; and the demo's made-up nights never
        XCTAssertEqual(Words.standing(signInOn: nil, role: nil, account: nil, me: "p1", demo: false), .unknown)
        XCTAssertEqual(Words.standing(signInOn: false, role: "owner", account: nil, me: "p1", demo: true), .demo)

        XCTAssertNil(Words.blocked(.mine("p1")))
        XCTAssertNil(Words.blocked(.unknown))
        XCTAssertNil(Words.blocked(.signedOut))
        XCTAssertEqual(Words.blocked(.viewer), "This account only looks at someone else's nights. They don't belong in this phone's Apple Health.")
        XCTAssertEqual(Words.blocked(.noSide), "Your account has no side of the bed, so there are no nights of your own to write.")
        XCTAssertEqual(Words.blocked(.other), "You are looking at the other side of the bed. Only your own nights are written to this phone's Apple Health.")
        XCTAssertEqual(Words.blocked(.demo), "This is the demo. Its nights are made up, so they are not written to Apple Health.")
    }

    func testOnlyAServerThatDoesNotKnowTheRouteIsAskedToUpdate() {
        XCTAssertTrue(Words.serverTooOld(status: 404, message: "Not Found"))
        XCTAssertTrue(Words.serverTooOld(status: 405, message: "Method Not Allowed"))
        XCTAssertFalse(Words.serverTooOld(status: 404, message: "unknown person p9"))
        XCTAssertFalse(Words.serverTooOld(status: 500, message: "Internal Server Error"))
        XCTAssertFalse(Words.serverTooOld(status: 401, message: ""))
        XCTAssertFalse(Words.serverTooOld(status: nil, message: "can't reach your server right now"))
    }

    func testASwitchTakesTheBestSourceAndAKindWithNoSourceStaysOff() {
        XCTAssertEqual(Words.switched([:], offers, .sleep, on: true), [.sleep: "orion"])
        XCTAssertEqual(Words.switched([.sleep: "bed"], offers, .sleep, on: true), [.sleep: "bed"])              // already on: the choice stays
        XCTAssertEqual(Words.switched([.sleep: "oura"], offers, .sleep, on: true), [.sleep: "orion"])           // its source is gone: the best one offered
        XCTAssertEqual(Words.switched([.sleep: "bed"], offers, .hr, on: true), [.sleep: "bed", .hr: "bed"])
        XCTAssertEqual(Words.switched([:], offers, .respRate, on: true), [:])                                   // nothing to write it from
        XCTAssertEqual(Words.switched([:], nil, .sleep, on: true), [:])                                         // the server did not say
        XCTAssertEqual(Words.switched([:], offers, .steps, on: true), [:])                                      // not something this app writes
        XCTAssertEqual(Words.switched([.sleep: "bed", .hr: "bed"], offers, .sleep, on: false), [.hr: "bed"])
        XCTAssertEqual(Words.switched([.sleep: "bed"], nil, .sleep, on: false), [:])                            // off always works
        // another source: only one the server offers, only for a kind that is on
        XCTAssertEqual(Words.picked([.sleep: "orion"], offers, .sleep, source: "bed"), [.sleep: "bed"])
        XCTAssertEqual(Words.picked([.sleep: "orion"], offers, .sleep, source: "oura"), [.sleep: "orion"])
        XCTAssertEqual(Words.picked([:], offers, .sleep, source: "bed"), [:])
    }

    func testTheLineUnderEachSwitchIsTrue() {
        let off = Status(leave: allowed)
        XCTAssertEqual(Words.kindLine(off, offers, .sleep), "When you slept, with sleep stages where the source has them.")
        XCTAssertEqual(Words.kindLine(off, offers, .hr), "One reading a minute while you're in bed. From: Your Orion bed's sensors.")
        XCTAssertEqual(Words.kindLine(off, offers, .respRate), "Your bed doesn't report breathing rate.")
        XCTAssertEqual(Words.kindLine(off, [.sleep: [], .hr: []], .sleep), "There is no night to write yet.")
        XCTAssertEqual(Words.kindLine(off, [.hr: []], .hr), "Your bed doesn't report heart rate.")
        XCTAssertEqual(Words.kindLine(off, nil, .hr), "One reading a minute while you're in bed.")              // the server did not say what it has
        XCTAssertEqual(Words.kindLine(off, offers, .steps), "")
        // on and allowed: as when off
        XCTAssertEqual(Words.kindLine(Status(choices: [.hr: "bed"], leave: allowed), offers, .hr), "One reading a minute while you're in bed. From: Your Orion bed's sensors.")
        // on, and Apple Health does not allow it
        XCTAssertEqual(Words.kindLine(Status(choices: [.hr: "bed"], leave: [.hr: .denied]), offers, .hr),
                       "Apple Health doesn't allow this. To allow it, open the Health app, tap your picture, then Apps, then Ember & Tide.")
        XCTAssertEqual(Words.kindLine(Status(choices: [.hr: "bed"], leave: [.hr: .notAsked]), offers, .hr), "Apple Health hasn't been asked yet. Tap Allow below.")
        XCTAssertEqual(Words.kindLine(Status(choices: [.hr: "bed"]), offers, .hr), "Apple Health hasn't been asked yet. Tap Allow below.")
        // on, and its source is gone
        let gone = Status(choices: [.sleep: "oura", .respRate: "bed"], leave: allowed)
        XCTAssertEqual(Words.kindLine(gone, offers, .sleep), "Its source is no longer available. Choose another one.")
        XCTAssertEqual(Words.kindLine(gone, offers, .respRate), "Your bed doesn't report breathing rate. Nothing more is written.")
        XCTAssertTrue(Words.sourceGone(gone, offers, .sleep))
        XCTAssertFalse(Words.sourceGone(gone, nil, .sleep))                                                     // not known is not gone
        XCTAssertNil(Words.chosen(gone, offers, .sleep))
        XCTAssertEqual(Words.chosen(Status(choices: [.sleep: "bed"]), offers, .sleep)?.name, "Orion bed")
        XCTAssertEqual(Words.label(.sleep), "Sleep")
        XCTAssertEqual(HealthWrite.kinds.map(Words.label), ["Sleep", "Heart rate", "Breathing rate"])
    }

    func testTheStatusLineSaysWhatHappenedLast() {
        // nothing on, nothing ever written: nothing to say
        XCTAssertEqual(Words.statusLine(Status(leave: allowed), now: now), "")
        // off, with nights on the list, or only the note that this phone once wrote
        let sum = HealthWrite.Sum(nights: 3, newest: "2026-11-05", source: "orion")
        XCTAssertEqual(Words.statusLine(Status(written: [.sleep: sum, .hr: sum]), now: now),
                       "Writing is off. What was written earlier (sleep and heart rate) is still in Apple Health.")
        XCTAssertEqual(Words.statusLine(Status(wrote: [.respRate]), now: now),
                       "Writing is off. What this phone wrote earlier (breathing rate) may still be in Apple Health.")
        // on, but Apple Health allows none of it
        XCTAssertEqual(Words.statusLine(Status(choices: [.sleep: "orion", .hr: "bed"], leave: [.sleep: .denied]), now: now),
                       "Nothing is written until Apple Health allows it.")
        // on and allowed, no run yet
        let on = Status(choices: [.sleep: "orion", .hr: "bed"], leave: allowed)
        XCTAssertEqual(Words.statusLine(on, now: now), "Your last nights are written the next time you open the app.")

        func line(_ choices: [HealthKind: String] = [.sleep: "orion", .hr: "bed"], written: [HealthKind: HealthWrite.Sum]? = nil, refused: Int = 0,
                  _ edit: (inout HealthWrite.Report) -> Void) -> String {
            Words.statusLine(Status(choices: choices, leave: allowed, written: written ?? [.sleep: sum, .hr: sum], report: report(edit), refused: refused),
                             now: now, offers: offers)
        }
        XCTAssertEqual(line { $0.nights = [.sleep: 2, .hr: 1] }, "Wrote sleep for 2 nights and heart rate for 1 night, 5 min ago.")
        XCTAssertEqual(line { $0.nights = [.sleep: 1, .hr: 1, .respRate: 1] }, "Wrote sleep for 1 night, heart rate for 1 night and breathing rate for 1 night, 5 min ago.")
        XCTAssertEqual(line { r in r.nights = [.sleep: 1]; r.removed = 2 }, "Wrote sleep for 1 night and took back 2 nights the source you chose has nothing for, 5 min ago.")
        XCTAssertEqual(line { $0.removed = 1 }, "Took back 1 night the source you chose has nothing for, 5 min ago.")
        XCTAssertEqual(line { $0.have = [.sleep: 4, .hr: 4] }, "Your nights were already written, 5 min ago.")
        XCTAssertEqual(line { _ in }, "Your nights were already written, 5 min ago.")
        XCTAssertEqual(line { $0.have = [.sleep: 0, .hr: 0] }, "There was no finished night to write yet, 5 min ago.")
        XCTAssertEqual(line { $0.ts = now - 30 }, "Your nights were already written, just now.")
        // the maker has not scored last night yet
        XCTAssertEqual(line { r in r.nights = [.hr: 1]; r.late = [.sleep] },
                       "Wrote heart rate for 1 night, 5 min ago. Orion has nothing for your last night yet. It is written once it arrives.")
        XCTAssertEqual(Words.statusLine(Status(choices: [.sleep: "orion"], leave: allowed, written: [.sleep: sum], report: report { $0.late = [.sleep] }), now: now),
                       "Your nights were already written, 5 min ago. Your sleep source has nothing for your last night yet. It is written once it arrives.")
        // "already written" only when the list has nights: a run that could write nothing says just that
        XCTAssertEqual(line(written: [:]) { $0.have = [.sleep: 3, .hr: 3] }, "Nothing new was written, 5 min ago.")
        XCTAssertEqual(line(written: [:], refused: 3) { $0.have = [.sleep: 3, .hr: 3] },
                       "Nothing new was written, 5 min ago. Apple Health did not accept 3 nights, so they are left out.")
        // the source of everything that is on and allowed is gone: nothing can be written, and the way out is said
        XCTAssertEqual(line([.sleep: "oura"]) { $0.gone = [.sleep] }, "Nothing is written until you choose another source above.")
        XCTAssertEqual(Words.statusLine(Status(choices: [.sleep: "oura", .hr: "bed"], leave: [.sleep: .allowed, .hr: .denied], report: report()), now: now, offers: offers),
                       "Nothing is written until you choose another source above.")
        XCTAssertEqual(Words.statusLine(Status(choices: [.sleep: "orion"], leave: allowed, written: [.sleep: sum], report: report { $0.gone = [.sleep] }), now: now),
                       "Nothing is written until you choose another source above.")                                // the server is away: as the last run found it
        XCTAssertEqual(line([.sleep: "oura", .hr: "bed"]) { $0.gone = [.sleep] }, "Your nights were already written, 5 min ago.")       // heart rate still is
        XCTAssertEqual(line([.hr: "bed"]) { $0.late = [.sleep] }, "Your nights were already written, 5 min ago.")      // sleep is not on
        // a night Apple Health did not accept
        XCTAssertEqual(line(refused: 1) { $0.nights = [.hr: 3] }, "Wrote heart rate for 3 nights, 5 min ago. Apple Health did not accept 1 night, so it is left out.")
        XCTAssertEqual(line(refused: 2) { _ in }, "Your nights were already written, 5 min ago. Apple Health did not accept 2 nights, so they are left out.")
    }

    func testEveryTroubleHasItsOwnTrueSentence() {
        func line(_ trouble: HealthWrite.Trouble, wrote: Bool = false) -> String {
            Words.statusLine(Status(choices: [.sleep: "orion"], leave: allowed, report: report { r in
                r.error = trouble
                if wrote { r.nights = [.sleep: 1] }
            }), now: now)
        }
        XCTAssertEqual(line(.signin), "Sign in again so your nights can be written.")
        XCTAssertEqual(line(.serverOld), "Your Ember & Tide server needs an update before nights can be written.")
        XCTAssertEqual(line(.person), "Your server no longer has this person, so nothing is written.")
        XCTAssertEqual(line(.server), "Your server couldn't be reached, so nothing new was written. It is tried again the next time you open the app.")
        XCTAssertEqual(line(.server, wrote: true),
                       "Wrote sleep for 1 night, 5 min ago. Then your server couldn't be reached, so the rest wasn't written. It is tried again the next time you open the app.")
        XCTAssertEqual(line(.permission), "Apple Health no longer allows this. To allow it again, open the Health app, tap your picture, then Apps, then Ember & Tide.")
        XCTAssertEqual(line(.locked), "Apple Health is locked while your phone is locked, so nothing new was written. It is tried again the next time you open the app.")
        XCTAssertEqual(line(.locked, wrote: true),
                       "Wrote sleep for 1 night, 5 min ago. Then your phone was locked, and Apple Health with it, so the rest wasn't written. It is tried again the next time you open the app.")
        XCTAssertEqual(line(.health), "Apple Health didn't take everything this time. The rest is written the next time you open the app.")
        XCTAssertEqual(line(.health, wrote: true),
                       "Wrote sleep for 1 night, 5 min ago. Apple Health didn't take everything this time. The rest is written the next time you open the app.")
        XCTAssertNil(Words.troubleText(nil))
        // "the next time you open the app" is kept: a run that went wrong is due again after a minute, a good one after two hours
        let ready = Status(choices: [.sleep: "orion"], leave: allowed)
        XCTAssertTrue(Words.due(ready, now: now))                                                               // never ran
        var st = ready
        st.report = report { $0.error = .server }
        XCTAssertTrue(Words.due(st, now: now))
        XCTAssertTrue(Words.due(st, now: now - 290))
        XCTAssertFalse(Words.due(st, now: now - 297))                                                           // not twice in the same breath
        st.report = report()
        XCTAssertFalse(Words.due(st, now: now))
        XCTAssertFalse(Words.due(st, now: now + 6000))
        XCTAssertTrue(Words.due(st, now: now + 7200))
        // nothing on, or nothing allowed: never
        XCTAssertFalse(Words.due(Status(leave: allowed), now: now))
        XCTAssertFalse(Words.due(Status(choices: [.sleep: "orion"], leave: [.sleep: .denied]), now: now))
        XCTAssertFalse(Words.due(Status(choices: [.sleep: "orion"]), now: now))
    }

    func testThePartAsksForALookOnlyWhenThePersonCanDoSomething() {
        let fine = Status(choices: [.sleep: "orion", .hr: "bed"], leave: allowed)
        XCTAssertFalse(Words.needsALook(fine, offers))
        XCTAssertEqual(Words.summary(fine, offers), "Sleep and heart rate")
        XCTAssertEqual(Words.summary(Status(leave: allowed), offers), "Off")
        XCTAssertFalse(Words.needsALook(Status(leave: [.sleep: .denied]), offers))                              // off: nothing to look at
        // a kind that is on and not allowed, or whose source is gone
        let denied = Status(choices: [.sleep: "orion", .hr: "bed"], leave: [.sleep: .allowed, .hr: .denied])
        XCTAssertTrue(Words.needsALook(denied, offers))
        XCTAssertEqual(Words.summary(denied, offers), "Needs a look")
        XCTAssertTrue(Words.needsALook(Status(choices: [.sleep: "oura"], leave: allowed), offers))
        XCTAssertFalse(Words.needsALook(Status(choices: [.sleep: "oura"], leave: allowed), nil))
        // trouble the person can end; not the kind that passes by itself
        let troubles: [(HealthWrite.Trouble, Bool)] = [(.signin, true), (.serverOld, true), (.permission, true), (.server, false), (.health, false), (.locked, false), (.person, false)]
        for (trouble, look) in troubles {
            var st = fine
            st.report = report { $0.error = trouble }
            XCTAssertEqual(Words.needsALook(st, offers), look, trouble.rawValue)
        }
        XCTAssertEqual(Status(choices: [.sleep: "orion", .hr: "bed", .steps: "x"], leave: [.sleep: .allowed, .hr: .notAsked]).on, [.sleep, .hr])
        XCTAssertEqual(denied.waiting, [.hr])
        XCTAssertEqual(denied.toAsk, [])                                                                        // said no: Apple's sheet is not shown again
        XCTAssertEqual(Status(choices: [.sleep: "orion", .hr: "bed"], leave: [.sleep: .allowed]).toAsk, [.hr])
        XCTAssertTrue(denied.ready)
        XCTAssertFalse(Status(choices: [.hr: "bed"], leave: [.sleep: .allowed, .hr: .denied]).ready)
    }

    func testWhileTheServerDidNotSayWhatCanBeWrittenNoSwitchCanBeMoved() {
        // the page says "these can't be changed right now": the switches must not move then, on or off
        XCTAssertFalse(Words.canSwitch(nil, .sleep, on: true, unreached: true))
        XCTAssertFalse(Words.canSwitch(nil, .sleep, on: false, unreached: true))
        XCTAssertFalse(Words.canSwitch(offers, .sleep, on: true, unreached: true))
        // reached: a kind with a source can be turned on, one that is on can always be turned off, one with no source stays off
        XCTAssertTrue(Words.canSwitch(offers, .sleep, on: false, unreached: false))
        XCTAssertTrue(Words.canSwitch(offers, .respRate, on: true, unreached: false))
        XCTAssertFalse(Words.canSwitch(offers, .respRate, on: false, unreached: false))
        XCTAssertTrue(Words.canSwitch(nil, .sleep, on: true, unreached: false))                                 // still loading: off works
        XCTAssertEqual(Words.offersUnreached, "Your server couldn't be reached, so these can't be changed right now.")
        // the kinds that are on and may not be written, in words that are true however that came about
        XCTAssertEqual(Words.notAllowed([.sleep, .respRate]), "Not allowed right now: sleep, breathing rate")
    }

    func testWithAnOlderServerThePageSaysSoOnce() {
        var st = Status(choices: [.sleep: "orion"], leave: allowed)
        st.report = report { $0.error = .serverOld }
        XCTAssertEqual(Words.statusLine(st, now: now, offers: offers), Words.serverOld)
        // the page already says it where the switches would be: the status line under it would be the same sentence again
        XCTAssertEqual(Words.statusUnderNote(Words.statusLine(st, now: now, offers: offers), old: true), "")
        XCTAssertEqual(Words.statusUnderNote(Words.statusLine(st, now: now, offers: offers), old: false), Words.serverOld)
        // a line that says something else stays
        st.report = report { $0.nights = [.sleep: 3] }
        XCTAssertEqual(Words.statusUnderNote(Words.statusLine(st, now: now, offers: offers), old: true), "Wrote sleep for 3 nights, 5 min ago.")
        XCTAssertEqual(Words.statusUnderNote("", old: true), "")
    }

    func testWhatThisPhoneWroteForAnotherAccountIsSaidPlainlyAndHasToBeRemovedFirst() {
        let st = Status(leave: allowed, wrote: [.sleep, .hr], others: [.hr, .sleep])
        XCTAssertEqual(st.others, [.sleep, .hr])
        XCTAssertEqual(Words.othersLine(st), "This phone wrote sleep and heart rate for another account into Apple Health. Remove them first, so two people's nights don't mix.")
        XCTAssertEqual(Words.othersLine(Status(leave: allowed, others: [.respRate])),
                       "This phone wrote breathing rate for another account into Apple Health. Remove it first, so two people's nights don't mix.")
        // nobody else's: nothing to say
        XCTAssertEqual(Words.othersLine(Status(leave: allowed, wrote: [.hr])), "")
        XCTAssertFalse(Words.needsALook(Status(leave: allowed, wrote: [.hr]), offers))
        // it asks for the person's eye, and Remove is there
        XCTAssertEqual(Words.summary(st, offers), "Needs a look")
        XCTAssertTrue(Words.needsALook(st, offers))
        XCTAssertTrue(Words.needsALook(st, nil))
        XCTAssertTrue(Words.mayHaveWritten(Status(others: [.hr])))
        // a kind Apple Health no longer lets the app change cannot be removed: the line says which, and what to do
        let locked = Status(leave: [.sleep: .allowed, .hr: .denied], wrote: [.sleep, .hr], others: [.sleep, .hr])
        XCTAssertEqual(Words.othersLocked(locked), [.hr])
        XCTAssertEqual(Words.othersLocked(st), [])
        XCTAssertEqual(Words.othersLine(locked), "This phone wrote sleep and heart rate for another account into Apple Health. Remove them first, so two people's nights don't mix. "
            + "Apple Health doesn't let Ember & Tide change heart rate right now: to allow it, open the Health app, tap your picture, then Apps, then Ember & Tide, then remove.")
        // after Remove: all gone reads as ever; what is left is named once more, without "Writing is off" (it never was on for them)
        XCTAssertEqual(Words.removedText(.init(leftover: .init(left: [], unchecked: []), failed: [])), "Removed. Writing is off.")
        XCTAssertEqual(Words.removedText(.init(leftover: .init(left: [.hr], unchecked: []), failed: [], others: [.hr])), "Ember & Tide could not remove heart rate.")
    }

    func testWhatWasWrittenAndWhatRemoveSays() {
        let st = Status(written: [.sleep: .init(nights: 7, newest: "2026-12-28", source: "orion"), .hr: .init(nights: 1, newest: "2026-12-27", source: "bed")])
        XCTAssertEqual(Words.writtenLine(st, locale: Locale(identifier: "en_US")), "Written to Apple Health: sleep for 7 nights up to Mon, Dec 28 · heart rate for 1 night up to Sun, Dec 27")
        XCTAssertEqual(Words.writtenLine(Status()), "")
        // Remove is offered whenever something of this app's may be in Apple Health
        XCTAssertFalse(Words.mayHaveWritten(Status()))
        XCTAssertFalse(Words.mayHaveWritten(Status(leave: [.sleep: .denied, .hr: .notAsked])))
        XCTAssertTrue(Words.mayHaveWritten(Status(choices: [.hr: "bed"])))
        XCTAssertTrue(Words.mayHaveWritten(st))
        XCTAssertTrue(Words.mayHaveWritten(Status(wrote: [.hr])))
        XCTAssertTrue(Words.mayHaveWritten(Status(leave: [.hr: .allowed])))                                     // an install that lost its list
        // and its answer never claims more than was done
        func removed(left: [HealthKind] = [], unchecked: [HealthKind] = [], failed: [HealthKind] = []) -> String {
            Words.removedText(.init(leftover: .init(left: left, unchecked: unchecked), failed: failed))
        }
        XCTAssertEqual(removed(), "Removed. Writing is off.")
        XCTAssertEqual(removed(left: [.hr]), "Writing is off. Apple Health doesn't let Ember & Tide change heart rate, so that part is still there. "
            + "To allow it again, open the Health app, tap your picture, then Apps, then Ember & Tide, then remove once more. Or delete it in the Health app itself.")
        // the list still has that kind: the status line next to it already says "Writing is off" and what is still there
        XCTAssertEqual(Words.removedText(.init(leftover: .init(left: [.hr], unchecked: []), failed: []), listed: true),
                       "Apple Health doesn't let Ember & Tide change heart rate. "
                       + "To allow it again, open the Health app, tap your picture, then Apps, then Ember & Tide, then remove once more. Or delete it in the Health app itself.")
        XCTAssertEqual(removed(unchecked: [.hr, .respRate]),
                       "Removed. Writing is off. Ember & Tide may not write heart rate and breathing rate to Apple Health, so it did not look for those.")
        XCTAssertEqual(removed(unchecked: [.respRate]), "Removed. Writing is off. Ember & Tide may not write breathing rate to Apple Health, so it did not look for that.")
        XCTAssertEqual(removed(unchecked: [.sleep, .hr, .respRate]),
                       "Writing is off. Ember & Tide may not write to Apple Health, so it could not look for anything to remove. If it wrote there before, delete it in the Health app itself.")
        XCTAssertEqual(removed(left: [.sleep], unchecked: [.hr], failed: [.respRate]),
                       "Writing is off. Apple Health didn't let Ember & Tide remove breathing rate just now, so that part may still be there. Tap Remove again in a moment.")
        // after a switch was turned on and Apple's sheet closed
        XCTAssertNil(Words.afterSwitchOn(Status(choices: [.hr: "bed"], leave: allowed), .hr))
        XCTAssertEqual(Words.afterSwitchOn(Status(choices: [.hr: "bed"], leave: [.hr: .denied]), .hr),
                       "Apple Health didn't allow it, so nothing is written. To allow it, open the Health app, tap your picture, then Apps, then Ember & Tide.")
        XCTAssertEqual(Words.afterSwitchOn(Status(choices: [.hr: "bed"]), .hr), "Apple Health hasn't allowed it yet, so nothing is written. Tap Allow below.")
        XCTAssertNil(Words.afterSwitchOn(Status(leave: [.hr: .denied]), .hr))                                   // the switch did not go on
    }
}
