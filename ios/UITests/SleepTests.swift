import Network
import XCTest

/// The Sleep tab against a server with two weeks of nights behind it (ios/scripts/seed-nights.py says which night is
/// which). Every test starts on the morning after the last of them and takes back the fixes, settings and check-ins it
/// made. What cannot be taken back (how the last night felt, and with it its review) only testReviewAndSuggestions touches.
final class SleepTests: XCTestCase {
    private var relay: SleepRelay?

    override func setUp() {
        continueAfterFailure = false
        tidy()
    }

    override func tearDown() {
        relay?.stop()
        relay = nil
        tidy()
    }

    private func tidy() {
        Past.at("10:30")
        for back in [1, 2] { Past.send("DELETE", "/api/people/p1/night-fix?date=\(Past.date(back))") }
        let now = Past.send("PATCH", "/api/people/p1/settings", ["appearance": "system", "units": "F", "clock": "12", "bed_stage_estimate": true]) as? [String: Any]
        // "Don't suggest this" turned one switch of Autopilot's off; a change replaces them all, so the rest goes along
        let me = (now?["people"] as? [[String: Any]])?.first { $0["id"] as? String == "p1" }
        if var autopilot = (me?["settings"] as? [String: Any])?["autopilot"] as? [String: Any], autopilot["suggest_manual"] as? Bool == false {
            autopilot["suggest_manual"] = true
            Past.send("PATCH", "/api/people/p1/settings", ["autopilot": autopilot])
        }
        Past.send("POST", "/api/people/p1/feedback", ["date": Past.date(2), "temp": "warm", "rested": 2, "note": "woke up hot around 3"])
    }

    // MARK: The night

    func testLastNight() throws {
        let night = Past.night(1)
        let app = open()
        says(app, "night-title", Past.label(1))
        waitFor(el(app, "sleep-story"), "label BEGINSWITH 'In bed 10:'")
        let story = el(app, "sleep-story").label
        XCTAssertTrue(story.contains("\(hours(night["in_bed_min"])) in all. Asleep about \(hours(night["settled_min"])),"), story)
        XCTAssertTrue(story.hasSuffix("got up once. One flash along the way."), story)
        XCTAssertFalse(el(app, "night-newer").isEnabled, "nothing after last night")
        XCTAssertTrue(el(app, "week-\(Past.date(1))").isSelected)
        XCTAssertTrue(el(app, "week-\(Past.date(3))").label.hasSuffix("in bed · WHOOP stage totals: Deep 71 min, Light 231 min, REM 102 min, Awake 19 min"))
        shot("sleep-01-last-night", app)

        XCTAssertEqual(el(app, "stat-asleep").label, "\(hours(night["settled_min"])) asleep, about")
        XCTAssertEqual(el(app, "stat-drift").label, "\(hours(night["time_to_settle_min"])) to drift off")
        XCTAssertEqual(el(app, "stat-ups").label, "1 time up · 10 min in all")
        XCTAssertEqual(el(app, "stat-heart").label, "\(plain(night["hr_avg"])) heart rate, average · lowest \(plain(night["hr_low"]))")
        XCTAssertEqual(el(app, "stat-breath").label, "\(plain(night["br_avg"])) breaths a minute")
        XCTAssertTrue(el(app, "stat-tracking").label.hasPrefix("±0."), el(app, "stat-tracking").label)
        app.buttons["How this is worked out"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["From your watch or ring's sleep stages, not a medical measurement."].waitForExistence(timeout: 5))
        shot("sleep-02-how-worked-out", app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()

        reveal(app, "stages-from")
        XCTAssertTrue(app.staticTexts["From your watch (Simulated watch)"].exists)
        says(app, "stages-from", "From Simulated watch · sim")
        shot("sleep-03-stages", app)
        reveal(app, "night-chart")
        shot("sleep-04-chart", app)

        reveal(app, "ring-trend")
        XCTAssertEqual(el(app, "ring-title").label, "From your Oura ring")
        XCTAssertEqual(el(app, "ring-temp_dev").label, "+0.4 °F")
        shot("sleep-05-ring", app)
        reveal(app, "naps-total")
        XCTAssertEqual(el(app, "naps-title").label, "Nap that day")
        XCTAssertTrue(el(app, "naps-total").label.hasPrefix("Asleep that day and night: "))
        XCTAssertTrue(el(app, "naps-total").label.hasSuffix(" night + 38 min nap)"))
        shot("sleep-06-naps", app)

        XCTAssertEqual(el(app, "moment-2").label, "\(clock(night, moment: 2)), Hot flash 15 min (+5), from the watch")
        XCTAssertEqual(el(app, "moment-4").label, "\(clock(night, moment: 4)), Made Late night cooler, 2 taps, -2° in all")
        XCTAssertEqual(el(app, "moment-5").label, "\(clock(night, moment: 5)), Out of bed 10 min, your side stayed ready")
        reveal(app, "moment-5")
        shot("sleep-07-moments", app)
        // a section closes to one line, and stays closed
        reveal(app, "fold-sleep.moments")
        app.buttons["fold-sleep.moments"].tap()
        XCTAssertFalse(el(app, "moment-5").waitForExistence(timeout: 1))
        XCTAssertTrue(app.buttons["fold-sleep.moments"].label.contains("6 moments"))
        app.buttons["fold-sleep.moments"].tap()
        XCTAssertTrue(el(app, "moment-5").waitForExistence(timeout: 5))
    }

    func testSlidingAlongTheCharts() {
        let app = open()
        reveal(app, "stages-from")
        let stages = el(app, "stages-chart")
        XCTAssertTrue((stages.value as? String ?? "").hasPrefix("Stage totals: Deep "), "\(stages.value ?? "")")
        slide(stages)
        waitFor(stages, "value CONTAINS ' – '", timeout: 3)
        shot("sleep-10-stages-slide", app)
        waitFor(stages, "value BEGINSWITH 'Stage totals'", timeout: 10)

        // the other device's stages, and how far the two agree
        app.buttons["stage-source-demo_ring"].tap()
        waitFor(el(app, "stages-from"), "label ENDSWITH '% with Simulated watch'")
        XCTAssertTrue(app.staticTexts["From your ring (Simulated Ring)"].exists)
        XCTAssertTrue(app.buttons["stage-source-demo_ring"].isSelected)
        shot("sleep-11-ring-stages", app)

        reveal(app, "night-chart")
        let chart = el(app, "night-chart")
        XCTAssertTrue((chart.value as? String ?? "").hasPrefix("plan "), "\(chart.value ?? "")")
        slide(chart)
        waitFor(chart, "value MATCHES '.+, (in|out of) bed, plan .+'", timeout: 3)
        // where the finger ends up in the night changes with the date, and it may be in the ten minutes out of bed
        let said = (chart.value as? String ?? "").components(separatedBy: ", ")
        let points = Past.night(1)["series"] as? [[String: Any]] ?? []
        let point = points.first { clock($0["ts"] as? Double ?? 0) == said.first }
        XCTAssertEqual(said.dropFirst().first, (point?["occupied"] as? Double ?? -1) > 0.5 ? "in bed" : "out of bed", "\(said) \(point ?? [:])")
        XCTAssertNotNil(point, "\(said)")
        shot("sleep-12-chart-slide", app)
    }

    func testEarlierNights() {
        let app = open()
        // 2: the bed's own estimate
        el(app, "night-older").tap()
        says(app, "night-title", Past.label(2))
        XCTAssertTrue(el(app, "night-newer").isEnabled)
        reveal(app, "stages-from")
        XCTAssertTrue(app.staticTexts["Bed estimate: a rough guide, worked out from the bed's heart rate, breathing and movement readings"].exists)
        shot("sleep-20-bed-estimate", app)
        // 3: a device with only the minutes
        reveal(app, "week-\(Past.date(3))")
        el(app, "week-\(Past.date(3))").tap()
        says(app, "night-title", Past.label(3))
        reveal(app, "stages-from")
        app.buttons["stage-source-whoop:t3"].tap()
        XCTAssertTrue(app.staticTexts["WHOOP reports minutes per stage, but not when each stage happened, so there's no timeline."].waitForExistence(timeout: 5))
        XCTAssertFalse(el(app, "stages-chart").exists)
        shot("sleep-21-minutes-only", app)
        // 4: away
        reveal(app, "week-\(Past.date(4))")
        el(app, "week-\(Past.date(4))").tap()
        says(app, "sleep-empty", "You were away.")
        shot("sleep-22-away", app)
        // 5: slept away, with the watch
        el(app, "night-older").tap()
        says(app, "night-title", Past.label(5))
        waitFor(el(app, "sleep-story"), "label BEGINSWITH 'Slept away · 10:'")
        XCTAssertTrue(el(app, "stat-ups").label.contains("times awake"))
        reveal(app, "fix-open")
        XCTAssertEqual(el(app, "fix-title").label, "Slept away · Watch")
        shot("sleep-23-slept-away", app)
        // 6: nobody seen, with the way to the setting that may be wrong
        reveal(app, "week-\(Past.date(6))")
        el(app, "week-\(Past.date(6))").tap()
        says(app, "sleep-empty", "Nothing recorded for this night.")
        shot("sleep-24-nobody-seen", app)
        app.buttons["setting-link-side"].tap()
        XCTAssertTrue(app.tabBars.buttons["Settings"].isSelected)
    }

    func testTonightFillsIn() {
        Past.at("15:00")
        let app = open()
        says(app, "night-title", Past.label(1))                     // before tonight has anything: last night
        el(app, "night-newer").tap()
        says(app, "night-title", "Tonight")
        says(app, "sleep-empty", "Nothing recorded yet tonight.")
        XCTAssertTrue(app.staticTexts["so far"].exists)
        shot("sleep-30-tonight-empty", app)

        Past.at("21:30", left: true, speed: 120)
        waitFor(el(app, "sleep-story"), "label BEGINSWITH 'In bed since '", timeout: 40)
        XCTAssertTrue(el(app, "night-chart").waitForExistence(timeout: 30), "the chart begins")
        Past.speed(1)
        XCTAssertTrue(el(app, "sleep-story").label.contains(" so far)."))
        XCTAssertFalse(el(app, "check-in-question").exists, "the check-in waits for the morning")
        XCTAssertFalse(el(app, "fix-open").exists)
        shot("sleep-31-tonight", app)
        // its review is last night's: tonight has none yet
        app.buttons["Review"].tap()
        says(app, "night-title", Past.label(1))
    }

    // MARK: Check-in and fixes

    func testCheckIn() {
        let app = open()
        el(app, "night-older").tap()
        says(app, "night-title", Past.label(2))
        reveal(app, "sleep-note")
        XCTAssertTrue(app.buttons["feel-warm"].isSelected)
        XCTAssertTrue(app.buttons["rested-2"].isSelected)
        XCTAssertEqual(el(app, "sleep-note").value as? String, "woke up hot around 3")
        XCTAssertFalse(app.buttons["sleep-note-save"].exists, "nothing to save yet")
        app.buttons["feel-right"].tap()
        says(app, "toast", "Thanks. That helps tune your nights.")
        XCTAssertTrue(app.buttons["feel-right"].isSelected)
        XCTAssertFalse(app.buttons["feel-warm"].isSelected)
        app.buttons["rested-4"].tap()
        waitFor(app.buttons["rested-4"], "isSelected == true")
        el(app, "sleep-note").tap()
        let keys = app.buttons["sleep-note-keys"]
        waitFor(keys, "label == 'Done'")
        el(app, "sleep-note").typeText(" and thirsty")
        waitFor(keys, "label == 'Save note'")
        XCTAssertFalse(app.buttons["sleep-note-save"].exists, "one button to save with, not two")
        shot("sleep-39-check-in-writing", app)
        keys.tap()
        says(app, "toast", "Saved. It's used when tuning your nights.")
        XCTAssertTrue(keys.waitForNonExistence(timeout: 5), "the keyboard is gone")
        XCTAssertTrue(((Past.night(2)["feedback"] as? [String: Any])?["note"] as? String ?? "").contains("and thirsty"))
        el(app, "sleep-note").tap()
        el(app, "sleep-note").typeText(" again")
        // without the keyboard, which goes with a finger that pulls it down, the button is under the field
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.35))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.97)))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        reveal(app, "sleep-note-save")
        shot("sleep-40-check-in", app)
        app.buttons["sleep-note-save"].tap()
        says(app, "toast", "Saved. It's used when tuning your nights.")
        XCTAssertTrue(app.buttons["sleep-note-save"].waitForNonExistence(timeout: 5))

        let saved = Past.night(2)["feedback"] as? [String: Any]
        XCTAssertEqual(saved?["temp"] as? String, "right")
        XCTAssertEqual(saved?["rested"] as? Int, 4)
        XCTAssertTrue((saved?["note"] as? String ?? "").contains("again"), "\(saved ?? [:])")
    }

    func testFixANight() throws {
        let app = open()
        reveal(app, "fix-open")
        XCTAssertEqual(el(app, "fix-title").label, "Bed and watch")
        XCTAssertEqual(app.buttons["fix-open"].label, "Fix this night")
        app.buttons["fix-open"].tap()
        XCTAssertTrue(app.navigationBars["Fix this night"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["from watch"].firstMatch.exists)
        shot("sleep-50-fix", app)

        // got up at 6:20, not 6:40
        app.datePickers["fix-out_at"].tap()
        let wheels = app.pickerWheels
        XCTAssertTrue(wheels.element(boundBy: 1).waitForExistence(timeout: 5))
        wheels.element(boundBy: 1).adjust(toPickerWheelValue: "20")
        shot("sleep-51-fix-time", app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(app.buttons["fix-out_at-clear"].waitForExistence(timeout: 5), "one's own time can be taken back")

        // not up at all
        reveal(app, "fix-not-up-0")
        app.switches["fix-not-up-0"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        waitFor(app.switches["fix-not-up-0"].firstMatch, "value == '1'")

        // a stretch needs a start and an end
        reveal(app, "stretch-add")
        app.buttons["stretch-add"].tap()
        says(app, "form-error", "Pick a start and an end after it.")
        shot("sleep-52-fix-problem", app)
        reveal(app, "stretch-pet")
        app.buttons["stretch-pet"].tap()
        app.buttons["stretch-from-set"].tap()
        app.buttons["stretch-to-set"].tap()
        reveal(app, "stretch-add")
        app.buttons["stretch-add"].tap()
        XCTAssertTrue(app.staticTexts["Milo · 2:00 AM–2:15 AM"].waitForExistence(timeout: 5))
        XCTAssertFalse(el(app, "form-error").exists)
        shot("sleep-53-fix-stretch", app)
        app.buttons["fix-save"].tap()
        XCTAssertTrue(el(app, "fix-corrected").waitForExistence(timeout: 15))
        XCTAssertEqual(app.buttons["fix-open"].label, "Change my fixes")
        waitFor(el(app, "sleep-story"), "label CONTAINS \"didn't get up\"")
        XCTAssertTrue(el(app, "sleep-story").label.contains(" to 6:20 AM, "), el(app, "sleep-story").label)
        reveal(app, "fix-open")
        shot("sleep-54-fixed", app)

        let compare = Past.send("GET", "/api/people/p1/compare?date=\(Past.date(1))") as? [String: Any]
        let fix = try XCTUnwrap(compare?["fix"] as? [String: Any])
        XCTAssertEqual((fix["ups_wrong"] as? [Any])?.count, 1)
        XCTAssertEqual(((fix["stretches"] as? [[String: Any]])?.first)?["pet"] as? String, "demo_pet")
        XCTAssertNotNil(fix["out_at"] as? Double)
        XCTAssertNil(fix["woke_at"] as? Double, "only what was changed is sent")

        // each fix can be taken back, or all of them
        app.buttons["fix-open"].tap()
        XCTAssertTrue(app.staticTexts["from your fix"].waitForExistence(timeout: 10))
        reveal(app, "fix-was-up")
        XCTAssertTrue(app.staticTexts["You said you weren't up"].exists)
        shot("sleep-55-fix-again", app)
        app.buttons["fix-was-up"].tap()
        XCTAssertTrue(app.buttons["fix-was-up"].waitForNonExistence(timeout: 5))
        reveal(app, "fix-undo-all")
        app.buttons["fix-undo-all"].tap()
        XCTAssertTrue(el(app, "fix-corrected").waitForNonExistence(timeout: 15))
        waitFor(el(app, "sleep-story"), "label CONTAINS 'got up once'")

        // Cancel changes nothing
        reveal(app, "fix-open")
        app.buttons["fix-open"].tap()
        app.buttons["fix-cancel"].tap()
        XCTAssertTrue(app.navigationBars["Fix this night"].waitForNonExistence(timeout: 5))
    }

    // MARK: Review

    func testReviewAndSuggestions() {
        let manual = "manual-\(Past.date(1))-late", guide = "guide-bedtime-weeknights"
        let app = open()
        app.buttons["Review"].tap()
        XCTAssertTrue(el(app, "review-text").waitForExistence(timeout: 15))
        XCTAssertTrue(el(app, "review-text").label.hasPrefix("Your side followed the plan closely."))
        says(app, "review-by", "Written by a test model")
        says(app, "review-feel-said", "Tap how it felt. It tunes Autopilot.")
        shot("sleep-60-review", app)
        app.buttons["review-feel-cold"].tap()
        says(app, "review-feel-said", "Saved: too cold. If more nights feel cold, you get a suggestion here.")
        app.buttons["review-feel-right"].tap()
        says(app, "review-feel-said", "Saved: just right.")
        XCTAssertTrue(app.buttons["review-feel-right"].isSelected)
        app.buttons["review-why"].tap()
        XCTAssertTrue(el(app, "review-basis-0").waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["review-why"].label, "Hide what this is based on")
        shot("sleep-61-review-basis", app)

        reveal(app, "apply-\(manual)")
        XCTAssertEqual(el(app, "change-\(manual)").label, "72° → 70°")
        XCTAssertEqual(el(app, "change-\(guide)").label, "Bedtime 11:15 PM → 10:30 PM")
        XCTAssertFalse(app.buttons["never-\(guide)"].exists)
        shot("sleep-62-suggestions", app)
        app.buttons["apply-\(manual)"].tap()
        says(app, "done-\(manual)", "Applied for tonight")
        XCTAssertTrue(app.buttons["undo-\(manual)"].waitForExistence(timeout: 15))
        XCTAssertEqual(el(app, "change-\(manual)").label, "72° → 70°", "what was applied, not the next step down")
        reveal(app, "undo-\(manual)")
        XCTAssertTrue(app.staticTexts["Changes can be undone here for 7 days, or changed any time under Rhythm."].exists)
        shot("sleep-63-applied", app)
        // the Rhythm tab shows the change
        app.tabBars.buttons["Rhythm"].tap()
        waitFor(el(app, "phase-late"), "label CONTAINS ', 70°'")
        app.tabBars.buttons["Sleep"].tap()
        // coming back, it is not offered a second time (it would go another two degrees down)
        reveal(app, "Night")
        app.buttons["Night"].tap()
        app.buttons["Review"].tap()
        reveal(app, "apply-\(guide)")
        XCTAssertFalse(app.buttons["apply-\(manual)"].exists)
        reveal(app, "undo-\(manual)")
        app.buttons["undo-\(manual)"].tap()
        waitFor(el(app, "toast"), "label BEGINSWITH 'Undone: '")
        XCTAssertTrue(app.buttons["undo-\(manual)"].waitForNonExistence(timeout: 10))
        app.tabBars.buttons["Rhythm"].tap()
        waitFor(el(app, "phase-late"), "label CONTAINS ', 72°'")
        app.tabBars.buttons["Sleep"].tap()
        // undone, it can be put away for good; the other one for now
        reveal(app, "never-\(manual)")
        app.buttons["never-\(manual)"].tap()
        says(app, "done-\(manual)", "Won't suggest your own changes again. Turn it back on in Studio → Autopilot.")
        reveal(app, "later-\(guide)")
        app.buttons["later-\(guide)"].tap()
        says(app, "done-\(guide)", "Okay, not tonight")
        shot("sleep-64-put-away", app)

        // an earlier night has its feeling and its review, and no suggestions
        reveal(app, "night-older")
        el(app, "night-older").tap()
        says(app, "night-title", Past.label(2))
        says(app, "review-none", "Morning reviews are off. Turn them on in Studio → Autopilot (\"Every morning\").")
        XCTAssertFalse(app.staticTexts["Suggestions for tonight"].exists)
        shot("sleep-65-review-off", app)
    }

    func testOtherReviews() throws {
        let relay = try relayed()
        let app = open(relay)
        func page(_ more: [String: Any]) {
            var p: [String: Any] = ["date": Past.date(1), "last": true, "has_data": true, "feel": "warm", "review": NSNull(), "reviewing": false,
                                    "review_on": true, "basis": [], "suggestions": [], "applied": []]
            p.merge(more) { $1 }
            let text = json(p)
            relay.rule = { $0.hasPrefix("GET /api/people/p1/review") ? (200, text) : nil }
            app.buttons["History"].tap()
            app.buttons["Review"].tap()
        }
        page(["reviewing": true])
        says(app, "review-none", "Reviewing your night… This fills in by itself in a minute or two.")
        says(app, "suggestions-none", "Nothing to change tonight.")
        shot("sleep-66-reviewing", app)
        page(["applied": [["id": "x", "change": NSNull(), "ts": NSNull(), "can_undo": false]]])
        says(app, "review-none", "No review for this night.")
        says(app, "suggestions-none", "Nothing else to change tonight.")
        XCTAssertTrue(app.staticTexts["A suggestion was applied"].exists)
        XCTAssertTrue(app.staticTexts["Change it any time under Rhythm."].exists)
        shot("sleep-67-no-review", app)
        // what can't be done is said, and nothing is shown as done
        page(["suggestions": [["id": "s", "source": "suggestion", "kind": "warm", "title": "A little cooler", "detail": "Three warm nights.",
                               "proposal": ["rhythm_id": "weeknights", "phase_id": "gone", "field": "temp_c", "from": 20, "to": 19]]]])
        reveal(app, "apply-s")
        app.buttons["apply-s"].tap()
        waitFor(el(app, "toast"), "label BEGINSWITH \"Couldn't do that: \"")
        XCTAssertFalse(el(app, "done-s").exists)
        shot("sleep-68-not-applied", app)
    }

    // MARK: History

    func testHistory() {
        let app = open()
        app.buttons["History"].tap()
        XCTAssertTrue(el(app, "history-average").waitForExistence(timeout: 15))
        XCTAssertTrue(el(app, "history-average").label.hasPrefix("Last 4 nights: 8 h "), el(app, "history-average").label)
        says(app, "stage-history-title", "WHOOP stage totals")
        XCTAssertTrue(app.staticTexts["Nightly duration totals only; WHOOP does not provide stage timing for this chart."].exists)
        XCTAssertEqual(el(app, "stage-history-\(Past.date(3))").label, "\(Past.label(3)) · WHOOP stage totals: Deep 71 min, Light 231 min, REM 102 min, Awake 19 min")
        shot("sleep-70-history", app)
        XCTAssertTrue(el(app, "history-night-\(Past.date(4))").exists)
        XCTAssertFalse(app.buttons["history-night-\(Past.date(4))"].exists, "nothing to open for a night away")
        XCTAssertEqual(el(app, "history-night-\(Past.date(4))").label, "\(Past.label(4)), Away")
        XCTAssertTrue(el(app, "history-night-\(Past.date(6))").label.contains(", Nothing recorded"))
        XCTAssertTrue(el(app, "history-night-\(Past.date(2))").label.hasSuffix(", Too warm"))
        reveal(app, "history-night-\(Past.date(9))")
        shot("sleep-71-history-list", app)

        reveal(app, "history-applied")
        app.buttons["history-feel"].tap()
        XCTAssertTrue(el(app, "history-night-\(Past.date(4))").waitForNonExistence(timeout: 5))
        XCTAssertTrue(el(app, "history-night-\(Past.date(2))").exists)
        app.buttons["history-applied"].tap()
        says(app, "history-none", "No nights here yet.")
        shot("sleep-72-history-none", app)
        app.buttons["history-show-all"].tap()
        XCTAssertTrue(el(app, "history-night-\(Past.date(4))").waitForExistence(timeout: 5))

        // a night older than the week opens on its own page: its review, then the night itself
        let old = "history-night-\(Past.date(9))"
        reveal(app, old)
        el(app, old).tap()
        XCTAssertTrue(app.navigationBars[Past.label(9)].waitForExistence(timeout: 10))
        says(app, "review-feel-said", "Saved: just right.")
        shot("sleep-73-old-night-review", app)
        app.buttons["Night"].tap()
        waitFor(el(app, "sleep-story"), "label BEGINSWITH 'In bed '")
        shot("sleep-74-old-night", app)
        el(app, "night-older").tap()
        XCTAssertTrue(app.navigationBars[Past.label(10)].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(el(app, "history-average").waitForExistence(timeout: 10))
    }

    // MARK: Little or nothing to show

    func testANewHome() {
        Bed.sim(time: "15:00", left: false, right: false)
        let app = freshApp()
        connect(app)
        openTab(app, "Sleep")
        says(app, "sleep-empty", "Nothing recorded yet tonight.")
        says(app, "night-title", "Tonight")
        shot("sleep-80-new-home", app)
        app.buttons["Review"].tap()
        says(app, "night-title", "Last night")
        says(app, "suggestions-none", "Nothing to change tonight.")
        shot("sleep-81-new-home-review", app)
        app.buttons["History"].tap()
        says(app, "history-none", "No nights here yet.")
        XCTAssertFalse(app.buttons["history-show-all"].exists)
        shot("sleep-82-new-home-history", app)
    }

    func testWhenTheServerDoesNotAnswer() throws {
        let relay = try relayed()
        relay.rule = { $0.contains("/nights?") ? (500, "{}") : nil }
        let app = open(relay, title: false)
        says(app, "sleep-error", "Couldn't load your nights right now.")
        XCTAssertFalse(el(app, "night-title").exists, "no night to name")
        shot("sleep-83-no-nights", app)
        app.buttons["History"].tap()
        says(app, "sleep-error", "Couldn't load your nights right now.")
        relay.rule = { _ in nil }
        app.buttons["sleep-retry"].tap()
        XCTAssertTrue(el(app, "history-average").waitForExistence(timeout: 15))

        relay.rule = { $0.contains("/night?") ? (500, "{}") : nil }
        app.buttons["Night"].tap()
        says(app, "sleep-error", "Couldn't load this night right now.")
        says(app, "night-title", Past.label(1))
        shot("sleep-84-no-night", app)
        relay.rule = { $0.hasPrefix("POST ") ? (500, "{\"detail\":\"no\"}") : nil }
        app.buttons["sleep-retry"].tap()
        XCTAssertTrue(el(app, "sleep-story").waitForExistence(timeout: 15))
        says(app, "night-title", Past.label(1))

        // an answer that could not be saved is said, and not shown as given
        el(app, "night-older").tap()
        says(app, "night-title", Past.label(2))
        reveal(app, "rested-5")
        app.buttons["feel-cold"].tap()
        says(app, "toast", "Couldn't save that")
        XCTAssertFalse(app.buttons["feel-cold"].isSelected)
        XCTAssertTrue(app.buttons["feel-warm"].isSelected)

        relay.rule = { $0.contains("/review") ? (500, "{}") : nil }
        reveal(app, "night-older")
        app.buttons["Review"].tap()
        says(app, "sleep-error", "Couldn't load your nights right now.")

        // a list with nothing in it
        relay.rule = { $0.contains("/nights?") ? (200, "[]") : $0.contains("/night?") ? (500, "{}") : nil }
        app.terminate()
        let again = open(relay, title: false)
        XCTAssertTrue(again.staticTexts["No nights recorded yet."].waitForExistence(timeout: 15))
        shot("sleep-85-no-nights-yet", again)
    }

    func testAMakerStillRecordingAndAQuietNight() throws {
        let relay = try relayed()
        Past.send("PATCH", "/api/people/p1/settings", ["bed_stage_estimate": false])
        var night = Past.night(1)
        night["maker_recording"] = "Orion"
        night["moments"] = []
        night["stages"] = NSNull()
        night["ring"] = NSNull()
        night["naps"] = []
        let quiet = json(night)
        relay.rule = { $0.contains("/night?") ? (200, quiet) : $0.contains("/stages?") ? (200, "[]") : nil }
        let app = open(relay)
        says(app, "sleep-still-recording", "Orion is still recording this night, so its sleep stages aren't here yet. They arrive by themselves once Orion closes the night. To get them now, end sleep tracking in the Orion app, or have it ended with your night from now on:")
        XCTAssertEqual(app.buttons["setting-link-end-maker-session"].label, "End Orion's sleep tracking with my night")
        XCTAssertTrue(el(app, "sleep-no-stages").label.hasPrefix("No sleep stages for this night. They show here when"))
        reveal(app, "sleep-no-stages")
        shot("sleep-86-still-recording", app)
        XCTAssertFalse(el(app, "ring-title").exists)
        XCTAssertFalse(el(app, "naps-title").exists)
        reveal(app, "moments-none")
        says(app, "moments-none", "A quiet night: nothing changed.")
        shot("sleep-87-quiet-night", app)

        // the maker's stages arrive with the question for them: the night is read once more to follow
        let maker = json([["id": "orion", "label": "Orion", "kind": "orion", "totals": ["deep": 60, "light": 200, "rem": 90, "awake": 10],
                           "segments": [["start": 1_000_000, "end": 1_003_600, "stage": "deep"], ["start": 1_003_600, "end": 1_010_800, "stage": "light"]]]])
        relay.rule = { $0.contains("/night?") ? (200, quiet) : $0.contains("/stages?") ? (200, maker) : nil }
        let before = relay.count("GET /api/people/p1/night?")
        app.buttons["Review"].tap()
        reveal(app, "night-older")
        app.buttons["Night"].tap()
        says(app, "stages-from", "From Orion")
        XCTAssertGreaterThanOrEqual(relay.count("GET /api/people/p1/night?") - before, 3)
    }

    // MARK: How it looks

    func testInTheDarkInCelsius() {
        Past.send("PATCH", "/api/people/p1/settings", ["appearance": "dark", "units": "C", "clock": "24"])
        let app = open()
        XCTAssertTrue(el(app, "sleep-story").label.hasPrefix("In bed 22:"), el(app, "sleep-story").label)
        shot("sleep-90-dark-night", app)
        reveal(app, "stages-from")
        shot("sleep-91-dark-stages", app)
        reveal(app, "night-chart")
        shot("sleep-92-dark-chart", app)
        reveal(app, "ring-trend")
        XCTAssertEqual(el(app, "ring-temp_dev").label, "+0.2 °C")
        shot("sleep-93-dark-ring", app)
        reveal(app, "fix-open")
        shot("sleep-94-dark-fix-card", app)
        app.buttons["fix-open"].tap()
        XCTAssertTrue(app.navigationBars["Fix this night"].waitForExistence(timeout: 10))
        shot("sleep-95-dark-fix", app)
        app.buttons["fix-cancel"].tap()
        reveal(app, "sleep-note")
        shot("sleep-96-dark-check-in", app)
        reveal(app, "History")
        app.buttons["History"].tap()
        XCTAssertTrue(el(app, "history-average").waitForExistence(timeout: 15))
        shot("sleep-97-dark-history", app)
        app.buttons["Review"].tap()
        XCTAssertTrue(el(app, "review-text").waitForExistence(timeout: 15))
        shot("sleep-98-dark-review", app)
    }

    func testWithLargeText() {
        let app = XCUIApplication()
        app.launchArguments += ["--et-reset", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        enter(app, Past.address)
        says(app, "night-title", Past.label(1))
        var n = 0
        func page(_ name: String, _ screens: Int) {
            for _ in 0..<screens {
                n += 1
                shot(String(format: "sleep-large-%02d-%@", n, name), app)
                app.swipeUp()
            }
        }
        page("night", 11)
        reveal(app, "fix-open")
        app.buttons["fix-open"].tap()
        XCTAssertTrue(app.navigationBars["Fix this night"].waitForExistence(timeout: 10))
        page("fix", 3)
        app.buttons["fix-cancel"].tap()
        reveal(app, "Review")
        app.buttons["Review"].tap()
        XCTAssertTrue(el(app, "review-text").waitForExistence(timeout: 15))
        page("review", 4)
        reveal(app, "History")
        app.buttons["History"].tap()
        XCTAssertTrue(el(app, "history-average").waitForExistence(timeout: 15))
        page("history", 4)
    }

    // MARK: Getting there

    private func relayed() throws -> SleepRelay {
        let r = try SleepRelay(to: Past.address)
        relay = r
        return r
    }

    /// The app on its Sleep tab, connected straight to the server with the nights, or through the relay.
    private func open(_ relay: SleepRelay? = nil, title: Bool = true, file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = freshApp()
        enter(app, relay.map { "127.0.0.1:\($0.port)" } ?? Past.address, file: file, line: line)
        if title { waitFor(el(app, "night-title"), "label != '…'", timeout: 45, file: file, line: line) }
        return app
    }

    private func enter(_ app: XCUIApplication, _ address: String, file: StaticString = #filePath, line: UInt = #line) {
        typeServer(app, address, file: file, line: line)
        let who = app.buttons["who-p1"]
        XCTAssertTrue(who.waitForExistence(timeout: 25), "who is using this phone", file: file, line: line)
        if !who.isHittable { app.swipeUp() }
        who.tap()
        let tab = app.tabBars.buttons["Sleep"]
        XCTAssertTrue(tab.waitForExistence(timeout: 25), "the tabs", file: file, line: line)
        openTab(app, "Sleep", file: file, line: line)
        XCTAssertTrue(el(app, "screen-title").waitForExistence(timeout: 10), "Sleep", file: file, line: line)
    }

    private func el(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Wait until an element says exactly this.
    private func says(_ app: XCUIApplication, _ id: String, _ text: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) {
        let e = el(app, id)
        let said = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@", text), object: e)
        if XCTWaiter().wait(for: [said], timeout: timeout) != .completed {
            XCTFail("\(id) should say \"\(text)\" but \(e.exists ? "says \"\(e.label)\"" : "is not there")", file: file, line: line)
        }
    }

    /// Scroll up or down until an element (by its id, or a button by its name) is well inside the screen.
    private func reveal(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let e = el(app, id).exists ? el(app, id) : app.buttons[id].firstMatch
        XCTAssertTrue(e.waitForExistence(timeout: 15), "\(id) is on the page", file: file, line: line)
        let screen = app.windows.firstMatch.frame
        let keyboard = app.keyboards.firstMatch
        for _ in 0..<25 {
            settle(e)
            let f = e.frame
            // what is under the keyboard is not on the screen, and a finger on the keys (or the words above them) scrolls nothing
            let low: CGFloat = keyboard.exists ? min(0.86, (keyboard.frame.minY - 50) / screen.height) : 0.86
            let middle = min(max(f.midY, f.minY + 20), f.maxY)
            if middle > screen.height * 0.14 && min(f.maxY, f.minY + screen.height * 0.6) < screen.height * low && e.isHittable { return }
            let up = f.midY > screen.height * min(0.5, low - 0.1)
            let far = abs(f.midY - screen.height * 0.5) > screen.height * 0.8
            let from: CGFloat = up ? min(0.7, low - 0.03) : 0.35
            let to: CGFloat = up ? (far ? 0.2 : min(0.5, low - 0.2)) : (far ? 0.85 : 0.55)
            let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: from))
            let b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: to))
            a.press(forDuration: 0.05, thenDragTo: b, withVelocity: far ? .fast : .default, thenHoldForDuration: far ? 0 : 0.1)
        }
        XCTFail("\(id) could not be scrolled to: \(e.frame)", file: file, line: line)
    }

    /// A finger along a chart.
    private func slide(_ chart: XCUIElement) {
        let y = 0.5
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: y))
            .press(forDuration: 0.6, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: y)), withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    // MARK: Numbers as the app writes them

    private func hours(_ v: Any?) -> String {
        let m = (v as? NSNumber)?.intValue ?? -1
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }
    private func plain(_ v: Any?) -> String { (v as? NSNumber)?.stringValue ?? "?" }
    private func clock(_ night: [String: Any], moment i: Int) -> String {
        let moments = night["moments"] as? [[String: Any]] ?? []
        return clock((moments.indices.contains(i) ? moments[i]["ts"] as? Double : nil) ?? 0)
    }
    private func clock(_ ts: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/New_York")
        f.dateFormat = "h:mm a"
        return f.string(from: Date(timeIntervalSince1970: ts))
    }
    private func json(_ value: Any) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: value)) ?? Data(), as: UTF8.self) }
}

/// The server with two weeks of nights, asked directly. Nights are counted back from the morning the tests start at.
private enum Past {
    static let address: String = {
        let v = ProcessInfo.processInfo.environment["ET_TEST_NIGHTS_SERVER"] ?? ""
        return v.isEmpty ? "127.0.0.1:8792" : v
    }()

    /// The night with a review is the last one of the two weeks; the tests start on the morning after it.
    private static let last: String = {
        let nights = send("GET", "/api/people/p1/nights?count=30") as? [[String: Any]] ?? []
        return nights.first { $0["reviewed"] as? Bool == true }?["date"] as? String ?? "2000-01-01"
    }()
    private static let days: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func date(_ back: Int) -> String { days.string(from: (days.date(from: last) ?? Date()).addingTimeInterval(Double(1 - back) * 86400)) }

    /// "Mon, Dec 28": how the server names a night.
    static func label(_ back: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "EEE, MMM d"
        return f.string(from: days.date(from: date(back)) ?? Date())
    }

    static func night(_ back: Int) -> [String: Any] { send("GET", "/api/people/p1/night?date=\(date(back))") as? [String: Any] ?? [:] }

    /// The simulated bed's clock on that day, and who is in it.
    static func at(_ time: String, left: Bool = false, speed: Double = 1) {
        send("POST", "/api/sim", ["jump_to": "\(date(0))T\(time)", "presence": ["left": left, "right": false], "scripted": false, "speed": speed])
    }
    static func speed(_ speed: Double) { send("POST", "/api/sim", ["speed": speed]) }

    @discardableResult
    static func send(_ method: String, _ path: String, _ body: [String: Any]? = nil, file: StaticString = #filePath, line: UInt = #line) -> Any? {
        var r = URLRequest(url: URL(string: "http://\(address)\(path)")!)
        r.httpMethod = method
        r.timeoutInterval = 60
        r.setValue("1", forHTTPHeaderField: "X-Embertide")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        let done = DispatchSemaphore(value: 0)
        var answer: Any?
        var problem: String?
        // a connection of its own: one kept from before may have been closed by the server while the runner stalled
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        session.dataTask(with: r) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error { problem = error.localizedDescription }
            else if !(200..<300).contains(status) { problem = "\(status) \(String(decoding: data ?? Data(), as: UTF8.self))" }
            else { answer = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } }
            done.signal()
        }.resume()
        done.wait()
        if let problem { XCTFail("\(method) \(path): \(problem)", file: file, line: line) }
        return answer
    }
}

/// Between the app and the server: everything goes through as it is, except the requests a rule answers itself.
private final class SleepRelay: @unchecked Sendable {
    private let queue = DispatchQueue(label: "sleep-relay")
    private let listener: NWListener
    private let host: NWEndpoint.Host
    private let to: NWEndpoint.Port
    private var asked: [String] = []
    private var answers: (String) -> (Int, String)? = { _ in nil }

    /// Status and body for a request, given as "GET /api/people/p1/night?date=2026-11-05"; nil lets it through.
    var rule: (String) -> (Int, String)? {
        get { queue.sync { answers } }
        set { queue.sync { answers = newValue } }
    }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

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
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success, "the relay is listening")
    }

    func stop() { listener.cancel() }

    /// How many requests so far start like this.
    func count(_ start: String) -> Int { queue.sync { asked.filter { $0.hasPrefix(start) }.count } }

    private func read(_ c: NWConnection, _ before: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return c.cancel() }
            let bytes = before + (data ?? Data())
            guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
                // 0x16 begins an encrypted connection, which the test server does not speak
                if done || error != nil || bytes.first == 0x16 { c.cancel() } else { self.read(c, bytes) }
                return
            }
            var head = String(decoding: bytes[..<end.lowerBound], as: UTF8.self)
            let what = head.split(separator: " ", maxSplits: 2).prefix(2).joined(separator: " ")
            // one request for each connection, so that the rule sees every one of them
            head = head.replacingOccurrences(of: "\r\nConnection: keep-alive", with: "\r\nConnection: close", options: .caseInsensitive)
            self.asked.append(what)
            if let (status, body) = self.answers(what) {
                let text = "HTTP/1.1 \(status) Answer\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                c.send(content: Data(text.utf8), completion: .contentProcessed { _ in c.cancel() })
            } else {
                let server = NWConnection(host: self.host, port: self.to, using: .tcp)
                server.start(queue: self.queue)
                server.send(content: Data(head.utf8) + bytes[end.lowerBound...], completion: .contentProcessed { _ in })
                self.pipe(c, server)
                self.pipe(server, c)
            }
        }
    }

    private func pipe(_ a: NWConnection, _ b: NWConnection) {
        a.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            let over = done || error != nil
            b.send(content: data, completion: .contentProcessed { _ in
                if over { a.cancel(); b.cancel() } else { self.pipe(a, b) }
            })
        }
    }
}
