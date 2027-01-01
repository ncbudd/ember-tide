import Network
import XCTest

/// "Write to Apple Health" on the "Watch or ring" page: the person's nights from the server, written into the
/// simulator's own Apple Health. The tests do not believe what the page says: a button that only a test build in the
/// simulator has (`-et-health-audit`, HealthAudit.swift) reads Apple Health back and hands every sample to the test,
/// which compares it with the server's nights number by number.
///
/// The server is the one with two weeks of nights behind it (the Sleep tests' server), and this phone is "Right" (p2)
/// there: every one of Right's nights has a ring with sleep stages, the bed's estimate, the bed's plain times, and the
/// bed's heart and breathing rate. The app reaches it through a relay, so a test can make the server look old, away
/// or late, and nothing the app sends changes that server.
final class HealthWriteTests: XCTestCase {
    private var relay: WriteRelay?
    private var nights: [String: [String: Any]] = [:]

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        Bed.keepTonightAtNight()
    }

    override func tearDown() {
        relay?.stop()
        relay = nil
        super.tearDown()
    }

    // MARK: Writing

    func testNightsAreWrittenAsTheServerHasThemAndOnlyOnce() throws {
        let n = try count("sleep", "demo_ring")
        XCTAssertGreaterThan(n, 3, "the server has nights for Right")
        XCTAssertEqual(try count("hr", "bed"), n)
        let app = try open()
        // before anything is switched on: off, and nothing said that is not so
        fold(app, "health.write", open: false)
        XCTAssertTrue(app.buttons["fold-health.write"].label.contains("Off"), app.buttons["fold-health.write"].label)
        fold(app, "health.write", open: true)
        saysSwitch(app, "sleep", "Write to Apple Health: Sleep. When you slept, with sleep stages where the source has them.")
        saysSwitch(app, "hr", "Write to Apple Health: Heart rate. One reading a minute while you're in bed. From: Your bed's sensors (simulated).")
        XCTAssertEqual(app.switches["health-write-sleep"].value as? String, "0")
        XCTAssertEqual(app.switches["health-write-resp_rate"].value as? String, "0")
        XCTAssertFalse(el(app, "health-write-status").exists)
        XCTAssertFalse(app.buttons["health-write-again"].exists)
        shot("hw-01-off", app)

        switchOn(app, "sleep", shot: "hw-02-apples-sheet")
        says(app, "health-write-status", wrote([("sleep", n)]))
        says(app, "health-write-written", "Written to Apple Health: sleep for \(n) nights up to \(try newest())")
        XCTAssertEqual(el(app, "health-write-from-sleep").value as? String, "Simulated Ring's sleep stages")
        shot("hw-03-sleep-on", app)
        switchOn(app, "hr")
        says(app, "health-write-status", wrote([("heart rate", n)]))
        switchOn(app, "resp_rate")
        says(app, "health-write-status", wrote([("breathing rate", n)]))
        says(app, "health-write-written", "Written to Apple Health: sleep for \(n) nights up to \(try newest()) · heart rate for \(n) nights up to \(try newest())"
             + " · breathing rate for \(n) nights up to \(try newest())")
        shot("hw-04-all-on", app)
        fold(app, "health.write", open: false)
        XCTAssertTrue(app.buttons["fold-health.write"].label.contains("Sleep, heart rate and breathing rate"), app.buttons["fold-health.write"].label)
        fold(app, "health.write", open: true)

        // what is in Apple Health now is what the server has: every stage, every reading, once
        let all = ["sleep": "demo_ring", "hr": "bed", "resp_rate": "bed"]
        let want = try expected(all)
        let first = try audit(app)
        XCTAssertEqual(first.leave, ["sleep": "allowed", "hr": "allowed", "resp_rate": "allowed"])
        try same(first.written, want)
        XCTAssertTrue(first.written.contains { $0.kind == "sleep" && $0.value == 0 }, "the time in bed")
        XCTAssertEqual(Set(first.written.filter { $0.kind == "sleep" }.map(\.value)), [0, 2, 3, 4, 5], "in bed, awake, core, deep, REM")
        XCTAssertEqual(Set(first.written.map(\.zone)), ["America/New_York"])
        XCTAssertEqual(Set(first.written.filter { $0.kind == "sleep" }.map(\.device)), ["Simulated Ring"])
        XCTAssertEqual(Set(first.written.filter { $0.kind == "hr" }.map(\.device)), ["Simulated bed"])

        // "Write again": the same samples, none added, each stamped newer
        writeAgain(app, nights: n)
        says(app, "health-write-status", wrote([("sleep", n), ("heart rate", n), ("breathing rate", n)]), timeout: 180)
        let second = try audit(app)
        try same(second.written, want)
        let before = Dictionary(uniqueKeysWithValues: first.written.map { ($0.id, $0.version) })
        for row in second.written { XCTAssertGreaterThan(row.version, try XCTUnwrap(before[row.id], row.id), row.id) }
        shot("hw-05-again", app)

        // the app is closed and opened: nothing is written a second time, and the page still knows
        app.terminate()
        relay?.forget()
        let again = reopen()
        fold(again, "health.write", open: true)
        says(again, "health-write-status", wrote([("sleep", n), ("heart rate", n), ("breathing rate", n)]))
        XCTAssertEqual(again.switches["health-write-hr"].value as? String, "1")
        XCTAssertEqual(relay?.asked("/health-export/night").count, 0, "no night was asked for again")
        try same(try audit(again).written, want)
    }

    /// How Apple Health itself treats a sample that is saved again under the same id, which the app relies on as a
    /// second guard against duplicates (the first is deleting before saving), and what "Write again" does after a
    /// person deleted readings in the Health app.
    func testAppleHealthKeepsOneSampleForEachId() throws {
        let n = try count("hr", "bed")
        let want = try expected(["hr": "bed"])
        var app = try open()
        fold(app, "health.write", open: true)
        switchOn(app, "hr")
        says(app, "health-write-status", wrote([("heart rate", n)]))
        let first = try audit(app).written.filter { $0.kind == "hr" }
        try same(first, want)

        // saved once more under the same ids with the next version, nothing deleted first: replaced, not doubled
        app.terminate()
        app = reopen(["-et-health-probe", "resave"])
        let resaved = try audit(app)
        XCTAssertTrue(resaved.notes.contains("resave hr: \(want.count)"), "\(resaved.notes)")
        let newer = resaved.written.filter { $0.kind == "hr" }
        try same(newer, want)
        let was = Dictionary(uniqueKeysWithValues: first.map { ($0.id, $0.version) })
        for row in newer { XCTAssertEqual(row.version, try XCTUnwrap(was[row.id]) + 1, row.id) }

        // and with an older version: Apple Health keeps what it has
        app.terminate()
        app = reopen(["-et-health-probe", "older"])
        let older = try audit(app)
        XCTAssertTrue(older.notes.contains("older hr: \(want.count)"), "\(older.notes)")
        XCTAssertEqual(older.written.filter { $0.kind == "hr" }, newer)

        // half of the readings deleted behind the app's back, as a person can in the Health app
        app.terminate()
        app = reopen(["-et-health-probe", "half"])
        let half = try audit(app)
        XCTAssertTrue(half.notes.contains("half hr: \(want.count / 2) of \(want.count)"), "\(half.notes)")
        XCTAssertEqual(half.written.filter { $0.kind == "hr" }.count, want.count - want.count / 2)
        fold(app, "health.write", open: true)
        writeAgain(app, nights: n)
        says(app, "health-write-status", wrote([("heart rate", n)]), timeout: 180)
        try same(try audit(app).written.filter { $0.kind == "hr" }, want)
    }

    func testAnotherSourceReplacesTheNights() throws {
        let n = try count("sleep", "demo_ring")
        let app = try open()
        fold(app, "health.write", open: true)
        switchOn(app, "sleep")
        says(app, "health-write-status", wrote([("sleep", n)]))
        try same(try audit(app).written.filter { $0.kind == "sleep" }, try expected(["sleep": "demo_ring"]))

        // the bed's own times instead: one sleep for each night, no stages, and nothing left of the ring's
        choose(app, "sleep", "Your bed: when you slept, without stages")
        says(app, "health-write-status", wrote([("sleep", try count("sleep", "bed"))]), timeout: 120)
        let plain = try audit(app).written.filter { $0.kind == "sleep" }
        try same(plain, try expected(["sleep": "bed"]))
        XCTAssertEqual(Set(plain.map(\.value)), [0, 1], "in bed and asleep, no stage")
        XCTAssertEqual(plain.filter { $0.value == 1 }.count, n, "one sleep a night")
        XCTAssertEqual(Set(plain.map(\.device)), ["Simulated bed"])
        shot("hw-10-plain-sleep", app)

        // and back
        choose(app, "sleep", "Simulated Ring's sleep stages")
        says(app, "health-write-status", wrote([("sleep", n)]), timeout: 120)
        try same(try audit(app).written.filter { $0.kind == "sleep" }, try expected(["sleep": "demo_ring"]))

        // the newest night is marked as a night away on the server: what was written of it is taken back, the
        // other nights stay as they are
        let last = try XCTUnwrap(try over().first?["date"] as? String)
        let without = try listing { night in
            if night["date"] as? String == last { night["revs"] = [String: Any]() }
        }
        relay?.rule = { what, _ in what.contains("/health-export?days=") ? (200, without) : nil }
        switchOn(app, "hr")
        says(app, "health-write-status", "Wrote heart rate for \(n - 1) nights and took back 1 night the source you chose has nothing for, just now.", timeout: 120)
        let taken = try audit(app).written
        try same(taken, try expected(["sleep": "demo_ring", "hr": "bed"]).filter { $0.night != last })
        shot("hw-11-taken-back", app)

        // it is a night again: written again
        relay?.rule = { _, _ in nil }
        writeAgain(app, nights: n)
        says(app, "health-write-status", wrote([("sleep", n), ("heart rate", n)]), timeout: 180)
        try same(try audit(app).written, try expected(["sleep": "demo_ring", "hr": "bed"]))
    }

    // MARK: Removing

    /// Remove takes out what the writer saved and nothing else. No second app can be installed in the simulator, so
    /// "something else" here is samples from this app that do not carry the writer's mark, lying in the middle of a
    /// written night.
    func testRemoveTakesOutOnlyWhatTheAppWrote() throws {
        let n = try count("sleep", "demo_ring")
        let night = try self.night(try XCTUnwrap(try over().first?["date"] as? String))
        let points = try XCTUnwrap(((night["hr"] as? [String: Any])?["bed"] as? [String: Any])?["points"] as? [[Double]])
        // (a moment of its own each time: what a try before this one left behind in Apple Health stays there)
        let at = try XCTUnwrap(points.first?.first).rounded() + Double(Int.random(in: 1...59))
        // taken out 50 at a time here, 2000 in the real app: that is more than these nights have
        let batch = 50
        let app = try open(["-et-health-probe", "unmarked", "-et-health-probe-at", "\(Int(at))", "-et-health-batch", "\(batch)"])
        fold(app, "health.write", open: true)
        for kind in ["sleep", "hr", "resp_rate"] { switchOn(app, kind) }
        says(app, "health-write-status", wrote([("breathing rate", n)]))
        let all = ["sleep": "demo_ring", "hr": "bed", "resp_rate": "bed"]
        let want = try expected(all)

        let with = try audit(app)
        XCTAssertTrue(with.notes.contains("unmarked: 3"), "\(with.notes)")
        let strangers = with.plain.filter { $0.start == at }
        XCTAssertEqual(strangers.map(\.kind).sorted(), ["hr", "resp_rate", "sleep"])
        try same(with.written, want)
        XCTAssertGreaterThan(with.written.filter { $0.kind == "hr" }.count, n * batch, "even one night is more than is taken out at a time")

        // writing a night again deletes the writer's samples in its span first: the others in it stay
        writeAgain(app, nights: n)
        says(app, "health-write-status", wrote([("sleep", n), ("heart rate", n), ("breathing rate", n)]), timeout: 180)
        let after = try audit(app)
        try same(after.written, want)
        XCTAssertEqual(after.plain.filter { $0.start == at }, strangers)

        remove(app, shot: "hw-20-remove-asks")
        says(app, "health-write-note", "Removed. Writing is off.")
        for kind in ["sleep", "hr", "resp_rate"] { XCTAssertEqual(app.switches["health-write-\(kind)"].value as? String, "0", kind) }
        XCTAssertFalse(el(app, "health-write-status").exists)
        XCTAssertFalse(el(app, "health-write-written").exists)
        XCTAssertFalse(app.buttons["health-write-again"].exists)
        shot("hw-21-removed", app)
        let gone = try audit(app)
        XCTAssertEqual(gone.written.count, 0, "nothing of the writer's is left")
        XCTAssertEqual(gone.plain.filter { $0.start == at }, strangers, "and nothing else was touched")

        // nothing is written again afterwards, not even when the app comes back to the front
        relay?.forget()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["fold-health.write"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 6)
        XCTAssertEqual(relay?.asked("/health-export/night").count, 0)
        XCTAssertEqual(try audit(app).written.count, 0)
    }

    /// The choices and the list belong to one person. When the phone becomes another person's, what it wrote is
    /// someone else's: nothing of the new person's is written next to it, nothing is deleted on its own, and the
    /// page offers Remove in place of the switches. After that the new person starts from nothing.
    func testAnotherPersonStartsFromNothing() throws {
        let n = try count("hr", "bed")
        let app = try open()
        fold(app, "health.write", open: true)
        switchOn(app, "hr")
        says(app, "health-write-status", wrote([("heart rate", n)]))
        let mine = try audit(app).written.filter { $0.kind == "hr" }
        try same(mine, try expected(["hr": "bed"]))

        // this phone is Left's now
        relay?.forget()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10))
        reveal(app, "settings-you", up: true)
        app.buttons["settings-you"].tap()
        reveal(app, "set-phone-owner")
        app.buttons["set-phone-owner"].firstMatch.tap()
        let left = app.buttons["Left"].firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 10), "Left in the menu")
        settle(left)
        left.tap()
        menuClosed(left, page: app.buttons["set-phone-owner"].firstMatch)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10))
        page(app)
        fold(app, "health.write", open: true)
        says(app, "health-write-others", "This phone wrote heart rate for another account into Apple Health. Remove it first, so two people's nights don't mix.")
        XCTAssertFalse(app.switches["health-write-hr"].exists, "no switches next to someone else's nights")
        XCTAssertFalse(el(app, "health-write-status").exists)
        XCTAssertFalse(app.buttons["health-write-again"].exists)
        XCTAssertFalse(app.buttons["health-write-open"].exists, "heart rate may still be written, so Remove can take it out")
        shot("hw-25-another-person", app)
        fold(app, "health.write", open: false)
        XCTAssertTrue(app.buttons["fold-health.write"].label.contains("Needs a look"), app.buttons["fold-health.write"].label)
        fold(app, "health.write", open: true)
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(relay?.asked("/health-export/night").count, 0, "nothing of Left's was asked for")
        XCTAssertEqual(try audit(app).written.filter { $0.kind == "hr" }, mine, "what was written for Right is as it was")

        // Remove takes out what was written for Right ...
        remove(app)
        XCTAssertFalse(el(app, "health-write-others").exists)
        XCTAssertEqual(try audit(app).written.filter { $0.kind == "hr" }.count, 0)
        // ... and then Left turns it on: only Left's nights are in Apple Health
        let theirs = try XCTUnwrap(try Nights.send("GET", "/api/people/p1/health-export?days=30") as? [String: Any])
        let most = try XCTUnwrap(theirs["nights"] as? [[String: Any]]).filter { $0["over"] as? Bool == true && has($0, "hr", "bed") }.count
        XCTAssertGreaterThan(most, 0, "the server has heart rate for Left")
        switchOn(app, "hr")
        let now = try audit(app).written.filter { $0.kind == "hr" }
        let many = Set(now.map(\.night)).count
        XCTAssertTrue(many > 0 && many <= most, "\(many) of \(most) nights")
        XCTAssertTrue(now.allSatisfy { $0.id.hasPrefix("et:p1:") }, "only Left's nights")
        XCTAssertEqual(Set(now.map(\.id)).count, now.count)
        says(app, "health-write-status", wrote([("heart rate", many)]))
        shot("hw-26-the-next-person", app)
        // the simulator's Apple Health is every test's: Left's nights go out again
        remove(app)
        XCTAssertEqual(try audit(app).written.filter { $0.kind == "hr" }.count, 0)
    }

    // MARK: The other direction

    /// What the app wrote is never read back as if a watch had measured it; a debug build's made-up test data, saved
    /// by this same app, is.
    func testTheReaderPassesOverWhatTheAppWrote() throws {
        let n = try count("sleep", "demo_ring")
        var app = try open(["-et-health-probe", "wipe"])
        fold(app, "health.write", open: true)
        for kind in ["sleep", "hr", "resp_rate"] { switchOn(app, kind) }
        says(app, "health-write-status", wrote([("breathing rate", n)]))
        // (the first look also takes out what other tests left in the simulator from this app without the writer's mark)
        let written = try audit(app)
        try same(written.written, try expected(["sleep": "demo_ring", "hr": "bed", "resp_rate": "bed"]))
        XCTAssertEqual(written.plain.count, 0)
        XCTAssertEqual(written.rows.filter { $0.source == written.own && $0.test }.count, 0)

        // Apple Health is connected for reading, with last week's nights in it
        relay?.forget()
        reveal(app, "health-connect", up: true)
        app.buttons["health-connect"].tap()
        allowIfAsked(app, until: { app.buttons["health-sync"].exists })
        waitFor(app.buttons["health-sync"], "exists == true AND isEnabled == true", timeout: 120)
        Thread.sleep(forTimeInterval: 8)                 // Apple Health's own wake-ups after the writes
        waitFor(app.buttons["health-sync"], "isEnabled == true", timeout: 60)
        XCTAssertEqual(relay?.posts("/stages").count, 0, "no sleep of its own was sent to the server")
        let kinds = Set((relay?.posts("/wearable") ?? []).compactMap { $0["metric"] as? String })
        XCTAssertFalse(kinds.contains("hr"), "\(kinds)")
        XCTAssertFalse(kinds.contains("resp_rate"), "\(kinds)")
        shot("hw-30-read-side", app)

        // one made-up reading with the test's mark, from this same app, an hour ago: that one is read
        let at = (Date().timeIntervalSince1970 - 3600).rounded()
        app.terminate()
        relay?.forget()
        app = reopen(["-et-health-probe", "testdata", "-et-health-probe-at", "\(Int(at))"])
        XCTAssertTrue(try audit(app).notes.contains("testdata: 1"))
        reveal(app, "health-sync", up: true)
        for _ in 0..<40 where (relay?.posts("/wearable") ?? []).isEmpty {
            if app.buttons["health-sync"].isEnabled { app.buttons["health-sync"].tap() }
            Thread.sleep(forTimeInterval: 2)
        }
        waitFor(app.buttons["health-sync"], "isEnabled == true", timeout: 60)
        let sent = (relay?.posts("/wearable") ?? []).filter { $0["metric"] as? String == "hr" }
        XCTAssertEqual(sent.flatMap { $0["points"] as? [[Double]] ?? [] }, [[at, 61]], "that reading, once, and none of the written ones")
        XCTAssertEqual(relay?.posts("/stages").count, 0)
    }

    // MARK: When something is in the way

    func testTheServerIsOldAwayOrLate() throws {
        let n = try count("sleep", "demo_ring")
        let dates = try over().compactMap { $0["date"] as? String }
        let last = try XCTUnwrap(dates.first)
        // a server from before it could do this: it does not know the route
        let r = try WriteRelay(to: Nights.address)
        r.rule = { what, _ in what.contains("/health-export") ? (404, #"{"detail":"Not Found"}"#) : nil }
        let app = try open(relay: r)
        fold(app, "health.write", open: true)
        says(app, "health-write-old", "Your Ember & Tide server needs an update before nights can be written.")
        XCTAssertFalse(app.switches["health-write-sleep"].exists)
        shot("hw-40-old-server", app)

        // away from home: the server does not answer
        r.rule = { what, _ in what.contains("/health-export") ? (0, "") : nil }
        again(app)
        says(app, "health-write-unreached", "Your server couldn't be reached, so these can't be changed right now.", timeout: 60)
        XCTAssertFalse(app.switches["health-write-sleep"].isEnabled)
        XCTAssertFalse(el(app, "health-write-old").exists)
        shot("hw-41-away", app)

        // the ring's maker has not scored last night yet: the other nights are written, and the page says what is missing
        let late = try listing { night in
            guard night["date"] as? String == last, var revs = night["revs"] as? [String: Any], var sleep = revs["sleep"] as? [String: Any] else { return }
            sleep["demo_ring"] = nil
            revs["sleep"] = sleep
            night["revs"] = revs
        }
        r.rule = { what, _ in what.contains("/health-export?days=") ? (200, late) : nil }
        again(app)
        switchOn(app, "sleep")
        says(app, "health-write-status", "Wrote sleep for \(n - 1) nights, just now. Simulated Ring has nothing for your last night yet. It is written once it arrives.")
        shot("hw-42-late", app)

        // it has arrived, but in the middle of the next run the server goes away
        r.rule = { what, _ in what.contains("/health-export/night") && !what.hasSuffix(last) ? (0, "") : nil }
        switchOn(app, "hr")
        says(app, "health-write-status", "Wrote sleep for 1 night and heart rate for 1 night, just now. Then your server couldn't be reached, so the rest wasn't written."
             + " It is tried again the next time you open the app.", timeout: 120)
        shot("hw-43-cut-off", app)

        // the app is opened the next time, and the server is back
        r.rule = { _, _ in nil }
        Thread.sleep(forTimeInterval: 6)
        XCUIDevice.shared.press(.home)
        app.activate()
        says(app, "health-write-status", wrote([("heart rate", n - 1)]), timeout: 180)
        try same(try audit(app).written, try expected(["sleep": "demo_ring", "hr": "bed"]))
    }

    func testAppleHealthIsLockedWithThePhone() throws {
        let app = try open(["-et-health-write", "locked"], audit: false)
        fold(app, "health.write", open: true)
        switchOn(app, "hr")
        says(app, "health-write-status", "Apple Health is locked while your phone is locked, so nothing new was written. It is tried again the next time you open the app.")
        XCTAssertFalse(el(app, "health-write-written").exists)
        shot("hw-50-locked", app)
    }

    func testAppleHealthTakesNothing() throws {
        let app = try open(["-et-health-write", "failing"], audit: false)
        fold(app, "health.write", open: true)
        switchOn(app, "hr")
        says(app, "health-write-status", "Apple Health didn't take everything this time. The rest is written the next time you open the app.")
        XCTAssertFalse(el(app, "health-write-written").exists)
        XCTAssertEqual(relay?.asked("/health-export/night").count, 2, "two nights that fail end the run")
        shot("hw-51-failing", app)
    }

    func testAppleHealthDoesNotAcceptTheNights() throws {
        let n = try count("hr", "bed")
        let app = try open(["-et-health-write", "refusing"], audit: false)
        fold(app, "health.write", open: true)
        switchOn(app, "hr")
        says(app, "health-write-status", "Nothing new was written, just now. Apple Health did not accept \(n) nights, so they are left out.", timeout: 120)
        XCTAssertFalse(el(app, "health-write-written").exists)
        shot("hw-52-refusing", app)
        // the same nights are not tried again when the app is opened the next time
        relay?.forget()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["fold-health.write"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 6)
        XCTAssertEqual(relay?.asked("/health-export/night").count, 0)
    }

    func testNotAllowedInTheHealthApp() throws {
        let app = try open(["-et-health-write", "denied"], audit: false)
        fold(app, "health.write", open: true)
        switchOn(app, "hr")
        saysSwitch(app, "hr", "Write to Apple Health: Heart rate. Apple Health doesn't allow this. To allow it, open the Health app, tap your picture, then Apps, then Ember & Tide.")
        says(app, "health-write-waiting", "Not allowed right now: heart rate")
        says(app, "health-write-status", "Nothing is written until Apple Health allows it.")
        XCTAssertFalse(el(app, "health-write-note").exists, "it is said once, under the switch")
        XCTAssertFalse(app.buttons["health-write-allow"].exists, "Apple's sheet is not shown again for what was refused")
        XCTAssertTrue(app.buttons["health-write-open"].exists)
        XCTAssertFalse(app.buttons["health-write-again"].isEnabled)
        XCTAssertEqual(relay?.asked("/health-export/night").count, 0)
        shot("hw-53-denied", app)
        // the section says so when it is closed, and the row on the Settings tab says what the app does with Apple Health
        fold(app, "health.write", open: false)
        XCTAssertTrue(app.buttons["fold-health.write"].label.contains("Needs a look"), app.buttons["fold-health.write"].label)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10))
        reveal(app, "settings-watch")
        XCTAssertTrue(app.buttons["settings-watch"].label.contains("Writes your nights"), app.buttons["settings-watch"].label)
    }

    /// Apple's own sheet, and "Don't Allow" on it. Runs last: it takes the permission away for the whole simulator.
    func testYourNoOnApplesSheetIsRespected() throws {
        XCUIApplication().resetAuthorizationStatus(for: .health)
        addTeardownBlock { XCUIApplication().resetAuthorizationStatus(for: .health) }
        let app = try open()
        fold(app, "health.write", open: true)
        reveal(app, "health-write-sleep")
        let s = app.switches["health-write-sleep"]
        waitFor(s, "isEnabled == true", timeout: 40)
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Turn On All'")).firstMatch
        guard all.waitForExistence(timeout: 45) else {
            throw XCTSkip("The simulator kept the permission after it was reset, so Apple's sheet did not open again.")
        }
        shot("hw-60-apples-sheet", app)
        let no = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")).firstMatch
        XCTAssertTrue(no.waitForExistence(timeout: 10), "Don't Allow")
        no.tap()
        // Apple says once more where this can be changed later, and waits for an OK
        let ok = app.descendants(matching: .button).matching(NSPredicate(format: "label == 'OK'")).firstMatch
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["OK"].firstMatch
        for _ in 0..<20 where !(s.exists && s.isEnabled) {
            if ok.exists {
                shot("hw-60-apples-later", app)
                ok.tap()
            } else if board.exists {
                board.tap()
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        waitFor(s, "isEnabled == true", timeout: 60)
        XCTAssertEqual(s.value as? String, "1", "the switch stays on; Apple Health is what says no")
        saysSwitch(app, "sleep", "Write to Apple Health: Sleep. Apple Health doesn't allow this. To allow it, open the Health app, tap your picture, then Apps, then Ember & Tide.")
        says(app, "health-write-status", "Nothing is written until Apple Health allows it.")
        says(app, "health-write-waiting", "Not allowed right now: sleep")
        XCTAssertFalse(app.buttons["health-write-allow"].exists)
        XCTAssertTrue(app.buttons["health-write-open"].exists)
        shot("hw-61-said-no", app)
        let seen = try audit(app)
        XCTAssertEqual(seen.leave["sleep"], "denied")
        XCTAssertEqual(relay?.asked("/health-export/night").count, 0, "nothing was asked for, nothing written")

        // a second kind: Apple's sheet opens for it alone, and this time the answer is yes
        let n = try count("hr", "bed")
        switchOn(app, "hr")
        says(app, "health-write-status", wrote([("heart rate", n)]))
        says(app, "health-write-waiting", "Not allowed right now: sleep")
        let both = try audit(app)
        XCTAssertEqual(both.leave["hr"], "allowed")
        try same(both.written.filter { $0.kind == "hr" }, try expected(["hr": "bed"]))
        XCTAssertEqual(both.written.filter { $0.kind == "sleep" }, seen.written.filter { $0.kind == "sleep" })
        shot("hw-62-one-allowed", app)
    }

    /// The way most people get here: Apple Health is connected for reading, and writing comes before or after that.
    /// Apple Health answers "denied" for writing a kind the person was only asked to let the app read, and a sheet
    /// that names only one half of a kind makes it forget the other. So every sheet names both halves, the page does
    /// not take that "denied" for a no, and neither half is lost: a kind written before the sheet for reading came is
    /// still written after it, and a kind read before its switch for writing was turned on is still read.
    func testWritingNextToReading() throws {
        XCUIApplication().resetAuthorizationStatus(for: .health)
        let n = try count("hr", "bed"), nights = try count("sleep", "demo_ring")
        let app = try open()
        record("1 nothing asked", try audit(app))

        // writing first
        fold(app, "health.write", open: true)
        switchOn(app, "hr", shot: "hw-64-writing-first")
        says(app, "health-write-status", wrote([("heart rate", n)]))
        let first = try audit(app)
        record("2 heart rate allowed", first)
        XCTAssertEqual(first.leave["hr"], "allowed")

        // then Apple's sheet for reading, heart rate and sleep among what it lists
        reveal(app, "health-connect", up: true)
        let connect = app.buttons["health-connect"]
        connect.tap()
        allowIfAsked(app, shot: "hw-66-reading-sheet", until: { self.el(app, "health-summary").exists })
        XCTAssertTrue(el(app, "health-summary").waitForExistence(timeout: 120), "connected for reading")
        fold(app, "health.write", open: true)
        let read = try audit(app)
        record("3 after the sheet for reading", read)
        continueAfterFailure = true                      // what Apple Health does is looked at to the end, whatever it is
        XCTAssertEqual(read.leave["hr"], "allowed", "heart rate is still written: \(read.raw)")
        XCTAssertNotEqual(read.leave["sleep"], "denied", "nobody said no to writing sleep: \(read.raw)")
        XCTAssertEqual(read.raw["hr"], "authorized, no sheet, to read: no sheet")
        XCTAssertEqual(read.raw["sleep"]?.hasSuffix("to read: no sheet"), true, "\(read.raw)")
        if read.leave["hr"] != "allowed" {
            // Apple Health took the permission back with its sheet for reading: the page says so, and Allow brings it back
            says(app, "health-write-waiting", "Not allowed right now: heart rate")
            shot("hw-67-after-reading", app)
            reveal(app, "health-write-allow")
            let allow = app.buttons["health-write-allow"]
            allow.tap()
            allowIfAsked(app, until: { !allow.exists })
            waitFor(app.switches["health-write-hr"], "isEnabled == true", timeout: 120)
        }
        let back = try audit(app)
        record("4 heart rate after reading", back)
        XCTAssertEqual(back.leave["hr"], "allowed", "\(back.raw)")
        try same(back.written.filter { $0.kind == "hr" }, try expected(["hr": "bed"]))

        // and a kind whose writing was never asked for, after reading it was allowed: its switch opens Apple's sheet
        switchOn(app, "sleep", shot: "hw-69-writing-after-reading")
        let both = try audit(app)
        record("5 sleep switched on", both)
        XCTAssertEqual(both.leave["sleep"], "allowed", "\(both.raw)")
        XCTAssertEqual(both.raw["sleep"], "authorized, no sheet, to read: no sheet", "sleep is still read")
        XCTAssertEqual(both.raw["hr"], "authorized, no sheet, to read: no sheet")
        XCTAssertEqual(both.raw["resp_rate"]?.hasSuffix("to read: no sheet"), true, "\(both.raw)")
        says(app, "health-write-status", wrote([("sleep", nights)]))
        try same(both.written, try expected(["sleep": "demo_ring", "hr": "bed"]))
        shot("hw-68-reading-and-writing", app)
    }

    /// What Apple Health answered, kept with the run.
    private func record(_ name: String, _ audit: Audit) {
        let text = "leave " + audit.leave.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            + " | Apple Health: " + audit.raw.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        let note = XCTAttachment(string: text)
        note.name = "hw-auth \(name)"
        note.lifetime = .keepAlways
        add(note)
    }

    // MARK: Whose nights

    /// With sign-in on, only the account's own side is written to this phone: the owner looking at the other side is
    /// told so, and has no switches.
    func testOnlyYourOwnSide() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset"]
        app.launch()
        typeServer(app, TestServer.signInAddress)
        let user = app.textFields["username"]
        XCTAssertTrue(user.waitForExistence(timeout: 20))
        user.tap()
        user.typeText(TestServer.username)
        let field = app.secureTextFields["password"]
        field.tap()
        field.typeText(TestServer.password)
        app.buttons["sign-in"].tap()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 25))
        for other in [XCUIApplication(bundleIdentifier: "com.apple.springboard"), app] {
            let later = other.buttons["Not Now"].firstMatch
            if later.waitForExistence(timeout: 4) {
                later.tap()
                _ = later.waitForNonExistence(timeout: 5)
                break
            }
        }
        openTab(app, "Settings")
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 15))
        page(app)
        fold(app, "health.write", open: true)
        XCTAssertTrue(app.switches["health-write-sleep"].waitForExistence(timeout: 20), "the owner's own side has the switches")
        XCTAssertFalse(el(app, "health-write-blocked").exists)
        fold(app, "health.write", open: false)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10))
        reveal(app, "settings-you", up: true)
        app.buttons["settings-you"].tap()
        reveal(app, "set-phone-owner")
        app.buttons["set-phone-owner"].firstMatch.tap()
        let other = app.buttons["Right"].firstMatch              // the account made for the tests is Left's
        XCTAssertTrue(other.waitForExistence(timeout: 10), "the other side in the menu")
        settle(other)
        other.tap()
        menuClosed(other, page: app.buttons["set-phone-owner"].firstMatch)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10))
        page(app)
        XCTAssertTrue(app.buttons["fold-health.write"].label.contains("Not on this phone"), app.buttons["fold-health.write"].label)
        fold(app, "health.write", open: true)
        says(app, "health-write-blocked", "You are looking at the other side of the bed. Only your own nights are written to this phone's Apple Health.")
        XCTAssertFalse(app.switches["health-write-sleep"].exists)
        XCTAssertFalse(app.buttons["health-write-remove"].exists)
        shot("hw-65-other-side", app)
    }

    // MARK: The welcome

    /// "Do you wear a watch or ring to bed?": what a brand is said to give through Apple Health is what the app
    /// really sends on, and "Connect Apple Health" does the same connecting as the button in Settings.
    func testConnectAppleHealthInTheWelcome() throws {
        let people = try XCTUnwrap((try Nights.send("GET", "/api/household") as? [String: Any])?["people"] as? [[String: Any]])
        var before = try XCTUnwrap(people.first { $0["id"] as? String == "p2" }?["settings"] as? [String: Any])
        before["welcomed"] = true
        let asItWas = before
        addTeardownBlock { _ = try? Nights.send("PATCH", "/api/people/p2/settings", asItWas) }
        _ = try Nights.send("PATCH", "/api/people/p2/settings",
                            ["welcomed": false, "setup_steps": ["persona", "you", "bedlayout", "staysover", "style", "times", "autopilot", "notify"]])
        let r = try WriteRelay(to: Nights.address)
        relay = r
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset"]
        app.launch()
        typeServer(app, "127.0.0.1:\(r.port)")
        let who = app.buttons["who-p2"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone")
        if !who.isHittable { app.swipeUp() }
        who.tap()
        XCTAssertTrue(el(app, "welcome-title").waitForExistence(timeout: 30), "the welcome")
        waitFor(el(app, "welcome-title"), "label BEGINSWITH 'Hi'")
        waitFor(app.buttons["welcome-next"], "isEnabled == true")
        app.buttons["welcome-next"].tap()
        says(app, "welcome-title", "Do you wear a watch or ring to bed?")

        inWelcome(app, "wearable-apple").tap()
        says(app, "wearable-how", "Nothing to do in another app: the watch saves to Apple Health. Turn on Sleep tracking in the Watch app (wrist temperature needs Series 8 or later).")
        says(app, "wearable-then", "Then let Ember & Tide read Apple Health:")
        says(app, "wearable-gives", "Usually gives sleep stages, heart rate and breathing rate. Sometimes skin temperature, depending on the model.")
        let connect = inWelcome(app, "wearable-connect")
        XCTAssertEqual(connect.label, "Connect Apple Health")
        shot("hw-90-welcome-connect", app)
        connect.tap()
        allowIfAsked(app, shot: "hw-91-welcome-sheet", until: { connect.exists && connect.label == "Apple Health is connected" })
        waitFor(connect, "label == 'Apple Health is connected'", timeout: 120)
        XCTAssertFalse(connect.isEnabled)
        inWelcome(app, "wearable-connected")
        says(app, "wearable-connected", "What arrives shows in Settings → Watch or ring. You choose there what is shared.")
        shot("hw-92-welcome-connected", app)

        // no brand is said to give heart rate variability, and only the Apple Watch a skin temperature
        inWelcome(app, "wearable-change").tap()
        inWelcome(app, "wearable-oura").tap()
        says(app, "wearable-gives", "Usually gives sleep stages, heart rate and breathing rate.")
        XCTAssertEqual(inWelcome(app, "wearable-connect").label, "Apple Health is connected")
        inWelcome(app, "wearable-change").tap()
        inWelcome(app, "wearable-withings").tap()
        says(app, "wearable-gives", "Usually gives heart rate. Sometimes sleep stages and breathing rate, depending on the model.")
        shot("hw-93-welcome-withings", app)
    }

    /// The demo's welcome has nothing to connect: nobody's own readings belong there.
    func testNoAppleHealthInTheDemosWelcome() throws {
        let given = ProcessInfo.processInfo.environment["ET_TEST_DEMO_SERVER"] ?? ""
        let demo = given.isEmpty ? "127.0.0.1:8794" : given
        addTeardownBlock { _ = try? Nights.send("PATCH", "/api/people/p2/settings", ["welcomed": true, "setup_steps": [String]()], to: demo) }
        _ = try Nights.send("PATCH", "/api/people/p2/settings",
                            ["welcomed": false, "setup_steps": ["persona", "you", "bedlayout", "staysover", "style", "times", "autopilot", "notify"]], to: demo)
        let r = try WriteRelay(to: demo)
        relay = r
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "--et-demo", "127.0.0.1:\(r.port)"]
        app.launch()
        let look = app.buttons["server-demo"]
        XCTAssertTrue(look.waitForExistence(timeout: 30))
        look.tap()
        let who = app.buttons["who-p2"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is looking")
        if !who.isHittable { app.swipeUp() }
        who.tap()
        XCTAssertTrue(el(app, "welcome-title").waitForExistence(timeout: 30), "the welcome")
        waitFor(el(app, "welcome-title"), "label BEGINSWITH 'Hi'")
        waitFor(app.buttons["welcome-next"], "isEnabled == true")
        app.buttons["welcome-next"].tap()
        says(app, "welcome-title", "Do you wear a watch or ring to bed?")
        inWelcome(app, "wearable-apple").tap()
        inWelcome(app, "wearable-connect-blocked")
        says(app, "wearable-connect-blocked", "This is the demo. Your own readings don't belong here, so nothing is read from Apple Health.")
        XCTAssertFalse(app.buttons["wearable-connect"].exists)
        shot("hw-94-welcome-demo", app)
    }

    /// Bring something of the welcome between its title and its buttons.
    @discardableResult
    private func inWelcome(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = el(app, id)
        XCTAssertTrue(e.waitForExistence(timeout: 15), "\(id) on the screen", file: file, line: line)
        let next = app.buttons["welcome-next"]
        for _ in 0..<14 {
            settle(e)
            let low = next.exists ? next.frame.minY - 8 : app.frame.maxY - 20
            let by: CGFloat = e.frame.maxY > low ? -0.22 : e.frame.minY < 100 ? 0.22 : 0
            if by == 0 { return e }
            let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.55))
            let b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.55 + by))
            a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTFail("could not scroll to \(id)", file: file, line: line)
        return e
    }

    // MARK: How it looks

    func testDark() throws {
        _ = try Nights.send("PATCH", "/api/people/p2/settings", ["appearance": "dark"])
        addTeardownBlock { _ = try? Nights.send("PATCH", "/api/people/p2/settings", ["appearance": "system"]) }
        let n = try count("sleep", "demo_ring")
        let app = try open()
        fold(app, "health.write", open: true)
        shot("hw-70-dark-off", app)
        switchOn(app, "sleep")
        says(app, "health-write-status", wrote([("sleep", n)]))
        reveal(app, "health-write-from-sleep")
        shot("hw-71-dark-on", app)
        el(app, "health-write-from-sleep").tap()
        XCTAssertTrue(app.buttons["Your bed: when you slept, without stages"].waitForExistence(timeout: 10))
        shot("hw-72-dark-sources", app)
        app.buttons["Simulated Ring's sleep stages"].firstMatch.tap()
        reveal(app, "health-write-remove")
        shot("hw-73-dark-end", app)
        app.buttons["health-write-remove"].tap()
        XCTAssertTrue(app.buttons["health-write-remove-no"].waitForExistence(timeout: 10))
        shot("hw-74-dark-remove", app)
        app.buttons["health-write-remove-no"].tap()
    }

    func testLargeText() throws {
        let n = try count("sleep", "demo_ring")
        let app = try open(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        fold(app, "health.write", open: true)
        shot("hw-80-large-off", app)
        switchOn(app, "sleep")
        reveal(app, "health-write-from-sleep")
        shot("hw-81-large-on", app)
        reveal(app, "health-write-status")
        says(app, "health-write-status", wrote([("sleep", n)]))
        shot("hw-82-large-status", app)
        reveal(app, "health-write-remove")
        shot("hw-83-large-end", app)
        app.buttons["health-write-remove"].tap()
        XCTAssertTrue(app.buttons["health-write-remove-yes"].waitForExistence(timeout: 10))
        shot("hw-84-large-remove", app)
        app.buttons["health-write-remove-yes"].tap()
        waitFor(el(app, "health-write-note"), "label BEGINSWITH 'Removed. Writing is off.'", timeout: 120)
    }

    // MARK: The app

    /// A new app on the "Watch or ring" page, as Right, reaching the server with the nights through a relay.
    private func open(_ more: [String] = [], audit: Bool = true, relay given: WriteRelay? = nil,
                      file: StaticString = #filePath, line: UInt = #line) throws -> XCUIApplication {
        let r = try given ?? WriteRelay(to: Nights.address)
        relay = r
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset"] + (audit ? ["-et-health-audit", "http://127.0.0.1:\(r.port)"] : []) + more
        app.launch()
        typeServer(app, "127.0.0.1:\(r.port)", file: file, line: line)
        let who = app.buttons["who-p2"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone", file: file, line: line)
        if !who.isHittable { app.swipeUp() }
        who.tap()
        return settings(app, file: file, line: line)
    }

    /// The app as it was left, started again.
    private func reopen(_ more: [String] = [], file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-et-health-audit", "http://127.0.0.1:\(relay?.port ?? 0)"] + more
        app.launch()
        return settings(app, file: file, line: line)
    }

    private func settings(_ app: XCUIApplication, file: StaticString, line: UInt) -> XCUIApplication {
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 40), "Tonight", file: file, line: line)
        openTab(app, "Settings", file: file, line: line)
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 15), "Settings", file: file, line: line)
        page(app, file: file, line: line)
        return app
    }

    private func page(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        reveal(app, "settings-watch", file: file, line: line)
        let row = app.buttons["settings-watch"]
        settle(row)
        row.tap()
        // (a tap that meets the list while it is still coming to rest is lost: once more then)
        if !app.buttons["fold-health.write"].waitForExistence(timeout: 6), row.exists, row.isHittable { row.tap() }
        XCTAssertTrue(app.buttons["fold-health.write"].waitForExistence(timeout: 20), "the page", file: file, line: line)
        settle(app.buttons["fold-health.write"])
    }

    /// Leave the page and come back: it asks the server again what can be written.
    private func again(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10), "back on Settings", file: file, line: line)
        page(app, file: file, line: line)
        fold(app, "health.write", open: true, file: file, line: line)
    }

    /// Turn a kind on. Apple's sheet opens the first time a kind is asked for in this simulator: everything on it
    /// is allowed.
    private func switchOn(_ app: XCUIApplication, _ kind: String, shot name: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let id = "health-write-\(kind)"
        reveal(app, id, file: file, line: line)
        let s = app.switches[id]
        waitFor(s, "isEnabled == true", timeout: 40, file: file, line: line)
        XCTAssertEqual(s.value as? String, "0", id, file: file, line: line)
        // (a tap that meets the page while it is drawn again is lost: the switch then stays as it was, and is tapped once more)
        let sheet = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Turn On All'")).firstMatch
        for _ in 0..<3 {
            settle(s)
            s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            var moved = false
            for _ in 0..<8 where !moved {
                Thread.sleep(forTimeInterval: 0.5)
                moved = sheet.exists || !(s.exists && s.isEnabled && s.value as? String == "0")
            }
            if moved { break }
        }
        allowIfAsked(app, shot: name, until: { s.exists && s.isEnabled && s.value as? String == "1" }, file: file, line: line)
        waitFor(s, "value == '1' AND isEnabled == true", timeout: 240, file: file, line: line)
    }

    /// Allow everything on Apple's sheet, if it opens before `done` is so (and stays so for a moment: right after a
    /// tap the page can look finished before it has begun). What the sheet offered is kept with the run.
    private func allowIfAsked(_ app: XCUIApplication, shot name: String? = nil, until done: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Turn On All'")).firstMatch
        var calm = 0
        for _ in 0..<240 {
            if all.exists {
                settle(all)
                let note = XCTAttachment(string: offered(app))
                note.name = "hw-sheet \(name ?? "unnamed")"
                note.lifetime = .keepAlways
                add(note)
                all.tap()
                let allow = app.buttons["Allow"].firstMatch
                waitFor(allow, "isEnabled == true", timeout: 10, file: file, line: line)
                if let name { shot(name, app) }
                allow.tap()
                _ = all.waitForNonExistence(timeout: 10)
                return
            }
            calm = done() ? calm + 1 : 0
            if calm >= 4 { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    /// What is on the screen in switches, and the headings of Apple's sheet over them, in the order they stand in:
    /// one look at the screen as it is, so a sheet that is still moving cannot fail the test.
    private func offered(_ app: XCUIApplication) -> String {
        guard let top = try? app.snapshot() else { return "the screen could not be looked at" }
        var out: [String] = []
        func walk(_ s: any XCUIElementSnapshot) {
            if s.elementType == .switch {
                out.append("\(s.label)=\(s.value as? String ?? "?")")
            } else if s.elementType == .staticText, s.label.hasPrefix("Allow ") {
                out.append("[\(s.label)]")
            }
            for child in s.children { walk(child) }
        }
        walk(top)
        return out.joined(separator: ", ")
    }

    /// "Write again", until every night has been asked for once more.
    private func writeAgain(_ app: XCUIApplication, nights n: Int, file: StaticString = #filePath, line: UInt = #line) {
        relay?.forget()
        reveal(app, "health-write-again", file: file, line: line)
        let button = app.buttons["health-write-again"]
        waitFor(button, "isEnabled == true", timeout: 30, file: file, line: line)
        button.tap()
        for _ in 0..<360 where (relay?.asked("/health-export/night").count ?? 0) < n { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertEqual(relay?.asked("/health-export/night").count, n, "every night asked for again", file: file, line: line)
        waitFor(button, "label == 'Write again' AND isEnabled == true", timeout: 180, file: file, line: line)
    }

    /// "Remove what Ember & Tide wrote", and yes.
    private func remove(_ app: XCUIApplication, shot name: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        reveal(app, "health-write-remove", file: file, line: line)
        app.buttons["health-write-remove"].tap()
        says(app, "health-write-remove-text", "This deletes the sleep, heart rate and breathing rate that Ember & Tide wrote into Apple Health, and turns writing off. "
             + "What your watch or other apps wrote is not touched, and your nights in Ember & Tide stay as they are.", file: file, line: line)
        if let name { shot(name, app) }
        app.buttons["health-write-remove-yes"].tap()
        waitFor(el(app, "health-write-note"), "label BEGINSWITH 'Removed. Writing is off.'", timeout: 120, file: file, line: line)
    }

    /// Another source for a kind that is on.
    private func choose(_ app: XCUIApplication, _ kind: String, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let id = "health-write-from-\(kind)"
        reveal(app, id, file: file, line: line)
        let menu = el(app, id)
        menu.tap()
        let item = app.buttons[label].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "\(label) in the menu", file: file, line: line)
        settle(item)
        item.tap()
        waitFor(menu, "value == %@".replacingOccurrences(of: "%@", with: "\"\(label)\""), timeout: 20, file: file, line: line)
    }

    /// What is in the simulator's Apple Health right now, as the app's test button reports it.
    private func audit(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws -> Audit {
        let r = try XCTUnwrap(relay, file: file, line: line)
        let had = r.audits.count
        reveal(app, "health-audit", file: file, line: line)
        let button = app.buttons["health-audit"]
        waitFor(button, "isEnabled == true", timeout: 30, file: file, line: line)
        button.tap()
        for _ in 0..<240 where r.audits.count == had { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertEqual(r.audits.count, had + 1, "the app told what is in Apple Health: \(el(app, "health-audit-said").exists ? el(app, "health-audit-said").label : "nothing said")",
                       file: file, line: line)
        waitFor(button, "isEnabled == true", timeout: 30, file: file, line: line)
        return try Audit(try XCTUnwrap(r.audits.last, file: file, line: line))
    }

    // MARK: The server's own answers

    private func listing() throws -> [String: Any] {
        try XCTUnwrap(try Nights.send("GET", "/api/people/p2/health-export?days=30") as? [String: Any])
    }

    /// The list of nights with something changed, as the relay can hand it to the app.
    private func listing(_ edit: (inout [String: Any]) -> Void) throws -> String {
        var list = try listing()
        list["nights"] = try XCTUnwrap(list["nights"] as? [[String: Any]]).map { night -> [String: Any] in
            var night = night
            edit(&night)
            return night
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: list), as: UTF8.self)
    }

    /// The finished nights, newest first.
    private func over() throws -> [[String: Any]] {
        try XCTUnwrap(try listing()["nights"] as? [[String: Any]]).filter { $0["over"] as? Bool == true }
            .sorted { ($0["date"] as? String ?? "") > ($1["date"] as? String ?? "") }
    }

    private func has(_ night: [String: Any], _ kind: String, _ source: String) -> Bool {
        ((night["revs"] as? [String: Any])?[kind] as? [String: Any])?[source] is String
    }

    /// How many finished nights a source has.
    private func count(_ kind: String, _ source: String) throws -> Int {
        try over().filter { has($0, kind, source) }.count
    }

    private func night(_ date: String) throws -> [String: Any] {
        if let known = nights[date] { return known }
        let n = try XCTUnwrap(try Nights.send("GET", "/api/people/p2/health-export/night?date=\(date)") as? [String: Any])
        nights[date] = n
        return n
    }

    /// The newest finished night as the page writes it: "Tue, Dec 29".
    private func newest() throws -> String {
        let date = try XCTUnwrap(try over().first { has($0, "hr", "bed") }?["date"] as? String)
        let read = DateFormatter()
        read.locale = Locale(identifier: "en_US_POSIX")
        read.timeZone = TimeZone(identifier: "UTC")
        read.dateFormat = "yyyy-MM-dd"
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = read.timeZone
        f.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return f.string(from: try XCTUnwrap(read.date(from: date)))
    }

    private func wrote(_ parts: [(String, Int)]) -> String {
        let said = parts.map { "\($0.0) for \($0.1) night\($0.1 == 1 ? "" : "s")" }
        let list = said.count > 1 ? "\(said.dropLast().joined(separator: ", ")) and \(said[said.count - 1])" : said.joined()
        return "Wrote \(list), just now."
    }

    /// What should be in Apple Health for these kinds (kind: source), worked out here from the server's nights: the
    /// time in bed and every stage (or one sleep where the source has no stages), and every reading for its minute.
    private func expected(_ kinds: [String: String]) throws -> [Piece] {
        var out: [Piece] = []
        for listed in try over() {
            let date = try XCTUnwrap(listed["date"] as? String)
            for (kind, source) in kinds where has(listed, kind, source) {
                let night = try self.night(date)
                let tz = try XCTUnwrap(night["tz"] as? String)
                let span = try XCTUnwrap(night["span"] as? [String: Any])
                let lo = try XCTUnwrap(span["start"] as? Double), hi = try XCTUnwrap(span["end"] as? Double)
                let entry = try XCTUnwrap((night[kind] as? [String: Any])?[source] as? [String: Any], "\(date) \(kind) \(source)")
                let device = try XCTUnwrap(entry["name"] as? String)
                func piece(_ part: String, _ start: Double, _ end: Double, _ value: Double) -> Piece {
                    Piece(kind: kind, id: "et:p2:\(date):\(part)", start: start, end: end, value: (value * 10000).rounded() / 10000, zone: tz, device: device, night: date)
                }
                if kind == "sleep" {
                    let start = try XCTUnwrap(entry["start"] as? Double), end = try XCTUnwrap(entry["end"] as? Double)
                    XCTAssertTrue(start >= lo && end <= hi && end > start, "\(date): the sleep lies in its night")
                    if let bed = entry["in_bed"] as? [String: Any], let a = bed["start"] as? Double, let b = bed["end"] as? Double, a >= lo, b <= hi, b > a {
                        out.append(piece("sleep:inbed", a, b, 0))
                    }
                    let stages = (entry["segments"] as? [[String: Any]] ?? []).sorted { ($0["start"] as? Double ?? 0) < ($1["start"] as? Double ?? 0) }
                    let values: [String: Double] = ["awake": 2, "light": 3, "deep": 4, "rem": 5]
                    var last = start, any = false
                    for g in stages {
                        guard let value = values[g["stage"] as? String ?? ""],
                              let from = g["start"] as? Double, let to = g["end"] as? Double else { continue }
                        let a = max(from, last), b = min(to, end)
                        if b <= a { continue }
                        out.append(piece("sleep:\(Int(a))", a, b, value))
                        last = b
                        any = true
                    }
                    if !any { out.append(piece("sleep:\(Int(start))", start, end, 1)) }
                } else {
                    let points = try XCTUnwrap(entry["points"] as? [[Double]]).filter { $0.count == 2 && $0[0] >= lo && $0[0] < hi }.sorted { $0[0] < $1[0] }
                    XCTAssertFalse(points.isEmpty, "\(date) \(kind)")
                    for (i, p) in points.enumerated() {
                        let next = i + 1 < points.count ? points[i + 1][0] : .infinity
                        XCTAssertGreaterThan(next, p[0], "\(date) \(kind): one reading for a moment")
                        let value = kind == "hr" ? p[1].rounded(.toNearestOrEven) : p[1]
                        out.append(piece("\(kind == "hr" ? "hr" : "rr"):\(Int(p[0]))", p[0], min(p[0] + 60, next, hi), value))
                    }
                }
            }
        }
        return out
    }

    /// The writer's samples in Apple Health are exactly these: none missing, none over, none twice.
    private func same(_ rows: [Row], _ want: [Piece], file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertFalse(want.isEmpty, "something to compare", file: file, line: line)
        // (of the kinds asked about: another test may have left a kind in this simulator that is not written here)
        let kinds = Set(want.map(\.kind))
        let rows = rows.filter { kinds.contains($0.kind) }
        let got = rows.map(\.piece)
        let twice = Dictionary(grouping: got, by: \.id).filter { $0.value.count > 1 }.keys.sorted()
        XCTAssertEqual(twice.prefix(5), [], "in Apple Health twice (\(twice.count) ids)", file: file, line: line)
        let missing = Set(want).subtracting(got), over = Set(got).subtracting(want)
        XCTAssertTrue(missing.isEmpty, "\(missing.count) of \(want.count) are not in Apple Health as the server has them, such as \(missing.sorted { $0.id < $1.id }.prefix(3))"
                      + " (there: \(got.filter { g in missing.contains { $0.id == g.id } }.sorted { $0.id < $1.id }.prefix(3)))", file: file, line: line)
        XCTAssertTrue(over.isEmpty, "\(over.count) in Apple Health that the server does not have, such as \(over.sorted { $0.id < $1.id }.prefix(3))", file: file, line: line)
        XCTAssertEqual(got.count, want.count, file: file, line: line)
        // and no two of a kind at the same moment, whatever their ids
        for kind in Set(got.map(\.kind)) {
            let starts = got.filter { $0.kind == kind && !$0.id.hasSuffix(":inbed") }.map(\.start)
            XCTAssertEqual(Set(starts).count, starts.count, "\(kind): two samples at one moment", file: file, line: line)
        }
        for row in rows {
            XCTAssertGreaterThan(row.version, 0, row.id, file: file, line: line)
            XCTAssertFalse(row.test, row.id, file: file, line: line)
        }
    }

    // MARK: The page

    private func el(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func says(_ app: XCUIApplication, _ id: String, _ text: String, timeout: TimeInterval = 60, file: StaticString = #filePath, line: UInt = #line) {
        let e = el(app, id)
        // "just now" becomes "2 min ago" while a slow runner is still looking at something else
        let later = NSRegularExpression.escapedPattern(for: text).replacingOccurrences(of: "just now", with: "(just now|[0-9] min ago)")
        let right = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND (label == %@ OR label MATCHES %@)", text, later), object: e)
        if XCTWaiter().wait(for: [right], timeout: timeout) != .completed {
            XCTFail("\(id) should say \"\(text)\" but \(e.exists ? "says \"\(e.label)\"" : "is not there")", file: file, line: line)
        }
    }

    private func saysSwitch(_ app: XCUIApplication, _ kind: String, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let s = app.switches["health-write-\(kind)"]
        XCTAssertTrue(s.waitForExistence(timeout: 20), "the switch for \(kind)", file: file, line: line)
        let right = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", text), object: s)
        if XCTWaiter().wait(for: [right], timeout: 20) != .completed {
            XCTFail("the switch for \(kind) should say \"\(text)\" but says \"\(s.label)\"", file: file, line: line)
        }
    }

    private func fold(_ app: XCUIApplication, _ id: String, open: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let f = app.buttons["fold-\(id)"]
        reveal(app, "fold-\(id)", file: file, line: line)
        if f.value as? String != (open ? "open" : "closed") { f.tap() }
        waitFor(f, "value == '\(open ? "open" : "closed")'", timeout: 5, file: file, line: line)
        settle(f)
    }

    /// Bring something on the screen, clear of the title and of the tabs. `up`: it is above, and may not exist until
    /// the page has been scrolled there.
    private func reveal(_ app: XCUIApplication, _ id: String, up: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let e = el(app, id)
        let height = app.windows.firstMatch.frame.height
        if !up { XCTAssertTrue(e.waitForExistence(timeout: 20), "\(id) exists", file: file, line: line) }
        for _ in 0..<30 {
            let there = e.exists
            if there { settle(e) }
            let f = there ? e.frame : .zero
            if there, f.minY > height * 0.1, f.maxY < height * 0.86 || (f.height > height * 0.5 && f.midY < height * 0.7) { return }
            let down = there ? f.midY > height * 0.5 : !up
            let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: down ? 0.7 : 0.35))
            let b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: down ? 0.42 : 0.63))
            a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTFail("\(id) could not be brought on the screen: \(e.exists ? "\(e.frame)" : "it is not there")", file: file, line: line)
    }
}

/// One sample as it should be, or as it is, in Apple Health.
private struct Piece: Hashable, CustomStringConvertible {
    let kind: String
    let id: String
    let start: Double
    let end: Double
    let value: Double
    let zone: String
    let device: String
    let night: String

    var description: String { "\(id) \(Int(start))-\(Int(end)) = \(value) (\(zone), \(device), \(night))" }
}

/// One sample the app found in Apple Health.
private struct Row: Equatable {
    let kind: String
    let start: Double
    let end: Double
    let value: Double
    let id: String
    let version: Int64
    let zone: String
    let night: String
    let test: Bool
    let source: String
    let device: String

    var piece: Piece {
        Piece(kind: kind, id: id, start: start, end: end, value: (value * 10000).rounded() / 10000, zone: zone, device: device, night: night)
    }
}

/// What the app's test button reported.
private struct Audit {
    let own: String
    let notes: [String]
    let leave: [String: String]
    /// What Apple Health itself answers for each kind: its status, and whether its sheet would be shown.
    let raw: [String: String]
    let rows: [Row]

    init(_ body: [String: Any]) throws {
        own = try XCTUnwrap(body["own"] as? String)
        notes = body["notes"] as? [String] ?? []
        leave = body["leave"] as? [String: String] ?? [:]
        raw = body["raw"] as? [String: String] ?? [:]
        rows = try XCTUnwrap(body["samples"] as? [[Any]]).map { r -> Row in
            _ = try XCTUnwrap(r.count == 11 ? r : nil, "a row of eleven")
            return Row(kind: r[0] as? String ?? "", start: r[1] as? Double ?? -1, end: r[2] as? Double ?? -1, value: r[3] as? Double ?? -1,
                       id: r[4] as? String ?? "", version: (r[5] as? NSNumber)?.int64Value ?? -1, zone: r[6] as? String ?? "",
                       night: r[7] as? String ?? "", test: r[8] as? Bool ?? false, source: r[9] as? String ?? "", device: r[10] as? String ?? "")
        }
        XCTAssertFalse(notes.contains { $0.contains("failed") || $0.contains("could not be read") }, "\(notes)")
    }

    /// What the writer saved: from this app, with the night it belongs to.
    var written: [Row] { rows.filter { $0.source == own && !$0.night.isEmpty } }
    /// From this app, but not the writer's and not a test's made-up data.
    var plain: [Row] { rows.filter { $0.source == own && $0.night.isEmpty && !$0.test } }
}

/// The server with two weeks of nights behind it, asked directly.
private enum Nights {
    static let address: String = {
        let v = ProcessInfo.processInfo.environment["ET_TEST_NIGHTS_SERVER"] ?? ""
        return v.isEmpty ? "127.0.0.1:8792" : v
    }()

    struct Problem: Error, CustomStringConvertible { let description: String }

    static func send(_ method: String, _ path: String, _ body: [String: Any]? = nil, to server: String = address) throws -> Any? {
        var r = URLRequest(url: try XCTUnwrap(URL(string: "http://\(server)\(path)")))
        r.httpMethod = method
        r.timeoutInterval = 60
        r.setValue("1", forHTTPHeaderField: "X-Embertide")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        var last = "no answer"
        for _ in 0..<3 {                               // a connection the server has just closed loses a request now and then
            let done = DispatchSemaphore(value: 0)
            var answer: Any?
            var problem: String?
            let session = URLSession(configuration: .ephemeral)
            session.dataTask(with: r) { data, response, error in
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if let error { problem = error.localizedDescription }
                else if !(200..<300).contains(status) { problem = "\(status) \(String(data: data ?? Data(), encoding: .utf8) ?? "")" }
                else { answer = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } }
                done.signal()
            }.resume()
            done.wait()
            session.finishTasksAndInvalidate()
            guard let problem else { return answer }
            last = problem
            Thread.sleep(forTimeInterval: 1)
        }
        throw Problem(description: "\(method) \(path): \(last)")
    }
}

/// Between the app and the server. It passes on what the app asks, or answers itself what a test wants the app to
/// see (`rule`: a status and a body; status 0 hangs up without a word, as when the server is away). What the app
/// would send to the server about its health data is answered here and goes no further, and what the app's test
/// button reports about Apple Health is kept.
private final class WriteRelay: @unchecked Sendable {
    typealias Rule = (_ what: String, _ body: Data) -> (Int, String)?

    private let queue = DispatchQueue(label: "health-write-relay")
    private let listener: NWListener
    private let host: NWEndpoint.Host
    private let to: NWEndpoint.Port
    private var answers: Rule = { _, _ in nil }
    private var requests: [(what: String, body: Data)] = []
    private var reports: [[String: Any]] = []

    var rule: Rule {
        get { queue.sync { answers } }
        set { queue.sync { answers = newValue } }
    }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    /// What the app's test button reported, oldest first.
    var audits: [[String: Any]] { queue.sync { reports } }
    /// The requests whose path has this in it, since the last `forget`.
    func asked(_ part: String) -> [String] { queue.sync { requests.map(\.what).filter { $0.contains(part) } } }
    /// The bodies of what was sent to a path with this end.
    func posts(_ end: String) -> [[String: Any]] {
        queue.sync { requests.filter { $0.what.hasPrefix("POST ") && $0.what.hasSuffix(end) } }
            .compactMap { try? JSONSerialization.jsonObject(with: $0.body) as? [String: Any] }
    }
    func forget() { queue.sync { requests = [] } }

    init(to address: String) throws {
        let parts = address.split(separator: ":")
        host = NWEndpoint.Host(String(parts[0]))
        to = try XCTUnwrap(NWEndpoint.Port(String(parts[1])))
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return c.cancel() }
            c.start(queue: self.queue)
            self.read(c, Data())
        }
        listener.start(queue: queue)
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success, "relay listening")
    }

    func stop() { listener.cancel() }

    /// Read one whole request: its head, and as much body as the head announces.
    private func read(_ c: NWConnection, _ before: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, done, error in
            guard let self else { return c.cancel() }
            let bytes = before + (data ?? Data())
            guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
                if done || error != nil || bytes.first == 0x16 { c.cancel() } else { self.read(c, bytes) }
                return
            }
            let head = String(decoding: bytes[..<end.lowerBound], as: UTF8.self)
            var length = 0
            for line in head.components(separatedBy: "\r\n") where line.lowercased().hasPrefix("content-length:") {
                length = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) ?? 0
            }
            let body = Data(bytes[end.upperBound...])
            if body.count < length {
                if done || error != nil { c.cancel() } else { self.read(c, bytes) }
                return
            }
            self.handle(c, head, body)
        }
    }

    private func handle(_ c: NWConnection, _ head: String, _ body: Data) {
        let what = head.split(separator: " ", maxSplits: 2).prefix(2).joined(separator: " ")
        if what == "POST /audit" {
            if let report = try? JSONSerialization.jsonObject(with: body) as? [String: Any] { reports.append(report) }
            return answer(c, 200, #"{"ok":true}"#)
        }
        requests.append((what, body))
        if let (status, text) = answers(what, body) {
            return status == 0 ? c.cancel() : answer(c, status, text)
        }
        if what.hasPrefix("POST "), what.hasSuffix("/wearable") {
            let sent = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["points"] as? [Any]
            return answer(c, 200, #"{"stored":\#(sent?.count ?? 0),"received":\#(sent?.count ?? 0)}"#)
        }
        if what.hasPrefix("POST "), what.hasSuffix("/stages") { return answer(c, 200, "{}") }
        let server = NWConnection(host: host, port: to, using: .tcp)
        server.start(queue: queue)
        // one request for each connection: the server closes it after its answer, and so do we
        var asked = head.replacingOccurrences(of: "\r\nConnection: keep-alive", with: "\r\nConnection: close", options: .caseInsensitive)
        if asked.range(of: "\r\nConnection:", options: .caseInsensitive) == nil { asked += "\r\nConnection: close" }
        server.send(content: Data(asked.utf8) + Data("\r\n\r\n".utf8) + body, completion: .contentProcessed { _ in })
        back(server, c)
    }

    private func answer(_ c: NWConnection, _ status: Int, _ body: String) {
        let text = "HTTP/1.1 \(status) Answer\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        c.send(content: Data(text.utf8), completion: .contentProcessed { _ in c.cancel() })
    }

    /// The server's answer, piece by piece, and both ends closed once the last of it is on its way.
    private func back(_ server: NWConnection, _ client: NWConnection) {
        server.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, done, error in
            client.send(content: data, completion: .contentProcessed { _ in
                if done || error != nil {
                    server.cancel()
                    client.cancel()
                } else {
                    self?.back(server, client)
                }
            })
        }
    }
}
