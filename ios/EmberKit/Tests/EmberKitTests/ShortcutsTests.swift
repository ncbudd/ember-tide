import Foundation
import XCTest
@testable import EmberKit

final class ShortcutsTests: XCTestCase {
    private let us = Locale(identifier: "en_US")

    private func makeShared(
        server: String = "https://sleep.example.com",
        token: String = "tok",
        person: String? = "p1",
        accountPerson: String? = nil,
        authEnabled: Bool? = true
    ) -> SharedSession {
        let shared = SharedSession(plain: MemoryStore(), secret: MemoryStore())
        shared.session.server = server
        shared.session.token = token
        shared.session.person = person
        shared.accountPerson = accountPerson
        shared.authEnabled = authEnabled
        return shared
    }

    private func decodeSnapshot(_ json: String) throws -> Snapshot {
        try EmberJSON.decode(Snapshot.self, from: Data(json.utf8))
    }

    private func customSnapshotJSON(
        now: Double = 1798601770,
        online: Bool = true,
        leakHold: String = "null",
        layout: String = "null",
        people: String
    ) -> String {
        """
        {
          "now": \(now),
          "tz": "America/New_York",
          "system": {"driver": "sim", "online": \(online)},
          "household": {"min_c": 10.0, "max_c": 45.0},
          "leak_hold": \(leakHold),
          "layout": \(layout),
          "people": [\(people)]
        }
        """
    }

    private func personJSON(
        id: String = "p1",
        name: String = "Alex",
        zone: String = "left",
        units: String = "F",
        clock: String = "auto",
        color: String = "",
        night: String,
        bed: String = #"{"on": true, "setpoint_c": 20.0, "measured_c": 21.0}"#,
        presence: String = #"{"present": true}"#,
        schedule: String = "null",
        phases: String = #"[{"id":"fall_asleep","name":"Fall asleep","start":1798600500,"temp_c":20.0}]"#,
        next: String = "null"
    ) -> String {
        """
        {
          "id": "\(id)",
          "name": "\(name)",
          "zone": "\(zone)",
          "settings": {
            "units": "\(units)",
            "clock": "\(clock)",
            "color": "\(color)",
            "hot_flash": {"extend_min": 5},
            "cold_flash": {"extend_min": 7}
          },
          "night": {\(night)},
          "bed": \(bed),
          "presence": \(presence),
          "schedule": \(schedule),
          "phases": \(phases),
          "next": \(next)
        }
        """
    }

    // MARK: QuickAction

    func testQuickActionMapsEveryBedActionOneToOne() {
        XCTAssertEqual(QuickAction.allCases.count, BedAction.allCases.count)
        for bedAction in BedAction.allCases {
            let quick = QuickAction(bedAction: bedAction)
            XCTAssertEqual(quick.bedAction, bedAction)
            XCTAssertFalse(quick.title.isEmpty)
            XCTAssertFalse(quick.shortTitle.isEmpty)
            XCTAssertFalse(quick.subtitle.isEmpty)
            XCTAssertFalse(quick.symbolName.isEmpty)
        }
        XCTAssertTrue(QuickAction.warmer.supportsGuestSide)
        XCTAssertTrue(QuickAction.cooler.supportsGuestSide)
        XCTAssertTrue(QuickAction.offTonight.supportsGuestSide)
        XCTAssertTrue(QuickAction.turnOff.supportsGuestSide)
        XCTAssertTrue(QuickAction.turnOn.supportsGuestSide)
        XCTAssertFalse(QuickAction.hotFlash.supportsGuestSide)
        XCTAssertFalse(QuickAction.coldFlash.supportsGuestSide)
        XCTAssertFalse(QuickAction.pause.supportsGuestSide)
    }

    // MARK: SharedSession

    func testSharedSessionReadinessAndMirroring() {
        let shared = SharedSession(plain: MemoryStore(), secret: MemoryStore())
        XCTAssertEqual(shared.readiness, .needsServer)
        XCTAssertFalse(shared.isReady)
        XCTAssertEqual(shared.readinessMessage, "Open Ember & Tide to connect to your server first.")

        // Open server (ET_AUTH=off): ready even with an empty token
        let appSession = makeSession(server: "http://192.168.1.20:8790", token: "")
        appSession.person = "p1"
        appSession.serverId = "srv-1"
        shared.sync(from: appSession, authEnabled: false, accountPerson: nil)
        XCTAssertEqual(shared.readiness, .ready)
        XCTAssertEqual(shared.session.server, "http://192.168.1.20:8790")
        XCTAssertEqual(shared.session.serverId, "srv-1")
        XCTAssertEqual(shared.effectivePersonId, "p1")

        // Signed-in server with empty token -> signedOut
        shared.sync(from: appSession, authEnabled: true, accountPerson: "p2")
        XCTAssertEqual(shared.readiness, .signedOut)
        XCTAssertEqual(shared.effectivePersonId, "p2", "accountPerson wins over chosen side")

        // Signed in with token -> ready
        appSession.token = "secret-token"
        shared.sync(from: appSession, authEnabled: true, accountPerson: "p2")
        XCTAssertEqual(shared.readiness, .ready)
        XCTAssertEqual(shared.session.token, "secret-token")

        // Mark signed out clears token and cached status
        shared.saveCachedStatus(.placeholder)
        XCTAssertNotNil(shared.loadCachedStatus())
        shared.markSignedOut()
        XCTAssertEqual(shared.readiness, .signedOut)
        XCTAssertEqual(shared.session.token, "")
        XCTAssertNil(shared.loadCachedStatus())

        // Clear wipes everything
        shared.clear()
        XCTAssertEqual(shared.readiness, .needsServer)
        XCTAssertNil(shared.effectivePersonId)
    }

    func testSharedSessionPendingScreenExpires() {
        let shared = makeShared()
        let start = Date(timeIntervalSince1970: 1_000_000)
        shared.setPendingScreen("simple", now: start)
        XCTAssertEqual(shared.takePendingScreen(now: start.addingTimeInterval(10)), "simple")
        // Consumed once
        XCTAssertNil(shared.takePendingScreen(now: start.addingTimeInterval(11)))

        // Stale request is dropped
        shared.setPendingScreen("simple", now: start)
        XCTAssertNil(shared.takePendingScreen(now: start.addingTimeInterval(61)))
    }

    // MARK: BedStatus with real fixtures & states

    func testBedStatusFromRealFixtures() throws {
        let daySnap = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-day"))
        let dayPerson = try XCTUnwrap(daySnap.person("p1"))
        let dayStatus = BedStatus(snapshot: daySnap, person: dayPerson, locale: us)
        XCTAssertFalse(dayStatus.isOn)
        XCTAssertEqual(dayStatus.tempText, "Off")
        XCTAssertEqual(dayStatus.compactTempText, "–")
        XCTAssertEqual(dayStatus.stateText, "Off until wind-down")
        XCTAssertEqual(dayStatus.shortStateText, "Off")
        XCTAssertEqual(dayStatus.nextText, "Starts pre-conditioning at 9:30 PM · bedtime 10:15 PM")
        XCTAssertTrue(dayStatus.spokenSummary().contains("Off until wind-down"))
        XCTAssertTrue(dayStatus.spokenSummary().contains("9:30 PM"))

        let nightSnap = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-night"))
        let nightPerson = try XCTUnwrap(nightSnap.person("p1"))
        let nightStatus = BedStatus(snapshot: nightSnap, person: nightPerson, locale: us)
        XCTAssertTrue(nightStatus.isOn)
        XCTAssertEqual(nightStatus.tempText, "66°")
        XCTAssertEqual(nightStatus.measuredText, "69°")
        XCTAssertEqual(nightStatus.stateText, "Fall asleep · cooling")
        XCTAssertEqual(nightStatus.shortStateText, "Cooling")
        XCTAssertTrue(nightStatus.nextText?.hasPrefix("Next: Deep at ") == true)
        XCTAssertTrue(nightStatus.spokenSummary().contains("66°"))
        XCTAssertTrue(nightStatus.spokenSummary().contains("69°"))

        let flashSnap = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-flash"))
        let flashPerson = try XCTUnwrap(flashSnap.person("p1"))
        let flashStatus = BedStatus(snapshot: flashSnap, person: flashPerson, locale: us)
        XCTAssertTrue(flashStatus.hasActiveFlash)
        let fl = try XCTUnwrap(flashStatus.flash)
        XCTAssertTrue(fl.isHot)
        XCTAssertEqual(fl.title, "Hot flash")
        XCTAssertEqual(fl.minutesLeft, 15)
        XCTAssertEqual(fl.extendLabel, "+5 min")
        XCTAssertEqual(fl.thenText, "Then back to Fall asleep")
        XCTAssertEqual(flashStatus.stateText, "Hot flash · 15 min")
        XCTAssertEqual(flashStatus.shortStateText, "Hot · 15m")
        XCTAssertEqual(flashStatus.tempText, "55°")
        XCTAssertTrue(flashStatus.spokenSummary().contains("Hot flash on your side"))
        XCTAssertTrue(flashStatus.spokenSummary().contains("Then back to Fall asleep"))
    }

    func testBedStatusCelsiusAnd24HourClockAndGuestAndLeak() throws {
        // Celsius + 24h clock + paused
        let pausedSnap = try decodeSnapshot(customSnapshotJSON(
            now: 1798600500,
            people: personJSON(
                units: "C",
                clock: "24",
                night: #""state":"paused","target_c":null,"pause_until":1798604100"#
            )
        ))
        let pausedStatus = BedStatus(snapshot: pausedSnap, person: pausedSnap.people[0], locale: us)
        XCTAssertFalse(pausedStatus.fahrenheit)
        XCTAssertEqual(pausedStatus.stateText, "Paused until 23:15")
        XCTAssertEqual(pausedStatus.shortStateText, "Paused")
        XCTAssertEqual(pausedStatus.nextText, "Then back to your rhythm")

        // Guest side on in Celsius
        let guestSnap = try decodeSnapshot(customSnapshotJSON(
            people: personJSON(
                units: "C",
                night: #""state":"guest","target_c":21.0,"guest":{"on":true,"temp_c":21.0}"#
            )
        ))
        let guestStatus = BedStatus(snapshot: guestSnap, person: guestSnap.people[0], locale: us)
        XCTAssertTrue(guestStatus.isGuest)
        XCTAssertTrue(guestStatus.isOn)
        XCTAssertEqual(guestStatus.tempText, "21°")
        XCTAssertEqual(guestStatus.stateText, "Lent to a guest")
        XCTAssertEqual(guestStatus.shortStateText, "Guest")
        XCTAssertTrue(guestStatus.spokenSummary().contains("lent to a guest"))

        // Leak hold overrides everything
        let leakSnap = try decodeSnapshot(customSnapshotJSON(
            leakHold: #"{"since":1798600500,"sensor":"Floor sensor","wet":true}"#,
            people: personJSON(night: #""state":"rhythm","target_c":20.0,"phase_name":"Deep""#)
        ))
        let leakStatus = BedStatus(snapshot: leakSnap, person: leakSnap.people[0], locale: us)
        XCTAssertTrue(leakStatus.leakHold)
        XCTAssertFalse(leakStatus.isOn)
        XCTAssertEqual(leakStatus.stateText, "Possible leak: both sides turned off")
        XCTAssertTrue(leakStatus.spokenSummary().contains("Floor sensor"))
    }

    func testPlaceholderContainsNoPrivateDataAndRefreshPolicy() throws {
        let p = BedStatus.placeholder
        XCTAssertEqual(p.name, "Ember & Tide")
        XCTAssertEqual(p.personId, "placeholder")
        XCTAssertEqual(p.tempText, "68°")
        XCTAssertEqual(p.stateText, "Following the rhythm")

        let now = Date(timeIntervalSince1970: 2_000_000)
        // Active flash with 90s left refreshes shortly after end (95s), capped at 5 min
        let flashSnap = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-flash"))
        let flashStatus = BedStatus(snapshot: flashSnap, person: try XCTUnwrap(flashSnap.person("p1")), locale: us)
        let flashNext = flashStatus.nextRefreshDate(from: now)
        XCTAssertEqual(flashNext.timeIntervalSince(now), 300, accuracy: 1)

        // Short flash with 60s left refreshes in 65s
        let shortFlashSnap = try decodeSnapshot(customSnapshotJSON(
            now: 1000,
            people: personJSON(night: #""state":"rhythm","target_c":13,"flash":{"kind":"hot","start":100,"end":1060}"#)
        ))
        let shortStatus = BedStatus(snapshot: shortFlashSnap, person: shortFlashSnap.people[0], locale: us)
        XCTAssertEqual(shortStatus.nextRefreshDate(from: now).timeIntervalSince(now), 65, accuracy: 1)
    }

    // MARK: BedActionRunner

    func testRunnerSendsBedCommandAndSpeaksSaidAfter() async throws {
        let nightData = try String(decoding: try fixture("snapshot-night"), as: UTF8.self)
        let flashData = try String(decoding: try fixture("snapshot-flash"), as: UTF8.self)

        let transport = FakeTransport { req in
            let path = req.url?.path ?? ""
            if req.httpMethod == "GET" && path == "/api/snapshot" {
                return (200, nightData)
            }
            if req.httpMethod == "POST" && path == "/api/people/p1/flash" {
                return (200, flashData)
            }
            XCTFail("Unexpected request: \(req.httpMethod ?? "") \(path)")
            return (500, "{}")
        }

        let shared = makeShared(person: "p1")
        let runner = BedActionRunner(shared: shared, transport: transport)
        let outcome = try await runner.perform(.hot, side: .mine, source: "voice", locale: us)

        XCTAssertEqual(outcome.spoken, "Hot flash")
        XCTAssertTrue(outcome.changed)
        XCTAssertEqual(outcome.myStatus?.hasActiveFlash, true)
        XCTAssertEqual(transport.asked, [
            "GET https://sleep.example.com/api/snapshot",
            "POST https://sleep.example.com/api/people/p1/flash",
        ])
        let body = try XCTUnwrap(transport.requests.last?.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertEqual(body, #"{"kind":"hot","source":"voice"}"#)
    }

    func testRunnerUsesSaidAfterWhenResumingDuringDay() async throws {
        let skippedJSON = customSnapshotJSON(
            people: personJSON(night: #""state":"skipped","target_c":null,"skip":true"#)
        )
        let dayJSON = customSnapshotJSON(
            people: personJSON(night: #""state":"day","target_c":null,"skip":false"#)
        )
        let transport = FakeTransport { req in
            if req.httpMethod == "GET" { return (200, skippedJSON) }
            return (200, dayJSON)
        }
        let runner = BedActionRunner(shared: makeShared(person: "p1"), transport: transport)
        let outcome = try await runner.perform(.on, side: .mine, source: "voice", locale: us)
        XCTAssertEqual(outcome.spoken, "Tonight is back on")
        XCTAssertTrue(outcome.changed)
    }

    func testRunnerHonestFailuresForSignedOutUnreachableAndServerRefusal() async throws {
        // Needs server
        let noServerRunner = BedActionRunner(shared: makeShared(server: "", token: ""), transport: FakeTransport { _ in (200, "{}") })
        do {
            _ = try await noServerRunner.perform(.hot)
            XCTFail("expected needsServer")
        } catch let err as BedActionFailure {
            guard case .needsServer = err else { return XCTFail("wrong error: \(err)") }
        }

        // Signed out before calling
        let signedOutRunner = BedActionRunner(shared: makeShared(token: "", authEnabled: true), transport: FakeTransport { _ in (200, "{}") })
        do {
            _ = try await signedOutRunner.perform(.hot)
            XCTFail("expected signedOut")
        } catch let err as BedActionFailure {
            guard case .signedOut = err else { return XCTFail("wrong error: \(err)") }
        }

        // 401 from server marks session signed out
        let shared401 = makeShared(token: "expired")
        let runner401 = BedActionRunner(shared: shared401, transport: FakeTransport { _ in (401, #"{"detail":"Please sign in."}"#) })
        do {
            _ = try await runner401.perform(.hot)
            XCTFail("expected signedOut")
        } catch let err as BedActionFailure {
            guard case .signedOut = err else { return XCTFail("wrong error: \(err)") }
            XCTAssertEqual(shared401.readiness, .signedOut)
        }

        // Unreachable server
        let offlineRunner = BedActionRunner(shared: makeShared(), transport: FakeTransport { _ in throw URLError(.notConnectedToInternet) })
        do {
            _ = try await offlineRunner.perform(.hot)
            XCTFail("expected serverUnreachable")
        } catch let err as BedActionFailure {
            guard case .serverUnreachable = err else { return XCTFail("wrong error: \(err)") }
        }

        // Server refusal preserves the server's own message (e.g. leak hold 409 or partner 403)
        let nightData = try String(decoding: try fixture("snapshot-night"), as: UTF8.self)
        let refusedRunner = BedActionRunner(shared: makeShared(), transport: FakeTransport { req in
            if req.httpMethod == "GET" { return (200, nightData) }
            return (409, #"{"detail":"The bed is off because a leak sensor went off. Check for water, then clear it in the app."}"#)
        })
        do {
            _ = try await refusedRunner.perform(.hot)
            XCTFail("expected serverRefused")
        } catch let err as BedActionFailure {
            XCTAssertEqual(err, .serverRefused("The bed is off because a leak sensor went off. Check for water, then clear it in the app."))
        }
    }

    func testTwoPeopleOnOneAccountRequiresChoiceForMineAndOtherButAllowsBoth() async throws {
        let nightData = try String(decoding: try fixture("snapshot-night"), as: UTF8.self)
        let transport = FakeTransport { req in
            if req.httpMethod == "GET" { return (200, nightData) }
            return (200, nightData)
        }
        let shared = makeShared(person: nil, accountPerson: nil)
        let runner = BedActionRunner(shared: shared, transport: transport)

        do {
            _ = try await runner.perform(.hot, side: .mine)
            XCTFail("expected personNotChosen")
        } catch let err as BedActionFailure {
            guard case .personNotChosen = err else { return XCTFail("wrong error: \(err)") }
        }

        // Both sides still works even without a "mine" choice
        let both = try await runner.perform(.hot, side: .both, source: "voice", locale: us)
        XCTAssertTrue(both.changed)
        XCTAssertEqual(both.spoken, "Left: Hot flash. Right: Hot flash.")
    }

    func testBothSidesReportsPartnerPermissionRefusalAlongsideOwnSuccess() async throws {
        let nightData = try String(decoding: try fixture("snapshot-night"), as: UTF8.self)
        let transport = FakeTransport { req in
            let path = req.url?.path ?? ""
            if req.httpMethod == "GET" { return (200, nightData) }
            if path == "/api/people/p1/flash" { return (200, nightData) }
            if path == "/api/people/p2/flash" { return (403, #"{"detail":"They haven't shared control of their side."}"#) }
            return (500, "{}")
        }
        let runner = BedActionRunner(shared: makeShared(person: "p1"), transport: transport)
        let outcome = try await runner.perform(.hot, side: .both, source: "voice", locale: us)
        XCTAssertEqual(outcome.spoken, "Left: Hot flash. Right: They haven't shared control of their side.")
    }

    func testGuestSideViaRunnerUsesGuestEndpointAndRefusesFlashes() async throws {
        let guestJSON = customSnapshotJSON(
            people: personJSON(
                zone: "left",
                night: #""state":"guest","target_c":21.0,"guest":{"on":true,"temp_c":21.0}"#
            )
        )
        let transport = FakeTransport { req in
            if req.httpMethod == "GET" { return (200, guestJSON) }
            if req.httpMethod == "POST" && req.url?.path == "/api/guest/left/set" {
                return (200, guestJSON)
            }
            XCTFail("Unexpected request: \(req.url?.path ?? "")")
            return (500, "{}")
        }
        let runner = BedActionRunner(shared: makeShared(person: "p1"), transport: transport)

        // Flash on guest side sends no write and explains plainly
        let flashAttempt = try await runner.perform(.hot, side: .mine)
        XCTAssertFalse(flashAttempt.changed)
        XCTAssertTrue(flashAttempt.spoken.contains("lent to a guest"))

        // Warmer on guest side hits /api/guest/left/set
        let warmer = try await runner.perform(.warmer, side: .mine)
        XCTAssertTrue(warmer.changed)
        XCTAssertEqual(warmer.spoken, "Guest side a little warmer")
        XCTAssertEqual(transport.asked.last, "POST https://sleep.example.com/api/guest/left/set")
    }

    func testWidgetFetchKeepsCachedStatusThroughTwoBlipsThenGoesOffline() async throws {
        let nightData = try String(decoding: try fixture("snapshot-night"), as: UTF8.self)
        let shouldFail = Flag()
        let transport = FakeTransport { _ in
            if shouldFail.isSet { throw URLError(.cannotConnectToHost) }
            return (200, nightData)
        }
        let shared = makeShared(person: "p1")
        let runner = BedActionRunner(shared: shared, transport: transport)

        // First fetch succeeds and caches
        let first = await runner.fetchWidgetStatus(locale: us)
        guard case .loaded(let status, let partner) = first else { return XCTFail("expected loaded, got \(first)") }
        XCTAssertEqual(status.tempText, "66°")
        XCTAssertNotNil(partner)

        // Miss 1 and 2 return stale cached status
        shouldFail.set()
        guard case .offline(cached: let miss1?) = await runner.fetchWidgetStatus(locale: us) else {
            return XCTFail("expected cached on miss 1")
        }
        XCTAssertTrue(miss1.stale)
        XCTAssertTrue(miss1.stateText.hasSuffix(" · not updated"))

        guard case .offline(cached: let miss2?) = await runner.fetchWidgetStatus(locale: us) else {
            return XCTFail("expected cached on miss 2")
        }
        XCTAssertTrue(miss2.stale)

        // Miss 3 drops to plain offline
        guard case .offline(cached: nil) = await runner.fetchWidgetStatus(locale: us) else {
            return XCTFail("expected plain offline on miss 3")
        }
    }

    func testStatusIntentRunnerForBothSides() async throws {
        let nightData = try String(decoding: try fixture("snapshot-night"), as: UTF8.self)
        let runner = BedActionRunner(shared: makeShared(person: "p1"), transport: FakeTransport { _ in (200, nightData) })

        let mine = try await runner.status(side: .mine, locale: us)
        XCTAssertTrue(mine.spoken.hasPrefix("Your side is Fall asleep"))
        XCTAssertNil(mine.partner)

        let both = try await runner.status(side: .both, locale: us)
        XCTAssertTrue(both.spoken.contains("Your side"))
        XCTAssertTrue(both.spoken.contains("Right's side"))
        XCTAssertNotNil(both.partner)
    }
}
