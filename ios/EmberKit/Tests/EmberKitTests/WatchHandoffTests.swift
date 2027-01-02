import XCTest
@testable import EmberKit

// The phone's side of signing the watch in and out: when a watch key is made, when it is handed over, and when the
// watch is told to forget it. (`App/Core/WatchLink.swift` carries the result across; nothing is decided there.)

private let home = "http://192.168.1.20:8790"

private func signedIn(person: String? = "p1", role: String = "owner") -> AuthState {
    AuthState(enabled: true, setupNeeded: false, me: AuthMe(kind: "user", id: "u1", name: "left", role: role, person: person))
}

final class WatchHandoffTests: XCTestCase {
    private let made = #"{"token":"et_d_new","id":"t_new","name":"Apple Watch","scope":"watch","person":"p1"}"#

    /// A server that lists `listed` as this account's device keys and makes "et_d_new" when asked for one.
    private func server(listed: [String] = [], mint: (Int, String)? = nil, list: Int = 200) -> FakeTransport {
        let made = self.made
        return FakeTransport { r in
            if r.httpMethod == "POST" { return mint ?? (200, made) }
            if list != 200 { return (list, #"{"detail":"Please sign in."}"#) }
            return (200, "[" + listed.map { #"{"id":"\#($0)","scope":"watch"}"# }.joined(separator: ",") + "]")
        }
    }

    private func keep(_ transport: FakeTransport, session: Session? = nil, auth: AuthState? = signedIn(), watch: Bool,
                      told: WatchHandoff.Receipt? = nil, making: Bool = true, store: WatchHandoff.KeyStore) async -> WatchHandoff.Word? {
        let session = session ?? makeSession(server: home, token: "phone-session")
        return await WatchHandoff.keep(session: session, api: APIClient(session: session, transport: transport), auth: auth,
                                       watch: watch, told: told, making: making, in: store)
    }

    private func body(_ r: URLRequest) -> JSONValue? { r.httpBody.flatMap { try? JSONValue(data: $0) } }

    private let handed = WatchAccess(server: home, token: "et_d_new", person: "p1")

    func testAfterSignInAWatchKeyIsMadeAndHandedOver() async throws {
        let transport = server()
        let store = WatchHandoff.KeyStore(MemoryStore())
        let word = await keep(transport, watch: true, store: store)
        XCTAssertEqual(word, .hand(handed))
        XCTAssertEqual(transport.asked, ["POST \(home)/api/auth/me/device-tokens"])
        let r = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(body(r), ["scope": "watch", "label": "Apple Watch"])
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer phone-session", "made with the phone's sign-in")
        XCTAssertEqual(store.read(), WatchHandoff.Kept(server: home, person: "p1", token: "et_d_new", id: "t_new"))
        // what is handed over is the key, never the phone's sign-in
        XCTAssertFalse("\(String(describing: word))".contains("phone-session"))
    }

    func testNoWatchNoKey() async {
        let transport = server()
        let store = WatchHandoff.KeyStore(MemoryStore())
        let word = await keep(transport, watch: false, store: store)
        XCTAssertNil(word)
        XCTAssertTrue(transport.asked.isEmpty, "the server is not asked for anything")
        XCTAssertNil(store.read())
    }

    func testWhatTheWatchAlreadyHasIsNotSentAgain() async {
        let transport = server(listed: ["t_new"])
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, person: "p1", token: "et_d_new", id: "t_new"))
        let word = await keep(transport, watch: true, told: WatchHandoff.Receipt(handed), store: store)
        XCTAssertNil(word)
        XCTAssertEqual(transport.asked, ["GET \(home)/api/auth/me/device-tokens"], "only: is the key still good?")
        // a watch that was never told (a new watch, or the app put on it later) gets the key that is there
        let later = await keep(transport, watch: true, told: nil, store: store)
        XCTAssertEqual(later, .hand(handed))
        XCTAssertFalse(transport.asked.contains { $0.hasPrefix("POST") }, "no second key")
    }

    func testAKeyRevokedWhileTheWatchIsThereIsMadeAgain() async {
        let transport = server(listed: ["t_other"])
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, person: "p1", token: "et_d_old", id: "t_old"))
        let word = await keep(transport, watch: true, told: WatchHandoff.Receipt(WatchAccess(server: home, token: "et_d_old", person: "p1")), store: store)
        XCTAssertEqual(word, .hand(handed))
        XCTAssertEqual(transport.asked, ["GET \(home)/api/auth/me/device-tokens", "POST \(home)/api/auth/me/device-tokens"])
        XCTAssertEqual(store.read()?.token, "et_d_new")
    }

    func testAKeyRevokedWhileNoWatchIsThereSignsTheWatchOut() async {
        // a lost watch: its key was revoked in Settings. No new one is handed out; the watch is told to forget.
        let transport = server(listed: [])
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, person: "p1", token: "et_d_old", id: "t_old"))
        let word = await keep(transport, watch: false, told: WatchHandoff.Receipt(WatchAccess(server: home, token: "et_d_old", person: "p1")), store: store)
        XCTAssertEqual(word, .signOut)
        XCTAssertEqual(transport.asked, ["GET \(home)/api/auth/me/device-tokens"])
        XCTAssertNil(store.read())
    }

    func testSigningOutOnThePhoneSignsTheWatchOut() async {
        let transport = server()
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, person: "p1", token: "et_d_new", id: "t_new"))
        let out = AuthState(enabled: true, setupNeeded: false, me: nil)
        let word = await keep(transport, auth: out, watch: true, told: WatchHandoff.Receipt(handed), store: store)
        XCTAssertEqual(word, .signOut)
        XCTAssertNil(store.read(), "the phone forgets the key too")
        XCTAssertTrue(transport.asked.isEmpty)
        // said once: a watch that was told is not told again
        let again = await keep(transport, auth: out, watch: true, told: nil, store: store)
        XCTAssertNil(again)
    }

    func testASignInThatHasEndedSignsTheWatchOut() async {
        // the phone still thinks it is signed in; the server says otherwise
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, person: "p1", token: "et_d_new", id: "t_new"))
        let listing = await keep(server(list: 401), watch: true, told: WatchHandoff.Receipt(handed), store: store)
        XCTAssertEqual(listing, .signOut)
        XCTAssertNil(store.read())
        let minting = await keep(server(mint: (401, #"{"detail":"Please sign in."}"#)), watch: true, told: WatchHandoff.Receipt(handed), store: store)
        XCTAssertEqual(minting, .signOut)
        let nothingToTakeBack = await keep(server(mint: (401, "{}")), watch: true, told: nil, store: store)
        XCTAssertNil(nothingToTakeBack)
    }

    func testChangingTheServerSignsTheWatchOutAndANewSignInMakesANewKey() async {
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, serverId: "one", person: "p1", token: "et_d_new", id: "t_new"))
        // "Server: … · change": no server at all
        let none = Session(plain: MemoryStore(), secret: MemoryStore())
        let gone = await keep(server(), session: none, auth: nil, watch: true, told: WatchHandoff.Receipt(handed), store: store)
        XCTAssertEqual(gone, .signOut)
        XCTAssertNil(store.read())
        // another server, signed in there: its own key, to its own address
        store.write(WatchHandoff.Kept(server: home, serverId: "one", person: "p1", token: "et_d_old", id: "t_old"))
        let other = makeSession(server: "https://sleep.example.com", token: "other-session")
        other.serverId = "two"
        let transport = server()
        let word = await keep(transport, session: other, watch: true, told: WatchHandoff.Receipt(WatchAccess(server: home, token: "et_d_old", person: "p1")), store: store)
        XCTAssertEqual(word, .hand(WatchAccess(server: "https://sleep.example.com", token: "et_d_new", person: "p1", serverId: "two")))
        XCTAssertEqual(transport.asked, ["POST https://sleep.example.com/api/auth/me/device-tokens"], "the old key is never sent to the new server")
        XCTAssertEqual(store.read()?.serverId, "two")
    }

    func testTheSameServerAtItsEncryptedAddressKeepsItsKey() async {
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, serverId: "one", person: "p1", token: "et_d_new", id: "t_new"))
        let moved = makeSession(server: "https://sleep.example.com", token: "phone-session")
        moved.serverId = "one"
        let transport = server(listed: ["t_new"])
        let word = await keep(transport, session: moved, watch: true, told: WatchHandoff.Receipt(handed), store: store)
        XCTAssertEqual(word, .hand(WatchAccess(server: "https://sleep.example.com", token: "et_d_new", person: "p1", serverId: "one")), "the watch learns the new address")
        XCTAssertFalse(transport.asked.contains { $0.hasPrefix("POST") })
        XCTAssertEqual(store.read()?.server, "https://sleep.example.com")
    }

    func testNothingIsDecidedBeforeTheServerHasSaidWhoIsSignedIn() async {
        let transport = server()
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, person: "p1", token: "et_d_new", id: "t_new"))
        let word = await keep(transport, auth: nil, watch: true, told: WatchHandoff.Receipt(handed), store: store)
        XCTAssertNil(word)
        XCTAssertNotNil(store.read(), "kept as it is")
        XCTAssertTrue(transport.asked.isEmpty)
    }

    func testOutOfReachChangesNothing() async {
        let silent = FakeTransport { _ in throw URLError(.notConnectedToInternet) }
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, person: "p1", token: "et_d_new", id: "t_new"))
        // the key that is there still stands
        let stays = await keep(silent, watch: true, told: WatchHandoff.Receipt(handed), store: store)
        XCTAssertNil(stays)
        XCTAssertNotNil(store.read())
        // and none can be made
        store.write(nil)
        let none = await keep(silent, watch: true, told: nil, store: store)
        XCTAssertNil(none)
    }

    func testAServerWithoutSignInOrAnAccountWithoutASideHasNothingForAWatch() async {
        let transport = server()
        let store = WatchHandoff.KeyStore(MemoryStore())
        let open = AuthState(enabled: false, me: AuthMe(kind: "open"))
        let a = await keep(transport, auth: open, watch: true, store: store)
        XCTAssertNil(a)
        let b = await keep(transport, auth: signedIn(person: nil), watch: true, store: store)
        XCTAssertNil(b)
        let c = await keep(transport, auth: AuthState(enabled: true, setupNeeded: true), watch: true, store: store)
        XCTAssertNil(c)
        XCTAssertTrue(transport.asked.isEmpty)
        // the server's own no (an account that lost its side meanwhile): nothing is handed over
        let refused = server(mint: (422, #"{"detail":"This account has no side of the bed, so there's nothing for a widget or watch to control."}"#))
        let d = await keep(refused, watch: true, store: store)
        XCTAssertNil(d)
        XCTAssertNil(store.read())
    }

    func testAKeyForSomebodyElseIsNotHandedOver() async {
        // the account on this phone changed to another person's: the old key is theirs no longer
        let transport = server(listed: ["t_old"])
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, person: "p2", token: "et_d_old", id: "t_old"))
        let word = await keep(transport, watch: true, told: WatchHandoff.Receipt(WatchAccess(server: home, token: "et_d_old", person: "p2")), store: store)
        XCTAssertEqual(word, .hand(handed))
        XCTAssertEqual(transport.asked, ["POST \(home)/api/auth/me/device-tokens"])
    }

    // MARK: What goes across

    func testWhatGoesAcrossAndComesBack() throws {
        let sent = WatchHandoff.message(.hand(handed))
        XCTAssertEqual(Set(sent.keys), ["server", "token", "person"])
        XCTAssertEqual(WatchHandoff.word(sent), .hand(handed))
        // it survives being sent as a property list
        let packed = try PropertyListSerialization.data(fromPropertyList: sent, format: .binary, options: 0)
        let unpacked = try XCTUnwrap(PropertyListSerialization.propertyList(from: packed, format: nil) as? [String: Any])
        XCTAssertEqual(WatchHandoff.word(unpacked), .hand(handed))

        XCTAssertEqual(WatchHandoff.word(WatchHandoff.message(.signOut)), .signOut)
        XCTAssertNil(WatchHandoff.word([:]), "not a word from the phone: nothing is forgotten for it")
        XCTAssertNil(WatchHandoff.word(["something": "else"]))
        // the watch's own word to the phone is neither, and only it means "lost"
        XCTAssertNil(WatchHandoff.word(WatchHandoff.lost))
        XCTAssertTrue(WatchHandoff.isLost(WatchHandoff.lost))
        XCTAssertFalse(WatchHandoff.isLost(sent))
        XCTAssertFalse(WatchHandoff.isLost([:]))
    }

    func testTheServersIdGoesAlongSoThatTheWatchCanTellItsServerFromAnother() {
        let known = WatchAccess(server: home, token: "et_d_new", person: "p1", serverId: "one")
        XCTAssertEqual(WatchHandoff.word(WatchHandoff.message(.hand(known))), .hand(known))
        XCTAssertEqual(WatchHandoff.word(WatchHandoff.message(.hand(handed))), .hand(handed))
        XCTAssertNotEqual(WatchHandoff.Receipt(known), WatchHandoff.Receipt(handed), "a watch that was not told the id yet is told")
    }

    func testWhatThePhoneNotesDownHasNoKeyInIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = WatchHandoff.ReceiptFile(folder: folder)
        XCTAssertNil(file.read())
        let receipt = WatchHandoff.Receipt(handed)
        file.write(receipt)
        XCTAssertEqual(file.read(), receipt)
        let inside = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(inside.map(\.lastPathComponent), ["handed-over.json"])
        let text = try String(contentsOf: inside[0], encoding: .utf8)
        XCTAssertFalse(text.contains(handed.token)); XCTAssertFalse(text.contains("et_d_"))
        // it tells one key, one person and one server from another
        XCTAssertNotEqual(receipt, WatchHandoff.Receipt(WatchAccess(server: home, token: "et_d_old", person: "p1")))
        XCTAssertNotEqual(receipt, WatchHandoff.Receipt(WatchAccess(server: home, token: "et_d_new", person: "p2")))
        XCTAssertNotEqual(receipt, WatchHandoff.Receipt(WatchAccess(server: "https://sleep.example.com", token: "et_d_new", person: "p1")))
        file.write(nil)
        XCTAssertNil(file.read())
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        // no watch: there is no folder, and nothing is kept
        let nowhere = WatchHandoff.ReceiptFile(folder: nil)
        nowhere.write(receipt)
        XCTAssertNil(nowhere.read())
    }

    func testSigningOutWhileTheServerIsOutOfReachSignsTheWatchOut() async {
        // the phone forgot its sign-in, but nobody could say so to the server: its last answer still names the person
        let silent = FakeTransport { _ in throw URLError(.cannotConnectToHost) }
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, person: "p1", token: "et_d_new", id: "t_new"))
        let out = makeSession(server: home, token: "")
        let word = await keep(silent, session: out, auth: signedIn(), watch: true, told: WatchHandoff.Receipt(handed), store: store)
        XCTAssertEqual(word, .signOut)
        XCTAssertNil(store.read())
        XCTAssertTrue(silent.asked.isEmpty, "nothing has to be asked for that")
    }

    func testAWatchThatLostItsKeyGetsItAgainButNoNewOne() async {
        let store = WatchHandoff.KeyStore(MemoryStore())
        store.write(WatchHandoff.Kept(server: home, person: "p1", token: "et_d_new", id: "t_new"))
        let there = server(listed: ["t_new"])
        let again = await keep(there, watch: true, told: nil, making: false, store: store)
        XCTAssertEqual(again, .hand(handed))
        XCTAssertEqual(there.asked, ["GET \(home)/api/auth/me/device-tokens"])
        // revoked in Settings a moment ago: the watch asking does not undo that
        let gone = server(listed: [])
        let no = await keep(gone, watch: true, told: nil, making: false, store: store)
        XCTAssertNil(no)
        XCTAssertEqual(gone.asked, ["GET \(home)/api/auth/me/device-tokens"])
        // opening the app does
        let opened = await keep(gone, watch: true, told: nil, store: store)
        XCTAssertEqual(opened, .hand(handed))
        XCTAssertEqual(gone.asked.last, "POST \(home)/api/auth/me/device-tokens")
    }

    func testTheKeyIsKeptAndForgotten() {
        let store = WatchHandoff.KeyStore(MemoryStore())
        XCTAssertNil(store.read())
        let kept = WatchHandoff.Kept(server: home, serverId: "one", person: "p1", token: "et_d_new", id: "t_new")
        store.write(kept)
        XCTAssertEqual(store.read(), kept)
        store.write(nil)
        XCTAssertNil(store.read())
    }
}
