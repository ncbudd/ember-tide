import Foundation

/// What the widgets, the Control Center buttons and the Lock Screen card are allowed to know: where the server is,
/// whose phone this is, and a key that reads the bed and acts on that person's own side, nothing else.
///
/// The app's own sign-in never comes here. It stays in the app's private Keychain item; the app asks the server for
/// a device key ("phone", the same kind the Android widget uses) and puts only that where its extension can read
/// it. A widget that is taken apart gives away a key that cannot change settings, the other side, a guest side or
/// an account, and that stops working when the person signs out.
public struct SharedAccess: Codable, Equatable, Sendable {
    public var server: String
    public var lan: String?
    public var serverId: String?
    /// Whose phone this is, as chosen in the app.
    public var person: String?
    /// The server asks for a sign-in.
    public var signIn: Bool
    /// The device key; nil on a server without sign-in, and while there is none.
    public var key: String?
    public var keyId: String?
    /// The person the key belongs to: the only side it may act on.
    public var keyPerson: String?
    /// Why there is no key, in the server's own words.
    public var why: String?

    public init(server: String, lan: String? = nil, serverId: String? = nil, person: String? = nil, signIn: Bool = false,
                key: String? = nil, keyId: String? = nil, keyPerson: String? = nil, why: String? = nil) {
        self.server = server
        self.lan = lan
        self.serverId = serverId
        self.person = person
        self.signIn = signIn
        self.key = key
        self.keyId = keyId
        self.keyPerson = keyPerson
        self.why = why
    }

    /// The side a widget shows and acts on: the key's own where there is a sign-in, else the one chosen in the app.
    public var side: String? { signIn ? keyPerson : person }

    /// Something a widget says in place of the bed: a full line, and one or two words for the smallest sizes.
    public struct Trouble: Codable, Equatable, Sendable {
        public var note: String
        public var short: String
        public init(_ note: String, _ short: String) {
            self.note = note
            self.short = short
        }
        public static let connect = Trouble("Open the app to connect", "Open app")
        public static let signIn = Trouble("Open the app to sign in", "Sign in")
        public static let chooseSide = Trouble("Open the app to choose your side", "Open app")
        public static let offline = Trouble("Can't reach your server", "Offline")
    }

    /// What stands between a widget and the bed before it has even asked; nil when it can ask.
    public static func trouble(_ access: SharedAccess?) -> Trouble? {
        guard let access, !access.server.isEmpty else { return .connect }
        if access.signIn && (access.key ?? "").isEmpty {
            if let why = access.why, !why.isEmpty { return Trouble(why, "Open app") }
            return .signIn
        }
        return nil
    }

    /// A session of its own for one request: this server and the key, kept in memory only.
    public func session() -> Session {
        let s = Session(plain: MemoryStore(), secret: MemoryStore())
        s.server = server
        s.lan = lan
        s.serverId = serverId
        s.person = side
        s.token = signIn ? (key ?? "") : ""
        return s
    }
}

/// Where `SharedAccess` is kept: one item in the Keychain group the app shares with its own extension (readable
/// after the first unlock, this device only). Never UserDefaults, an App Group, a log or a widget's timeline.
public final class SharedAccessStore: @unchecked Sendable {
    public static let item = "widget-access"
    private let store: KeyValueStore

    public init(_ store: KeyValueStore) { self.store = store }

    public func read() -> SharedAccess? {
        guard let text = store.string(Self.item) else { return nil }
        return try? JSONDecoder().decode(SharedAccess.self, from: Data(text.utf8))
    }

    /// Keeps it (nil forgets it). False when it could not be read back: the Keychain refused.
    @discardableResult
    public func write(_ access: SharedAccess?) -> Bool {
        guard let access else {
            store.set(nil, for: Self.item)
            return store.string(Self.item) == nil
        }
        guard let data = try? JSONEncoder().encode(access), let text = String(data: data, encoding: .utf8) else { return false }
        store.set(text, for: Self.item)
        return read() == access
    }
}

/// Keeps what the widgets may know in step with the app: called by the app whenever the server, the sign-in or the
/// person it is for changes, and each time it comes to the front.
public enum WidgetAccess {
    public static let keyLabel = "iPhone widgets and controls"

    private struct Row: Decodable { let id: String? }
    private struct Made: Decodable {
        let token: String?
        let id: String?
        let person: String?
    }

    /// `auth` is the server's last answer to "who is signed in" (nil: not known yet), `me` the person this phone is
    /// for. Returns true when what is kept changed, so the widgets are worth drawing again.
    @discardableResult
    public static func keep(session: Session, api: APIClient, auth: AuthState?, me: String?, in store: SharedAccessStore) async -> Bool {
        let old = store.read()
        func settle(_ next: SharedAccess?) -> Bool {
            guard next != old else { return false }
            store.write(next)
            return true
        }
        let server = session.server
        guard !server.isEmpty else { return settle(nil) }
        // another server than the one the key was made for: it must not be sent there
        let before = old?.server == server ? old : nil
        guard let auth else { return before == nil ? settle(nil) : false }

        var next = SharedAccess(server: server, lan: session.lan, serverId: session.serverId, person: me)
        guard auth.enabled == true else { return settle(next) }                 // no sign-in on this server: nothing to keep secret
        next.signIn = true
        // signed out: the server has dropped the key too, or will, and here it goes at once. (With the server out of
        // reach its last answer still names someone.)
        guard let account = auth.me, !session.token.isEmpty else { return settle(next) }

        // the key made earlier, when the server still lists it for this session
        if let before, let key = before.key, !key.isEmpty, before.keyPerson == account.person, account.person != nil {
            next.key = key
            next.keyId = before.keyId
            next.keyPerson = before.keyPerson
            do {
                let rows = try await api.get("/api/auth/me/device-tokens", as: [Row].self)
                if rows.contains(where: { $0.id != nil && $0.id == before.keyId }) { return settle(next) }
            } catch let e as APIError {
                if e.status == nil { return settle(next) }                      // out of reach: what is there still stands
                if e.status == 401 {
                    next.key = nil
                    next.keyId = nil
                    next.keyPerson = nil
                    return settle(next)
                }
            } catch {
                return settle(next)
            }
            next.key = nil
            next.keyId = nil
            next.keyPerson = nil
        }

        // out of reach: what is there stands until the next time, unless it is the key of whoever was signed in before
        func unmade() -> Bool {
            if let old = before?.keyPerson, old != account.person { return settle(next) }
            return false
        }
        // a new one; the server replaces this session's earlier "phone" key with it
        do {
            let made = try await api.post("/api/auth/me/device-tokens", ["scope": "phone", "label": .string(keyLabel)], as: Made.self)
            guard let token = made.token, !token.isEmpty else { return settle(next) }
            next.key = token
            next.keyId = made.id
            next.keyPerson = made.person ?? account.person
        } catch let e as APIError {
            guard let status = e.status else { return unmade() }
            if status == 404 || status == 405 {
                next.why = "Update your server to use widgets with a sign-in"   // a server from before device keys
            } else if status != 401 {
                next.why = e.message                                            // "This account has no side of the bed, …"
            }
        } catch {
            return unmade()
        }
        return settle(next)
    }
}
