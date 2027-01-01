import CryptoKit
import Foundation

/// The phone's side of signing the watch in and out: the Wear OS phone app's `EmberWear.sync`, for an Apple Watch.
///
/// The watch never gets the phone's sign-in. The phone asks the server for a watch key (scope `watch`: it reads the
/// bed and acts on this person's own side, nothing else, and stops working when the phone signs out) and hands the
/// watch the server's address, that key and whose watch it is. Everything that decides is here, so it can be tested
/// without a watch; `App/Core/WatchLink.swift` only carries the result across.
///
/// The key rests in two places only: the phone's own Keychain and the watch's. What the phone notes down about the
/// watch (`Receipt`) has a digest in its place, and it goes across in a message that is gone once delivered.
public enum WatchHandoff {
    public static let keyLabel = "Apple Watch"

    /// What the phone tells the watch.
    public enum Word: Equatable, Sendable {
        case hand(WatchAccess)
        case signOut
    }

    /// What the phone notes down about what it handed the watch last: enough to see whether that is still right, and
    /// nothing that opens anything.
    public struct Receipt: Codable, Equatable, Sendable {
        public var server: String
        public var person: String
        /// The first half of the key's SHA-256.
        public var key: String
        public var serverId: String?

        public init(_ access: WatchAccess) {
            server = access.server
            person = access.person
            serverId = access.serverId
            key = SHA256.hash(data: Data(access.token.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        }
    }

    /// Where the receipt is kept: a small file in the folder iOS has for the watch that is paired now. iOS removes that
    /// folder when the app is taken off the watch or the watch is unpaired, and gives another watch its own, so the
    /// receipt never speaks for a watch that has nothing.
    public struct ReceiptFile {
        private let file: URL?

        public init(folder: URL?) { file = folder?.appendingPathComponent("handed-over.json") }

        public func read() -> Receipt? {
            guard let file, let data = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode(Receipt.self, from: data)
        }

        public func write(_ receipt: Receipt?) {
            guard let file else { return }
            guard let receipt, let data = try? JSONEncoder().encode(receipt) else {
                try? FileManager.default.removeItem(at: file)
                return
            }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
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

    /// The dictionary sent to the watch. Signing out sends the same keys, empty.
    public static func message(_ word: Word) -> [String: Any] {
        switch word {
        case .hand(let a):
            var all = ["server": a.server, "token": a.token, "person": a.person]
            if let id = a.serverId { all["id"] = id }
            return all
        case .signOut: return ["server": "", "token": "", "person": ""]
        }
    }

    /// The other way round, on the watch; nil for anything else.
    public static func word(_ message: [String: Any]) -> Word? {
        guard let server = message["server"] as? String, let token = message["token"] as? String,
              let person = message["person"] as? String else { return nil }
        let access = WatchAccess(server: server, token: token, person: person, serverId: message["id"] as? String)
        return access.ready ? .hand(access) : .signOut
    }

    /// What a watch that has nothing (or a key that no longer works) says to the phone: what it was handed is lost.
    /// The phone then hands it over again: at once while its app is open, else the next time it is opened, which is
    /// what the watch asks the person to do.
    public static var lost: [String: Any] { ["lost": true] }
    public static func isLost(_ message: [String: Any]) -> Bool { message["lost"] as? Bool == true }

    // MARK: Deciding

    private struct Row: Decodable { let id: String? }
    private struct Made: Decodable {
        let token: String?
        let id: String?
        let person: String?
    }

    /// Called after sign-in, at sign-out, when the server changes, and each time the app starts or comes to the
    /// front. `auth` is the server's last answer to "who is signed in" (nil: not known yet), `watch` whether a watch
    /// with the app on it is paired, `told` what the watch was handed last (nil: nothing, or taken back). Returns
    /// what to tell the watch now, or nil when there is nothing to say.
    ///
    /// A key is only made when a watch is there (or one was signed in before). A key revoked while no watch is there
    /// isn't made again: the watch is signed out instead. A phone that is signed out, has moved to another server, or
    /// whose account has no side of the bed signs the watch out.
    ///
    /// `making` is false when only the watch asked: it gets the key that is there again, but no new one, so a key just
    /// revoked in Settings stays revoked until the app is opened the next time, as it says there.
    public static func keep(session: Session, api: APIClient, auth: AuthState?, watch: Bool, told: Receipt?, making: Bool = true,
                            in store: KeyStore) async -> Word? {
        let server = session.server
        func signedOut() -> Word? {
            store.write(nil)
            return told != nil ? .signOut : nil
        }
        guard !server.isEmpty else { return signedOut() }
        guard let auth else { return nil }                                       // still asking the server who this is
        // signed out on the phone while the server is out of reach: the last answer still names someone
        if auth.enabled == true && session.token.isEmpty { return signedOut() }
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
        if !watch && told == nil { return nil }                                  // no watch: no key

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
            if !making { return nil }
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
        let access = WatchAccess(server: k.server, token: k.token, person: k.person, serverId: session.serverId ?? k.serverId)
        return told == Receipt(access) ? nil : .hand(access)
    }
}
