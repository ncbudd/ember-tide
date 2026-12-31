import Foundation

/// The phone's side of signing the watch in and out: the Wear OS phone app's `EmberWear.sync`, for an Apple Watch.
///
/// The watch never gets the phone's sign-in. The phone asks the server for a watch key (scope `watch`: it reads the
/// bed and acts on this person's own side, nothing else, and stops working when the phone signs out) and hands the
/// watch the server's address, that key and whose watch it is. Everything that decides is here, so it can be tested
/// without a watch; `App/Core/WatchLink.swift` only carries the result across.
public enum WatchHandoff {
    public static let keyLabel = "Apple Watch"

    /// What the phone tells the watch.
    public enum Word: Equatable, Sendable {
        case hand(WatchAccess)
        case signOut
    }

    /// What the watch was told last, as far as the phone knows.
    public enum Told: Equatable, Sendable {
        case nothing
        case signedOut
        case access(WatchAccess)

        /// The watch has (or had) something to forget.
        var holdsKey: Bool { if case .access = self { return true }; return false }
    }

    /// The watch key the phone made, kept in the phone's own Keychain (never where an extension can read it).
    public struct Kept: Codable, Equatable, Sendable {
        public var server: String
        public var serverId: String?
        public var person: String
        public var token: String
        public var id: String?

        public init(server: String, serverId: String? = nil, person: String, token: String, id: String? = nil) {
            self.server = server
            self.serverId = serverId
            self.person = person
            self.token = token
            self.id = id
        }
    }

    public final class KeyStore: @unchecked Sendable {
        public static let item = "watch-key"
        private let store: KeyValueStore

        public init(_ store: KeyValueStore) { self.store = store }

        public func read() -> Kept? {
            guard let text = store.string(Self.item) else { return nil }
            return try? JSONDecoder().decode(Kept.self, from: Data(text.utf8))
        }

        public func write(_ kept: Kept?) {
            guard let kept, let data = try? JSONEncoder().encode(kept), let text = String(data: data, encoding: .utf8) else {
                store.set(nil, for: Self.item)
                return
            }
            store.set(text, for: Self.item)
        }
    }

    // MARK: What goes across

    /// The dictionary sent to the watch (its "application context": the latest one wins, and it waits until the watch
    /// can take it). Signing out sends the same keys, empty.
    public static func context(_ word: Word, at ms: Double) -> [String: Any] {
        switch word {
        case .hand(let a): return ["server": a.server, "token": a.token, "person": a.person, "ts": ms]
        case .signOut: return ["server": "", "token": "", "person": "", "ts": ms]
        }
    }

    /// The other way round: on the watch for what arrived, on the phone for what was sent last.
    public static func told(_ context: [String: Any]) -> Told {
        guard let server = context["server"] as? String, let token = context["token"] as? String,
              let person = context["person"] as? String else { return .nothing }
        let access = WatchAccess(server: server, token: token, person: person)
        return access.ready ? .access(access) : .signedOut
    }

    /// When it was sent, to tell one message from the next.
    public static func stamp(_ context: [String: Any]) -> Double? { context["ts"] as? Double }

    // MARK: Deciding

    private struct Row: Decodable { let id: String? }
    private struct Made: Decodable {
        let token: String?
        let id: String?
        let person: String?
    }

    /// Called after sign-in, at sign-out, when the server changes, and each time the app starts or comes to the
    /// front. `auth` is the server's last answer to "who is signed in" (nil: not known yet), `watch` whether a watch
    /// with the app on it is paired, `told` what the watch was told last. Returns what to tell the watch now, or nil
    /// when there is nothing to say.
    ///
    /// A key is only made when a watch is there (or one was signed in before). A key revoked while no watch is there
    /// isn't made again: the watch is signed out instead. A phone that is signed out, has moved to another server, or
    /// whose account has no side of the bed signs the watch out.
    public static func keep(session: Session, api: APIClient, auth: AuthState?, watch: Bool, told: Told, in store: KeyStore) async -> Word? {
        let server = session.server
        func signedOut() -> Word? {
            store.write(nil)
            return told.holdsKey ? .signOut : nil
        }
        guard !server.isEmpty else { return signedOut() }
        guard let auth else { return nil }                                       // still asking the server who this is
        guard auth.enabled == true, auth.setupNeeded != true, let account = auth.me, let person = account.person, !person.isEmpty else {
            return signedOut()                                                   // no sign-in, signed out, or no side of the bed
        }

        // the key made earlier, for this server and this person
        var kept = store.read()
        if let k = kept {
            let sameServer = k.server == server || (k.serverId != nil && k.serverId == session.serverId)
            if !sameServer || k.person != person || k.token.isEmpty {
                kept = nil
                store.write(nil)
            } else if k.server != server {                                       // the same server at its other address
                kept?.server = server
                store.write(kept)
            }
        }
        if !watch && !told.holdsKey { return nil }                               // no watch: no key

        // revoked in Settings or Studio, or gone with an earlier sign-in: the server no longer lists it
        if let k = kept {
            do {
                let rows = try await api.get("/api/auth/me/device-tokens", as: [Row].self)
                if !rows.contains(where: { $0.id != nil && $0.id == k.id }) {
                    kept = nil
                    store.write(nil)
                }
            } catch let e as APIError {
                if e.status == 401 { return signedOut() }                        // signed out: so is the watch
                // out of reach, or a server that can't list them: what is there still stands
            } catch {}
        }

        if kept == nil {
            if !watch { return signedOut() }                                     // revoked (a lost watch?): don't hand out a new one
            do {
                let made = try await api.post("/api/auth/me/device-tokens", ["scope": "watch", "label": .string(keyLabel)], as: Made.self)
                guard let token = made.token, !token.isEmpty else { return nil }
                let fresh = Kept(server: server, serverId: session.serverId, person: made.person ?? person, token: token, id: made.id)
                store.write(fresh)
                kept = fresh
            } catch let e as APIError {
                return e.status == 401 ? signedOut() : nil                       // anything else: try again next time
            } catch {
                return nil
            }
        }

        guard let k = kept else { return nil }
        let access = WatchAccess(server: k.server, token: k.token, person: k.person)
        return told == .access(access) ? nil : .hand(access)
    }
}
