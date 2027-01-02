import XCTest
@testable import EmberKit

// Siri, Shortcuts, the widgets, the Control Center buttons and the Lock Screen card: what they say about the bed, what
// they send to the server, and what they are allowed to know. The app and the widget extension only draw what is
// decided here.

private let usEnglish = Locale(identifier: "en_US")
private let leakSentence = "The bed is off because a leak sensor went off. Check for water, then clear it in the app."
private let keyRefusal = "This device key can't do that. Open the app instead."

/// A fixture as the server sent it, changed where a test needs it to be different.
private func bed(_ name: String, _ change: (inout [String: Any]) -> Void = { _ in }) throws -> (snapshot: Snapshot, json: String) {
    var root = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixture(name)) as? [String: Any])
    change(&root)
    let data = try JSONSerialization.data(withJSONObject: root)
    return (try EmberJSON.decode(Snapshot.self, from: data), try XCTUnwrap(String(data: data, encoding: .utf8)))
}

/// Changes one person of a fixture: `person(&root, 0) { $0["name"] = "Robin" }`.
private func person(_ root: inout [String: Any], _ index: Int, _ change: (inout [String: Any]) -> Void) {
    var people = root["people"] as? [[String: Any]] ?? []
    change(&people[index])
    root["people"] = people
}
private func settings(_ root: inout [String: Any], _ index: Int, _ values: [String: Any]) {
    person(&root, index) { p in
        var s = p["settings"] as? [String: Any] ?? [:]
        for (k, v) in values { s[k] = v }
        p["settings"] = s
    }
}
private func night(_ root: inout [String: Any], _ index: Int, _ values: [String: Any]) {
    person(&root, index) { p in
        var n = p["night"] as? [String: Any] ?? [:]
        for (k, v) in values { n[k] = v }
        p["night"] = n
    }
}

private func body(_ request: URLRequest) -> JSONValue? { request.httpBody.flatMap { try? JSONValue(data: $0) } }

final class BedStatusTests: XCTestCase {
    func testARunningNightReadsLikeTheTonightScreen() throws {
        let snap = try bed("snapshot-night").snapshot
        let s = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        XCTAssertEqual(s.name, "Left")
        XCTAssertEqual(s.temp, "66°")
        XCTAssertTrue(s.on)
        XCTAssertEqual(s.state, "Fall asleep · cooling")
        XCTAssertEqual(s.short, "Cooling")
        XCTAssertEqual(s.next, "Next: Deep at 11:09 PM · 63°")
        XCTAssertNil(s.flash)
        XCTAssertEqual(s.powerAction, .off, "a night that is running: the power button means Off tonight")
        XCTAssertEqual(s.powerTitle, "Off tonight")
        XCTAssertTrue(s.canNudge)
        XCTAssertFalse(s.lookOnly)
        XCTAssertEqual(s.spoken(), "Your side: Fall asleep, cooling, 66°. Next: Deep at 11:09 PM, 63°.")
        // the next phase is what changes this side next
        XCTAssertEqual(try XCTUnwrap(s.changesIn), 1798603775.210123 - snap.now + 10, accuracy: 0.01)
    }

    func testCelsiusAndATwentyFourHourClock() throws {
        let snap = try bed("snapshot-night") { settings(&$0, 0, ["units": "C", "clock": "24"]) }.snapshot
        let s = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        XCTAssertEqual(s.temp, "18.9°")
        XCTAssertEqual(s.next, "Next: Deep at 23:09 · 17.2°")
        XCTAssertEqual(s.spoken(), "Your side: Fall asleep, cooling, 18.9°. Next: Deep at 23:09, 17.2°.")
    }

    func testTheOtherSideIsSaidInTheUnitsOfWhoeverAsks() throws {
        let snap = try bed("snapshot-night") { settings(&$0, 0, ["units": "C", "clock": "24"]) }.snapshot
        let theirs = BedStatus(snapshot: snap, person: snap.people[1], viewer: snap.people[0], locale: usEnglish)
        XCTAssertEqual(theirs.temp, "23.9°")
        XCTAssertEqual(theirs.next, "Next: Deep at 23:01 · 22.2°")
        XCTAssertEqual(theirs.spoken(mine: false), "Right's side: Fall asleep, cooling, 23.9°. Next: Deep at 23:01, 22.2°.")
    }

    func testByDayItIsOffAndSaysWhenItStarts() throws {
        let snap = try bed("snapshot-day").snapshot
        let s = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        XCTAssertEqual(s.temp, "–")
        XCTAssertFalse(s.on)
        XCTAssertEqual(s.state, "Off until wind-down")
        XCTAssertEqual(s.short, "Off")
        XCTAssertEqual(s.next, "Starts pre-conditioning at 9:30 PM · bedtime 10:15 PM")
        XCTAssertEqual(s.powerAction, .on)
        XCTAssertEqual(s.powerTitle, "Turn on for an hour")
        XCTAssertFalse(s.canNudge, "Warmer and Cooler have nothing to change on a side that is off")
        XCTAssertEqual(s.spoken(), "Your side: Off until wind-down. Starts pre-conditioning at 9:30 PM, bedtime 10:15 PM.")
    }

    func testAFlashSaysHowLongAndWhatComesAfter() throws {
        let snap = try bed("snapshot-flash").snapshot
        let s = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        XCTAssertEqual(s.temp, "55°")
        XCTAssertEqual(s.state, "Hot flash")
        XCTAssertEqual(s.short, "Hot flash")
        XCTAssertEqual(s.next, "Then back to Fall asleep")
        let flash = try XCTUnwrap(s.flash)
        XCTAssertTrue(flash.hot)
        XCTAssertEqual(flash.left, 900, accuracy: 0.01)
        XCTAssertEqual(flash.more, "+5 min")
        XCTAssertEqual(flash.then, "Then back to Fall asleep")
        XCTAssertEqual(flash.symbol, "snowflake")
        XCTAssertNil(s.power, "while a flash runs its own buttons are there: More time and Stop")
        XCTAssertEqual(s.spoken(), "Your side: Hot flash, 15 min left, 55°. Then back to Fall asleep.")
        XCTAssertEqual(try XCTUnwrap(s.changesIn), 905, accuracy: 0.01)
    }

    func testAColdFlashByDayGoesBackToOff() throws {
        let snap = try bed("snapshot-day") { root in
            let now = root["now"] as? Double ?? 0
            night(&root, 0, ["target_c": 30.0, "flash": ["kind": "cold", "start": now - 60, "end": now + 240, "target_c": 30.0]])
            settings(&root, 0, ["cold_flash": ["extend_min": 2.5]])
        }.snapshot
        let s = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        XCTAssertEqual(s.state, "Cold flash")
        XCTAssertEqual(s.flash?.more, "+2.5 min")
        XCTAssertEqual(s.flash?.then, "Then off")
        XCTAssertEqual(s.flash?.symbol, "sun.max")
        XCTAssertEqual(s.temp, "86°")
    }

    func testOffTonightOffersToComeBackOn() throws {
        let snap = try bed("snapshot-skip").snapshot
        let mine = BedStatus(snapshot: snap, person: snap.people[1], locale: usEnglish)
        XCTAssertEqual(mine.state, "Off tonight")
        XCTAssertEqual(mine.short, "Off")
        XCTAssertEqual(mine.temp, "–")
        XCTAssertEqual(mine.next, "Your side stays off")
        XCTAssertEqual(mine.powerAction, .on)
        XCTAssertEqual(mine.powerTitle, "Back on")
        let theirs = BedStatus(snapshot: snap, person: snap.people[1], viewer: snap.people[0], locale: usEnglish)
        XCTAssertEqual(theirs.next, "Their side stays off")
        XCTAssertEqual(theirs.spoken(mine: false), "Right's side: Off tonight. Their side stays off.")
    }

    func testASideOnByHandCanBeTurnedOff() throws {
        let snap = try bed("snapshot-day") { root in
            let now = root["now"] as? Double ?? 0
            night(&root, 0, ["target_c": 20.0, "override": ["manual": true, "temp_c": 20.0, "end_ts": now + 3600]])
        }.snapshot
        let s = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        XCTAssertEqual(s.state, "On by hand · cooling")
        XCTAssertEqual(s.next, "Until 5:37 PM, then off")
        XCTAssertEqual(s.powerAction, .offNow)
        XCTAssertEqual(s.powerTitle, "Turn off")
        XCTAssertTrue(s.canNudge)
    }

    func testPaused() throws {
        let snap = try bed("snapshot-night") { root in
            let now = root["now"] as? Double ?? 0
            night(&root, 0, ["state": "paused", "target_c": NSNull(), "pause_until": now + 3600, "phase_name": NSNull()])
        }.snapshot
        let s = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        XCTAssertEqual(s.state, "Paused until 11:36 PM")
        XCTAssertEqual(s.short, "Paused")
        XCTAssertEqual(s.next, "Then back to your rhythm")
        XCTAssertEqual(s.powerTitle, "Back on")
    }

    func testAGuestSideIsOnlyLookedAt() throws {
        let snap = try bed("snapshot-guest").snapshot
        let s = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        XCTAssertEqual(s.state, "Lent to a guest")
        XCTAssertEqual(s.short, "Guest")
        XCTAssertEqual(s.temp, "70°")
        XCTAssertEqual(s.next, "")
        XCTAssertTrue(s.lookOnly)
        XCTAssertNil(s.power)
        XCTAssertFalse(s.canNudge)
        XCTAssertEqual(s.spoken(), "Your side: Lent to a guest, 70°.")

        let off = try bed("snapshot-guest") { root in
            night(&root, 0, ["target_c": NSNull(), "guest": ["on": false, "temp_c": 21.0]])
        }.snapshot
        let quiet = BedStatus(snapshot: off, person: off.people[0], locale: usEnglish)
        XCTAssertEqual(quiet.temp, "–")
        XCTAssertEqual(quiet.next, "Guest side off")
        XCTAssertEqual(quiet.spoken(), "Your side: Lent to a guest. Guest side off.")
    }

    func testALeakHoldComesBeforeEverythingElse() throws {
        let snap = try bed("snapshot-leak").snapshot
        let s = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        XCTAssertEqual(s.state, "Possible leak: both sides turned off")
        XCTAssertEqual(s.short, "Leak")
        XCTAssertEqual(s.temp, "–")
        XCTAssertEqual(s.next, "Water sensor reported water at 10:20 PM")
        XCTAssertTrue(s.leak)
        XCTAssertTrue(s.lookOnly)
        XCTAssertNil(s.power)
        XCTAssertFalse(s.canNudge)
        XCTAssertEqual(s.spoken(), "Possible leak: both sides turned off. Water sensor reported water at 10:20 PM. Check for water, then clear it in the app.")
    }

    func testABedThatDoesNotAnswerIsSaidFirst() throws {
        let snap = try bed("snapshot-night") { root in
            var system = root["system"] as? [String: Any] ?? [:]
            system["online"] = false
            root["system"] = system
        }.snapshot
        let s = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        XCTAssertTrue(s.bedSilent)
        XCTAssertTrue(s.spoken().hasPrefix("The bed isn't answering right now. Your side: Fall asleep"), s.spoken())
    }

    func testAnOldReadingSaysSoOnce() throws {
        let snap = try bed("snapshot-night").snapshot
        let fresh = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        let old = fresh.notUpdated()
        XCTAssertTrue(old.stale)
        XCTAssertEqual(old.state, "Fall asleep · cooling · not updated")
        XCTAssertEqual(old.notUpdated().state, "Fall asleep · cooling · not updated")
        XCTAssertNotEqual(old.face, fresh.face)
    }

    func testWhatIsOnShowDoesNotChangeWithEverySecond() throws {
        let first = try bed("snapshot-flash").snapshot
        let later = try bed("snapshot-flash") { $0["now"] = (($0["now"] as? Double) ?? 0) + 2 }.snapshot
        let longer = try bed("snapshot-flash") { root in
            person(&root, 0) { p in
                var n = p["night"] as? [String: Any] ?? [:]
                var f = n["flash"] as? [String: Any] ?? [:]
                f["end"] = ((f["end"] as? Double) ?? 0) + 300
                n["flash"] = f
                p["night"] = n
            }
        }.snapshot
        func face(_ s: Snapshot) -> String { BedStatus(snapshot: s, person: s.people[0], locale: usEnglish).face }
        XCTAssertEqual(face(first), face(later), "the same flash two seconds on: nothing to draw again")
        XCTAssertNotEqual(face(first), face(longer), "five minutes more is")
    }

    func testThePlaceholderIsNobodys() throws {
        let p = BedStatus.placeholder
        XCTAssertEqual(p.name, "Your side")
        XCTAssertEqual(p.temp, "68°")
        XCTAssertEqual(p.next, "")
        XCTAssertEqual(p.personId, "")
        XCTAssertEqual(WidgetBoard.placeholder().status, p)
    }

    func testItSurvivesBeingKeptAndItsColourIsThePersonsOwn() throws {
        let snap = try bed("snapshot-flash") { settings(&$0, 0, ["color": "violet"]) }.snapshot
        let s = BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
        let back = try JSONDecoder().decode(BedStatus.self, from: try JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        XCTAssertEqual(s.swatch.settings.color, "violet")
        XCTAssertEqual(s.swatch.zone, "left")
        let plain = try bed("snapshot-night").snapshot
        XCTAssertEqual(BedStatus(snapshot: plain, person: plain.people[1]).swatch.zone, "right")
    }

    func testEveryActionHasANameAndASymbol() {
        for action in BedAction.allCases {
            XCTAssertFalse(action.title.isEmpty)
            XCTAssertFalse(action.symbol.isEmpty)
        }
        XCTAssertEqual(BedAction.hot.symbol, "snowflake", "a hot flash cools: the Tonight screen's own symbol")
        XCTAssertEqual(BedAction.cold.symbol, "sun.max")
        XCTAssertEqual(BedAction.off.title, "Off tonight")
        XCTAssertEqual(BedAction.offNow.title, "Turn off")
    }
}

// MARK: What the widgets may know

final class SharedAccessTests: XCTestCase {
    private let owner = #"{"enabled":true,"me":{"kind":"user","id":"u1","name":"tester","role":"owner","person":"p1"}}"#
    private let noSide = #"{"enabled":true,"me":{"kind":"user","id":"u2","name":"helper","role":"owner","person":null}}"#
    private let signedOut = #"{"enabled":true,"me":null}"#
    private let open = #"{"enabled":false,"me":{"kind":"open","role":"owner","person":null}}"#
    private let made = #"{"token":"et_d_fresh","id":"t_1","name":"iPhone widgets and controls","scope":"phone","person":"p1","this_device":true}"#

    private func auth(_ json: String) throws -> AuthState { try EmberJSON.decode(AuthState.self, from: Data(json.utf8)) }

    /// The app's side of it: its own session (sign-in "app-session-secret"), and the store the extension reads.
    private func kit(_ answer: @escaping FakeTransport.Answer) -> (session: Session, api: APIClient, transport: FakeTransport, kept: MemoryStore, store: SharedAccessStore) {
        let session = makeSession(server: "https://sleep.example.com", token: "app-session-secret")
        let transport = FakeTransport(answer)
        let kept = MemoryStore()
        return (session, APIClient(session: session, transport: transport), transport, kept, SharedAccessStore(kept))
    }

    func testWhatStandsInTheWay() {
        XCTAssertEqual(SharedAccess.trouble(nil), .connect)
        XCTAssertEqual(SharedAccess.trouble(SharedAccess(server: "")), .connect)
        XCTAssertNil(SharedAccess.trouble(SharedAccess(server: "http://192.168.1.20:8790", person: "p1")), "no sign-in on this server")
        XCTAssertEqual(SharedAccess.trouble(SharedAccess(server: "https://sleep.example.com", signIn: true)), .signIn)
        XCTAssertNil(SharedAccess.trouble(SharedAccess(server: "https://sleep.example.com", signIn: true, key: "et_d_k", keyPerson: "p1")))
        let why = SharedAccess(server: "https://sleep.example.com", signIn: true, why: "This account has no side of the bed.")
        XCTAssertEqual(SharedAccess.trouble(why)?.note, "This account has no side of the bed.")
        XCTAssertEqual(SharedAccess.Trouble.signIn.note, "Open the app to sign in")
        XCTAssertEqual(SharedAccess.Trouble.signIn.short, "Sign in")
        XCTAssertEqual(SharedAccess.Trouble.offline.note, "Can't reach your server")
        XCTAssertEqual(SharedAccess.Trouble.offline.short, "Offline")
    }

    func testTheSideIsTheKeysOwnWhereThereIsASignIn() {
        let chosenElsewhere = SharedAccess(server: "https://sleep.example.com", person: "p2", signIn: true, key: "et_d_k", keyPerson: "p1")
        XCTAssertEqual(chosenElsewhere.side, "p1", "the key can only act on its own person's side")
        XCTAssertEqual(SharedAccess(server: "http://192.168.1.20:8790", person: "p2").side, "p2")
        let s = chosenElsewhere.session()
        XCTAssertEqual(s.server, "https://sleep.example.com")
        XCTAssertEqual(s.token, "et_d_k")
        XCTAssertEqual(s.person, "p1")
        XCTAssertEqual(SharedAccess(server: "http://192.168.1.20:8790/", person: "p2").session().token, "")
    }

    func testKeptAndForgotten() {
        let store = SharedAccessStore(MemoryStore())
        XCTAssertNil(store.read())
        let access = SharedAccess(server: "https://sleep.example.com", lan: "http://192.168.1.20:8790", serverId: "abc", person: "p1",
                                  signIn: true, key: "et_d_k", keyId: "t_1", keyPerson: "p1")
        XCTAssertTrue(store.write(access))
        XCTAssertEqual(store.read(), access)
        XCTAssertTrue(store.write(nil))
        XCTAssertNil(store.read())
    }

    func testWithoutAServerNothingIsKept() async throws {
        let k = kit { _ in (500, "{}") }
        k.store.write(SharedAccess(server: "https://sleep.example.com", person: "p1"))
        k.session.forgetServer()
        let changed = await WidgetAccess.keep(session: k.session, api: k.api, auth: nil, me: nil, in: k.store)
        XCTAssertTrue(changed)
        XCTAssertNil(k.store.read())
        XCTAssertEqual(k.transport.asked, [])
    }

    func testBeforeTheServerHasAnsweredWhatIsThereStandsUnlessItIsForAnotherServer() async throws {
        let k = kit { _ in (500, "{}") }
        let same = SharedAccess(server: "https://sleep.example.com", person: "p1", signIn: true, key: "et_d_k", keyId: "t_1", keyPerson: "p1")
        k.store.write(same)
        let first = await WidgetAccess.keep(session: k.session, api: k.api, auth: nil, me: "p1", in: k.store)
        XCTAssertFalse(first)
        XCTAssertEqual(k.store.read(), same)

        k.store.write(SharedAccess(server: "https://other.example.com", person: "p1", signIn: true, key: "et_d_k", keyId: "t_1", keyPerson: "p1"))
        let second = await WidgetAccess.keep(session: k.session, api: k.api, auth: nil, me: "p1", in: k.store)
        XCTAssertTrue(second, "a key made for another server is never kept for this one")
        XCTAssertNil(k.store.read())
        XCTAssertEqual(k.transport.asked, [])
    }

    func testAServerWithoutSignInNeedsNoKey() async throws {
        let k = kit { _ in (500, "{}") }
        let changed = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(open), me: "p2", in: k.store)
        XCTAssertTrue(changed)
        XCTAssertEqual(k.store.read(), SharedAccess(server: "https://sleep.example.com", person: "p2"))
        XCTAssertEqual(k.transport.asked, [], "nothing to ask the server for")
        let again = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(open), me: "p2", in: k.store)
        XCTAssertFalse(again)
        let other = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(open), me: "p1", in: k.store)
        XCTAssertTrue(other, "the phone is now for the other person")
        XCTAssertEqual(k.store.read()?.side, "p1")
    }

    func testSignedInAKeyForTheOwnSideIsMadeAndTheSignInItselfIsNeverKept() async throws {
        let made = self.made
        let k = kit { r in
            r.httpMethod == "POST" ? (200, made) : (200, #"[{"id":"t_1","scope":"phone","this_device":true}]"#)
        }
        let changed = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(owner), me: "p1", in: k.store)
        XCTAssertTrue(changed)
        XCTAssertEqual(k.transport.asked, ["POST https://sleep.example.com/api/auth/me/device-tokens"])
        let asked = try XCTUnwrap(k.transport.requests.first)
        XCTAssertEqual(body(asked), ["scope": "phone", "label": "iPhone widgets and controls"])
        XCTAssertEqual(asked.value(forHTTPHeaderField: "Authorization"), "Bearer app-session-secret", "asked for with the app's own sign-in")
        let access = try XCTUnwrap(k.store.read())
        XCTAssertEqual(access, SharedAccess(server: "https://sleep.example.com", person: "p1", signIn: true, key: "et_d_fresh", keyId: "t_1", keyPerson: "p1"))
        let text = try XCTUnwrap(k.kept.string(SharedAccessStore.item))
        XCTAssertFalse(text.contains("app-session-secret"), "the extension gets the key for one side, never the sign-in")

        // the next time the app comes to the front: still listed, so nothing new is made
        let again = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(owner), me: "p1", in: k.store)
        XCTAssertFalse(again)
        XCTAssertEqual(k.transport.asked.last, "GET https://sleep.example.com/api/auth/me/device-tokens")
        XCTAssertEqual(k.transport.asked.count, 2)
    }

    func testAKeyTheServerNoLongerListsIsMadeAgain() async throws {
        let made = self.made
        let k = kit { r in r.httpMethod == "POST" ? (200, made) : (200, "[]") }
        k.store.write(SharedAccess(server: "https://sleep.example.com", person: "p1", signIn: true, key: "et_d_old", keyId: "t_0", keyPerson: "p1"))
        let changed = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(owner), me: "p1", in: k.store)
        XCTAssertTrue(changed)
        XCTAssertEqual(k.transport.asked.map { String($0.prefix(4)).trimmingCharacters(in: .whitespaces) }, ["GET", "POST"])
        XCTAssertEqual(k.store.read()?.key, "et_d_fresh")
        XCTAssertEqual(k.store.read()?.keyId, "t_1")
    }

    func testOutOfReachTheKeyThatIsThereStands() async throws {
        let k = kit { _ in throw URLError(.notConnectedToInternet) }
        let before = SharedAccess(server: "https://sleep.example.com", person: "p1", signIn: true, key: "et_d_old", keyId: "t_0", keyPerson: "p1")
        k.store.write(before)
        let changed = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(owner), me: "p1", in: k.store)
        XCTAssertFalse(changed)
        XCTAssertEqual(k.store.read(), before)

        // and with none yet, none is invented
        k.store.write(nil)
        let none = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(owner), me: "p1", in: k.store)
        XCTAssertFalse(none)
        XCTAssertNil(k.store.read())
    }

    func testSignedOutTheKeyGoes() async throws {
        let k = kit { _ in (500, "{}") }
        k.store.write(SharedAccess(server: "https://sleep.example.com", person: "p1", signIn: true, key: "et_d_old", keyId: "t_0", keyPerson: "p1"))
        let changed = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(signedOut), me: nil, in: k.store)
        XCTAssertTrue(changed)
        let access = try XCTUnwrap(k.store.read())
        XCTAssertNil(access.key)
        XCTAssertNil(access.side)
        XCTAssertEqual(SharedAccess.trouble(access), .signIn)
        XCTAssertEqual(k.transport.asked, [])
    }

    func testSignedOutWithTheServerOutOfReachTheKeyGoesAllTheSame() async throws {
        let k = kit { _ in throw URLError(.notConnectedToInternet) }
        k.store.write(SharedAccess(server: "https://sleep.example.com", person: "p1", signIn: true, key: "et_d_old", keyId: "t_0", keyPerson: "p1"))
        k.session.token = ""                                                     // and the server's last answer still names someone
        let changed = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(owner), me: nil, in: k.store)
        XCTAssertTrue(changed)
        XCTAssertEqual(SharedAccess.trouble(k.store.read()), .signIn)
        XCTAssertEqual(k.transport.asked, [])
    }

    func testTheKeyOfWhoeverWasSignedInBeforeNeverStays() async throws {
        let k = kit { _ in throw URLError(.notConnectedToInternet) }
        k.store.write(SharedAccess(server: "https://sleep.example.com", person: "p2", signIn: true, key: "et_d_old", keyId: "t_0", keyPerson: "p2"))
        let changed = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(owner), me: "p1", in: k.store)
        XCTAssertTrue(changed)
        XCTAssertEqual(SharedAccess.trouble(k.store.read()), .signIn)
    }

    func testAnAccountWithoutASideGetsTheServersOwnReason() async throws {
        let reason = "This account has no side of the bed, so there's nothing for a widget or watch to control."
        let k = kit { _ in (422, #"{"detail":"\#(reason)"}"#) }
        // the owner looks at the right side in the app, but no key can be made for an account without a side
        let changed = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(noSide), me: "p2", in: k.store)
        XCTAssertTrue(changed)
        let access = try XCTUnwrap(k.store.read())
        XCTAssertNil(access.key)
        XCTAssertEqual(access.person, "p2")
        XCTAssertEqual(SharedAccess.trouble(access)?.note, reason)
    }

    func testAServerFromBeforeDeviceKeysSaysToUpdate() async throws {
        let k = kit { _ in (404, #"{"detail":"Not Found"}"#) }
        _ = await WidgetAccess.keep(session: k.session, api: k.api, auth: try auth(owner), me: "p1", in: k.store)
        XCTAssertEqual(SharedAccess.trouble(k.store.read())?.note, "Update your server to use widgets with a sign-in")
    }
}

// MARK: Doing what was asked

final class BedRunnerTests: XCTestCase {
    private typealias Kit = (runner: BedRunner, transport: FakeTransport)

    /// Siri inside the app: answers the first request (the snapshot) with `first`, every later one through `then`.
    private func siri(person: String? = "p1", first: String, then: @escaping FakeTransport.Answer = { _ in (500, "{}") }) -> Kit {
        let transport = FakeTransport { r in r.httpMethod == "GET" ? (200, first) : try then(r) }
        return (BedRunner(session: makeSession(), person: person, source: "voice", transport: transport), transport)
    }

    func testNoServerYet() async {
        let transport = FakeTransport { _ in (200, "{}") }
        let runner = BedRunner(session: Session(plain: MemoryStore(), secret: MemoryStore()), person: nil, transport: transport)
        let hot = await runner.run(.hot)
        XCTAssertEqual(hot, BedRunner.Outcome(line: "Open Ember & Tide and connect to your server first", failed: true, snapshot: nil))
        let status = await runner.status()
        XCTAssertEqual(status.line, "Open Ember & Tide and connect to your server first")
        XCTAssertTrue(status.failed)
        XCTAssertEqual(transport.asked, [], "nothing leaves the phone")
    }

    func testSignedOut() async {
        let transport = FakeTransport { _ in (401, #"{"detail":"Please sign in."}"#) }
        let runner = BedRunner(session: makeSession(token: ""), person: "p1", transport: transport)
        let hot = await runner.run(.hot)
        XCTAssertEqual(hot.line, "Open Ember & Tide and sign in first")
        XCTAssertTrue(hot.failed)
        XCTAssertEqual(transport.asked, ["GET https://sleep.example.com/api/snapshot"], "asked what the bed is doing, sent nothing")
        let status = await runner.status()
        XCTAssertEqual(status.line, "Open Ember & Tide and sign in first")
    }

    func testTwoPeopleAndNoSideChosen() async throws {
        let night = try bed("snapshot-night").json
        let k = siri(person: nil, first: night)
        for side in BedRunner.Side.allCases {
            let hot = await k.runner.run(.hot, side: side)
            XCTAssertEqual(hot.line, "Open Ember & Tide and choose whose phone this is first")
            XCTAssertTrue(hot.failed)
        }
        let status = await k.runner.status()
        XCTAssertEqual(status.line, "Open Ember & Tide and choose whose phone this is first")
        XCTAssertFalse(k.transport.asked.contains { $0.hasPrefix("POST") }, "nobody's side is guessed")
    }

    func testOnePersonAloneNeedsNoChoosing() async throws {
        let alone = try bed("snapshot-night") { root in root["people"] = Array((root["people"] as? [[String: Any]] ?? []).suffix(1)) }.json
        let k = siri(person: nil, first: alone) { _ in (200, alone) }
        let hot = await k.runner.run(.hot)
        XCTAssertEqual(hot.line, "Hot flash")
        XCTAssertFalse(hot.failed)
        XCTAssertEqual(k.transport.asked.last, "POST https://sleep.example.com/api/people/p2/flash")
        let other = await k.runner.run(.hot, side: .other)
        XCTAssertEqual(other.line, "There is no other side set up")
        XCTAssertTrue(other.failed)
    }

    func testAHotFlashOnMySide() async throws {
        let night = try bed("snapshot-night").json, flash = try bed("snapshot-flash")
        let k = siri(first: night) { _ in (200, flash.json) }
        let out = await k.runner.run(.hot)
        XCTAssertEqual(out.line, "Hot flash")
        XCTAssertFalse(out.failed)
        XCTAssertEqual(out.snapshot, flash.snapshot, "the bed as the server answered")
        XCTAssertEqual(k.transport.asked, ["GET https://sleep.example.com/api/snapshot", "POST https://sleep.example.com/api/people/p1/flash"])
        let sent = try XCTUnwrap(k.transport.requests.last)
        XCTAssertEqual(body(sent), ["kind": "hot", "source": "voice"])
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
    }

    func testTheOtherSideOnlyAsFarAsItIsShared() async throws {
        // as the server sends it: flashes are shared, control is not
        let night = try bed("snapshot-night").json, flash = try bed("snapshot-flash").json
        let k = siri(first: night) { _ in (200, flash) }
        let hot = await k.runner.run(.hot, side: .other)
        XCTAssertEqual(hot.line, "Right: Hot flash")
        XCTAssertFalse(hot.failed)
        XCTAssertEqual(k.transport.asked.last, "POST https://sleep.example.com/api/people/p2/flash")

        let before = k.transport.asked.count
        let cooler = await k.runner.run(.cooler, side: .other)
        XCTAssertEqual(cooler.line, "Right: They haven't shared control of their side.")
        XCTAssertTrue(cooler.failed)
        XCTAssertEqual(k.transport.asked.count, before + 1, "asked what the bed is doing, sent nothing")

        let unshared = try bed("snapshot-night") { settings(&$0, 1, ["partner_can_flash": false]) }.json
        let none = siri(first: unshared)
        let refused = await none.runner.run(.cold, side: .other)
        XCTAssertEqual(refused.line, "Right: They haven't shared flashes on their side.")
        XCTAssertTrue(refused.failed)
    }

    func testBothSides() async throws {
        let night = try bed("snapshot-night") { settings(&$0, 1, ["partner_can_adjust": true]) }.json
        let k = siri(first: night) { _ in (200, night) }
        let both = await k.runner.run(.warmer, side: .both)
        XCTAssertEqual(both.line, "Left: A little warmer. Right: A little warmer")
        XCTAssertEqual(k.transport.asked.suffix(2), ["POST https://sleep.example.com/api/people/p1/adjust", "POST https://sleep.example.com/api/people/p2/adjust"])
        XCTAssertEqual(body(try XCTUnwrap(k.transport.requests.last))?["until"], "next_phase")

        // one of the two refused: both are said, and it counts as not done
        let plain = try bed("snapshot-night").json
        let half = siri(first: plain) { _ in (200, plain) }
        let mixed = await half.runner.run(.cooler, side: .both)
        XCTAssertEqual(mixed.line, "Left: A little cooler. Right: They haven't shared control of their side.")
        XCTAssertTrue(mixed.failed)
    }

    func testAGuestSide() async throws {
        let guest = try bed("snapshot-guest").json
        let k = siri(first: guest) { _ in (200, guest) }
        let warmer = await k.runner.run(.warmer)
        XCTAssertEqual(warmer.line, "Guest side a little warmer")
        XCTAssertFalse(warmer.failed)
        let sent = try XCTUnwrap(k.transport.requests.last)
        XCTAssertEqual(sent.url?.path, "/api/guest/left/set")
        XCTAssertEqual(body(sent), ["temp_c": 21.56])

        let before = k.transport.asked.count
        let hot = await k.runner.run(.hot)
        XCTAssertEqual(hot.line, "This side is lent to a guest: only its temperature and on or off can be changed")
        XCTAssertFalse(hot.failed, "said, not sent")
        XCTAssertEqual(k.transport.asked.count, before + 1)

        let on = await k.runner.run(.on)
        XCTAssertEqual(on.line, "Guest side is already on")
        let off = await k.runner.run(.off)
        XCTAssertEqual(off.line, "Guest side off")
        XCTAssertEqual(body(try XCTUnwrap(k.transport.requests.last)), ["on": false])
    }

    func testALeakHoldIsSaidInTheServersOwnWords() async throws {
        let leak = try bed("snapshot-leak").json
        let k = siri(first: leak) { _ in (409, #"{"detail":"\#(leakSentence)"}"#) }
        let hot = await k.runner.run(.hot)
        XCTAssertEqual(hot.line, leakSentence)
        XCTAssertTrue(hot.failed)
        XCTAssertEqual(k.transport.asked.last, "POST https://sleep.example.com/api/people/p1/flash", "the server decides, not the phone")

        let status = await k.runner.status(side: .both)
        XCTAssertTrue(status.line.hasPrefix("Possible leak: both sides turned off. Water sensor reported water at "), status.line)
        XCTAssertTrue(status.line.hasSuffix("Check for water, then clear it in the app."), status.line)
        XCTAssertEqual(status.line.components(separatedBy: "Possible leak").count, 2, "said once for the whole bed")
    }

    func testARefusalThatIsNotASentenceGetsOurWordsInFront() async throws {
        let night = try bed("snapshot-night").json
        let k = siri(first: night) { _ in (409, #"{"detail":"no active phase to change"}"#) }
        let out = await k.runner.run(.warmer)
        XCTAssertEqual(out.line, "Couldn't do that: no active phase to change")
        XCTAssertTrue(out.failed)
    }

    func testTheServerOutOfReach() async throws {
        let gone = FakeTransport { _ in throw URLError(.cannotConnectToHost) }
        let runner = BedRunner(session: makeSession(), person: "p1", transport: gone)
        let hot = await runner.run(.hot)
        XCTAssertEqual(hot.line, "Couldn't do that: can't reach your server right now")
        XCTAssertTrue(hot.failed)
        let status = await runner.status()
        XCTAssertEqual(status.line, "Couldn't do that: can't reach your server right now")

        // it answered what the bed is doing, then went away: said once, and the other side is not tried
        let night = try bed("snapshot-night") { settings(&$0, 1, ["partner_can_adjust": true]) }.json
        let k = siri(first: night) { _ in throw URLError(.networkConnectionLost) }
        let both = await k.runner.run(.warmer, side: .both)
        XCTAssertEqual(both.line, "Left: Couldn't do that: can't reach your server right now")
        XCTAssertTrue(both.failed)
        XCTAssertEqual(k.transport.asked.filter { $0.hasPrefix("POST") }.count, 1)
    }

    func testWhatDoesNotApplyIsSaidAndNothingIsSent() async throws {
        let day = try bed("snapshot-day") { settings(&$0, 1, ["partner_can_adjust": true]) }.json
        let k = siri(first: day)
        let expected: [(BedAction, BedRunner.Side, String)] = [
            (.warmer, .mine, "Your side is off right now"),
            (.cooler, .other, "Right's side is off right now"),
            (.offNow, .mine, "Your side is already off"),
            (.offNow, .other, "Right's side is already off"),
            (.extend, .mine, "No flash is running"),
            (.stop, .mine, "No flash is running"),
            (.stop, .both, "Left: No flash is running. Right: No flash is running"),
        ]
        for (action, side, line) in expected {
            let out = await k.runner.run(action, side: side)
            XCTAssertEqual(out.line, line)
            XCTAssertFalse(out.failed, line)
        }
        XCTAssertFalse(k.transport.asked.contains { $0.hasPrefix("POST") })

        let night = try bed("snapshot-night").json
        let running = siri(first: night)
        let on = await running.runner.run(.on)
        XCTAssertEqual(on.line, "Your side is already on")
        XCTAssertFalse(running.transport.asked.contains { $0.hasPrefix("POST") })
    }

    func testTheLineComesFromWhatTheServerReportsAfterwards() async throws {
        // "back on" by day puts tonight's plan back; the side stays off until wind-down, so "Back on" would be wrong
        let skipped = try bed("snapshot-day") { night(&$0, 0, ["state": "skipped", "skip": true]) }.json
        let day = try bed("snapshot-day").json
        let k = siri(first: skipped) { _ in (200, day) }
        let on = await k.runner.run(.on)
        XCTAssertEqual(on.line, "Tonight is back on")
        XCTAssertEqual(body(try XCTUnwrap(k.transport.requests.last)), ["action": "resume", "source": "voice"])
    }

    func testHowIsMyBed() async throws {
        let snap = try bed("snapshot-night")
        let k = siri(first: snap.json)
        let p1 = snap.snapshot.people[0], p2 = snap.snapshot.people[1]
        let mine = await k.runner.status()
        XCTAssertEqual(mine.line, BedStatus(snapshot: snap.snapshot, person: p1, viewer: p1).spoken())
        XCTAssertTrue(mine.line.hasPrefix("Your side: Fall asleep, cooling, 66°. Next: Deep at "), mine.line)
        XCTAssertFalse(mine.failed)
        let other = await k.runner.status(side: .other)
        XCTAssertTrue(other.line.hasPrefix("Right's side: Fall asleep, cooling, 75°. Next: Deep at "), other.line)
        let both = await k.runner.status(side: .both)
        XCTAssertEqual(both.line, BedStatus(snapshot: snap.snapshot, person: p1, viewer: p1).spoken() + " "
                       + BedStatus(snapshot: snap.snapshot, person: p2, viewer: p1).spoken(mine: false))
        XCTAssertFalse(k.transport.asked.contains { $0.hasPrefix("POST") }, "asking changes nothing")
    }

    // MARK: From a widget, with the device key

    private func widget(_ access: SharedAccess?, source: String = "widget", first: String, then: @escaping FakeTransport.Answer = { _ in (500, "{}") }) -> Kit {
        let transport = FakeTransport { r in r.httpMethod == "GET" ? (200, first) : try then(r) }
        return (BedRunner(access: access, source: source, transport: transport), transport)
    }
    private let keyed = SharedAccess(server: "https://sleep.example.com", person: "p1", signIn: true, key: "et_d_key", keyId: "t_1", keyPerson: "p1")

    func testAWidgetButtonGoesWithTheDeviceKey() async throws {
        let night = try bed("snapshot-night").json, flash = try bed("snapshot-flash").json
        let k = widget(keyed, first: night) { _ in (200, flash) }
        let out = await k.runner.run(.hot)
        XCTAssertEqual(out.line, "Hot flash")
        XCTAssertEqual(k.transport.asked, ["GET https://sleep.example.com/api/snapshot", "POST https://sleep.example.com/api/people/p1/flash"])
        for r in k.transport.requests { XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer et_d_key") }
        XCTAssertEqual(body(try XCTUnwrap(k.transport.requests.last)), ["kind": "hot", "source": "widget"])
    }

    func testEverySourceIsOneTheServerKnows() async throws {
        let night = try bed("snapshot-night").json
        for source in ["widget", "tile", "notification", "voice"] {
            XCTAssertNotNil(Fmt.sourceText(source), source)
            let k = widget(keyed, source: source, first: night) { _ in (200, night) }
            _ = await k.runner.run(.cooler)
            XCTAssertEqual(body(try XCTUnwrap(k.transport.requests.last))?["source"], JSONValue.string(source))
        }
    }

    func testAWidgetOnAServerWithoutSignInSendsNoKey() async throws {
        let night = try bed("snapshot-night").json
        let k = widget(SharedAccess(server: "http://192.168.1.20:8790", person: "p2"), first: night) { _ in (200, night) }
        let out = await k.runner.run(.pause)
        XCTAssertEqual(out.line, "Paused for an hour")
        XCTAssertEqual(k.transport.asked.last, "POST http://192.168.1.20:8790/api/people/p2/tonight")
        XCTAssertNil(k.transport.requests.last?.value(forHTTPHeaderField: "Authorization"))
    }

    func testAWidgetWithoutAKeyAsksNothing() async throws {
        let night = try bed("snapshot-night").json
        let signedOut = widget(SharedAccess(server: "https://sleep.example.com", signIn: true), first: night)
        let a = await signedOut.runner.run(.hot)
        XCTAssertEqual(a.line, "Open Ember & Tide and sign in first")
        XCTAssertTrue(a.failed)
        let never = widget(nil, first: night)
        let b = await never.runner.run(.hot)
        XCTAssertEqual(b.line, "Open Ember & Tide and connect to your server first")
        let reason = "This account has no side of the bed, so there's nothing for a widget or watch to control."
        let noSide = widget(SharedAccess(server: "https://sleep.example.com", person: "p2", signIn: true, why: reason), first: night)
        let c = await noSide.runner.run(.hot)
        XCTAssertEqual(c.line, reason)
        XCTAssertEqual(signedOut.transport.asked + never.transport.asked + noSide.transport.asked, [])
    }

    func testWhatTheKeyMayNotDoIsSaidInTheServersWords() async throws {
        // a guest side goes through /api/guest/…, which a device key may not touch
        let guest = try bed("snapshot-guest").json
        let k = widget(keyed, first: guest) { _ in (403, #"{"detail":"\#(keyRefusal)"}"#) }
        let out = await k.runner.run(.warmer)
        XCTAssertEqual(out.line, keyRefusal)
        XCTAssertTrue(out.failed)

        // a key that was revoked
        let gone = FakeTransport { _ in (401, #"{"detail":"Please sign in."}"#) }
        let revoked = await BedRunner(access: keyed, transport: gone).run(.hot)
        XCTAssertEqual(revoked.line, "Open Ember & Tide and sign in first")
    }
}

// MARK: What a widget shows

final class WidgetFeedTests: XCTestCase {
    private let keyed = SharedAccess(server: "https://sleep.example.com", person: "p1", signIn: true, key: "et_d_key", keyId: "t_1", keyPerson: "p1")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testAReadingAndWhenToAskAgain() async throws {
        let night = try bed("snapshot-night").json
        let transport = FakeTransport { _ in (200, night) }
        let cache = MemoryStore()
        let board = await WidgetFeed(access: keyed, cache: cache, transport: transport).load(now: now)
        XCTAssertEqual(board.status?.name, "Left")
        XCTAssertEqual(board.status?.temp, "66°")
        XCTAssertNil(board.trouble)
        XCTAssertNil(board.flashEnds)
        XCTAssertEqual(board.refresh, now.addingTimeInterval(900), "on: every 15 minutes")
        XCTAssertEqual(transport.asked, ["GET https://sleep.example.com/api/snapshot"])
        XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer et_d_key")
        let kept = try XCTUnwrap(cache.string("widget-last"))
        XCTAssertFalse(kept.contains("et_d_key"), "the key is never put beside the reading")
        XCTAssertFalse(String(data: try JSONEncoder().encode(board), encoding: .utf8)?.contains("et_d_key") ?? true,
                       "nor into what a widget's timeline holds")
    }

    func testByDayTheNextLookIsWhenTheSideStarts() async throws {
        let day = try bed("snapshot-day") { $0["now"] = 1798597800.0 - 600 }.json
        let board = await WidgetFeed(access: keyed, cache: MemoryStore(), transport: FakeTransport { _ in (200, day) }).load(now: now)
        XCTAssertEqual(board.refresh.timeIntervalSince(now), 610, accuracy: 0.01)
        let early = try bed("snapshot-day").json
        let later = await WidgetFeed(access: keyed, cache: MemoryStore(), transport: FakeTransport { _ in (200, early) }).load(now: now)
        XCTAssertEqual(later.refresh, now.addingTimeInterval(1800), "off: every 30 minutes")
    }

    func testAFlashCountsDownOnThisPhonesClock() async throws {
        let flash = try bed("snapshot-flash").json
        let board = await WidgetFeed(access: keyed, cache: MemoryStore(), transport: FakeTransport { _ in (200, flash) }).load(now: now)
        XCTAssertEqual(try XCTUnwrap(board.flashEnds).timeIntervalSince(now), 900, accuracy: 0.01)
        XCTAssertEqual(board.refresh, now.addingTimeInterval(300), "an extension made elsewhere shows within five minutes")
        let ending = try bed("snapshot-flash") { $0["now"] = 1798602670.2372797 - 20 }.json
        let last = await WidgetFeed(access: keyed, cache: MemoryStore(), transport: FakeTransport { _ in (200, ending) }).load(now: now)
        XCTAssertEqual(last.refresh.timeIntervalSince(now), 30, accuracy: 0.01, "then just after it has ended (never sooner than 30 s)")
    }

    func testAShortGapKeepsTheLastReadingThenItSaysOffline() async throws {
        let night = try bed("snapshot-flash").json
        let down = Flag()
        let transport = FakeTransport { _ in
            if down.isSet { throw URLError(.timedOut) }
            return (200, night)
        }
        let cache = MemoryStore()
        let feed = WidgetFeed(access: keyed, cache: cache, transport: transport)
        let good = await feed.load(now: now)
        XCTAssertEqual(good.status?.state, "Hot flash")
        down.set()
        for _ in 1...2 {
            let kept = await feed.load(now: now)
            XCTAssertEqual(kept.status?.state, "Hot flash · not updated")
            XCTAssertEqual(kept.status?.stale, true)
            XCTAssertNil(kept.status?.flash, "how long the flash has left is not known any more")
            XCTAssertNil(kept.flashEnds)
            XCTAssertNil(kept.trouble)
            XCTAssertEqual(kept.refresh, now.addingTimeInterval(300))
        }
        let third = await feed.load(now: now)
        XCTAssertNil(third.status)
        XCTAssertEqual(third.trouble, .offline)
    }

    func testAGapWithNothingKeptSaysOfflineAtOnce() async throws {
        let board = await WidgetFeed(access: keyed, cache: MemoryStore(), transport: FakeTransport { _ in throw URLError(.timedOut) }).load(now: now)
        XCTAssertEqual(board.trouble, .offline)
        XCTAssertNil(board.status)
    }

    func testAReadingKeptForSomeoneElseIsNeverShown() async throws {
        let night = try bed("snapshot-night").json
        let cache = MemoryStore()
        _ = await WidgetFeed(access: keyed, cache: cache, transport: FakeTransport { _ in (200, night) }).load(now: now)
        var other = keyed
        other.keyPerson = "p2"
        let board = await WidgetFeed(access: other, cache: cache, transport: FakeTransport { _ in throw URLError(.timedOut) }).load(now: now)
        XCTAssertNil(board.status)
        XCTAssertEqual(board.trouble, .offline)
    }

    func testARevokedKeySaysSignInAndForgetsTheReading() async throws {
        let night = try bed("snapshot-night").json
        let cache = MemoryStore()
        _ = await WidgetFeed(access: keyed, cache: cache, transport: FakeTransport { _ in (200, night) }).load(now: now)
        XCTAssertNotNil(cache.string("widget-last"))
        let board = await WidgetFeed(access: keyed, cache: cache, transport: FakeTransport { _ in (401, #"{"detail":"Please sign in."}"#) }).load(now: now)
        XCTAssertEqual(board.trouble, .signIn)
        XCTAssertNil(board.status)
        XCTAssertNil(cache.string("widget-last"))
    }

    func testWithoutAServerOrAKeyNothingIsAsked() async throws {
        let transport = FakeTransport { _ in (200, "{}") }
        let cache = MemoryStore(["widget-last": "old"])
        let none = await WidgetFeed(access: nil, cache: cache, transport: transport).load(now: now)
        XCTAssertEqual(none.trouble, .connect)
        XCTAssertNil(cache.string("widget-last"))
        let signedOut = await WidgetFeed(access: SharedAccess(server: "https://sleep.example.com", signIn: true), cache: cache, transport: transport).load(now: now)
        XCTAssertEqual(signedOut.trouble, .signIn)
        XCTAssertEqual(transport.asked, [])
    }

    func testTwoPeopleAndNoSideChosenAsksToChoose() async throws {
        let night = try bed("snapshot-night").json
        let open = SharedAccess(server: "http://192.168.1.20:8790")
        let board = await WidgetFeed(access: open, cache: MemoryStore(), transport: FakeTransport { _ in (200, night) }).load(now: now)
        XCTAssertNil(board.status)
        XCTAssertEqual(board.trouble, .chooseSide)
        XCTAssertEqual(board.trouble?.note, "Open the app to choose your side")
    }

    func testAGuestSideAndALeakAreShownNotPressed() async throws {
        for (name, state) in [("snapshot-guest", "Lent to a guest"), ("snapshot-leak", "Possible leak: both sides turned off")] {
            let json = try bed(name).json
            let board = await WidgetFeed(access: keyed, cache: MemoryStore(), transport: FakeTransport { _ in (200, json) }).load(now: now)
            XCTAssertEqual(board.status?.state, state)
            XCTAssertEqual(board.status?.lookOnly, true)
        }
    }
}

// MARK: The card on the Lock Screen

final class FlashLiveTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func status(_ name: String, _ change: (inout [String: Any]) -> Void = { _ in }) throws -> BedStatus {
        let snap = try bed(name, change).snapshot
        return BedStatus(snapshot: snap, person: snap.people[0], locale: usEnglish)
    }

    func testAFlashStartsTheCard() throws {
        let flash = try status("snapshot-flash")
        guard case .start(let card) = FlashLive.step(showing: nil, status: flash, now: now) else { return XCTFail("no card") }
        XCTAssertEqual(card.title, "Hot flash")
        XCTAssertEqual(card.symbol, "snowflake")
        XCTAssertEqual(card.ends.timeIntervalSince(now), 900, accuracy: 0.01)
        XCTAssertEqual(card.more, "+5 min")
        XCTAssertEqual(card.then, "Then back to Fall asleep")
        XCTAssertEqual(card.temp, "55°")
    }

    func testTheSameFlashReadAgainChangesNothing() throws {
        guard case .start(let card) = FlashLive.step(showing: nil, status: try status("snapshot-flash"), now: now) else { return XCTFail("no card") }
        let later = try status("snapshot-flash") { $0["now"] = (($0["now"] as? Double) ?? 0) + 60 }
        XCTAssertEqual(FlashLive.step(showing: card, status: later, now: now.addingTimeInterval(60)), .nothing)
        XCTAssertEqual(FlashLive.step(showing: card, status: later, now: now.addingTimeInterval(61.5)), .nothing, "a second or two of drift")
    }

    func testMoreTimeAndADifferentFlashDrawItAgain() throws {
        guard case .start(let card) = FlashLive.step(showing: nil, status: try status("snapshot-flash"), now: now) else { return XCTFail("no card") }
        let longer = try status("snapshot-flash") { root in
            person(&root, 0) { p in
                var n = p["night"] as? [String: Any] ?? [:]
                var f = n["flash"] as? [String: Any] ?? [:]
                f["end"] = ((f["end"] as? Double) ?? 0) + 300
                n["flash"] = f
                p["night"] = n
            }
        }
        guard case .update(let next) = FlashLive.step(showing: card, status: longer, now: now) else { return XCTFail("not drawn again") }
        XCTAssertEqual(next.ends.timeIntervalSince(card.ends), 300, accuracy: 0.01)

        let cold = try status("snapshot-flash") { root in
            person(&root, 0) { p in
                var n = p["night"] as? [String: Any] ?? [:]
                var f = n["flash"] as? [String: Any] ?? [:]
                f["kind"] = "cold"
                n["flash"] = f
                p["night"] = n
            }
        }
        guard case .update(let other) = FlashLive.step(showing: card, status: cold, now: now) else { return XCTFail("not drawn again") }
        XCTAssertEqual(other.title, "Cold flash")
    }

    func testWhenTheFlashIsOverTheCardGoes() throws {
        guard case .start(let card) = FlashLive.step(showing: nil, status: try status("snapshot-flash"), now: now) else { return XCTFail("no card") }
        XCTAssertEqual(FlashLive.step(showing: card, status: try status("snapshot-night"), now: now), .end)
        XCTAssertEqual(FlashLive.step(showing: card, status: nil, now: now), .end, "signed out, or no bed to read")
        XCTAssertEqual(FlashLive.step(showing: card, status: try status("snapshot-flash").notUpdated(), now: now), .end,
                       "an old reading is not counted down from")
        XCTAssertEqual(FlashLive.step(showing: nil, status: try status("snapshot-night"), now: now), .nothing)
        XCTAssertEqual(FlashLive.step(showing: nil, status: nil, now: now), .nothing)
        // the flash has run out but the side is still easing back: no card for that
        let easing = try status("snapshot-flash") { $0["now"] = 1798602670.2372797 + 30 }
        XCTAssertNil(easing.flash)
        XCTAssertEqual(easing.next, "Easing back after the flash")
        XCTAssertEqual(FlashLive.step(showing: card, status: easing, now: now), .end)
    }
}
