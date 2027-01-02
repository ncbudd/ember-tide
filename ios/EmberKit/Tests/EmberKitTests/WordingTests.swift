import XCTest
@testable import EmberKit

final class WordingTests: XCTestCase {
    func testWeightUnitsAndFormatting() {
        XCTAssertEqual(Fmt.weightUnit(nil), .lb)
        XCTAssertEqual(Fmt.weightUnit(PersonSettings()), .lb)
        XCTAssertEqual(Fmt.weightUnit(PersonSettings(units: "F")), .lb)
        XCTAssertEqual(Fmt.weightUnit(PersonSettings(units: "C")), .kg)
        XCTAssertEqual(Fmt.weightUnit(PersonSettings(units: "C", weightUnits: "auto")), .kg)
        XCTAssertEqual(Fmt.weightUnit(PersonSettings(units: "F", weightUnits: "kg")), .kg)
        XCTAssertEqual(Fmt.weightUnit(PersonSettings(units: "C", weightUnits: "lb")), .lb)

        XCTAssertEqual(Fmt.kgTo(10, .kg), 10)
        XCTAssertEqual(Fmt.kgTo(10, .lb), 22.0462, accuracy: 1e-9)
        XCTAssertEqual(Fmt.toKg(10, .kg), 10)
        XCTAssertEqual(Fmt.toKg(22.0462, .lb), 10, accuracy: 1e-9)

        XCTAssertEqual(Fmt.weight(75, .kg), "75 kg")
        XCTAssertEqual(Fmt.weight(75, .lb), "165 lb")
        XCTAssertEqual(Fmt.weight(75, .lb, digits: 1), "165.3 lb")
        XCTAssertEqual(Fmt.weight(nil, .lb), "—")
        XCTAssertEqual(Fmt.weight(.nan, .kg), "—")
        XCTAssertEqual(Fmt.weight(.infinity, .lb), "—")
    }

    func testColorsAndColorKey() {
        XCTAssertEqual(Fmt.colors.count, 7)
        XCTAssertEqual(Fmt.colors.map(\.key), ["teal", "orange", "blue", "violet", "rose", "green", "gold"])
        XCTAssertEqual(Fmt.colors.map(\.name), ["Teal", "Orange", "Blue", "Violet", "Rose", "Green", "Gold"])

        let leftDefault = PersonView(id: "p1", name: "Alex", zone: "left", settings: PersonSettings(), night: NightView())
        let rightDefault = PersonView(id: "p2", name: "Sam", zone: "right", settings: PersonSettings(), night: NightView())
        let pickedRose = PersonView(id: "p3", name: "Jo", zone: "left", settings: PersonSettings(color: "rose"), night: NightView())
        let emptyPick = PersonView(id: "p4", name: "Lee", zone: "left", settings: PersonSettings(color: ""), night: NightView())
        XCTAssertEqual(Fmt.colorKey(leftDefault), "teal")
        XCTAssertEqual(Fmt.colorKey(rightDefault), "orange")
        XCTAssertEqual(Fmt.colorKey(pickedRose), "rose")
        XCTAssertEqual(Fmt.colorKey(emptyPick), "teal")
    }

    func testAnOddReadingFromAnEmptySideIsNotShown() {
        func at(_ present: Bool?, _ hr: Double?, _ br: Double?) -> [Double?] {
            let p = PresenceState(present: present, hr: hr, br: br)
            return [p.shownHR, p.shownBR]
        }
        XCTAssertEqual(at(false, 60, 14), [nil, nil])
        XCTAssertEqual(at(true, 60, 14), [60, 14])
        XCTAssertEqual(at(nil, 60, nil), [60, nil])
        XCTAssertEqual(at(true, 0, 0), [nil, nil])
    }

    func testIsNight() {
        let wake = 10_000.0
        let rhythm = PersonView(
            id: "p1", name: "Alex", zone: "left",
            settings: PersonSettings(),
            night: NightView(state: "rhythm"),
            schedule: ScheduleView(wake: wake)
        )
        let hold = PersonView(
            id: "p1", name: "Alex", zone: "left",
            settings: PersonSettings(),
            night: NightView(state: "out_of_bed_hold"),
            schedule: ScheduleView(wake: wake)
        )
        let waiting = PersonView(
            id: "p1", name: "Alex", zone: "left",
            settings: PersonSettings(),
            night: NightView(state: "waiting"),
            schedule: ScheduleView(wake: wake)
        )
        let noSchedule = PersonView(
            id: "p1", name: "Alex", zone: "left",
            settings: PersonSettings(),
            night: NightView(state: "rhythm")
        )

        XCTAssertTrue(Fmt.isNight(rhythm, Snapshot(now: wake - 901, people: [rhythm])))
        XCTAssertTrue(Fmt.isNight(hold, Snapshot(now: wake - 901, people: [hold])))
        XCTAssertFalse(Fmt.isNight(rhythm, Snapshot(now: wake - 900, people: [rhythm])))
        XCTAssertFalse(Fmt.isNight(waiting, Snapshot(now: wake - 3600, people: [waiting])))
        XCTAssertFalse(Fmt.isNight(noSchedule, Snapshot(now: wake - 3600, people: [noSchedule])))
    }

    func testContextText() {
        let us = Locale(identifier: "en_US")
        let tz = "America/New_York"
        let ts2215 = 1_798_600_500.0        // 2026-12-29 22:15 in New York
        let ts0600 = 1_798_628_400.0        // 2026-12-30 06:00 in New York

        XCTAssertNil(Fmt.contextText(NightView(), now: ts2215, tz: tz, style: .twelve, locale: us))

        let startedHeadingHome = NightView(
            started: true,
            context: NightContext(etaMin: 10, headingHome: true)
        )
        XCTAssertNil(Fmt.contextText(startedHeadingHome, now: ts2215, tz: tz, style: .twelve, locale: us))

        let headingHome = NightView(
            started: false,
            context: NightContext(etaMin: 12.5, headingHome: true)
        )
        XCTAssertEqual(
            Fmt.contextText(headingHome, now: ts2215, tz: tz, style: .twelve, locale: us),
            "On the way home · about 13 min"
        )

        let almostHome = NightView(
            started: false,
            context: NightContext(etaMin: 0.3, headingHome: true)
        )
        XCTAssertEqual(
            Fmt.contextText(almostHome, now: ts2215, tz: tz, style: .twelve, locale: us),
            "On the way home · about 1 min"
        )

        let awayAuto = NightView(state: "away", started: false, context: NightContext())
        XCTAssertEqual(
            Fmt.contextText(awayAuto, now: ts2215, tz: tz, style: .twelve, locale: us),
            "Not home yet · pre-condition waits"
        )

        let awayExplicit = NightView(
            state: "away", started: false,
            away: AwayState(since: ts2215 - 3600),
            context: NightContext()
        )
        XCTAssertNil(Fmt.contextText(awayExplicit, now: ts2215, tz: tz, style: .twelve, locale: us))

        let outEvent = NightView(
            started: false,
            context: NightContext(busyUntil: ts2215 + 3600, eventEnd: ts2215)
        )
        XCTAssertEqual(
            Fmt.contextText(outEvent, now: ts2215 - 600, tz: tz, style: .twelve, locale: us),
            "Out until 10:15 PM"
        )

        let outBusy = NightView(
            started: false,
            context: NightContext(busyUntil: ts2215)
        )
        XCTAssertEqual(
            Fmt.contextText(outBusy, now: ts2215 - 600, tz: tz, style: .twentyFour, locale: us),
            "Out until 22:15"
        )

        let earlyStart = NightView(
            started: false,
            context: NightContext(eventEnd: ts2215 - 60, earlyStart: ts0600)
        )
        XCTAssertEqual(
            Fmt.contextText(earlyStart, now: ts2215, tz: tz, style: .twelve, locale: us),
            "Early start tomorrow · 6:00 AM · from your calendar"
        )
    }

    func testInUnits() {
        let sample = "Moved +0.4 °C to 24.1 °C (+2.5) within 33.1–34.0 °C (±1.5 °C, base 20 °C)"
        XCTAssertEqual(Fmt.inUnits(sample, fahrenheit: false), sample)
        XCTAssertEqual(
            Fmt.inUnits(sample, fahrenheit: true),
            "Moved +0.7 °F to 75.4 °F (+4.5) within 91.6–93.2 °F (±2.7 °F, base 68.0 °F)"
        )
        XCTAssertEqual(Fmt.inUnits("-1.0 °C", fahrenheit: true), "-1.8 °F")
        XCTAssertEqual(Fmt.inUnits("20.0 °C (-1.5)", fahrenheit: true), "68.0 °F (-2.7)")
        XCTAssertEqual(Fmt.inUnits("No temperatures here", fahrenheit: true), "No temperatures here")
    }

    func testWakeSourceText() {
        XCTAssertEqual(Fmt.wakeSourceText("alarm"), "from your alarm")
        XCTAssertEqual(Fmt.wakeSourceText("calendar"), "from your calendar")
        XCTAssertEqual(Fmt.wakeSourceText("hand"), "set by hand")
        XCTAssertNil(Fmt.wakeSourceText(nil))
        XCTAssertNil(Fmt.wakeSourceText("other"))
    }

    func testHm12() {
        let us = Locale(identifier: "en_US")
        let de = Locale(identifier: "de_DE")
        let fr = Locale(identifier: "fr_FR")

        XCTAssertEqual(Fmt.hm12("22:15", style: .twelve, locale: us), "10:15 PM")
        XCTAssertEqual(Fmt.hm12("22:15", style: .twentyFour, locale: us), "22:15")
        XCTAssertEqual(Fmt.hm12("00:00", style: .twelve, locale: us), "12:00 AM")
        XCTAssertEqual(Fmt.hm12("00:00", style: .twentyFour, locale: us), "00:00")
        XCTAssertEqual(Fmt.hm12("12:00", style: .twelve, locale: us), "12:00 PM")
        XCTAssertEqual(Fmt.hm12("7:05", style: .twelve, locale: us), "7:05 AM")
        XCTAssertEqual(Fmt.hm12("7:05", style: .twentyFour, locale: us), "07:05")
        XCTAssertEqual(Fmt.hm12("22:15", style: .auto, locale: us), "10:15 PM")
        XCTAssertEqual(Fmt.hm12("22:15", style: .auto, locale: de), "22:15")
        XCTAssertEqual(Fmt.hm12("22:15", style: .auto, locale: fr), "22:15")
        XCTAssertEqual(Fmt.hm12("invalid", style: .twelve, locale: us), "invalid")
    }

    func testSourceText() {
        XCTAssertEqual(Fmt.sourceText("widget"), "from the widget")
        XCTAssertEqual(Fmt.sourceText("tile"), "from the quick settings tile")
        XCTAssertEqual(Fmt.sourceText("watch"), "from the watch")
        XCTAssertEqual(Fmt.sourceText("notification"), "from a notification")
        XCTAssertEqual(Fmt.sourceText("dial"), "from the bedside dial")
        XCTAssertEqual(Fmt.sourceText("ha"), "from a bedside dial or Home Assistant")
        XCTAssertEqual(Fmt.sourceText("voice"), "by voice")
        XCTAssertEqual(Fmt.sourceText("keyboard"), "from the keyboard")
        XCTAssertEqual(Fmt.sourceText("launcher"), "from a launcher shortcut")
        XCTAssertEqual(Fmt.sourceText("autopilot"), "by Autopilot")
        XCTAssertEqual(Fmt.sourceText("studio"), "from Studio")
        XCTAssertEqual(Fmt.sourceText("suggestion"), "from a suggestion")
        XCTAssertEqual(Fmt.sourceText("guide"), "from a suggestion")
        XCTAssertEqual(Fmt.sourceText("schedule"), "on schedule")
        XCTAssertNil(Fmt.sourceText("app"))
        XCTAssertNil(Fmt.sourceText(nil))
    }

    func testNightsText() {
        XCTAssertEqual(Fmt.nightsText([0, 1, 2, 3, 4, 5, 6]), "Every night")
        XCTAssertEqual(Fmt.nightsText([6, 0, 1, 2, 3]), "Sun–Thu nights")
        XCTAssertEqual(Fmt.nightsText([3, 2, 1, 0, 6]), "Sun–Thu nights")
        XCTAssertEqual(Fmt.nightsText([4, 5]), "Fri & Sat nights")
        XCTAssertEqual(Fmt.nightsText([0, 2, 4]), "Mon, Wed, Fri nights")
        XCTAssertEqual(Fmt.nightsText([6, 0, 1, 4, 5]), "Sun–Tue, Fri & Sat nights")
        XCTAssertEqual(Fmt.nightsText([2]), "Wed nights")
    }

    func testAStartTakenBackNamesThePet() {
        XCTAssertEqual(Fmt.eventText(["kind": "start_taken_back", "pet": "Rufus"]), "Night start taken back: it was probably Rufus")
        XCTAssertEqual(Fmt.eventText(["kind": "start_taken_back", "pet": ""]), "Night start taken back: it was probably a pet")
        XCTAssertEqual(Fmt.eventText(["kind": "start_taken_back"]), "Night start taken back: it was probably a pet")
    }

    func testEventText() {
        XCTAssertEqual(Fmt.eventText(["kind": "hot_flash", "minutes": 14.5]), "Hot flash · 15 min")
        XCTAssertEqual(Fmt.eventText(["kind": "cold_flash"]), "Cold flash")
        XCTAssertEqual(Fmt.eventText(["kind": "flash_extended"]), "Flash made 5 min longer")
        XCTAssertEqual(Fmt.eventText(["kind": "flash_stopped"]), "Flash stopped")

        XCTAssertEqual(
            Fmt.eventText(["kind": "adjust", "delta_c": .number(-10.0 / 9.0)], fahrenheit: true),
            "Made cooler (-2°)"
        )
        XCTAssertEqual(
            Fmt.eventText(["kind": "adjust", "delta_c": 0.5], fahrenheit: false),
            "Made warmer (+0.5°)"
        )
        XCTAssertEqual(Fmt.eventText(["kind": "adjust"]), "Temperature changed")
        XCTAssertEqual(Fmt.eventText(["kind": "adjust_cleared"]), "Back to the rhythm")
        XCTAssertEqual(Fmt.eventText(["kind": "adjust_ended"]), "Change ended, back to the rhythm")

        XCTAssertEqual(Fmt.eventText(["kind": "rhythm_started", "reason": "schedule"]), "Night started on schedule")
        XCTAssertEqual(Fmt.eventText(["kind": "rhythm_started"]), "In bed · night started")
        XCTAssertEqual(Fmt.eventText(["kind": "rhythm_restarted"]), "Back in bed · night started again from the beginning")
        XCTAssertEqual(Fmt.eventText(["kind": "rhythm_changed"]), "Rhythm edited")
        XCTAssertEqual(Fmt.eventText(["kind": "tonight_skip"]), "Turned off for the night")
        XCTAssertEqual(Fmt.eventText(["kind": "tonight_end"]), "Night ended by hand")
        XCTAssertEqual(
            Fmt.eventText(["kind": "maker_session_ended", "ok": false]),
            "Orion's sleep tracking could not be ended"
        )
        XCTAssertEqual(
            Fmt.eventText(["kind": "maker_session_ended", "ok": true]),
            "Orion's sleep tracking ended with your night"
        )
        XCTAssertEqual(Fmt.eventText(["kind": "lie_in_paused"]), "Up while lying in · side off")
        XCTAssertEqual(Fmt.eventText(["kind": "lie_in_resumed"]), "Back in bed · lying in carried on")
        XCTAssertEqual(
            Fmt.eventText(["kind": "back_in_bed"]),
            "In bed again after the night ended · your side came back on"
        )
        XCTAssertEqual(Fmt.eventText(["kind": "back_in_bed_ended"]), "Up again · side off")
        XCTAssertEqual(Fmt.eventText(["kind": "tonight_resume"]), "Turned back on")
        XCTAssertEqual(Fmt.eventText(["kind": "tonight_pause", "minutes": 30]), "Paused · 30 min")
        XCTAssertEqual(Fmt.eventText(["kind": "tonight_start_now"]), "Started by hand")
        XCTAssertEqual(Fmt.eventText(["kind": "tonight_delay", "minutes": 20]), "Start delayed · 20 min")
        XCTAssertEqual(Fmt.eventText(["kind": "wake_from_alarm"]), "Wake time set from the phone's alarm")
        XCTAssertEqual(Fmt.eventText(["kind": "tonight_timer", "minutes": 45]), "On by hand with a timer · 45 min")
        XCTAssertEqual(Fmt.eventText(["kind": "timer"]), "On by hand with a timer")

        XCTAssertEqual(Fmt.eventText(["kind": "home_changed", "home": false]), "Left home")
        XCTAssertEqual(Fmt.eventText(["kind": "home_changed", "home": true]), "Back home")
        XCTAssertEqual(Fmt.eventText(["kind": "home_changed"]), "Home or away not known")

        XCTAssertEqual(Fmt.eventText(["kind": "feel", "feel": "too_hot"]), "Said it feels too warm")
        XCTAssertEqual(Fmt.eventText(["kind": "feel", "feel": "too_cold"]), "Said it feels too cold")
        XCTAssertEqual(Fmt.eventText(["kind": "feel"]), "Said it feels")
        XCTAssertEqual(Fmt.eventText(["kind": "feedback"]), "Morning check-in")

        XCTAssertEqual(Fmt.eventText(["kind": "autopilot", "status": "applied"]), "Autopilot made a small change")
        XCTAssertEqual(Fmt.eventText(["kind": "autopilot", "status": "suggested"]), "Autopilot suggested a change")
        XCTAssertEqual(Fmt.eventText(["kind": "autopilot"]), "Autopilot checked in")

        XCTAssertEqual(Fmt.eventText(["kind": "notification", "title": "Bed ready"]), "Sent: Bed ready")
        XCTAssertEqual(Fmt.eventText(["kind": "notification"]), "Notification sent")
        XCTAssertEqual(
            Fmt.eventText(["kind": "notification_action", "label": "Snooze"]),
            "Tapped \u{201C}Snooze\u{201D} in a notification"
        )
        XCTAssertEqual(Fmt.eventText(["kind": "notification_action"]), "Tapped a notification button")

        XCTAssertEqual(
            Fmt.eventText(["kind": "pet_suspected", "pet": "Milo", "with_person": false, "zone": "left"]),
            "Looked like Milo on the left side, ignored"
        )
        XCTAssertEqual(
            Fmt.eventText(["kind": "pet_suspected", "pet": "", "with_person": true, "zone": "left"], bedFromFoot: true),
            "Looked like a pet joined someone on the right side, ignored"
        )
        XCTAssertEqual(Fmt.eventText(["kind": "pet_cleared", "zone": "right"]), "Pet gone from the right side")
        XCTAssertEqual(Fmt.eventText(["kind": "guest_started", "zone": "left"]), "Guest on the left side")
        XCTAssertEqual(Fmt.eventText(["kind": "guest_stopped", "zone": "right"]), "Guest left the right side")
        XCTAssertEqual(Fmt.eventText(["kind": "guest_side_off"]), "Guest side turned off")
        XCTAssertEqual(Fmt.eventText(["kind": "sides_swapped"]), "Sides swapped")

        XCTAssertEqual(
            Fmt.eventText(["kind": "device_health", "name": "Radar", "status": "ok"]),
            "Radar: working normally again"
        )
        XCTAssertEqual(Fmt.eventText(["kind": "device_health"]), "A device: acting oddly")

        XCTAssertEqual(
            Fmt.eventText(["kind": "leak_detected", "sensor": "Under bed"]),
            "Leak detected (Under bed): bed turned off"
        )
        XCTAssertEqual(
            Fmt.eventText(["kind": "leak_detected", "sensor": ""]),
            "Leak detected (water sensor): bed turned off"
        )
        XCTAssertEqual(Fmt.eventText(["kind": "leak_cleared"]), "Leak hold cleared")
        XCTAssertEqual(Fmt.eventText(["kind": "account_created"]), "Account created")
        XCTAssertEqual(Fmt.eventText(["kind": "account_deleted"]), "Account deleted")
        XCTAssertEqual(Fmt.eventText(["kind": "console"]), "Bed console command")

        XCTAssertEqual(Fmt.eventText(["kind": "care", "action": "done"]), "Care job marked done")
        XCTAssertEqual(Fmt.eventText(["kind": "care", "action": "snooze"]), "Care job put off")
        XCTAssertEqual(Fmt.eventText(["kind": "care", "action": "edit"]), "Care job changed")
        XCTAssertEqual(Fmt.eventText(["kind": "care", "action": "add"]), "Care job added")
        XCTAssertEqual(Fmt.eventText(["kind": "care", "action": "delete"]), "Care job removed")
        XCTAssertEqual(Fmt.eventText(["kind": "care", "action": "other"]), "Care list changed")

        XCTAssertEqual(Fmt.eventText(["kind": "hub_action", "action": "light"]), "Hub light changed")
        XCTAssertEqual(Fmt.eventText(["kind": "hub_action", "action": "quiet_fan"]), "Hub fan setting changed")
        XCTAssertEqual(Fmt.eventText(["kind": "hub_action", "action": "restart"]), "Hub restart requested")
        XCTAssertEqual(Fmt.eventText(["kind": "hub_action", "action": "water_fill"]), "Hub fill mode started")
        XCTAssertEqual(Fmt.eventText(["kind": "hub_action"]), "Hub maintenance")

        XCTAssertEqual(Fmt.eventText(["kind": "bed_firmware_updated"]), "Bed firmware updated")
    }

    func testLimitPhaseNote() {
        XCTAssertNil(Fmt.limitPhaseNote(nil, boundC: 18.89, direction: .below, fahrenheit: true))
        XCTAssertNil(Fmt.limitPhaseNote([], boundC: 18.89, direction: .below, fahrenheit: true))

        // 18.7 °C = 65.66 °F -> rounds to 66 °F, matching bound 18.89 °C = 66.002 °F -> 66 °F
        let withinDisplay = [PhaseView(id: "p1", name: "Deep", tempC: 18.7)]
        XCTAssertNil(Fmt.limitPhaseNote(withinDisplay, boundC: 18.89, direction: .below, fahrenheit: true))

        let coolPhases = [
            PhaseView(id: "p1", name: "Fall asleep", tempC: 18.33),  // 65°
            PhaseView(id: "p2", name: "Deep", tempC: 17.78),         // 64°
        ]
        XCTAssertEqual(
            Fmt.limitPhaseNote(coolPhases, boundC: 18.89, direction: .below, fahrenheit: true),
            "Your rhythm goes below this (Deep 64°). Autopilot won't go past it; your own rhythm still can."
        )

        let warmPhases = [
            PhaseView(id: "p1", name: "Wake", tempC: 24.0),
            PhaseView(id: "p2", name: "Warm up", tempC: 25.0),
        ]
        XCTAssertEqual(
            Fmt.limitPhaseNote(warmPhases, boundC: 23.0, direction: .above, fahrenheit: false),
            "Your rhythm goes above this (Warm up 25°). Autopilot won't go past it; your own rhythm still can."
        )
    }
}
