import Foundation

/// What the person chose on this phone.
public struct HealthChoices: Codable, Equatable, Sendable {
    public var connected = false
    /// The kinds that are switched on.
    public var on = HealthKind.usual
    /// The kinds Apple's permission sheet has been shown for. What the person answered there is never told to an app.
    public var asked: Set<HealthKind> = []
    /// Whose side, on which server.
    public var owner: HealthOwner?

    public init() {}

    public var shared: [HealthKind] { HealthKind.allCases.filter { on.contains($0) && $0.canShare } }
    public var notAsked: [HealthKind] { connected ? shared.filter { !asked.contains($0) } : [] }
}

/// Health data goes to one person's side on one server, and never by itself to another.
public struct HealthOwner: Codable, Equatable, Sendable {
    public var address: String
    /// The server's own id, once it is known: it stays the same when its address changes.
    public var server: String?
    public var person: String

    public init(address: String, server: String?, person: String) {
        self.address = address
        self.server = server
        self.person = person
    }

    public func isSame(as other: HealthOwner) -> Bool { person == other.person && sameServer(as: other) }

    public func sameServer(as other: HealthOwner) -> Bool {
        if address == other.address { return true }
        guard let server, let id = other.server, !server.isEmpty else { return false }
        return server == id
    }
}

/// How far the readings of one kind have been sent.
public struct HealthCursor: Codable, Equatable, Sendable {
    /// Apple Health's own mark: everything saved before it has been sent. Moves only once the server has taken it all.
    public var anchor: Data?
    /// Nothing older than this is sent, also when it only turns up later.
    public var from: Double
    /// Samples behind the mark that the server has already taken, while others beside them still have to go.
    public var taken: Set<String> = []

    public init(from: Double, anchor: Data? = nil) {
        self.from = from
        self.anchor = anchor
    }
}

/// How far everything has been sent, and what came of it.
public struct HealthProgress: Codable, Equatable, Sendable {
    public var cursors: [HealthKind: HealthCursor] = [:]
    /// When a kind that is read by the window was last sent completely.
    public var complete: [HealthKind: Double] = [:]
    /// The totals the server has: the end of an hour, and what it was told.
    public var hours: [HealthKind: [Int: Double]] = [:]
    /// The same for the nightly temperature: the end of a night, and the difference.
    public var temps: [Int: Double] = [:]
    public var nights: [HealthSleep.Sent] = []
    /// The newest reading of each kind that has arrived: Apple Health handed it over, and the server has what was made of it.
    public var newest: [HealthKind: Double] = [:]
    public var synced: Double?
    public var report: HealthReport?
    /// Why the last sync stopped early.
    public var trouble: String?

    public init() {}
}

/// What one sync did, for the person who wants to know.
public struct HealthReport: Codable, Equatable, Sendable {
    public struct Source: Codable, Equatable, Sendable {
        public var kind: String
        public var device: String
        public var count: Int
    }
    public var at: Double
    public var read: [String: Int] = [:]
    public var sources: [Source] = []
    public var stored: [String: Int] = [:]
    public var already = 0
    public var warnings: [String] = []
    public var notes: [String] = []
    /// Nights Autopilot looked at again with the new readings.
    public var rechecked: Set<String> = []

    public init(at: Double) { self.at = at }

    mutating func count(_ kind: HealthKind, _ device: String, _ n: Int) {
        guard n > 0 else { return }
        read[kind.rawValue, default: 0] += n
        if let i = sources.firstIndex(where: { $0.kind == kind.rawValue && $0.device == device }) { sources[i].count += n }
        else { sources.append(Source(kind: kind.rawValue, device: device, count: n)) }
    }
    mutating func warn(_ text: String) { if !warnings.contains(text) { warnings.append(text) } }
    mutating func note(_ text: String) { if !notes.contains(text) { notes.append(text) } }
}

/// How far back to look (the Android app's rules).
public enum HealthPlan {
    /// The first time, and for "Re-import last 7 days".
    public static let first: Double = 7 * 86400
    /// Watches and apps write a night into Apple Health hours later, so the last two days are looked at every time ...
    static let trail: Double = 48 * 3600
    /// ... and a little before the last time, if that was longer ago.
    static let overlap: Double = 2 * 3600
    /// A phone that was away for longer catches up this far.
    static let furthest: Double = 30 * 86400
    /// Readings asked for at a time.
    static let page = 5000

    /// The start of what a kind that is read by the window has to cover now.
    static func from(now: Double, last: Double?, again: Bool) -> Double {
        guard let last, !again else { return now - first }
        return max(now - furthest, min(last - overlap, now - trail))
    }
}
