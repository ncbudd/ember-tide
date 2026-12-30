import Foundation

/// Server address, sign-in, and minimal widget metadata shared between the iPhone app, App Intents, widgets,
/// Control Center controls, and Live Activities via an App Group container and shared Keychain access group.
///
/// Extensions run in their own process without `AppModel` or the live WebSocket. They read a `SharedSession`
/// and call `APIClient` directly.
public final class SharedSession: @unchecked Sendable {
    /// App Group identifier configured on both the app and the widget extension targets.
    public static let defaultAppGroup = "group.app.embertide"
    /// Keychain service name shared by the app and extension.
    public static let defaultKeychainService = "app.embertide"
    /// Info.plist key holding `$(AppIdentifierPrefix)app.embertide.shared` once resolved by Xcode.
    public static let keychainAccessGroupInfoKey = "ETKeychainAccessGroup"

    /// Whether an extension has enough saved state to contact the server.
    public enum Readiness: Equatable, Sendable {
        case ready
        case needsServer
        case signedOut
    }

    public let session: Session
    private let meta: KeyValueStore
    private let lock = NSLock()

    public init(plain: KeyValueStore, secret: KeyValueStore) {
        self.session = Session(plain: plain, secret: secret)
        self.meta = plain
    }

    /// The shared session on a real device or simulator: App Group `UserDefaults` for non-secret settings and
    /// shared Keychain for the bearer token.
    public static func shared(
        appGroup: String = defaultAppGroup,
        keychainService: String = defaultKeychainService,
        keychainAccessGroup: String? = resolvedKeychainAccessGroup(),
        defaultsPrefix: String = "et."
    ) -> SharedSession {
        let plain = DefaultsStore(suite: appGroup, prefix: defaultsPrefix)
        #if canImport(Security)
        let secret: KeyValueStore = KeychainStore(service: keychainService, accessGroup: keychainAccessGroup)
        #else
        let secret: KeyValueStore = MemoryStore()
        #endif
        return SharedSession(plain: plain, secret: secret)
    }

    /// Reads the resolved Keychain access group from Info.plist, returning `nil` when absent or still containing
    /// an unexpanded Xcode build variable (e.g. unsigned simulator builds with no `DEVELOPMENT_TEAM`).
    public static func resolvedKeychainAccessGroup(bundle: Bundle = .main) -> String? {
        guard let raw = bundle.object(forInfoDictionaryKey: keychainAccessGroupInfoKey) as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("$(") else { return nil }
        return trimmed
    }

    // MARK: Metadata

    /// Whether the server requires sign-in (`auth.enabled`). Nil when unknown (treated as open until a 401 arrives).
    public var authEnabled: Bool? {
        get {
            switch meta.string("auth-enabled") {
            case "1": return true
            case "0": return false
            default: return nil
            }
        }
        set {
            meta.set(newValue.map { $0 ? "1" : "0" }, for: "auth-enabled")
        }
    }

    /// The person id locked to the signed-in account (`auth.me.person`), if any.
    public var accountPerson: String? {
        get {
            let v = meta.string("account-person")
            return (v?.isEmpty == false) ? v : nil
        }
        set {
            meta.set((newValue?.isEmpty == false) ? newValue : nil, for: "account-person")
        }
    }

    /// The preferred person id for "my side" on this phone: the account's own person first, then the chosen side.
    public var effectivePersonId: String? {
        if let accountPerson, !accountPerson.isEmpty { return accountPerson }
        if let chosen = session.person, !chosen.isEmpty { return chosen }
        return nil
    }

    public var readiness: Readiness {
        if session.server.isEmpty { return .needsServer }
        if authEnabled == true && session.token.isEmpty { return .signedOut }
        return .ready
    }

    public var isReady: Bool { readiness == .ready }

    public var readinessMessage: String? {
        switch readiness {
        case .ready: return nil
        case .needsServer: return "Open Ember & Tide to connect to your server first."
        case .signedOut: return "Open Ember & Tide to sign in first."
        }
    }

    // MARK: Mirroring from the main app

    /// Mirrors the main app's session and auth state into the shared App Group + Keychain stores.
    public func sync(from source: Session, authEnabled: Bool?, accountPerson: String?) {
        lock.withLock {
            if source.server.isEmpty {
                clearUnlocked()
                return
            }
            session.server = source.server
            session.lan = source.lan
            session.serverId = source.serverId
            session.declinedSecure = source.declinedSecure
            session.person = source.person
            session.token = source.token
            self.authEnabled = authEnabled
            self.accountPerson = accountPerson
        }
    }

    /// Clears the token when the server rejects a request with 401 or the user signs out.
    public func markSignedOut() {
        lock.withLock {
            session.token = ""
            authEnabled = true
            clearCachedStatusUnlocked()
        }
    }

    /// Clears every shared value (e.g. when changing servers).
    public func clear() {
        lock.withLock { clearUnlocked() }
    }

    private func clearUnlocked() {
        session.forgetServer()
        meta.set(nil, for: "auth-enabled")
        meta.set(nil, for: "account-person")
        clearCachedStatusUnlocked()
        meta.set(nil, for: "pending-screen")
        meta.set(nil, for: "pending-screen-at")
    }

    // MARK: Widget transient-failure cache

    /// Keeps the last good widget status so a single network blip doesn't blank the widget (matches Android's
    /// `EmberWidget.java`: up to 2 consecutive misses keep the last reading marked "not updated").
    public func saveCachedStatus(_ status: BedStatus) {
        lock.withLock {
            if let data = try? JSONEncoder().encode(status), let text = String(data: data, encoding: .utf8) {
                meta.set(text, for: "cached-status")
            }
            meta.set("0", for: "fetch-failures")
        }
    }

    public func loadCachedStatus() -> BedStatus? {
        lock.withLock {
            guard let text = meta.string("cached-status"), let data = text.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(BedStatus.self, from: data)
        }
    }

    @discardableResult
    public func recordFetchFailure() -> Int {
        lock.withLock {
            let next = (Int(meta.string("fetch-failures") ?? "0") ?? 0) + 1
            meta.set(String(next), for: "fetch-failures")
            return next
        }
    }

    public func clearCachedStatus() {
        lock.withLock { clearCachedStatusUnlocked() }
    }

    private func clearCachedStatusUnlocked() {
        meta.set(nil, for: "cached-status")
        meta.set(nil, for: "fetch-failures")
    }

    // MARK: Pending screen handoff

    /// Records a screen requested by an intent that opens the app (e.g. `"simple"` for the night screen).
    public func setPendingScreen(_ screen: String, now: Date = Date()) {
        lock.withLock {
            meta.set(screen, for: "pending-screen")
            meta.set(String(now.timeIntervalSince1970), for: "pending-screen-at")
        }
    }

    /// Consumes a pending screen request once, dropping requests older than `maxAge` seconds so a forgotten
    /// shortcut never replays later (matches Android's `MainActivity.PENDING_MAX_MS`).
    public func takePendingScreen(now: Date = Date(), maxAge: TimeInterval = 60) -> String? {
        lock.withLock {
            let screen = meta.string("pending-screen")
            let at = meta.string("pending-screen-at").flatMap(Double.init)
            meta.set(nil, for: "pending-screen")
            meta.set(nil, for: "pending-screen-at")
            guard let screen, !screen.isEmpty else { return nil }
            if let at, now.timeIntervalSince1970 - at > maxAge { return nil }
            return screen
        }
    }
}
