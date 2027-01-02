import Foundation

// What the server sends, as the phone screens need it. Field names follow the server's JSON (snake_case there,
// camelCase here; `EmberJSON` converts). Almost everything is optional on purpose: an older or newer server
// that leaves a field out, or sends one this app does not know, must never make the whole answer unreadable.

public enum EmberJSON {
    static let leftOutKey = CodingUserInfoKey(rawValue: "embertide.leftOut")!

    private static func decoder(_ notes: LeftOut?) -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        if let notes { d.userInfo[leftOutKey] = notes }
        return d
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder(LeftOut()).decode(type, from: data)
    }

    /// The answer, and which optional parts of it could not be read and were left out so the rest still shows
    /// (each as "where: what was wrong"). An answer missing something the app cannot do without still throws.
    public static func read<T: Decodable>(_ type: T.Type, from data: Data) throws -> (value: T, leftOut: [String]) {
        let notes = LeftOut()
        let value = try decoder(notes).decode(type, from: data)
        return (value, notes.all)
    }

    /// Why an answer could not be read, short enough for a log line: which field, and what was wrong with it.
    public static func explain(_ error: Error) -> String {
        func path(_ c: DecodingError.Context) -> String {
            let p = c.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            return p.isEmpty ? "the answer" : p
        }
        switch error {
        case DecodingError.typeMismatch(_, let c): return "\(path(c)): not the kind of value expected"
        case DecodingError.valueNotFound(_, let c): return "\(path(c)): empty"
        case DecodingError.keyNotFound(let k, let c): return "\(path(c)): no \(k.stringValue)"
        case DecodingError.dataCorrupted(let c): return "\(path(c)): not readable"
        default: return "not readable"
        }
    }
}

/// The parts of one answer that were left out while reading it.
final class LeftOut: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ note: String) { lock.withLock { if !list.contains(note) { list.append(note) } } }
    var all: [String] { lock.withLock { list } }
}

/// A value that is left out, with a note, when the server sends something else in its place: one field of a kind
/// this app does not expect must not make the whole answer unreadable. Only for optional fields; what the app cannot
/// do without (a person's id, the list of people) still fails the whole answer.
public protocol Sparable: Decodable {}
extension String: Sparable {}
extension Double: Sparable {}
extension Bool: Sparable {}
extension Int: Sparable {}
extension Array: Sparable where Element: Sparable {}
extension Dictionary: Sparable where Key == String, Value: Sparable {}

extension KeyedDecodingContainer {
    /// Used by every optional field of the types in this module (the compiler picks the closest match).
    public func decodeIfPresent<T: Sparable>(_ type: T.Type, forKey key: Key) throws -> T? {
        try spared(key) { try decode(T.self, forKey: key) }
    }
    // The plain kinds have their own entries in the standard library, which would win over the one above.
    func decodeIfPresent(_ type: String.Type, forKey key: Key) throws -> String? { try spared(key) { try decode(String.self, forKey: key) } }
    func decodeIfPresent(_ type: Double.Type, forKey key: Key) throws -> Double? { try spared(key) { try decode(Double.self, forKey: key) } }
    func decodeIfPresent(_ type: Bool.Type, forKey key: Key) throws -> Bool? { try spared(key) { try decode(Bool.self, forKey: key) } }
    func decodeIfPresent(_ type: Int.Type, forKey key: Key) throws -> Int? { try spared(key) { try decode(Int.self, forKey: key) } }

    private func spared<T>(_ key: Key, _ read: () throws -> T) throws -> T? {
        guard contains(key), try !decodeNil(forKey: key) else { return nil }
        do { return try read() } catch {
            let notes = (try? superDecoder(forKey: key))?.userInfo[EmberJSON.leftOutKey] as? LeftOut
            notes?.add(EmberJSON.explain(error))
            return nil
        }
    }
}

/// Switches by name whose names must stay exactly as the server spells them (`away_precool`), so they can be sent
/// back: the decoder's renaming to camelCase also renames the names inside a plain dictionary.
public struct Switches: Sparable, Hashable, Sendable {
    public var on: [String: Bool]
    public init(_ on: [String: Bool] = [:]) { self.on = on }
    public subscript(name: String) -> Bool? { on[name] }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Name.self)
        var all: [String: Bool] = [:]
        for k in c.allKeys {
            if let v = try? c.decode(Bool.self, forKey: k) { all[Switches.serverSpelling(k.stringValue)] = v }
        }
        on = all
    }

    /// `awayPrecool` → `away_precool`; a name already in the server's spelling stays as it is.
    static func serverSpelling(_ name: String) -> String {
        var out = ""
        for ch in name {
            if ch.isUppercase { out += "_" + ch.lowercased() } else { out.append(ch) }
        }
        return out
    }

    private struct Name: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }
}

/// One point of a curve: a time (seconds since 1970) and a temperature in °C, sent as `[time, temp]`.
public struct CurvePoint: Sparable, Hashable, Sendable {
    public let t: Double
    public let c: Double?

    public init(t: Double, c: Double?) { self.t = t; self.c = c }

    public init(from decoder: Decoder) throws {
        var a = try decoder.unkeyedContainer()
        t = try a.decode(Double.self)
        c = a.isAtEnd ? nil : try a.decodeIfPresent(Double.self)
    }
}

public struct FlashSettings: Sparable, Hashable, Sendable {
    public var targetC: Double?
    public var relative: Bool?
    public var deltaC: Double?
    public var durationMin: Double?
    public var easeMin: Double?
    public var extendMin: Double?
    public var maxTotalMin: Double?
}

public struct AutopilotPolicy: Sparable, Hashable, Sendable {
    public var mode: String?               // "off" | "suggest" | "act"
    public var maxDeltaC: Double?
    public var floorC: Double?
    public var ceilingC: Double?
    public var sensitivity: String?        // "low" | "medium" | "high"
    public var suggestCadence: String?     // "morning" | "weekly" | "monthly" | "off"
    public var learnNights: Int?
    public var learnSkip: Bool?
    public var trustMore: String?          // "wearable" | "balanced" | "bed"
    public var maxActions: Int?
    public var minGapMin: Double?
    public var phases: [String]?
    public var quietBeforeWakeMin: Double?
    public var signals: [String]?
    public var respectManualMin: Double?
    public var aiReview: Bool?
    public var suggestManual: Bool?
    public var suggestWeekday: Int?
    public var learnSince: Double?
}

public struct PersonSettings: Sparable, Hashable, Sendable {
    public var units: String?              // "F" | "C"
    public var weightUnits: String?
    public var clock: String?              // "auto" | "12" | "24"
    public var language: String?
    public var color: String?
    public var appMode: String?            // "full" | "simple"
    public var welcomed: Bool?
    public var defaultView: String?        // "me" | "both" | "partner"
    public var simpleDefault: Bool?
    public var simpleAtNight: Bool?
    public var simpleRed: Bool?
    public var appearance: String?         // "system" | "dark" | "light" | "schedule"
    public var lightFrom: String?
    public var darkFrom: String?
    public var hotFlash: FlashSettings?
    public var coldFlash: FlashSettings?
    public var autopilot: AutopilotPolicy?
    public var partnerCanFlash: Bool?
    public var partnerCanAdjust: Bool?
    public var notify: Switches?
    public var tone: String?
    public var showAsk: Bool?
    public var bedStageEstimate: Bool?
    public var endMakerSession: Bool?
    public var workDays: [Int]?
    public var wearable: String?
    public var setupSteps: [String]?
    public var petQuestions: Bool?
    public var wakeWithAlarm: Bool?
    public var wakeWithCalendar: Bool?
    public var wifiOffAway: Bool?
    public var inBedAfterMin: Double?
    public var upAfterMin: Double?
    public var lieInUpMin: Double?
    public var assistantSmallChanges: Bool?

    public var fahrenheit: Bool { units != "C" }
}

public struct NightContext: Sparable, Hashable, Sendable {
    public var home: Bool?
    public var why: String?
    public var distanceKm: Double?
    public var etaMin: Double?
    public var headingHome: Bool?
    public var busyUntil: Double?
    public var eventEnd: Double?
    public var lightsOn: Bool?
    public var earlyStart: Double?
    public var nextAlarm: Double?
    public var alarmReported: Bool?
    public var charging: Bool?
    public var bedtimeMode: Bool?
    public var watchConnected: Bool?
    public var nearDial: String?
    public var phoneSeen: Double?
}

public struct FlashState: Sparable, Hashable, Sendable {
    public var kind: String?               // "hot" | "cold"
    public var start: Double?
    public var end: Double?
    public var easeEnd: Double?
    public var targetC: Double?
    public var source: String?
}

public struct GuestSide: Sparable, Hashable, Sendable {
    public var since: Double?
    public var on: Bool?
    public var tempC: Double?
    public var morningOffMin: Double?
    public var ends: Double?
    public var dial: Bool?
}

public struct AwayState: Sparable, Hashable, Sendable {
    public var since: Double?
    public var until: Double?
    public var by: String?
    public var held: Double?
}

public struct AwayCheck: Sparable, Hashable, Sendable {
    public var night: String?
    public var kind: String?               // "away" | "back"
    public var why: String?
    public var status: String?
    public var at: Double?
}

public struct SettleState: Sparable, Hashable, Sendable {
    public var gate: Bool?
    public var why: String?
    public var share: Double?
    public var offerStart: Bool?           // lying there a long while without the bed being sure: offer "Start my side"
}

public struct SleepWait: Sparable, Hashable, Sendable {
    public var waiting: Bool?
    public var at: Double?
    public var why: String?
}

public struct NightOverride: Sparable, Hashable, Sendable {
    public var until: String?
    public var tempC: Double?
    public var deltaC: Double?
    public var phaseId: String?
    public var endTs: Double?
    public var manual: Bool?
    public var back: Bool?
    public var setTs: Double?
}

/// Why the room changed what the bed is doing tonight, in a sentence without its full stop.
public struct RoomNote: Sparable, Hashable, Sendable {
    public var text: String?
    public var roomC: Double?
    public var targetC: Double?
    public var measuredC: Double?
}

public struct NightView: Sparable, Hashable, Sendable {
    public var state: String?
    public var phaseId: String?
    public var phaseName: String?
    public var started: Bool?
    public var inBed: Double?
    public var baseC: Double?
    public var targetC: Double?
    public var skip: Bool?
    public var skipNext: Bool?
    public var offTonight: Bool?
    public var lieIn: Bool?
    public var running: Bool?
    public var pauseUntil: Double?
    public var home: Bool?
    public var away: AwayState?
    public var awayCheck: AwayCheck?
    public var settle: SettleState?
    public var context: NightContext?
    public var guest: GuestSide?
    public var sleep: SleepWait?
    public var flash: FlashState?
    public var `override`: NightOverride?
    public var leadMin: Double?
    public var roomNote: RoomNote?
}

public struct PhaseView: Sparable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    public var start: Double?
    public var tempC: Double?
    public var adjustedC: Double?
    public var whenSettled: Bool?
}

public struct BedState: Sparable, Hashable, Sendable {
    public var on: Bool?
    public var setpointC: Double?
    public var measuredC: Double?
}

public struct PresenceVote: Sparable, Hashable, Sendable {
    public var signal: String?
    public var weight: Double?
    public var value: Double?
}

public struct PresenceFusion: Sparable, Hashable, Sendable {
    public var present: Bool?
    public var score: Double?
    public var votes: [PresenceVote]?
}

public struct PresenceState: Sparable, Hashable, Sendable {
    public var present: Bool?
    public var fusion: PresenceFusion?
    public var bedPresent: Bool?
    public var startsInS: Double?
    public var occupied: Bool?
    public var since: Double?
    public var echo: Bool?
    public var stale: Bool?
    public var hr: Double?
    public var br: Double?
    public var status: Double?
    public var statusText: String?

    /// Heart rate and breathing to show. Beds now and then report a single odd reading from an empty side: it must not
    /// stand next to "Not in bed".
    public var shownHR: Double? { shown(hr) }
    public var shownBR: Double? { shown(br) }
    private func shown(_ v: Double?) -> Double? { present == false ? nil : v.flatMap { $0 > 0 ? $0 : nil } }
}

public struct ScheduleView: Sparable, Hashable, Sendable {
    public var date: String?               // the evening this night belongs to, "2026-11-05"
    public var bedtime: Double?
    public var precool: Double?
    public var windowStart: Double?
    public var windowEnd: Double?
    public var wake: Double?
    public var end: Double?
    public var rhythmId: String?
    public var wakeSource: String?
    public var onPresence: Bool?
}

public struct NextChange: Sparable, Hashable, Sendable {
    public var phase: String?
    public var name: String?
    public var at: Double?
    public var tempC: Double?
    public var whenSettled: Bool?
}

public struct PersonView: Sparable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var persona: String?            // "tide" | "ember" | "neutral"
    public var zone: String?               // "left" | "right"
    public var settings: PersonSettings
    public var night: NightView
    public var bed: BedState?
    public var presence: PresenceState?
    public var schedule: ScheduleView?
    public var phases: [PhaseView]?
    public var next: NextChange?
    public var curve: [CurvePoint]?
    public var rhythmCurve: [CurvePoint]?
    public var actual: [CurvePoint]?
}

public struct HubFault: Sparable, Hashable, Sendable {
    public var code: String?
    public var name: String?
    public var zone: String?
}

public struct HubSummary: Sparable, Hashable, Sendable {
    public var line: String?
    public var ok: Bool?
    public var waterOk: Bool?
    public var safetyOk: Bool?
    public var commandReceived: Bool?
    public var faults: [HubFault]?
}

public struct SystemState: Sparable, Hashable, Sendable {
    public var driver: String?
    public var name: String?
    public var online: Bool?
    public var detail: String?
    public var capabilities: [String]?
    public var firmware: String?
    public var quiet: Bool?
    public var brightness: Double?
    public var rgb: [Int]?
    public var systemState: String?
    public var serial: String?
    public var ageS: Double?
    public var hub: HubSummary?
}

public struct HouseholdRange: Sparable, Hashable, Sendable {
    public var minC: Double?
    public var maxC: Double?
    public var userMinC: Double?
    public var userMaxC: Double?
}

public struct LeakHold: Sparable, Hashable, Sendable {
    public var since: Double?
    public var sensor: String?
    public var sensorId: String?
    public var wet: Bool?
}

public struct BedLayout: Sparable, Hashable, Sendable {
    public var usual: String?              // "sides" | "whole"
    public var sleeper: String?
    public var live: String?               // "whole" | "split"
    public var other: String?              // "off" | "own_temp"
    public var splitTempC: Double?
    public var backToWhole: Bool?
    public var backAfterMin: Double?
    public var splitSince: Double?
}

public struct ZonePresence: Sparable, Hashable, Sendable {
    public var present: Bool?
    public var bedPresent: Bool?
}

/// Everything the phone shows, sent whole each time something changes.
public struct Snapshot: Sparable, Hashable, Sendable {
    public var now: Double
    public var tz: String?
    public var speed: Double?
    public var system: SystemState?
    public var household: HouseholdRange?
    public var guest: [String: GuestSide]?
    public var leakHold: LeakHold?
    public var layout: BedLayout?
    public var zones: [String: ZonePresence]?
    public var layoutZones: [String: String]?   // "left" / "right" → the person whose side it follows right now
    public var people: [PersonView]

    public func person(_ id: String?) -> PersonView? {
        guard let id else { return nil }
        return people.first { $0.id == id }
    }
}

// MARK: Sign-in

public struct AuthMe: Sparable, Hashable, Sendable {
    public var kind: String?
    public var id: String?
    public var name: String?
    public var role: String?               // "owner" | "member" ...
    public var person: String?
}

public struct AuthPerson: Sparable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    public var zone: String?
    public var taken: Bool?                // someone already signs in as this person
}

public struct AuthState: Sparable, Hashable, Sendable {
    public var enabled: Bool?
    public var setupNeeded: Bool?
    public var demo: Bool?
    public var solo: Bool?
    public var me: AuthMe?
    public var tzMissing: Bool?
    public var proxyDenied: String?        // signed in at the proxy, but no account here matches: why
    public var people: [AuthPerson]?

    public var isOwner: Bool { me?.role == "owner" }
}

public struct Health: Sparable, Hashable, Sendable {
    public var ok: Bool?
    public var version: String?
    public var id: String?
    public var secureUrl: String?
}
