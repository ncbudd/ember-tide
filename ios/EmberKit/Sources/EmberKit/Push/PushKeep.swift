import Foundation

/// Where notifications stand on this phone: what the page in Settings shows, and its words.
public enum PushStand: Equatable, Sendable {
    /// Not looked yet.
    case checking
    /// Not turned on here (or turned off again).
    case off
    /// On the way: iOS is asking the person, or Apple and the server are being asked.
    case settingUp
    case on
    /// The person said no to iOS, or switched them off in the iPhone's Settings.
    case denied
    case relayOff
    case old
    /// The server didn't answer. `on`: this phone is registered there, as far as it knows.
    case unreachable(on: Bool)
    /// The server said no, in its own words.
    case refused(String)
    /// Apple gave this phone no address to send to.
    case noAddress
    /// The Keychain refused the keys.
    case notKept

    /// The line under "On this phone" on the first screen of Settings.
    public var summary: String? {
        switch self {
        case .checking: return nil
        case .off: return "Off"
        case .settingUp: return "Setting up…"
        case .on, .unreachable(on: true): return "On"
        case .denied: return "Blocked by iOS"
        case .relayOff: return "Not available on this server"
        case .old: return "Needs a server update"
        case .unreachable(on: false), .refused, .noAddress, .notKept: return "Needs a look"
        }
    }

    public var needsALook: Bool {
        switch self {
        case .denied, .refused, .noAddress, .notKept, .unreachable(on: false): return true
        default: return false
        }
    }

    /// What is in the way, as a sentence; nil when nothing is. `device`: "iPhone" or "iPad".
    public func trouble(on device: String = "iPhone") -> String? {
        switch self {
        case .checking, .off, .settingUp, .on: return nil
        case .denied: return "iOS is blocking notifications from Ember & Tide. Turn them on in the \(device)'s Settings → Notifications → Ember & Tide."
        case .relayOff:
            return "Notifications reach an \(device) through the Ember & Tide push relay, and this server has it turned off. Its owner can turn it on (ET_PUSH_RELAY in the server's settings)."
        case .old: return "This server is from before iPhones could get notifications. Update it, then turn them on here."
        case .unreachable(on: true): return "Can't reach your server right now, so this is how it stood last time."
        case .unreachable(on: false): return "Can't reach your server right now."
        case .refused(let words): return words
        case .noAddress: return "Apple gave this \(device) no address for notifications. Check that it's online, then try again."
        case .notKept: return "This \(device) couldn't keep the key for your notifications. Restart it, then try again."
        }
    }
}

/// Keeps the server's list in step with this phone: called when the person turns notifications on, and each time the
/// app comes to the front (Apple can give the phone another address, the phone can have been taken off the list).
public struct PushKeep: Sendable {
    public enum Allowed: Equatable, Sendable { case notAsked, yes, no }

    private let session: Session
    private let api: APIClient
    private let memory: PushMemory
    private let mailbox: PushMailboxStore

    public init(session: Session, api: APIClient, memory: PushMemory, mailbox: PushMailboxStore) {
        self.session = session
        self.api = api
        self.memory = memory
        self.mailbox = mailbox
    }

    /// This phone is on the list of this person at this server, as far as it knows. A record without its keys came
    /// here in a backup of another phone, and is that phone's.
    private func mine(_ person: String) -> PushRecord? {
        guard let r = memory.record, r.person == person, r.isFor(session), mailbox.read()?.person == person else { return nil }
        return r
    }

    /// `person`: whose notifications (nil while nobody is known, or for an account without a side). `address`: asks
    /// Apple for this phone's address; only called when it is needed.
    public func step(person: String?, allowed: Allowed, name: String, sandbox: Bool, address: @Sendable () async -> String?) async -> PushStand {
        if memory.record != nil, person == nil || mine(person ?? "") == nil { await leave(through: api) }
        guard memory.wanted else {
            if memory.record != nil { await leave(through: api) }
            return .off
        }
        guard allowed == .yes else {
            // nothing would be shown: no use sending it here. Once it is allowed again, this phone goes back on the list.
            if memory.record != nil { await leave(through: api) }
            return allowed == .no ? .denied : .off
        }
        guard let person else { return .refused("This account isn't linked to a side of the bed.") }
        let before = mine(person)
        guard let token = await address(), !token.isEmpty else { return .noAddress }

        let door = PushDoor(api: api, person: person)
        do {
            switch try await door.look() {
            case .old: return .old
            case .relayOff: return .relayOff
            case .ready(let devices):
                if let before, before.token == token, before.sandbox == sandbox, devices.contains(where: { $0.id == before.id }) {
                    remember(person, token, sandbox, before.id)          // the server's address may have changed meanwhile
                    return .on
                }
            }
            // the keys come first: a message that arrives right after the server's answer can already be read
            let keys = mailbox.read().flatMap { $0.person == person && !$0.keys.p256dh.isEmpty ? $0.keys : nil } ?? .fresh()
            guard mailbox.write(PushMailbox(keys: keys, person: person)) else { return .notKept }
            let id = try await door.register(token: token, keys: keys, name: name, sandbox: sandbox)
            remember(person, token, sandbox, id)
            if let before, before.token != token { try? await door.remove(token: before.token) }
            return .on
        } catch let e as APIError where e.status != nil && e.message != "\(e.status ?? 0)" {
            return .refused(e.message)                   // (a bare number is not the server: something in between answered)
        } catch {
            return .unreachable(on: before != nil)
        }
    }

    private func remember(_ person: String, _ token: String, _ sandbox: Bool, _ id: String) {
        let now = PushRecord(server: session.server, lan: session.lan, serverId: session.serverId, person: person, token: token, sandbox: sandbox, id: id)
        if memory.record != now { memory.record = now }
    }

    /// Takes this phone off the list it is on and forgets the keys: signing out, another person, another server, or
    /// turned off. `api` is one whose sign-in still counts there. The keys go first: whatever the server still sends
    /// after this can't be read here any more.
    public func leave(through api: APIClient, limit: TimeInterval = 5) async {
        let record = memory.record, had = mailbox.read() != nil
        memory.record = nil
        mailbox.write(nil)
        guard let record, had, record.isFor(api.session) else { return }
        try? await PushDoor(api: api, person: record.person).remove(token: record.token, limit: limit)
    }
}

/// Which of Apple's two push services gave this copy of the app its address: the one for development builds, or the
/// real one. It is written in the profile the app was signed with; an app from the App Store or TestFlight has none.
public enum PushService {
    public static func isSandbox(profile: Data?) -> Bool {
        guard let profile, let start = profile.range(of: Data("<plist".utf8)), let end = profile.range(of: Data("</plist>".utf8)),
              start.lowerBound < end.lowerBound,
              let plist = try? PropertyListSerialization.propertyList(from: profile[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let rights = plist["Entitlements"] as? [String: Any] else { return false }
        return rights["aps-environment"] as? String == "development"
    }
}
