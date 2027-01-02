import Foundation

/// This phone as the server has it: written down when the server took it, and read when it has to be taken off again
/// (by then the app may already be looking at another server). No key and no sign-in in it.
public struct PushRecord: Codable, Equatable, Sendable {
    public var server: String
    public var lan: String?
    public var serverId: String?
    /// Whose notifications come here.
    public var person: String
    /// The address Apple gave this phone.
    public var token: String
    public var sandbox: Bool
    /// The server's name for this phone in the person's list.
    public var id: String

    public init(server: String, lan: String? = nil, serverId: String? = nil, person: String, token: String, sandbox: Bool, id: String) {
        self.server = server
        self.lan = lan
        self.serverId = serverId
        self.person = person
        self.token = token
        self.sandbox = sandbox
        self.id = id
    }

    /// Still the same server: by its id where both are known (its address changes when the app moves to the encrypted
    /// one), else by address.
    public func isFor(_ session: Session) -> Bool {
        if let a = serverId, let b = session.serverId, !a.isEmpty, !b.isEmpty { return a == b }
        return server == session.server || (!session.server.isEmpty && lan == session.server) || (session.lan != nil && server == session.lan)
    }
}

/// What this phone keeps about its notifications, apart from the keys: what the person chose here, and the record.
public final class PushMemory: @unchecked Sendable {
    private let store: KeyValueStore
    public init(_ store: KeyValueStore) { self.store = store }

    /// The person turned notifications on here, and has not turned them off since. iOS may say no all the same.
    public var wanted: Bool {
        get { store.string("push-wanted") == "1" }
        set { store.set(newValue ? "1" : nil, for: "push-wanted") }
    }
    public var record: PushRecord? {
        get { store.string("push-record").flatMap { try? JSONDecoder().decode(PushRecord.self, from: Data($0.utf8)) } }
        set { store.set(newValue.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }, for: "push-record") }
    }
}

/// The server's side of it: who may send here (`/api/notify/me/push`).
public struct PushDoor: Sendable {
    /// One of a person's devices.
    public struct Device: Equatable, Sendable {
        public let id: String
        public let name: String
    }

    /// What the server can do for an iPhone.
    public enum Server: Equatable, Sendable {
        /// Ready; these phones are registered for this person.
        case ready([Device])
        /// Its owner turned the push relay off, and iPhones can only be reached through it.
        case relayOff
        /// From before iPhones got notifications.
        case old
    }

    private let api: APIClient
    /// Whose: only asked for by a server without a sign-in, elsewhere the account decides.
    private let person: String

    public init(api: APIClient, person: String) {
        self.api = api
        self.person = person
    }

    private var query: String { "?person=\(person.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }

    public func look() async throws -> Server {
        let a: JSONValue
        do { a = try await api.json("GET", "/api/notify/me/push" + query) } catch let e as APIError where e.status == 404 || e.status == 405 { return .old }
        guard let apns = a["apns"].bool else { return .old }
        guard apns else { return .relayOff }
        return .ready((a["devices"].array ?? []).compactMap { d in d["id"].string.map { Device(id: $0, name: d["device"].string ?? "") } })
    }

    /// Puts this phone on the person's list, or renews it there. Gives back the server's name for it.
    public func register(token: String, keys: PushKeys, name: String, sandbox: Bool) async throws -> String {
        let a = try await api.json("POST", "/api/notify/me/push",
                                   body: ["kind": "apns", "endpoint": .string(token), "p256dh": .string(keys.p256dh), "auth": .string(keys.authText),
                                          "device": .string(String(name.prefix(60))), "platform": "ios", "sandbox": .bool(sandbox), "person": .string(person)])
        guard let id = a["id"].string, !id.isEmpty else { throw APIError("the server's answer couldn't be read", write: true) }
        return id
    }

    public func remove(token: String, limit: TimeInterval = APIClient.usual) async throws {
        _ = try await api.json("POST", "/api/notify/me/push/remove", body: ["endpoint": .string(token), "person": .string(person)], limit: limit)
    }

    /// Sends a test message to all of the person's devices.
    public func test() async throws {
        _ = try await api.json("POST", "/api/notify/me/push/test" + query, body: [:], limit: 30)
    }

    /// Home Screen web apps on an iPhone or iPad that get this person's notifications as well.
    public func homeScreenApps() async throws -> [Device] {
        let a = try await api.json("GET", "/api/notify/me/webpush" + query)
        return (a["devices"].array ?? []).compactMap { d in
            guard d["platform"].string == "ios", let id = d["id"].string else { return nil }
            return Device(id: id, name: d["device"].string ?? "")
        }
    }

    public func removeHomeScreenApp(_ id: String) async throws {
        _ = try await api.json("POST", "/api/notify/me/push/remove", body: ["id": .string(id), "person": .string(person)])
    }
}

extension Session {
    /// This session as it is now, in memory only: for saying goodbye to a server while the app already moves on.
    public func held() -> Session {
        let s = Session(plain: MemoryStore(), secret: MemoryStore())
        s.server = server
        s.lan = lan
        s.serverId = serverId
        s.person = person
        s.token = token
        return s
    }
}
