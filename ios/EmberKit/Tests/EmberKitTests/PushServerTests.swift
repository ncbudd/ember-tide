import XCTest
@testable import EmberKit

/// Notifications and the server: a button that is pressed, and this phone on the person's list.
final class PushServerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: A button

    private func left(_ buttons: [PushMessage.Button] = [.init("Turn it off", "manual_off")], person: String? = "p1", expires: Date? = nil) -> PushMessage {
        PushMessage(kind: "left_on", title: "x", person: person, sent: now, expires: expires, buttons: buttons)
    }

    private func press(_ id: String, _ m: PushMessage, name: String = "one", at: Date? = nil, done: PushDone = PushDone(MemoryStore()),
                       _ transport: FakeTransport) async -> PushAnswer.Outcome {
        await PushAnswer(api: APIClient(session: makeSession(), transport: transport), done: done)
            .press(id, in: m, name: name, person: "p1", now: at ?? now)
    }

    private func said(_ outcome: PushAnswer.Outcome) -> PushAnswer.Said? {
        if case .told(let said, _) = outcome { return said }
        return nil
    }

    func testAButtonIsSentOnceWithThePersonsOwnSignIn() async throws {
        let t = FakeTransport { _ in (200, "{}") }
        let done = PushDone(MemoryStore())
        let first = await press("0.manual_off", left(), done: done, t)
        XCTAssertEqual(said(first), PushAnswer.Said("Done: Turn it off", "Open the app to change it"))
        XCTAssertEqual(t.asked, ["POST https://sleep.example.com/api/people/p1/adjust/clear?source=notification"])
        XCTAssertEqual(t.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        guard case .nothing = await press("0.manual_off", left(), done: done, t) else { return XCTFail("sent twice") }
        XCTAssertEqual(t.asked.count, 1)
        _ = await press("0.manual_off", left(), name: "another", done: done, t)
        XCTAssertEqual(t.asked.count, 2)
    }

    func testTheBedAfterwardsComesBack() async throws {
        let body = String(decoding: try fixture("snapshot-night"), as: UTF8.self)
        let t = FakeTransport { _ in (200, body) }
        guard case .told(_, let snapshot) = await press("0.manual_off", left(), t) else { return XCTFail("nothing told") }
        XCTAssertEqual(snapshot?.people.isEmpty, false)
    }

    func testTheServersOwnWordsForAJob() async {
        let job = left([.init("It's done", "care_done", ref: "tablets"), .init("Remind me next week", "care_later", ref: "tablets")])
        let told = FakeTransport { _ in (200, #"{"after_done": "Done. Next in 3 months.", "after_snooze": "Again on Friday."}"#) }
        let a = await press("0.care_done", job, told), b = await press("1.care_later", job, told)
        XCTAssertEqual(said(a), PushAnswer.Said("Done. Next in 3 months."))
        XCTAssertEqual(said(b), PushAnswer.Said("Again on Friday."))
        let silent = FakeTransport { _ in (200, #"{"after_done": ""}"#) }
        let c = await press("0.care_done", job, silent), d = await press("1.care_later", job, silent)
        XCTAssertEqual(said(c), PushAnswer.Said("Marked done."))
        XCTAssertEqual(said(d), PushAnswer.Said("I'll remind you next week."))
        let card = left([.init("Read review", "open", ref: "/sleep#review"), .init("Not now", "card_later", ref: "review-2026-12-31")])
        let e = await press("1.card_later", card, silent)
        XCTAssertEqual(said(e), PushAnswer.Said("Okay. It's kept under Sleep, Review"))
    }

    func testAButtonThatOpensAPageSendsNothing() async {
        let t = FakeTransport { _ in (200, "{}") }
        guard case .open("/sleep#review") = await press("0.open", left([.init("Read review", "open", ref: "/sleep#review")]), t) else { return XCTFail("no page") }
        XCTAssertTrue(t.asked.isEmpty)
    }

    func testWhatItSaysWhenItDidNotWork() async {
        let away = FakeTransport { _ in throw URLError(.notConnectedToInternet) }
        let a = await press("0.manual_off", left(), away)
        XCTAssertEqual(said(a), PushAnswer.Said("Couldn't reach Ember & Tide", "Try again from the app", failed: true))
        let no = FakeTransport { _ in (409, #"{"detail": "That side is lent to a guest."}"#) }
        let b = await press("0.manual_off", left(), no)
        XCTAssertEqual(said(b), PushAnswer.Said("Couldn't do that", "That side is lent to a guest.", failed: true))
        let gone = FakeTransport { _ in (404, #"{"detail": "that question is gone"}"#) }
        let g = await press("0.manual_off", left(), gone)
        XCTAssertEqual(said(g), PushAnswer.Said("Couldn't do that", "That question is gone", failed: true))
        let out = FakeTransport { _ in (401, #"{"detail": "Please sign in."}"#) }
        let c = await press("0.manual_off", left(), out)
        XCTAssertEqual(said(c), PushAnswer.Said("You're signed out", "Open the app to sign in, then try again there.", failed: true))
        let proxy = FakeTransport { _ in (502, "<html>") }
        let d = await press("0.manual_off", left(), proxy)
        XCTAssertEqual(said(d), PushAnswer.Said("Couldn't do that", "Try again from the app", failed: true))
    }

    func testNothingIsSentForAnotherNightOrAnotherPerson() async {
        let t = FakeTransport { _ in (200, "{}") }
        let skip = left([.init("Off tonight", "skip")], expires: now.addingTimeInterval(3600))
        let late = await press("0.skip", skip, at: now.addingTimeInterval(3600), t)
        XCTAssertEqual(said(late), PushAnswer.Said("That night is over", "Nothing was changed.", failed: true))
        let theirs = await press("0.manual_off", left(person: "p2"), t)
        XCTAssertEqual(said(theirs)?.failed, true)
        let unknown = await press("1.skip", skip, t)
        XCTAssertEqual(said(unknown)?.failed, true)
        XCTAssertTrue(t.asked.isEmpty)
        let inTime = await press("0.skip", skip, at: now.addingTimeInterval(3599), t)
        XCTAssertEqual(said(inTime)?.failed, false)
        XCTAssertEqual(t.asked.count, 1)
    }

    func testOnlyTheLastFiftyAnswersAreRemembered() {
        let store = MemoryStore()
        for i in 0..<60 { XCTAssertTrue(PushDone(store).claim("m\(i)")) }
        XCTAssertFalse(PushDone(store).claim("m59"))
        XCTAssertFalse(PushDone(store).claim("m10"))
        XCTAssertTrue(PushDone(store).claim("m9"))
    }

    // MARK: On the server's list

    /// A server with a list, as far as an iPhone sees it.
    private final class Bench: @unchecked Sendable {
        let store = MemoryStore(), secret = MemoryStore()
        let session: Session
        var list: [String: String] = [:]                     // the server's name for it: its token
        var look: (Int, String)?
        var refuse: (Int, String)?
        var down = false
        private var made = 0
        private(set) var transport: FakeTransport!
        private(set) var api: APIClient!

        init(server: String = "https://sleep.example.com") {
            session = makeSession(server: server)
            session.serverId = "s1"
            transport = FakeTransport { [unowned self] r in try answer(r) }
            api = APIClient(session: session, transport: transport)
        }

        var memory: PushMemory { PushMemory(store) }
        var mailbox: PushMailboxStore { PushMailboxStore(secret) }
        var keep: PushKeep { PushKeep(session: session, api: api, memory: memory, mailbox: mailbox) }

        private func answer(_ r: URLRequest) throws -> (Int, String) {
            if down { throw URLError(.cannotConnectToHost) }
            let body = (try? JSONValue(data: r.httpBody ?? Data())) ?? .null
            switch "\(r.httpMethod ?? "") \(r.url?.path ?? "")" {
            case "GET /api/notify/me/push":
                if let look { return look }
                let rows = list.keys.sorted().map { #"{"id": "\#($0)", "device": "iPhone", "ts": 1, "kind": "apns"}"# }
                return (200, #"{"server": null, "fcm": true, "apns": true, "devices": [\#(rows.joined(separator: ","))]}"#)
            case "POST /api/notify/me/push":
                if let refuse { return refuse }
                made += 1
                list = list.filter { $0.value != body["endpoint"].string }
                list["d\(made)"] = body["endpoint"].string
                return (200, #"{"ok": true, "id": "d\#(made)"}"#)
            case "POST /api/notify/me/push/remove":
                list = list.filter { $0.value != body["endpoint"].string }
                return (200, #"{"ok": true}"#)
            default: return (404, "{}")
            }
        }

        func step(_ person: String? = "p1", _ allowed: PushKeep.Allowed = .yes, token: String? = "aa01") async -> PushStand {
            await keep.step(person: person, allowed: allowed, name: "iPhone", sandbox: true) { token }
        }
        var writes: [String] { transport.asked.filter { $0.hasPrefix("POST") }.map { String($0.split(separator: "/").last ?? "") } }
        func body(_ i: Int) throws -> JSONValue { try JSONValue(data: transport.requests.filter { $0.httpMethod == "POST" }[i].httpBody ?? Data()) }
    }

    func testNothingHappensUntilThePersonAsks() async {
        let b = Bench()
        let off = await b.step()
        XCTAssertEqual(off, .off)
        XCTAssertTrue(b.transport.asked.isEmpty)
        XCTAssertNil(b.mailbox.read())
    }

    func testThisPhoneIsPutOnTheListOnce() async throws {
        let b = Bench()
        b.memory.wanted = true
        let on = await b.step()
        XCTAssertEqual(on, .on)
        XCTAssertEqual(b.writes, ["push"])
        let sent = try b.body(0)
        let box = try XCTUnwrap(b.mailbox.read())
        XCTAssertEqual(box.person, "p1")
        XCTAssertEqual(sent, ["kind": "apns", "endpoint": "aa01", "p256dh": .string(box.keys.p256dh), "auth": .string(box.keys.authText),
                              "device": "iPhone", "platform": "ios", "sandbox": true, "person": "p1"])
        XCTAssertEqual(b.memory.record, PushRecord(server: "https://sleep.example.com", serverId: "s1", person: "p1", token: "aa01", sandbox: true, id: "d1"))
        // the next times there is nothing to do
        let again = await b.step()
        XCTAssertEqual(again, .on)
        XCTAssertEqual(b.writes, ["push"])
        XCTAssertEqual(b.mailbox.read(), box)
    }

    func testANewAddressAndATakenAwayPhone() async {
        let b = Bench()
        b.memory.wanted = true
        _ = await b.step()
        let keys = b.mailbox.read()
        let moved = await b.step(token: "bb02")
        XCTAssertEqual(moved, .on)
        XCTAssertEqual(b.writes, ["push", "push", "remove"])
        XCTAssertEqual(b.list, ["d2": "bb02"], "the old address is off the list")
        XCTAssertEqual(b.mailbox.read(), keys, "what is still on its way can be read")
        // taken off the list on the server's side
        b.list = [:]
        _ = await b.step(token: "bb02")
        XCTAssertEqual(b.list, ["d3": "bb02"])
        XCTAssertEqual(b.memory.record?.id, "d3")
    }

    func testAnotherPersonGetsKeysOfTheirOwn() async {
        let b = Bench()
        b.memory.wanted = true
        _ = await b.step("p1")
        let first = b.mailbox.read()
        let on = await b.step("p2")
        XCTAssertEqual(on, .on)
        XCTAssertEqual(b.writes, ["push", "remove", "push"])
        XCTAssertEqual(b.mailbox.read()?.person, "p2")
        XCTAssertNotEqual(b.mailbox.read()?.keys, first?.keys)
    }

    func testTurnedOffOrNotAllowed() async {
        let b = Bench()
        b.memory.wanted = true
        _ = await b.step()
        let denied = await b.step("p1", .no)
        XCTAssertEqual(denied, .denied)
        XCTAssertEqual(b.list, [:])
        XCTAssertNil(b.mailbox.read())
        XCTAssertTrue(b.memory.wanted, "allowed again in the iPhone's Settings, it comes back by itself")
        let back = await b.step()
        XCTAssertEqual(back, .on)
        b.memory.wanted = false
        let off = await b.step()
        XCTAssertEqual(off, .off)
        XCTAssertEqual(b.list, [:])
        XCTAssertNil(b.memory.record)
        // a phone set up from a backup has not been asked yet
        b.memory.wanted = true
        let unasked = await b.step("p1", .notAsked)
        XCTAssertEqual(unasked, .off)
    }

    func testTheRecordInABackupOfAnotherPhone() async {
        let b = Bench()
        b.memory.wanted = true
        _ = await b.step()
        b.mailbox.write(nil)                                      // keys don't travel in a backup
        let on = await b.step(token: "cc03")
        XCTAssertEqual(on, .on)
        XCTAssertEqual(b.list, ["d1": "aa01", "d2": "cc03"], "the other phone stays on the list")
    }

    func testWhatCanBeInTheWay() async {
        func stand(_ set: (Bench) -> Void, token: String? = "aa01", person: String? = "p1") async -> PushStand {
            let b = Bench()
            b.memory.wanted = true
            set(b)
            let s = await b.step(person, token: token)
            XCTAssertNil(b.memory.record)
            return s
        }
        let old = await stand { $0.look = (200, #"{"server": null, "fcm": true, "devices": []}"#) }
        XCTAssertEqual(old, .old)
        let older = await stand { $0.look = (404, "{}") }
        XCTAssertEqual(older, .old)
        let off = await stand { $0.look = (200, #"{"apns": false, "devices": []}"#) }
        XCTAssertEqual(off, .relayOff)
        let down = await stand { $0.down = true }
        XCTAssertEqual(down, .unreachable(on: false))
        let proxy = await stand { $0.look = (502, "<html>") }
        XCTAssertEqual(proxy, .unreachable(on: false))
        let no = await stand { $0.refuse = (422, #"{"detail": "That doesn't look like an iPhone's push token."}"#) }
        XCTAssertEqual(no, .refused("That doesn't look like an iPhone's push token."))
        let sideless = await stand({ _ in }, person: nil)
        XCTAssertEqual(sideless, .refused("This account isn't linked to a side of the bed."))
        let nowhere = await stand({ _ in }, token: nil)
        XCTAssertEqual(nowhere, .noAddress)
    }

    func testOutOfReachKeepsWhatIsThere() async {
        let b = Bench()
        b.memory.wanted = true
        _ = await b.step()
        b.down = true
        let s = await b.step()
        XCTAssertEqual(s, .unreachable(on: true))
        XCTAssertNotNil(b.memory.record)
        XCTAssertNotNil(b.mailbox.read())
    }

    /// Moving to the encrypted address is still the same server; another server is not, and is never told about the
    /// address this phone had at the first.
    func testTheSameServerAtAnotherAddress() async {
        let b = Bench(server: "http://192.168.1.20:8790")
        b.memory.wanted = true
        _ = await b.step()
        b.session.lan = b.session.server
        b.session.server = "https://sleep.example.com"
        let on = await b.step()
        XCTAssertEqual(on, .on)
        XCTAssertEqual(b.writes, ["push"])
        XCTAssertEqual(b.memory.record?.server, "https://sleep.example.com")
        b.session.forgetServer()
        b.session.server = "https://other.example.com"
        b.session.serverId = "s2"
        b.memory.wanted = false
        _ = await b.step()
        XCTAssertEqual(b.writes, ["push"])
        XCTAssertNil(b.memory.record)
        XCTAssertNil(b.mailbox.read())
    }

    func testGoodbyeWithTheSignInThatStillCounts() async {
        let b = Bench()
        b.memory.wanted = true
        _ = await b.step()
        let held = b.session.held()
        b.session.forgetServer()
        XCTAssertEqual(held.token, "tok")
        await b.keep.leave(through: APIClient(session: held, transport: b.transport))
        XCTAssertEqual(b.list, [:])
        XCTAssertEqual(b.transport.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertNil(b.mailbox.read())
        XCTAssertNil(b.memory.record)
        XCTAssertTrue(b.memory.wanted, "whoever signs in here next is asked nothing twice")
    }

    func testWhichOfApplesServices() {
        func profile(_ rights: String) -> Data {
            Data([0x30, 0x82, 0xff]) + Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>Entitlements</key><dict>\(rights)</dict></dict></plist>".utf8) + Data([0, 1])
        }
        XCTAssertTrue(PushService.isSandbox(profile: profile("<key>aps-environment</key><string>development</string>")))
        XCTAssertFalse(PushService.isSandbox(profile: profile("<key>aps-environment</key><string>production</string>")))
        XCTAssertFalse(PushService.isSandbox(profile: profile("")))
        XCTAssertFalse(PushService.isSandbox(profile: nil), "from the App Store")
        XCTAssertFalse(PushService.isSandbox(profile: Data("</plist><plist".utf8)))
    }

    func testTheWordsForEachStand() {
        let all: [PushStand] = [.checking, .off, .settingUp, .on, .denied, .relayOff, .old, .unreachable(on: true), .unreachable(on: false),
                                .refused("No."), .noAddress, .notKept]
        XCTAssertEqual(all.map { $0.summary ?? "-" }, ["-", "Off", "Setting up…", "On", "Blocked by iOS", "Not available on this server", "Needs a server update",
                                                       "On", "Needs a look", "Needs a look", "Needs a look", "Needs a look"])
        XCTAssertEqual(all.filter { $0.trouble() == nil }, [.checking, .off, .settingUp, .on])
        XCTAssertTrue(PushStand.denied.trouble(on: "iPad")?.contains("the iPad's Settings") == true)
        XCTAssertEqual(PushStand.refused("No.").trouble(), "No.")
    }

    func testAWebAppOnTheHomeScreen() async throws {
        let t = FakeTransport { r in
            r.httpMethod == "GET"
                ? (200, #"{"available": true, "devices": [{"id": "w1", "device": "iPhone", "platform": "ios"}, {"id": "w2", "device": "Browser", "platform": "desktop"}]}"#)
                : (200, #"{"ok": true}"#)
        }
        let door = PushDoor(api: APIClient(session: makeSession(), transport: t), person: "p1")
        let apps = try await door.homeScreenApps()
        XCTAssertEqual(apps, [.init(id: "w1", name: "iPhone")])
        try await door.removeHomeScreenApp("w1")
        try await door.test()
        XCTAssertEqual(t.asked, ["GET https://sleep.example.com/api/notify/me/webpush?person=p1", "POST https://sleep.example.com/api/notify/me/push/remove",
                                 "POST https://sleep.example.com/api/notify/me/push/test?person=p1"])
    }
}
