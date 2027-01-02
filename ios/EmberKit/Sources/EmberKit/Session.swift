import Foundation
#if canImport(Security)
import Security
#endif

/// A place to keep short strings. The sign-in token goes into the Keychain; everything else into UserDefaults.
public protocol KeyValueStore: AnyObject, Sendable {
    func string(_ key: String) -> String?
    func set(_ value: String?, for key: String)
}

/// Kept in memory only: for tests and previews.
public final class MemoryStore: KeyValueStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    public init(_ values: [String: String] = [:]) { self.values = values }
    public func string(_ key: String) -> String? { lock.lock(); defer { lock.unlock() }; return values[key] }
    public func set(_ value: String?, for key: String) { lock.lock(); defer { lock.unlock() }; values[key] = value }
}

/// UserDefaults, optionally the App Group's (so the widget and the watch hand-off can read where the server is).
public final class DefaultsStore: KeyValueStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let prefix: String
    public init(suite: String? = nil, prefix: String = "et.") {
        self.defaults = suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        self.prefix = prefix
    }
    public func string(_ key: String) -> String? { defaults.string(forKey: prefix + key) }
    public func set(_ value: String?, for key: String) {
        if let value { defaults.set(value, forKey: prefix + key) } else { defaults.removeObject(forKey: prefix + key) }
    }
}

#if canImport(Security)
/// The Keychain: readable after the first unlock (so a background sync works on a locked phone), never synced to
/// iCloud and never restored onto another device.
public final class KeychainStore: KeyValueStore, @unchecked Sendable {
    private let service: String
    private let accessGroup: String?
    public init(service: String = "app.embertide", accessGroup: String? = nil) {
        self.service = service
        self.accessGroup = accessGroup
    }
    private func base(_ key: String) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key]
        if let accessGroup { q[kSecAttrAccessGroup as String] = accessGroup }
        return q
    }
    public func string(_ key: String) -> String? {
        var q = base(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    public func set(_ value: String?, for key: String) {
        SecItemDelete(base(key) as CFDictionary)
        guard let value else { return }
        var q = base(key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
#endif

/// Where the server is and who is signed in on this phone.
public final class Session: @unchecked Sendable {
    private let plain: KeyValueStore
    private let secret: KeyValueStore
    private let lock = NSLock()
    private var cachedToken: String?

    public init(plain: KeyValueStore, secret: KeyValueStore) {
        self.plain = plain
        self.secret = secret
    }

    /// The server's address without a trailing slash; empty until one is chosen.
    public var server: String {
        get { plain.string("server") ?? "" }
        set { plain.set(Session.trimmed(newValue), for: "server") }
    }
    /// The plain home address, kept as a fallback once the app has moved to the encrypted one.
    public var lan: String? {
        get { plain.string("lan") }
        set { plain.set(newValue.map(Session.trimmed), for: "lan") }
    }
    /// The server's id (from /healthz) as it was when the person chose it: the home address is only used as a fallback
    /// when it answers with this same id.
    public var serverId: String? {
        get { plain.string("server-id") }
        set { plain.set(newValue, for: "server-id") }
    }
    /// The encrypted address the person said no to, so it is not offered at every launch.
    public var declinedSecure: String? {
        get { plain.string("secure-declined") }
        set { plain.set(newValue, for: "secure-declined") }
    }
    /// Whose phone this is (a person id), when the account does not decide it.
    public var person: String? {
        get { plain.string("person") }
        set { plain.set(newValue, for: "person") }
    }
    /// The sign-in for this server. Kept in memory as well as in the secret store: every request needs it, and a
    /// phone whose Keychain refuses the write (it can, right after a restore) still stays signed in until the app is
    /// closed, instead of bouncing back to the sign-in form.
    public var token: String {
        get {
            lock.withLock {
                if let cached = cachedToken { return cached }
                let stored = secret.string("token") ?? ""
                cachedToken = stored
                return stored
            }
        }
        set {
            lock.withLock {
                cachedToken = newValue
                secret.set(newValue.isEmpty ? nil : newValue, for: "token")
            }
        }
    }

    /// Picking a different server: forget everything tied to the old one.
    public func forgetServer() {
        token = ""
        for k in ["server", "lan", "server-id", "secure-declined", "person"] { plain.set(nil, for: k) }
    }

    static func trimmed(_ s: String) -> String {
        var s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}
