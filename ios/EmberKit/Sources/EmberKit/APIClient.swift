import Foundation

/// A request that did not work. `write` = it was meant to change something, so the person must hear about it.
public struct APIError: Error, LocalizedError, Equatable, Sendable {
    public let message: String
    public let write: Bool
    /// The HTTP status when the server answered; nil when it could not be reached.
    public let status: Int?

    public init(_ message: String, write: Bool, status: Int? = nil) {
        self.message = message
        self.write = write
        self.status = status
    }
    public var errorDescription: String? { message }

    static let noAnswer = "can't reach your server right now"
    static let another = "another server answers at this address"
    /// An Ember & Tide server answered at the home address, but not the one this phone was connected to.
    public var isAnotherServer: Bool { status == nil && message == APIError.another }
}

/// How a request leaves the phone. The real one is `URLSessionTransport`; tests put their own in.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// URLSession without cookies or a cache, which never follows a redirect: the sign-in is never carried to wherever a
/// redirect points.
public final class URLSessionTransport: NSObject, HTTPTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private var session: URLSession!

    public override init() {
        super.init()
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.waitsForConnectivity = false
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var mayRepeat = true
        while true {
            let attempt = Attempt()
            do {
                let (data, response) = try await session.data(for: request, delegate: attempt)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                return (data, http)
            } catch {
                let seen = attempt.seen
                guard mayRepeat, Self.neverArrived(error, reusedConnection: seen.reused, anyAnswer: seen.answered) else { throw error }
                mayRepeat = false
            }
        }
    }

    /// The server closes a connection that has been quiet for a few seconds. A request sent at that very moment goes
    /// into the closed connection and comes back as "the network connection was lost" without ever having arrived,
    /// so it is sent once more on a new connection, also when it changes something (browsers do the same). Anything
    /// else is not repeated: a connection that was new, or one that got any part of an answer, may have carried the
    /// request to the server.
    static func neverArrived(_ error: Error, reusedConnection: Bool, anyAnswer: Bool) -> Bool {
        guard let e = error as? URLError, e.code == .networkConnectionLost else { return false }
        return reusedConnection && !anyAnswer
    }

    /// No more requests on this one: lets go of its connections (a URLSession keeps its delegate, this object, until then).
    public func finish() { session.finishTasksAndInvalidate() }

    /// For the live connection: a WebSocket on the same session (same no-cookie, no-redirect rules).
    public func webSocket(with url: URL) -> URLSessionWebSocketTask { session.webSocketTask(with: url) }
}

/// What one try of a request went through: whether it used a connection that was already open, and whether any part
/// of an answer came back. (Also refuses redirects, like the session itself.)
final class Attempt: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var reused = false
    private var answered = false

    var seen: (reused: Bool, answered: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (reused, answered)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let last = metrics.transactionMetrics.last else { return }
        lock.lock()
        reused = last.isReusedConnection
        answered = last.response != nil || last.countOfResponseHeaderBytesReceived > 0
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct TimedOut: Error {}

/// Runs `work`, giving up after `seconds` (the work is cancelled).
func withTimeout<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            throw TimedOut()
        }
        defer { group.cancelAll() }
        guard let first = try await group.next() else { throw TimedOut() }
        return first
    }
}

/// Talks to the person's own server: every request goes to the address they chose, with their session as a bearer
/// token. A plain home address has to show first that it is that server (`HomeDoor`). When the encrypted address is out
/// of reach (the internet is down), the home address is used, but only after it has proved it (`HomeProof`).
public actor APIClient {
    /// For answers that take a while (an AI model, working through a whole night again).
    public static let slow: TimeInterval = 270
    public static let usual: TimeInterval = 12

    public let session: Session
    private let transport: HTTPTransport
    private var onSignedOut: (@Sendable () -> Void)?

    /// The address the last request was answered from (the home address while it stands in).
    public private(set) var activeBase = ""
    private let door = HomeDoor()
    private var proof: (lan: String, key: String, ok: Bool, at: Date)?
    private var proofRound = 0

    public init(session: Session, transport: HTTPTransport = URLSessionTransport()) {
        self.session = session
        self.transport = transport
    }

    /// Called when the server says the session is over (401 on anything but the sign-in calls themselves).
    public func whenSignedOut(_ handler: @escaping @Sendable () -> Void) { onSignedOut = handler }

    /// After a network change or a failed fallback: check the home address again before trusting it.
    public func forgetLan() async {
        proof = nil
        proofRound += 1
        activeBase = ""
        await door.forget()
    }

    // MARK: Requests

    public func get<T: Decodable>(_ path: String, as type: T.Type = T.self, limit: TimeInterval = APIClient.usual) async throws -> T {
        try decode(type, try await data("GET", path, limit: limit), write: false)
    }
    public func post<T: Decodable>(_ path: String, _ body: JSONValue = [:], as type: T.Type = T.self,
                                   limit: TimeInterval = APIClient.usual) async throws -> T {
        try decode(type, try await data("POST", path, body: body, limit: limit), write: true)
    }
    public func put<T: Decodable>(_ path: String, _ body: JSONValue, as type: T.Type = T.self,
                                  limit: TimeInterval = APIClient.usual) async throws -> T {
        try decode(type, try await data("PUT", path, body: body, limit: limit), write: true)
    }
    public func patch<T: Decodable>(_ path: String, _ body: JSONValue, as type: T.Type = T.self) async throws -> T {
        try decode(type, try await data("PATCH", path, body: body), write: true)
    }
    public func delete<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        try decode(type, try await data("DELETE", path), write: true)
    }
    /// The answer as loose JSON, for the few places that read one or two fields of a large answer.
    public func json(_ method: String, _ path: String, body: JSONValue? = nil, limit: TimeInterval = APIClient.usual) async throws -> JSONValue {
        let d = try await data(method, path, body: body, limit: limit)
        do { return try JSONValue(data: d) } catch { throw APIError("the server's answer couldn't be read", write: method != "GET") }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data, write: Bool) throws -> T {
        do { return try EmberJSON.decode(type, from: data) } catch {
            throw APIError("the server's answer couldn't be read", write: write)
        }
    }

    /// One request. Never leaves a tap hanging: after `limit` seconds it fails with a clear message.
    public func data(_ method: String, _ path: String, body: JSONValue? = nil, limit: TimeInterval = APIClient.usual) async throws -> Data {
        let write = method != "GET"
        let primary = session.server
        guard !primary.isEmpty else { throw APIError(APIError.noAnswer, write: write) }
        let payload: Data?
        if let body { payload = try? body.data() } else { payload = nil }
        let token = session.token
        let transport = self.transport

        func request(_ base: String) throws -> URLRequest {
            guard let url = URL(string: base + path) else { throw URLError(.badURL) }
            var r = URLRequest(url: url)
            r.httpMethod = method
            r.timeoutInterval = limit
            r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            r.setValue("1", forHTTPHeaderField: "X-Embertide")            // proves the request came from this app
            r.setValue("app", forHTTPHeaderField: "X-Embertide-Client")
            if !token.isEmpty { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            if let payload {
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                r.httpBody = payload
            }
            return r
        }

        let started = Date()
        let answer: (Data, HTTPURLResponse)
        do {
            let first = try request(primary)
            do {
                if primary.hasPrefix("http://"), let id = session.serverId, !id.isEmpty {
                    guard let found = try? await who(at: primary, id: id) else { throw APIError(APIError.noAnswer, write: write) }
                    guard found == .ours else { throw APIError(APIError.another, write: write) }
                }
                answer = try await withTimeout(max(0.5, limit - Date().timeIntervalSince(started))) { try await transport.send(first) }
                activeBase = primary
            } catch is TimedOut {
                throw TimedOut()
            } catch {
                // the encrypted address is out of reach: the home address still works on the home Wi-Fi, once it has
                // proved it is this same server; otherwise the session never leaves for it. Something that changes the
                // bed is only sent there when it can't have arrived already: a step warmer would be taken twice.
                let left = limit - Date().timeIntervalSince(started)
                guard primary.hasPrefix("https://"), let lan = session.lan, !lan.isEmpty, left > 0.5,
                      !write || APIClient.neverLeft(error),
                      !(write && token.isEmpty && path.hasPrefix("/api/auth/")),         // a password, and nothing to prove it with
                      await lanIsOurs(lan, token: token) else { throw error }
                let second = try request(lan)
                do {
                    answer = try await withTimeout(max(0.5, limit - Date().timeIntervalSince(started))) { try await transport.send(second) }
                    activeBase = lan
                } catch {
                    await forgetLan()
                    throw error
                }
            }
        } catch is TimedOut {
            throw APIError(limit > APIClient.usual ? "it took too long to answer" : APIError.noAnswer, write: write)
        } catch let e as APIError {
            throw e
        } catch {
            throw APIError(APIError.noAnswer, write: write)
        }

        let (data, http) = answer
        if http.statusCode == 401 && !path.hasPrefix("/api/auth/") { onSignedOut?() }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError(APIClient.reason(data, status: http.statusCode), write: write, status: http.statusCode)
        }
        return data
    }

    /// The server's own words for why it said no: `detail` as text, or the first field it did not accept.
    static func reason(_ data: Data, status: Int) -> String {
        guard let detail = (try? JSONValue(data: data))?["detail"] else { return "\(status)" }
        if let s = detail.string { return s }
        if let first = detail.array?.first {
            let field = (first["loc"].array ?? []).compactMap(\.string).filter { $0 != "body" }.last
            let msg = first["msg"].string ?? "not allowed"
            return (field.map { $0.replacingOccurrences(of: "_", with: " ") + ": " } ?? "") + msg
        }
        return "\(status)"
    }

    // MARK: Without a sign-in

    /// `/healthz` of any address, with no credentials: is this an Ember & Tide server, and which one.
    public func health(at base: String, timeout: TimeInterval = 4) async throws -> Health {
        guard let url = URL(string: base + "/healthz") else { throw URLError(.badURL) }
        var r = URLRequest(url: url)
        r.timeoutInterval = timeout
        r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let transport = self.transport
        let request = r
        let (data, http) = try await withTimeout(timeout) { try await transport.send(request) }
        guard (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        return try EmberJSON.decode(Health.self, from: data)
    }

    private func who(at base: String, id: String) async throws -> HomeDoor.Who {
        try await door.who(at: base, id: id) { [self] in try await health(at: base, timeout: HomeDoor.patience) }
    }

    /// May the home address stand in for the encrypted one? It has to answer with the saved server id, and where there
    /// is a sign-in also prove that it knows it. That is kept for a minute (a wrong answer for ten seconds) and asked
    /// again after a network change or a failure. A server too old to prove it (before 0.1.61) is not used this way.
    private func lanIsOurs(_ lan: String, token: String) async -> Bool {
        guard let id = session.serverId, !id.isEmpty, (try? await who(at: lan, id: id)) == .ours else { return false }
        if token.isEmpty { return true }                                          // no sign-in: there is nothing to give away
        let key = HomeProof.key(token)
        if let p = proof, p.lan == lan, p.key == key, Date().timeIntervalSince(p.at) < (p.ok ? HomeDoor.holds : 10) { return p.ok }
        let mine = proofRound
        let ok = await proves(lan, token: token, key: key)
        if mine == proofRound { proof = (lan, key, ok, Date()) }                  // a network change meanwhile: don't keep it
        return ok
    }

    private struct Proof: Decodable { let proof: String? }

    private func proves(_ lan: String, token: String, key: String) async -> Bool {
        let nonce = HomeProof.nonce()
        guard let url = URL(string: lan + "/api/auth/proof"),
              let question = try? JSONValue.object(["nonce": .string(nonce), "key": .string(key)]).data() else { return false }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = HomeDoor.patience
        r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        r.setValue("1", forHTTPHeaderField: "X-Embertide")
        r.setValue("app", forHTTPHeaderField: "X-Embertide-Client")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = question
        let transport = self.transport
        let request = r
        guard let (data, http) = try? await withTimeout(HomeDoor.patience, { try await transport.send(request) }),
              http.statusCode == 200, let answer = try? EmberJSON.decode(Proof.self, from: data).proof else { return false }
        return answer == HomeProof.answer(to: nonce, token: token)
    }

    /// Is it certain that a request that failed like this never reached the server? Only then may it go to another
    /// address when it changes something.
    static func neverLeft(_ error: Error) -> Bool {
        guard let e = error as? URLError else { return false }
        switch e.code {
        case .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .internationalRoamingOff,
             .dataNotAllowed, .callIsActive, .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
            return true
        default:
            return false
        }
    }

    // MARK: The encrypted address

    /// Reached over plain http at home: does the server offer an encrypted address that answers as this same server?
    /// Returns it for the person to confirm (the app never moves on its own: anyone on the home Wi-Fi could fake the
    /// plain-http answer). An address the person already said no to is not offered again.
    public func secureAddressOffer() async -> String? {
        let current = session.server
        guard current.hasPrefix("http://") else { return nil }
        guard let a = try? await health(at: current), let id = a.id, !id.isEmpty, id == session.serverId ?? id,
              let secure = a.secureUrl.flatMap(ServerAddress.secure) else { return nil }
        guard session.declinedSecure != secure else { return nil }
        guard let b = try? await health(at: secure), b.ok == true, b.id == id else { return nil }
        return session.server == current ? secure : nil                           // another server was chosen meanwhile
    }

    /// The person said yes: move to the encrypted address, keeping the home one (and the server's id, from the
    /// encrypted answer) for when the internet is down.
    public func switchToSecureAddress(_ secure: String) async -> Bool {
        let current = session.server, known = session.serverId
        guard let b = try? await health(at: secure), b.ok == true, let id = b.id, !id.isEmpty, id == known ?? id,
              session.server == current else { return false }
        session.serverId = id
        if current.hasPrefix("http://") { session.lan = current }
        session.declinedSecure = nil
        session.server = secure
        await forgetLan()
        return true
    }

    /// Already on the encrypted address but signed in before the server id was kept: learn it there (TLS proves who
    /// answered), so the home-address fallback can work.
    public func learnServerId() async {
        guard (session.serverId ?? "").isEmpty, session.server.hasPrefix("https://") else { return }
        if let h = try? await health(at: session.server), h.ok == true, let id = h.id { session.serverId = id }
    }
}
