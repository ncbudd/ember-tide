import XCTest
#if canImport(UserNotifications)
import UserNotifications
#endif
@testable import EmberKit

/// Notifications, from the encrypted push to what it says and what its buttons send. The messages in
/// Fixtures/push-vectors.json were made by the server's own code (ios/scripts/push-vectors.py).
final class PushTests: XCTestCase {
    private struct Vectors {
        let keys: PushKeys
        let now: Date
        let ends: Date
        let sealed: [String: String]
        let plain: [String: JSONValue]
        let names: [String]
        let p256dh: String
        let buttons: [(label: String, act: String)]
    }

    private func vectors() throws -> Vectors {
        let j = try JSONValue(data: fixture("push-vectors"))
        let all = j["messages"].array ?? []
        var sealed: [String: String] = [:], plain: [String: JSONValue] = [:]
        for m in all {
            let name = try XCTUnwrap(m["name"].string)
            sealed[name] = m["e"].string
            plain[name] = try JSONValue(data: Data(XCTUnwrap(m["plain"].string).utf8))
        }
        return Vectors(keys: PushKeys(secret: try XCTUnwrap(Base64URL.data(j["phone"]["secret"].string ?? "")),
                                      auth: try XCTUnwrap(Base64URL.data(j["phone"]["auth"].string ?? ""))),
                       now: Date(timeIntervalSince1970: try XCTUnwrap(j["now"].double)),
                       ends: Date(timeIntervalSince1970: try XCTUnwrap(j["ends"].double)),
                       sealed: sealed, plain: plain, names: all.compactMap { $0["name"].string },
                       p256dh: try XCTUnwrap(j["phone"]["p256dh"].string),
                       buttons: (j["buttons"].array ?? []).map { ($0[0].string ?? "", $0[1].string ?? "") })
    }

    private func message(_ name: String) throws -> PushMessage {
        let v = try vectors()
        return try PushMessage.open(try XCTUnwrap(v.sealed[name]), with: v.keys, now: v.now)
    }

    // MARK: The encryption

    /// The worked example of RFC 8291 (section 5 and appendix A).
    func testTheStandardsOwnExample() throws {
        let keys = PushKeys(secret: try XCTUnwrap(Base64URL.data("q1dXpw3UpT5VOmu_cf_v6ih07Aems3njxI-JWgLcM94")),
                            auth: try XCTUnwrap(Base64URL.data("BTBZMqHH6r4Tts7J_aSIgg")))
        XCTAssertEqual(keys.p256dh, "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4")
        XCTAssertEqual(keys.authText, "BTBZMqHH6r4Tts7J_aSIgg")
        let sealed = try XCTUnwrap(Base64URL.data("DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6Tlz"
            + "AC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN"))
        XCTAssertEqual(String(decoding: try PushSeal.open(sealed, with: keys), as: UTF8.self), "When I grow up, I want to be a watermelon")
    }

    func testEveryMessageOfTheServerOpens() throws {
        let v = try vectors()
        XCTAssertEqual(v.keys.p256dh, v.p256dh)
        XCTAssertGreaterThan(v.names.count, 8)
        for name in v.names {
            let want = try XCTUnwrap(v.plain[name])
            let opened = try PushSeal.open(try XCTUnwrap(Base64URL.data(v.sealed[name] ?? "")), with: v.keys)
            XCTAssertEqual(try JSONValue(data: opened), want, name)
            let m = try message(name)
            XCTAssertEqual(m.kind, want["kind"].string, name)
            XCTAssertEqual(m.title, want["title"].string, name)
            XCTAssertEqual(m.person, want["person"].string, name)
            XCTAssertEqual(m.priority, want["priority"].int, name)
            XCTAssertEqual(m.sent, v.now, name)
            XCTAssertEqual(m.link, want["link"].string, name)
            XCTAssertEqual(m.quiet, name == "morning_update", name)
            let acts = want["actions"].array ?? []
            XCTAssertEqual(m.buttons.map(\.label), acts.compactMap { $0["label"].string }, name)
            XCTAssertEqual(m.buttons.map(\.act), acts.compactMap { $0["act"].string }, name)
            XCTAssertEqual(m.buttons.map(\.ref), acts.map { $0["ref"].string }, name)
        }
        XCTAssertEqual(try message("away_precool").buttons.map(\.minutes), [60, 0, 0])
        XCTAssertEqual(try message("away_precool").expires, v.ends)
        XCTAssertEqual(try message("long").body.count, 600)
    }

    func testWhatIsNotForThisPhoneStaysShut() throws {
        let v = try vectors()
        let e = try XCTUnwrap(v.sealed["left_on"])
        func problem(_ e: String, _ keys: PushKeys) -> PushSeal.Problem? {
            do { _ = try PushMessage.open(e, with: keys); return nil } catch { return error as? PushSeal.Problem }
        }
        XCTAssertNil(problem(e, v.keys))
        XCTAssertEqual(problem(e, .fresh()), .notForThisPhone, "another phone's keys")
        XCTAssertEqual(problem(e, PushKeys(secret: v.keys.secret, auth: Data(repeating: 7, count: 16))), .notForThisPhone, "the secret is part of it")
        var bytes = try XCTUnwrap(Base64URL.data(e))
        bytes[bytes.count - 20] ^= 1
        XCTAssertEqual(problem(Base64URL.text(bytes), v.keys), .notForThisPhone, "changed on the way")
        XCTAssertEqual(problem(Base64URL.text(Data(bytes.prefix(60))), v.keys), .malformed, "cut off")
        XCTAssertEqual(problem("", v.keys), .malformed)
        XCTAssertEqual(problem("not base64 !", v.keys), .malformed)
        XCTAssertEqual(problem(String(repeating: "A", count: 6001), v.keys), .malformed, "longer than any push")
        XCTAssertThrowsError(try PushMessage.open(e, with: PushKeys(secret: Data(), auth: Data())), "damaged keys open nothing")
    }

    func testKeysAreNewEachTimeAndKeptTogether() throws {
        let a = PushKeys.fresh(), b = PushKeys.fresh()
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(Base64URL.data(a.p256dh)?.count, 65)
        XCTAssertEqual(Base64URL.data(a.p256dh)?.first, 4)
        XCTAssertEqual(Base64URL.data(a.authText)?.count, 16)
        XCTAssertFalse((a.p256dh + a.authText).contains { "+/=".contains($0) })
        XCTAssertEqual(PushKeys(secret: Data([1, 2]), auth: Data()).p256dh, "", "damaged")

        let store = MemoryStore()
        let box = PushMailboxStore(store)
        XCTAssertNil(box.read())
        XCTAssertTrue(box.write(PushMailbox(keys: a, person: "p1")))
        XCTAssertEqual(PushMailboxStore(store).read(), PushMailbox(keys: a, person: "p1"))
        XCTAssertTrue(box.write(nil))
        XCTAssertNil(box.read())
        XCTAssertNil(store.string("mailbox"))
        store.set("{\"keys\":", for: "mailbox")
        XCTAssertNil(box.read(), "unreadable counts as none")
    }

    // MARK: Reading a message

    private func read(_ json: String) -> PushMessage? { PushMessage(Data(json.utf8), now: Date(timeIntervalSince1970: 1000)) }

    func testAnOddMessageLosesOnlyWhatIsOdd() throws {
        XCTAssertNil(read("[]"))
        XCTAssertNil(read("hello"))
        XCTAssertNil(read(#"{"t":"other","title":"x"}"#))
        let bare = try XCTUnwrap(read(#"{"t":"et"}"#))
        XCTAssertEqual(bare, PushMessage(kind: "", sent: Date(timeIntervalSince1970: 1000)))
        let odd = try XCTUnwrap(read(#"{"t":"et","v":9,"kind":"new_kind","title":"  Hi \n","body":5,"person":"","priority":1e40,"ts":"x","#
            + #""expires":-4,"quiet":1,"link":7,"actions":[{"label":"Explode","act":"explode"},{"label":"","act":"skip"},"#
            + #"{"label":"Off tonight","act":"skip","minutes":1e99},{"label":"Fourth","act":"skip"}],"more":{}}"#))
        XCTAssertEqual(odd.title, "Hi")
        XCTAssertEqual(odd.body, "")
        XCTAssertNil(odd.person)
        XCTAssertEqual(odd.priority, 3)
        XCTAssertEqual(odd.sent, Date(timeIntervalSince1970: 1000))
        XCTAssertNil(odd.expires)
        XCTAssertFalse(odd.quiet)
        XCTAssertEqual(odd.buttons, [.init("Off tonight", "skip")], "only the first three are looked at, and only known ones kept")
        XCTAssertEqual(read(#"{"t":"et","priority":9}"#)?.priority, 5)
        XCTAssertEqual(read(#"{"t":"et","title":"\#(String(repeating: "a", count: 300))"}"#)?.title.count, 120)
        XCTAssertEqual(read(#"{"t":"et","actions":[{"label":"\#(String(repeating: "a", count: 300))","act":"skip"}]}"#)?.buttons.first?.label.count, 40)
    }

    // MARK: How it shows

    func testHowEachOneShows() throws {
        let v = try vectors()
        func look(_ name: String, at now: Date? = nil) throws -> PushLook? { PushLook.of(try message(name), for: "p1", now: now ?? v.now) }

        let left = try XCTUnwrap(try look("left_on"))
        XCTAssertEqual(left.title, "Your side is still on")
        XCTAssertEqual(left.body, "Nobody has been in it for 20 minutes.")
        XCTAssertEqual(left.level, .active)
        XCTAssertTrue(left.sound)
        XCTAssertEqual(left.thread, "reminders")
        XCTAssertEqual(left.relevance, 0.6, accuracy: 0.001)
        XCTAssertEqual(left.buttons?.all.map(\.label), ["Turn it off"])

        let leak = try XCTUnwrap(try look("leak"), "the household's messages are for everyone")
        XCTAssertEqual(leak.level, .timeSensitive)
        XCTAssertEqual(leak.thread, "trouble")
        XCTAssertNil(leak.buttons)
        XCTAssertEqual(try look("pet_live")?.level, .timeSensitive, "asked while the person lies awake")
        XCTAssertEqual(try look("morning")?.level, .active)
        XCTAssertEqual(try look("maintenance")?.thread, "care")

        let update = try XCTUnwrap(try look("morning_update"))
        XCTAssertEqual(update.level, .passive)
        XCTAssertFalse(update.sound)
        XCTAssertNotNil(update.buttons, "still to be answered")

        XCTAssertNil(try look("other_person"), "never shown to whoever holds this phone now")
        XCTAssertEqual(PushLook.of(PushMessage(kind: "x", sent: v.now), for: "p1", now: v.now)?.title, "Ember & Tide")
    }

    func testOnceTheNightIsOverThereIsNothingToPress() throws {
        let v = try vectors()
        let m = try message("away_precool")
        XCTAssertEqual(m.ends, v.ends)
        XCTAssertFalse(m.isOver(at: v.ends.addingTimeInterval(-1)))
        XCTAssertTrue(m.isOver(at: v.ends))
        let late = try XCTUnwrap(PushLook.of(m, for: "p1", now: v.ends.addingTimeInterval(60)))
        XCTAssertNil(late.buttons)
        XCTAssertFalse(late.sound)
        XCTAssertEqual(late.level, .passive)
        XCTAssertEqual(late.title, m.title)
        // without a time from the server: twelve hours
        var plain = m
        plain.expires = nil
        XCTAssertEqual(plain.ends, v.now.addingTimeInterval(12 * 3600))
        // the others don't run out
        XCTAssertNil(try message("maintenance").ends)
        XCTAssertNil(try message("left_on").ends)
        XCTAssertFalse(try message("leak").isOver(at: .distantFuture))
    }

    // MARK: Buttons

    /// Every button notify.py writes is in a set iOS is told about when the app starts. The pet questions are not: a
    /// pet's name is in them.
    func testTheAppKnowsTheServersButtons() throws {
        let known = Set(PushButtons.known.flatMap { set in set.all.map { "\($0.label)|\($0.id.split(separator: ".").last ?? "")" } })
        XCTAssertEqual(PushButtons.known.count, 10)
        for (label, act) in try vectors().buttons where !act.hasPrefix("pet_") {
            XCTAssertTrue(known.contains("\(label)|\(act)"), "\(label) (\(act))")
        }
        XCTAssertEqual(Set(PushButtons.known.map(\.id)).count, 10)
        XCTAssertTrue(PushButtons.known.allSatisfy { $0.id.hasPrefix(PushButtons.prefix) && $0.id.count == PushButtons.prefix.count + 16 })
        for name in ["left_on", "away_precool", "morning", "review", "away_check", "maintenance"] {
            XCTAssertTrue(PushButtons.known.contains(try XCTUnwrap(PushButtons(try message(name).buttons))), name)
        }
        XCTAssertFalse(PushButtons.known.contains(try XCTUnwrap(PushButtons(try message("pet_live").buttons))))
    }

    func testASetIsNamedAfterItsButtons() throws {
        let a = try XCTUnwrap(PushButtons([.init("It's Biscuit", "pet_yes", ref: "a1"), .init("It's me", "pet_me", ref: "a1")]))
        let b = try XCTUnwrap(PushButtons([.init("It's Biscuit", "pet_yes", ref: "zz"), .init("It's me", "pet_me", ref: "zz")]))
        let c = try XCTUnwrap(PushButtons([.init("It's Maple", "pet_yes", ref: "a1"), .init("It's me", "pet_me", ref: "a1")]))
        XCTAssertEqual(a, b, "the question it is about is read from the message itself")
        XCTAssertNotEqual(a.id, c.id)
        XCTAssertNil(PushButtons([]))
        XCTAssertEqual(try XCTUnwrap(PushButtons(try message("review").buttons)).all.map(\.opens), [true, false])
    }

    func testThePressedButtonIsLookedUpInTheMessage() throws {
        let m = try message("away_precool")
        XCTAssertEqual(PushButtons.pressed("0.pause", in: m), PushMessage.Button("Wait an hour", "pause", minutes: 60))
        XCTAssertEqual(PushButtons.pressed("2.start_now", in: m)?.label, "Start anyway")
        for wrong in ["", "0", "3.skip", "-1.pause", "0.skip", "x.pause", "0.pause.1"] { XCTAssertNil(PushButtons.pressed(wrong, in: m), wrong) }
    }

    func testWhatEachButtonSends() throws {
        func sent(_ act: String, minutes: Int = 0, ref: String? = nil, person: String = "p1") -> String? {
            guard case .send(let path, let body, _, _)? = PushDeed(.init("x", act, minutes: minutes, ref: ref), person: person) else { return nil }
            return path + " " + String(decoding: (try? body.data()) ?? Data(), as: UTF8.self)
        }
        XCTAssertEqual(sent("pause", minutes: 60), #"/api/people/p1/tonight {"action":"pause","minutes":60,"source":"notification"}"#)
        XCTAssertEqual(sent("skip"), #"/api/people/p1/tonight {"action":"skip","source":"notification"}"#)
        XCTAssertEqual(sent("start_now", person: "p2"), #"/api/people/p2/tonight {"action":"start_now","source":"notification"}"#)
        XCTAssertEqual(sent("resume"), #"/api/people/p1/tonight {"action":"resume","source":"notification"}"#)
        XCTAssertEqual(sent("manual_off"), "/api/people/p1/adjust/clear?source=notification {}")
        XCTAssertEqual(sent("feel_cold"), #"/api/people/p1/feedback {"temp":"cold"}"#)
        XCTAssertEqual(sent("feel_right"), #"/api/people/p1/feedback {"temp":"right"}"#)
        XCTAssertEqual(sent("feel_warm"), #"/api/people/p1/feedback {"temp":"warm"}"#)
        XCTAssertEqual(sent("pet_yes", ref: "a1b2"), #"/api/people/p1/pet-question/a1b2 {"answer":"yes"}"#)
        XCTAssertEqual(sent("pet_me", ref: "a1b2"), #"/api/people/p1/pet-question/a1b2 {"answer":"me"}"#)
        XCTAssertEqual(sent("pet_unsure", ref: "a1b2"), #"/api/people/p1/pet-question/a1b2 {"answer":"unsure"}"#)
        for answer in ["away", "night", "home", "back", "still"] {
            XCTAssertEqual(sent("away_\(answer)", ref: "2026-12-31"), #"/api/people/p1/away-check {"answer":"\#(answer)","night":"2026-12-31"}"#)
        }
        XCTAssertEqual(sent("care_done", ref: "tablets"), "/api/care/tablets/done {}")
        XCTAssertEqual(sent("care_later", ref: "tablets"), "/api/care/tablets/snooze {}")
        XCTAssertEqual(sent("card_later", ref: "sugg-2026-12-31"), #"/api/people/p1/morning/dismiss {"id":"sugg-2026-12-31"}"#)
        XCTAssertEqual(PushDeed(.init("x", "open", ref: "/sleep#review"), person: "p1"), .open("/sleep#review"))

        // an id only ever becomes part of an address when it looks like one
        for (act, ref) in [("pet_yes", "../x"), ("pet_yes", ""), ("pet_yes", "a b"), ("pet_yes", "a\n"), ("away_home", "tomorrow"),
                           ("away_home", "2026-12-31\n"), ("care_done", "a/b"), ("care_done", "tablets?x"), ("card_later", "other-2026-12-31"),
                           ("open", "https://example.com"), ("open", "//example.com"), ("open", "")] {
            XCTAssertNil(PushDeed(.init("x", act, ref: ref), person: "p1"), "\(act) \(ref)")
        }
        for act in ["pet_yes", "away_home", "care_done", "card_later", "open", "away_nowhere", "pet_cat", "feel_odd", "unlock", ""] {
            XCTAssertNil(PushDeed(.init("x", act), person: "p1"), act)
        }
        for person in ["", "p1/../p2", "p 1", "p1?x"] { XCTAssertNil(PushDeed(.init("x", "skip"), person: person), person) }
    }

    // MARK: Where a tap goes

    func testWhereATapGoes() {
        let all: [(link: String?, owner: PushPage, other: PushPage)] = [
            (nil, .tonight, .tonight), ("", .tonight, .tonight), ("/", .tonight, .tonight), ("/#x", .tonight, .tonight),
            ("/rhythm", .rhythm, .rhythm), ("/rhythm/", .rhythm, .rhythm),
            ("/sleep", .sleep(review: false), .sleep(review: false)), ("/sleep#review", .sleep(review: true), .sleep(review: true)),
            ("/settings", .settings(nil), .settings(nil)), ("/settings#care", .settings("care"), .settings("care")),
            ("/settings#watch", .settings("watch"), .settings("watch")), ("/settings?a=b#hub", .settings("hub"), .settings("hub")),
            ("/settings#a%20b", .settings(nil), .settings(nil)),
            ("/studio/hub", .settings("hub"), .settings("hub")), ("/studio/devices", .web("/studio/devices"), .tonight),
            ("/studio/notifications", .web("/studio/notifications"), .settings("notify")),
            ("/studio/settings#people", .web("/studio/settings#people"), .settings(nil)),
            ("/studio/data", .web("/studio/data"), .settings(nil)), ("/studio", .web("/studio"), .settings(nil)),
            ("/studio/nowhere", .web("/studio"), .settings(nil)), ("/studios", .tonight, .tonight), ("/elsewhere", .tonight, .tonight),
            ("https://example.com", .tonight, .tonight), ("//example.com", .tonight, .tonight), ("/\\example.com", .tonight, .tonight),
            ("/settings/../api", .tonight, .tonight), ("/sleep\n", .sleep(review: false), .sleep(review: false)), ("/sl eep", .tonight, .tonight),
            ("/" + String(repeating: "a", count: 300), .tonight, .tonight),
        ]
        for (link, owner, other) in all {
            XCTAssertEqual(PushPage.of(link, owner: true), owner, "\(link ?? "nil") as owner")
            XCTAssertEqual(PushPage.of(link, owner: false), other, "\(link ?? "nil")")
        }
    }

    // MARK: Notifications already on the phone

    func testWhichOnesHaveHadTheirTime() throws {
        let v = try vectors()
        func m(_ kind: String, _ after: TimeInterval, person: String? = "p1", buttons: [PushMessage.Button] = []) -> PushMessage {
            PushMessage(kind: kind, person: person, sent: v.now.addingTimeInterval(after), buttons: buttons)
        }
        func item(_ id: String, _ message: PushMessage?, answer: Bool = false, shown: TimeInterval = 0) -> PushTray.Item {
            .init(id: id, shown: v.now.addingTimeInterval(shown), message: message, answer: answer)
        }
        let skip = PushMessage.Button("Off tonight", "skip")
        let items = [item("old", m("morning", 0)), item("new", m("morning", 60)), item("theirs", m("morning", 30, person: "p2")),
                     item("night", m("empty_side", 0, buttons: [skip])), item("unread", nil), item("leak", m("leak", 0, person: nil)),
                     item("said", nil, answer: true)]
        XCTAssertEqual(PushTray.sweep(items, now: v.now.addingTimeInterval(30)), ["old"])
        XCTAssertEqual(PushTray.sweep(items, now: v.now.addingTimeInterval(90)), ["old", "said"])
        XCTAssertEqual(PushTray.sweep(items, now: v.now.addingTimeInterval(13 * 3600)), ["old", "night", "said"])
        XCTAssertEqual(PushTray.sweep([], now: v.now), [])

        // the one arriving takes the place of all earlier ones of its kind, for its person
        XCTAssertEqual(PushTray.sweep(items, arriving: m("morning", 90), now: v.now), ["old", "new"])
        XCTAssertEqual(PushTray.sweep(items, arriving: m("morning", 60), now: v.now), ["old", "new"], "sent in the same second")
        XCTAssertEqual(PushTray.sweep(items, arriving: m("leak", 5, person: nil), now: v.now), ["old", "leak"])
        // one that was overtaken on its way does not chase away the newer one
        XCTAssertEqual(PushTray.sweep(items, arriving: m("morning", 30), now: v.now), ["old"])

        XCTAssertEqual(PushTray.about(["pet_live", "morning"], items), ["old", "new", "theirs"])
    }

    // MARK: What iOS is handed

    #if os(iOS) || os(macOS)
    private func arrived(_ e: String?) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = "Ember & Tide"
        c.body = "New message"
        c.sound = .default
        c.userInfo = ["aps": ["mutable-content": 1], "link": "/studio/access", "actions": "x"]
        if let e { c.userInfo["e"] = e }
        return c
    }

    func testTheNotificationIsFilledIn() throws {
        let v = try vectors()
        let box = PushMailbox(keys: v.keys, person: "p1")
        let e = try XCTUnwrap(v.sealed["away_precool"])
        let came = arrived(e)
        let m = try XCTUnwrap(PushContent.message(came, box, now: v.now))
        let (c, buttons) = PushContent.filled(came, m, for: "p1", now: v.now)
        XCTAssertEqual(c.title, "Pre-conditioning is due, but you're not home")
        XCTAssertEqual(c.body, "Left's side would start now. What should it do?")
        XCTAssertEqual(c.interruptionLevel, .active)
        XCTAssertNotNil(c.sound)
        XCTAssertEqual(c.threadIdentifier, "reminders")
        XCTAssertEqual(c.categoryIdentifier, buttons?.id)
        XCTAssertEqual(c.userInfo as? [String: String], ["e": e], "nothing readable, and nothing anybody else put there, travels along")

        let category = PushContent.category(try XCTUnwrap(buttons))
        XCTAssertEqual(category.actions.map(\.title), ["Wait an hour", "Off tonight", "Start anyway"])
        XCTAssertEqual(category.actions.map(\.identifier), ["0.pause", "1.skip", "2.start_now"])
        XCTAssertTrue(category.actions.allSatisfy { $0.options.isEmpty })
        let review = PushContent.category(try XCTUnwrap(PushButtons(try message("review").buttons)))
        XCTAssertEqual(review.actions.map { $0.options.contains(.foreground) }, [true, false])
    }

    func testWhatCannotBeReadKeepsItsNeutralWords() throws {
        let v = try vectors()
        for (e, box) in [(v.sealed["leak"], PushMailbox(keys: .fresh(), person: "p1")), (v.sealed["leak"], nil), (nil, PushMailbox(keys: v.keys, person: "p1")),
                         ("garbage", PushMailbox(keys: v.keys, person: "p1"))] as [(String?, PushMailbox?)] {
            let came = arrived(e)
            XCTAssertNil(PushContent.message(came, box))
            let (c, buttons) = PushContent.filled(came, nil, for: box?.person)
            XCTAssertEqual(c.title, "Ember & Tide")
            XCTAssertEqual(c.body, "New message")
            XCTAssertNotNil(c.sound, "it may well matter")
            XCTAssertEqual(c.categoryIdentifier, "")
            XCTAssertNil(buttons)
        }
        // for somebody else: neutral words, and no noise
        let came = arrived(v.sealed["other_person"])
        let m = try XCTUnwrap(PushContent.message(came, PushMailbox(keys: v.keys, person: "p1"), now: v.now))
        let (c, buttons) = PushContent.filled(came, m, for: "p1", now: v.now)
        XCTAssertEqual(c.body, "New message")
        XCTAssertNil(c.sound)
        XCTAssertEqual(c.interruptionLevel, .passive)
        XCTAssertNil(buttons)
    }

    func testUrgentAndQuietOnes() throws {
        let v = try vectors()
        func level(_ name: String) throws -> (UNNotificationInterruptionLevel, Bool) {
            let c = PushContent.filled(arrived(v.sealed[name]), try message(name), for: "p1", now: v.now).content
            return (c.interruptionLevel, c.sound != nil)
        }
        XCTAssertTrue(try level("leak") == (.timeSensitive, true))
        XCTAssertTrue(try level("morning_update") == (.passive, false))
        XCTAssertTrue(try level("maintenance") == (.active, true))
    }

    func testTheSetsIOSKnows() throws {
        let pet = PushContent.category(try XCTUnwrap(PushButtons(try message("pet_live").buttons)))
        let gone = PushContent.category(try XCTUnwrap(PushButtons([.init("It's Maple", "pet_yes", ref: "a")])))
        let other = UNNotificationCategory(identifier: "elsewhere", actions: [], intentIdentifiers: [], options: [])
        let usual = PushButtons.known.map(\.id)
        let now = PushContent.categories(had: [pet, gone, other], used: [])
        XCTAssertEqual(Set(now.map(\.identifier)), Set(usual + [pet.identifier, gone.identifier, "elsewhere"]))
        XCTAssertEqual(PushContent.categories(had: now, used: []).count, 13, "no doubles")
        // too many: only what is still in use
        let few = PushContent.categories(had: now, used: [pet.identifier], most: 12)
        XCTAssertEqual(Set(few.map(\.identifier)), Set(usual + [pet.identifier, "elsewhere"]))
    }
    #endif
}
