import Foundation

// What the server sends, as the phone screens need it. Field names follow the server's JSON (snake_case there,
// camelCase here; `EmberJSON.decoder` converts). Almost everything is optional on purpose: an older or newer server
// that leaves a field out, or sends one this app does not know, must never make the whole answer unreadable.

public enum EmberJSON {
    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder.decode(type, from: data)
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

/// One point of a curve: a time (seconds since 1970) and a temperature in °C, sent as `[time, temp]`.
public struct CurvePoint: Decodable, Hashable, Sendable {
    public let t: Double
    public let c: Double?

    public init(t: Double, c: Double?) { self.t = t; self.c = c }

    public init(from decoder: Decoder) throws {
        var a = try decoder.unkeyedContainer()
        t = try a.decode(Double.self)
        c = a.isAtEnd ? nil : try a.decodeIfPresent(Double.self)
    }
}

public struct FlashSettings: Decodable, Hashable, Sendable {
    public var targetC: Double?
    public var relative: Bool?
    public var deltaC: Double?
    public var durationMin: Double?
    public var easeMin: Double?
    public var extendMin: Double?
    public var maxTotalMin: Double?
}

public struct AutopilotPolicy: Decodable, Hashable, Sendable {
    public var mode: String?               // "off" | "suggest" | "act"
    public var maxDeltaC: Double?
    public var floorC: Double?
    public var ceilingC: Double?
    public var sensitivity: String?        // "low" | "medium" | "high"
    public var suggestCadence: String?     // "morning" | "weekly" | "monthly" | "off"
    public var learnNights: Int?
    public var learnSkip: Bool?
    public var trustMore: String?          // "wearable" | "balanced" | "bed"
}

public struct PersonSettings: Decodable, Hashable, Sendable {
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
    public var notify: [String: Bool]?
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

    public var fahrenheit: Bool { units != "C" }
}

public struct NightContext: Decodable, Hashable, Sendable {
    public var home: Bool?
    public var why: String?
    public var distanceKm: Double?
    public var etaMin: Double?
    public var headingHome: Bool?
    public var busyUntil: Double?
    public var eventEnd: Double?
    public var lightsOn: Bool?
    public var earlyStart: Double?
}

public struct FlashState: Decodable, Hashable, Sendable {
    public var kind: String?               // "hot" | "cold"
    public var start: Double?
    public var end: Double?
    public var easeEnd: Double?
    public var targetC: Double?
    public var source: String?
}

public struct GuestSide: Decodable, Hashable, Sendable {
    public var since: Double?
    public var on: Bool?
    public var tempC: Double?
    public var morningOffMin: Double?
    public var ends: Double?
    public var dial: Bool?
}

public struct AwayState: Decodable, Hashable, Sendable {
    public var since: Double?
    public var until: Double?
    public var by: String?
    public var held: Double?
}

public struct AwayCheck: Decodable, Hashable, Sendable {
    public var night: String?
    public var kind: String?               // "away" | "back"
    public var why: String?
}

public struct SettleState: Decodable, Hashable, Sendable {
    public var gate: Bool?
    public var why: String?
    public var share: Double?
}

public struct SleepWait: Decodable, Hashable, Sendable {
    public var waiting: Bool?
    public var at: Double?
    public var why: String?
}

public struct NightOverride: Decodable, Hashable, Sendable {
    public var until: String?
    public var tempC: Double?
    public var deltaC: Double?
    public var phaseId: String?
    public var endTs: Double?
    public var manual: Bool?
    public var back: Bool?
}

/// Why the room changed what the bed is doing tonight, in a sentence without its full stop.
public struct RoomNote: Decodable, Hashable, Sendable {
    public var text: String?
}

public struct NightView: Decodable, Hashable, Sendable {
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

public struct PhaseView: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    public var start: Double?
    public var tempC: Double?
    public var adjustedC: Double?
    public var whenSettled: Bool?
}

public struct BedState: Decodable, Hashable, Sendable {
    public var on: Bool?
    public var setpointC: Double?
    public var measuredC: Double?
}

public struct PresenceVote: Decodable, Hashable, Sendable {
    public var signal: String?
    public var weight: Double?
    public var value: Double?
}

public struct PresenceFusion: Decodable, Hashable, Sendable {
    public var present: Bool?
    public var score: Double?
    public var votes: [PresenceVote]?
}

public struct PresenceState: Decodable, Hashable, Sendable {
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
}

public struct ScheduleView: Decodable, Hashable, Sendable {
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

public struct NextChange: Decodable, Hashable, Sendable {
    public var phase: String?
    public var name: String?
    public var at: Double?
    public var tempC: Double?
    public var whenSettled: Bool?
}

public struct PersonView: Decodable, Hashable, Sendable, Identifiable {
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

public struct HubFault: Decodable, Hashable, Sendable {
    public var code: String?
    public var name: String?
    public var zone: String?
}

public struct HubSummary: Decodable, Hashable, Sendable {
    public var line: String?
    public var ok: Bool?
    public var waterOk: Bool?
    public var safetyOk: Bool?
    public var commandReceived: Bool?
    public var faults: [HubFault]?
}

public struct SystemState: Decodable, Hashable, Sendable {
    public var driver: String?
    public var name: String?
    public var online: Bool?
    public var detail: String?
    public var capabilities: [String]?
    public var firmware: String?
    public var quiet: Bool?
    public var brightness: Double?
    public var systemState: String?
    public var serial: String?
    public var ageS: Double?
    public var hub: HubSummary?
}

public struct HouseholdRange: Decodable, Hashable, Sendable {
    public var minC: Double?
    public var maxC: Double?
    public var userMinC: Double?
    public var userMaxC: Double?
}

public struct LeakHold: Decodable, Hashable, Sendable {
    public var since: Double?
    public var sensor: String?
    public var sensorId: String?
    public var wet: Bool?
}

public struct BedLayout: Decodable, Hashable, Sendable {
    public var usual: String?              // "sides" | "whole"
    public var sleeper: String?
    public var live: String?               // "whole" | "split"
    public var other: String?              // "off" | "own_temp"
    public var splitTempC: Double?
    public var backToWhole: Bool?
    public var backAfterMin: Double?
    public var splitSince: Double?
}

public struct ZonePresence: Decodable, Hashable, Sendable {
    public var present: Bool?
    public var bedPresent: Bool?
}

/// Everything the phone shows, sent whole each time something changes.
public struct Snapshot: Decodable, Hashable, Sendable {
    public var now: Double
    public var tz: String?
    public var speed: Double?
    public var system: SystemState?
    public var household: HouseholdRange?
    public var guest: [String: GuestSide]?
    public var leakHold: LeakHold?
    public var layout: BedLayout?
    public var zones: [String: ZonePresence]?
    public var people: [PersonView]

    public func person(_ id: String?) -> PersonView? {
        guard let id else { return nil }
        return people.first { $0.id == id }
    }
}

// MARK: Sign-in

public struct AuthMe: Decodable, Hashable, Sendable {
    public var kind: String?
    public var id: String?
    public var name: String?
    public var role: String?               // "owner" | "member" ...
    public var person: String?
}

public struct AuthPerson: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    public var zone: String?
}

public struct AuthState: Decodable, Hashable, Sendable {
    public var enabled: Bool?
    public var setupNeeded: Bool?
    public var demo: Bool?
    public var solo: Bool?
    public var me: AuthMe?
    public var tzMissing: Bool?
    public var people: [AuthPerson]?

    public var isOwner: Bool { me?.role == "owner" }
}

public struct Health: Decodable, Hashable, Sendable {
    public var ok: Bool?
    public var version: String?
    public var id: String?
    public var secureUrl: String?
}
