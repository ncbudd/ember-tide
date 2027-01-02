import XCTest
@testable import EmberKit

final class APIClientTests: XCTestCase {
    func testEveryRequestCarriesTheAppHeadersAndTheSession() async throws {
        let t = FakeTransport { _ in (200, #"{"ok": true}"#) }
        let api = APIClient(session: makeSession(), transport: t)
        _ = try await api.json("POST", "/api/people/p1/flash", body: ["kind": "hot"])
        let r = try XCTUnwrap(t.requests.first)
        XCTAssertEqual(r.url?.absoluteString, "https://sleep.example.com/api/people/p1/flash")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Embertide"), "1")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Embertide-Client"), "app")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(r.httpBody.flatMap { String(data: $0, encoding: .utf8) }, #"{"kind":"hot"}"#)
        let active = await api.activeBase
        XCTAssertEqual(active, "https://sleep.example.com")
    }

    func testNoTokenNoAuthorizationHeaderAndGetHasNoBody() async throws {
        let t = FakeTransport { _ in (200, "{}") }
        let api = APIClient(session: makeSession(token: ""), transport: t)
        _ = try await api.json("GET", "/api/auth/state")
        let r = try XCTUnwrap(t.requests.first)
        XCTAssertNil(r.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(r.httpBody)
        XCTAssertNil(r.value(forHTTPHeaderField: "Content-Type"))
    }

    func testTheServersOwnWordsAreKept() async {
        let t = FakeTransport { _ in (409, #"{"detail": "That side is lent to a guest."}"#) }
        let api = APIClient(session: makeSession(), transport: t)
        do {
            _ = try await api.json("POST", "/api/people/p1/flash", body: [:])
            XCTFail("should have failed")
        } catch let e as APIError {
            XCTAssertEqual(e.message, "That side is lent to a guest.")
            XCTAssertTrue(e.write)
            XCTAssertEqual(e.status, 409)
        } catch { XCTFail("\(error)") }
    }

    func testAValidationErrorNamesTheField() {
        let body = #"{"detail": [{"loc": ["body", "wake_time"], "msg": "must be before noon", "type": "value_error"}]}"#
        XCTAssertEqual(APIClient.reason(Data(body.utf8), status: 422), "wake time: must be before noon")
        XCTAssertEqual(APIClient.reason(Data("not json".utf8), status: 502), "502")
        XCTAssertEqual(APIClient.reason(Data(#"{"detail": [{"loc": ["body"]}]}"#.utf8), status: 422), "not allowed")
    }

    func testAnEndedSessionIsReportedButNotForTheSignInCalls() async {
        let t = FakeTransport { _ in (401, #"{"detail": "Please sign in."}"#) }
        let api = APIClient(session: makeSession(), transport: t)
        let out = Flag()
        await api.whenSignedOut { out.set() }
        _ = try? await api.json("POST", "/api/auth/login", body: ["username": "a", "password": "b"])
        XCTAssertFalse(out.isSet)
        _ = try? await api.json("GET", "/api/snapshot")
        XCTAssertTrue(out.isSet)
    }

    func testCannotReachTheServer() async {
        let t = FakeTransport { _ in throw URLError(.notConnectedToInternet) }
        let api = APIClient(session: makeSession(server: "http://192.168.1.20:8790"), transport: t)
        do {
            _ = try await api.json("GET", "/api/snapshot")
            XCTFail("should have failed")
        } catch let e as APIError {
            XCTAssertEqual(e.message, "can't reach your server right now")
            XCTAssertFalse(e.write)
            XCTAssertNil(e.status)
        } catch { XCTFail("\(error)") }
        XCTAssertEqual(t.asked, ["GET http://192.168.1.20:8790/api/snapshot"])
    }

    func testNoServerChosenYet() async {
        let t = FakeTransport { _ in (200, "{}") }
        let api = APIClient(session: makeSession(server: ""), transport: t)
        do { _ = try await api.json("GET", "/api/snapshot"); XCTFail("should have failed") } catch {}
        XCTAssertTrue(t.asked.isEmpty)
    }

    // MARK: the home address as a fallback

    private func fallbackSession() -> Session {
        let s = makeSession()
        s.lan = "http://192.168.1.20:8790"
        s.serverId = "abc123"
        return s
    }

    /// The person's own server at its home address, with the encrypted one out of reach: it proves that it knows the sign-in.
    private func home(_ failure: URLError.Code = .cannotConnectToHost, proof: @escaping (String) -> (Int, String) = { nonce in
        (200, #"{"proof": "\#(HomeProof.answer(to: nonce, token: "tok"))"}"#)
    }) -> FakeTransport {
        FakeTransport { r in
            let u = r.url!.absoluteString
            if u.hasPrefix("https://") { throw URLError(failure) }
            if u.hasSuffix("/healthz") { return (200, #"{"ok": true, "version": "0.1.61", "id": "abc123"}"#) }
            if u.hasSuffix("/api/auth/proof") { return proof(try JSONValue(data: r.httpBody!)["nonce"].string!) }
            return (200, #"{"from": "home"}"#)
        }
    }

    func testTheProofIsTheOneTheServerWorksOut() {
        // the same example as in the server's and the web app's tests
        XCTAssertEqual(HomeProof.key("example-sign-in"), "864c7d48a7a3d561")
        XCTAssertEqual(HomeProof.answer(to: "00112233445566778899aabbccddeeff", token: "example-sign-in"), "9c2911b9aa880052601618c6c9072e4d90981a0ced2d9dddccf978aa62d83e8a")
        let a = HomeProof.nonce(), b = HomeProof.nonce()
        XCTAssertNotEqual(a, b)
        XCTAssertNotNil(a.range(of: "^[0-9a-f]{32}$", options: .regularExpression), a)
    }

    func testAHomeAddressThatCannotProveItGetsNothing() async {
        // it knows the server's id, as anyone can, but not the sign-in; or it repeats an old answer; or it is too old to
        let repeated = #"{"proof": "\#(HomeProof.answer(to: "00", token: "tok"))"}"#
        let answers: [(what: String, answer: (Int, String))] = [
            ("repeated", (200, repeated)), ("empty", (200, #"{"proof": ""}"#)), ("nothing", (200, "{}")),
            ("old", (404, #"{"detail": "Not Found"}"#)), ("outside", (403, #"{"detail": "no"}"#)),
        ]
        for (what, answer) in answers {
            let t = home { _ in answer }
            let api = APIClient(session: fallbackSession(), transport: t)
            do { _ = try await api.json("GET", "/api/snapshot"); XCTFail(what) } catch {}
            XCTAssertEqual(t.asked, ["GET https://sleep.example.com/api/snapshot", "GET http://192.168.1.20:8790/healthz",
                                     "POST http://192.168.1.20:8790/api/auth/proof"], what)
            XCTAssertTrue(t.requests.dropFirst().allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil }, what)
            XCTAssertFalse(t.requests.dropFirst().contains { $0.httpBody.map { String(decoding: $0, as: UTF8.self).contains("tok\"") } ?? false }, what)
        }
    }

    func testAPasswordNeverGoesToTheHomeAddressInstead() async {
        let t = home()
        let s = fallbackSession()
        s.token = ""
        let api = APIClient(session: s, transport: t)
        do { _ = try await api.json("POST", "/api/auth/login", body: ["username": "a", "password": "b"]); XCTFail("should have failed") } catch {}
        XCTAssertEqual(t.asked, ["POST https://sleep.example.com/api/auth/login"])
    }

    func testAChangeIsSentToTheHomeAddressOnlyWhenItCannotHaveArrived() async throws {
        for code in [URLError.Code.networkConnectionLost, .timedOut, .badServerResponse] {
            let t = home(code)
            let api = APIClient(session: fallbackSession(), transport: t)
            do { _ = try await api.json("POST", "/api/people/p1/adjust", body: ["delta_c": 0.5]); XCTFail("\(code.rawValue)") } catch {}
            XCTAssertEqual(t.asked, ["POST https://sleep.example.com/api/people/p1/adjust"], "\(code.rawValue)")
            // only looking is fine any time
            _ = try await api.json("GET", "/api/snapshot")
        }
        for code in [URLError.Code.cannotConnectToHost, .cannotFindHost, .notConnectedToInternet, .secureConnectionFailed] {
            let t = home(code)
            let api = APIClient(session: fallbackSession(), transport: t)
            _ = try await api.json("POST", "/api/people/p1/adjust", body: ["delta_c": 0.5])
            XCTAssertEqual(t.asked.last, "POST http://192.168.1.20:8790/api/people/p1/adjust", "\(code.rawValue)")
        }
    }

    // MARK: a plain home address is looked at first

    private func homeSession() -> Session {
        let s = makeSession(server: "http://192.168.1.20:8790")
        s.serverId = "abc123"
        return s
    }

    func testAPlainAddressIsAskedWhoItIsBeforeAnythingGoesThere() async throws {
        let t = home()
        let api = APIClient(session: homeSession(), transport: t)
        _ = try await api.json("POST", "/api/people/p1/health", body: ["hr": [60]])
        _ = try await api.json("GET", "/api/snapshot")
        XCTAssertEqual(t.asked, ["GET http://192.168.1.20:8790/healthz", "POST http://192.168.1.20:8790/api/people/p1/health",
                                 "GET http://192.168.1.20:8790/api/snapshot"])
        XCTAssertNil(t.requests[0].value(forHTTPHeaderField: "Authorization"))
        await api.forgetLan()                                          // another network, perhaps
        _ = try await api.json("GET", "/api/snapshot")
        XCTAssertEqual(t.asked.filter { $0.hasSuffix("/healthz") }.count, 2)
    }

    func testSeveralAtOnceAskOnlyOnce() async {
        let t = home()
        let api = APIClient(session: homeSession(), transport: t)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<6 { group.addTask { _ = try? await api.json("GET", "/api/snapshot") } }
        }
        XCTAssertEqual(t.asked.filter { $0.hasSuffix("/healthz") }.count, 1)
        XCTAssertEqual(t.asked.filter { $0.hasSuffix("/api/snapshot") }.count, 6)
    }

    func testAStrangerAtThePlainAddressGetsNothing() async {
        for (body, another) in [(#"{"ok": true, "version": "0.1.60", "id": "someone-else"}"#, true),          // another server
                                (#"{"ok": true, "version": "0.1.60"}"#, false),                               // still starting
                                ("<html>Welcome to your router</html>", false)] {
            let t = FakeTransport { _ in (200, body) }
            let api = APIClient(session: homeSession(), transport: t)
            do { _ = try await api.json("POST", "/api/auth/login", body: ["password": "b"]); XCTFail(body) } catch let e as APIError {
                XCTAssertEqual(e.isAnotherServer, another, body)
                XCTAssertNil(e.status)
            } catch { XCTFail("\(error)") }
            XCTAssertEqual(t.asked, ["GET http://192.168.1.20:8790/healthz"], body)
        }
    }

    func testHomeAddressStandsInWhenItIsTheSameServer() async throws {
        let t = home()
        let api = APIClient(session: fallbackSession(), transport: t)
        let v = try await api.json("GET", "/api/snapshot")
        XCTAssertEqual(v["from"].string, "home")
        XCTAssertEqual(t.asked, ["GET https://sleep.example.com/api/snapshot", "GET http://192.168.1.20:8790/healthz",
                                 "POST http://192.168.1.20:8790/api/auth/proof", "GET http://192.168.1.20:8790/api/snapshot"])
        // the check that it is our server carries no sign-in
        XCTAssertNil(t.requests[1].value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(t.requests[2].value(forHTTPHeaderField: "Authorization"))
        let active = await api.activeBase
        XCTAssertEqual(active, "http://192.168.1.20:8790")
        // within the minute the answer is trusted without asking again
        _ = try await api.json("GET", "/api/snapshot")
        XCTAssertEqual(t.asked.filter { $0.hasSuffix("/healthz") }.count, 1)
        XCTAssertEqual(t.asked.filter { $0.hasSuffix("/proof") }.count, 1)
    }

    func testSessionNeverGoesToAStrangerAtTheHomeAddress() async {
        let t = FakeTransport { r in
            let u = r.url!.absoluteString
            if u.hasPrefix("https://") { throw URLError(.cannotConnectToHost) }
            return (200, #"{"ok": true, "version": "0.1.55", "id": "someone-else"}"#)
        }
        let api = APIClient(session: fallbackSession(), transport: t)
        do { _ = try await api.json("GET", "/api/snapshot"); XCTFail("should have failed") } catch {}
        XCTAssertEqual(t.asked, ["GET https://sleep.example.com/api/snapshot", "GET http://192.168.1.20:8790/healthz"])
        XCTAssertTrue(t.requests.dropFirst().allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    func testNoFallbackWithoutASavedServerId() async {
        let s = fallbackSession()
        s.serverId = nil
        let t = FakeTransport { _ in throw URLError(.cannotConnectToHost) }
        let api = APIClient(session: s, transport: t)
        do { _ = try await api.json("GET", "/api/snapshot"); XCTFail("should have failed") } catch {}
        XCTAssertEqual(t.asked, ["GET https://sleep.example.com/api/snapshot"])
    }

    // MARK: the encrypted address

    func testEncryptedAddressIsOfferedOnlyWhenItIsThisSameServer() async {
        let t = FakeTransport { r in
            let u = r.url!.absoluteString
            if u.hasPrefix("http://") { return (200, #"{"ok": true, "version": "0.1.55", "id": "abc123", "secure_url": "https://sleep.example.com/"}"#) }
            return (200, #"{"ok": true, "version": "0.1.55", "id": "abc123"}"#)
        }
        let s = makeSession(server: "http://192.168.1.20:8790")
        let api = APIClient(session: s, transport: t)
        let offer = await api.secureAddressOffer()
        XCTAssertEqual(offer, "https://sleep.example.com")
        s.declinedSecure = "https://sleep.example.com"
        let again = await api.secureAddressOffer()
        XCTAssertNil(again)
    }

    func testEncryptedAddressThatAnswersAsAnotherServerIsNotOffered() async {
        let t = FakeTransport { r in
            let u = r.url!.absoluteString
            if u.hasPrefix("http://") { return (200, #"{"ok": true, "id": "abc123", "secure_url": "https://evil.example.com"}"#) }
            return (200, #"{"ok": true, "id": "other"}"#)
        }
        let api = APIClient(session: makeSession(server: "http://192.168.1.20:8790"), transport: t)
        let offer = await api.secureAddressOffer()
        XCTAssertNil(offer)
    }

    func testOnlyHostAndPortOfAnOfferedAddressAreTakenOverAndOnlyFromThisServer() async {
        for (said, id, expected) in [("https://sleep.example.com:8443/", "abc123", "https://sleep.example.com:8443"),
                                     ("https://sleep.example.com@evil.example.com/x?y", "abc123", "https://evil.example.com"),
                                     ("http://sleep.example.com", "abc123", nil), ("https://sleep.example.com", "other", nil)] as [(String, String, String?)] {
            let t = FakeTransport { _ in (200, #"{"ok": true, "id": "\#(id)", "secure_url": "\#(said)"}"#) }
            let s = makeSession(server: "http://192.168.1.20:8790")
            s.serverId = "abc123"
            let offer = await APIClient(session: s, transport: t).secureAddressOffer()
            XCTAssertEqual(offer, expected, said)
        }
    }

    func testAnotherServerAtTheEncryptedAddressIsNotMovedTo() async {
        let t = FakeTransport { _ in (200, #"{"ok": true, "id": "other"}"#) }
        let s = makeSession(server: "http://192.168.1.20:8790")
        s.serverId = "abc123"
        let moved = await APIClient(session: s, transport: t).switchToSecureAddress("https://sleep.example.com")
        XCTAssertFalse(moved)
        XCTAssertEqual(s.server, "http://192.168.1.20:8790")
        XCTAssertEqual(s.serverId, "abc123")
    }

    func testMovingToTheEncryptedAddressKeepsTheHomeOne() async {
        let t = FakeTransport { _ in (200, #"{"ok": true, "id": "abc123"}"#) }
        let s = makeSession(server: "http://192.168.1.20:8790")
        s.declinedSecure = "https://old.example.com"
        let api = APIClient(session: s, transport: t)
        let moved = await api.switchToSecureAddress("https://sleep.example.com")
        XCTAssertTrue(moved)
        XCTAssertEqual(s.server, "https://sleep.example.com")
        XCTAssertEqual(s.lan, "http://192.168.1.20:8790")
        XCTAssertEqual(s.serverId, "abc123")
        XCTAssertNil(s.declinedSecure)
        XCTAssertEqual(s.token, "tok")
    }

    func testSessionStorage() {
        let s = makeSession(server: "http://192.168.1.20:8790///")
        XCTAssertEqual(s.server, "http://192.168.1.20:8790")
        s.person = "p2"
        s.lan = "http://192.168.1.20:8790/"
        s.forgetServer()
        XCTAssertEqual(s.server, "")
        XCTAssertEqual(s.token, "")
        XCTAssertNil(s.person)
        XCTAssertNil(s.lan)
        XCTAssertNil(s.serverId)
    }

    func testRetryDelays() async {
        let delays = await MainActor.run { (1...7).map { LiveConnection.retryDelay(afterFailures: $0) } }
        XCTAssertEqual(delays, [3, 6, 12, 24, 30, 30, 30])
    }

    func testStaysSignedInWhenTheSecretStoreRefusesTheWrite() {
        final class Refusing: KeyValueStore, @unchecked Sendable {
            func string(_ key: String) -> String? { nil }
            func set(_ value: String?, for key: String) {}
        }
        let session = Session(plain: MemoryStore(), secret: Refusing())
        XCTAssertEqual(session.token, "")
        session.token = "abc"
        XCTAssertEqual(session.token, "abc")
        session.forgetServer()
        XCTAssertEqual(session.token, "")
    }

    func testARequestLostInAClosedConnectionIsSentAgainAndNothingElseIs() {
        let lost = URLError(.networkConnectionLost)
        // the case: a connection the server had closed while it was quiet, and not a byte came back
        XCTAssertTrue(URLSessionTransport.neverArrived(lost, reusedConnection: true, anyAnswer: false))
        // a new connection, or any part of an answer: the request may have reached the server, so not again
        XCTAssertFalse(URLSessionTransport.neverArrived(lost, reusedConnection: false, anyAnswer: false))
        XCTAssertFalse(URLSessionTransport.neverArrived(lost, reusedConnection: true, anyAnswer: true))
        // other failures are told to the person as they are
        for code in [URLError.Code.timedOut, .notConnectedToInternet, .cannotConnectToHost, .cancelled, .badServerResponse] {
            XCTAssertFalse(URLSessionTransport.neverArrived(URLError(code), reusedConnection: true, anyAnswer: false), "\(code.rawValue)")
        }
        XCTAssertFalse(URLSessionTransport.neverArrived(APIError("no", write: true), reusedConnection: true, anyAnswer: false))
        XCTAssertFalse(URLSessionTransport.neverArrived(TimedOut(), reusedConnection: true, anyAnswer: false))
    }

    func testAnAttemptStartsWithNothingSeen() {
        let seen = Attempt().seen
        XCTAssertFalse(seen.reused)
        XCTAssertFalse(seen.answered)
    }
}
