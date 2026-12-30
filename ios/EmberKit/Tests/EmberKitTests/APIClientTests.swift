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

    func testHomeAddressStandsInWhenItIsTheSameServer() async throws {
        let t = FakeTransport { r in
            let u = r.url!.absoluteString
            if u.hasPrefix("https://") { throw URLError(.cannotConnectToHost) }
            if u.hasSuffix("/healthz") { return (200, #"{"ok": true, "version": "0.1.55", "id": "abc123"}"#) }
            return (200, #"{"from": "home"}"#)
        }
        let api = APIClient(session: fallbackSession(), transport: t)
        let v = try await api.json("GET", "/api/snapshot")
        XCTAssertEqual(v["from"].string, "home")
        XCTAssertEqual(t.asked, ["GET https://sleep.example.com/api/snapshot", "GET http://192.168.1.20:8790/healthz",
                                 "GET http://192.168.1.20:8790/api/snapshot"])
        // the check that it is our server carries no sign-in
        XCTAssertNil(t.requests[1].value(forHTTPHeaderField: "Authorization"))
        let active = await api.activeBase
        XCTAssertEqual(active, "http://192.168.1.20:8790")
        // within the minute the answer is trusted without asking again
        _ = try await api.json("GET", "/api/snapshot")
        XCTAssertEqual(t.asked.filter { $0.hasSuffix("/healthz") }.count, 1)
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
