import Foundation

// What the server says about nights: `/nights` (short, for the week and the history), `/night` (one night in full),
// `/stages`, `/compare` and `/review`. All of it optional except what a night is known by, its date.

public struct SleepFeedback: Sparable, Hashable, Sendable {
    public var temp: String?               // "cold" | "right" | "warm"
    public var note: String?
    public var rested: Int?                // 1...5
    public init() {}
}

/// The check-in question in this person's tone.
public struct SleepVoice: Sparable, Hashable, Sendable {
    public var tone: String?
    public var checkin: String?
    public var story: String?
}

/// Minutes in each stage.
public struct StageTotals: Sparable, Hashable, Sendable {
    public var deep: Double?
    public var light: Double?
    public var rem: Double?
    public var awake: Double?
    public init() {}
}

public struct StageSegment: Sparable, Hashable, Sendable {
    public var start: Double
    public var end: Double
    public var stage: String
}

/// One source of a night's stages: a watch or ring, the bed's maker, the bed's own estimate, or minutes only.
public struct StageSource: Sparable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String?
    public var kind: String?               // "wearable" | "orion" | "estimate" | "summary"
    public var segments: [StageSegment]?
    public var totals: StageTotals?
    public var agreeWithFirst: Double?
}

/// Something that happened in the night.
public struct SleepMoment: Sparable, Hashable, Sendable {
    public var kind: String?
    public var ts: Double?
    public var end: Double?
    public var who: String?
    public var pet: String?
    public var corrected: Bool?
    public var count: Int?
    public var deltaC: Double?
    public var tempC: Double?
    public var minutes: Double?
    public var extended: Double?
    public var stoppedAt: Double?
    public var source: String?
    public var phase: String?
    public var phaseName: String?
    public var home: Bool?
    public var why: String?
    public var text: String?
    public var withPerson: Bool?
    public var fitted: Bool?
}

/// Five minutes of the night: what the plan asked for, what the bed was, the heart rate, and how much of it in bed.
public struct SleepPoint: Sparable, Hashable, Sendable {
    public var ts: Double
    public var target: Double?
    public var measured: Double?
    public var hr: Double?
    public var occupied: Double?
}

public struct RingLine: Sparable, Hashable, Sendable {
    public var key: String?
    public var label: String?
    public var value: String?
    public var note: String?
    public var tone: String?               // "good" | "warn"
    public var c: Double?
}
public struct RingPoint: Sparable, Hashable, Sendable {
    public var date: String
    public var c: Double
}
/// What a ring (or another wearable with a verdict of its own) said about the night.
public struct RingNight: Sparable, Hashable, Sendable {
    public var device: String?
    public var unusual: Bool?
    public var lines: [RingLine]?
    public var trend: [RingPoint]?
}

public struct SleepNap: Sparable, Hashable, Sendable, Identifiable {
    public var id: String
    public var start: Double?
    public var end: Double?
    public var when: String?
    public var asleepMin: Double?
    public var `where`: String?            // "bed" | "away" | "unknown"
    public var whereWhy: String?
    public var device: String?
}

public struct SleepNight: Sparable, Hashable, Sendable, Identifiable {
    public var date: String                // the evening it began, "2026-11-05"
    public var id: String { date }
    public var label: String?
    public var inProgress: Bool?
    public var hasData: Bool?
    public var idle: Bool?
    public var away: Bool?
    public var sleptAway: Bool?
    public var makerRecording: String?
    public var feedback: SleepFeedback?
    public var voice: SleepVoice?
    public var inBedAt: Double?
    public var outAt: Double?
    public var inBedMin: Double?
    public var outageMin: Double?
    public var settledMin: Double?
    public var timeToSettleMin: Double?
    public var timesUp: Double?
    public var upMinutes: Double?
    public var hrAvg: Double?
    public var hrLow: Double?
    public var brAvg: Double?
    public var trackingC: Double?
    public var hotFlashes: Double?
    public var coldFlashes: Double?
    public var moments: [SleepMoment]?
    public var series: [SleepPoint]?
    public var ring: RingNight?
    public var naps: [SleepNap]?
    public var nightAsleepMin: Double?
    public var timesFrom: String?          // "watch" | "orion"
    public var stages: StageSource?
    // only in the list of nights
    public var stageTotals: StageTotals?
    public var stageTotalsFrom: String?
    public var reviewed: Bool?
    public var applied: Int?

    public init(date: String) { self.date = date }
}

// MARK: The bed next to the watch or ring, and the person's own corrections

public struct NightTime: Sparable, Hashable, Sendable {
    public var ts: Double?
    public var source: String?
}
public struct NightTimes: Sparable, Hashable, Sendable {
    public var inBedAt: NightTime?
    public var asleepAt: NightTime?
    public var wokeAt: NightTime?
    public var outAt: NightTime?
}
public struct NightSpan: Sparable, Hashable, Sendable {
    public var start: Double
    public var end: Double
    public init(start: Double, end: Double) { self.start = start; self.end = end }
}
public struct NightStretch: Sparable, Hashable, Sendable {
    public var start: Double
    public var end: Double
    public var who: String                 // "pet" | "me"
    public var pet: String?
    public init(start: Double, end: Double, who: String, pet: String?) {
        self.start = start; self.end = end; self.who = who; self.pet = pet
    }
}
public struct NightFix: Sparable, Hashable, Sendable {
    public var inBedAt: Double?
    public var asleepAt: Double?
    public var wokeAt: Double?
    public var outAt: Double?
    public var upsWrong: [NightSpan]?
    public var upsAdded: [NightSpan]?
    public var stretches: [NightStretch]?
    public init() {}
}
public struct NightCompare: Sparable, Hashable, Sendable {
    public var date: String?
    public var available: Bool?
    public var hasWearable: Bool?
    public var sleptAway: Bool?
    public var corrected: Bool?
    public var wearableName: String?
    public var lines: [String]?
    public var disagree: [String]?
    public var using: [String]?
    public var stageAgreement: Double?
    public var times: NightTimes?
    public var fix: NightFix?
    public init() {}
}

/// The pets of the home, for "That was the pet".
public struct SleepPet: Sparable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String?
}
public struct SleepPets: Sparable, Hashable, Sendable {
    public var pets: [SleepPet]?
}

// MARK: The review of a night

public struct ReviewSuggestion: Hashable, Sendable, Identifiable {
    public let id: String
    public let source: String              // "suggestion" (Autopilot's) | "guide" (bedtime and wake)
    public let kind: String?
    public let title: String
    public let detail: String
    /// Kept exactly as the server wrote it: applying it sends it back.
    public let proposal: JSONValue

    /// Nil without an id: it could be neither applied nor put away.
    public init?(_ json: JSONValue) {
        guard let id = json["id"].string else { return nil }
        self.id = id
        source = json["source"].string ?? "suggestion"
        kind = json["kind"].string
        title = json["title"].string ?? ""
        detail = json["detail"].string ?? ""
        proposal = json["proposal"]
    }
}
public struct ReviewApplied: Hashable, Sendable, Identifiable {
    public let id: String
    public let change: String?
    public let canUndo: Bool
}
public struct ReviewPage: Hashable, Sendable {
    public var date: String
    public var last: Bool                  // the night that just ended: suggestions are for tonight
    public var hasData: Bool
    public var feel: String?
    public var answer: String?
    public var writtenBy: String?
    public var reviewing: Bool
    public var reviewOn: Bool
    public var basis: [String]
    public var suggestions: [ReviewSuggestion]
    public var applied: [ReviewApplied]

    public init?(_ json: JSONValue) {
        guard let date = json["date"].string else { return nil }
        self.date = date
        last = json["last"].bool ?? false
        hasData = json["has_data"].bool ?? false
        feel = json["feel"].string
        answer = json["review"]["answer"].string.flatMap { $0.isEmpty ? nil : $0 }
        writtenBy = json["review"]["model"].string.flatMap { $0.isEmpty ? nil : $0 }
        reviewing = json["reviewing"].bool ?? false
        reviewOn = json["review_on"].bool ?? false
        basis = (json["basis"].array ?? []).compactMap(\.string)
        suggestions = (json["suggestions"].array ?? []).compactMap { ReviewSuggestion($0) }
        applied = (json["applied"].array ?? []).compactMap { a in
            guard let id = a["id"].string else { return nil }
            return ReviewApplied(id: id, change: a["change"].string, canUndo: a["can_undo"].bool ?? false)
        }
    }
}

// MARK: Choosing among nights and sources

extension SleepNight {
    /// The night to open on: the newest, or last night while tonight has nothing yet.
    public static func opening(_ nights: [SleepNight]) -> String? {
        guard let first = nights.first else { return nil }
        if first.hasData != true, nights.count > 1, nights[1].hasData == true { return nights[1].date }
        return first.date
    }

    /// Something was recorded, and it was this person's own night in this bed or elsewhere.
    public var isMeasured: Bool { (settledMin ?? 0) > 0 || hrAvg != nil }

    /// The history lists a night that can be opened: someone was in bed (not away, not an empty side).
    public var canOpen: Bool { hasData == true && (inBedMin ?? 0) > 0 && away != true }

    /// The night the Simple app asks about in the morning (`askNight` on the web): only the newest, once it is over,
    /// never the one before it by mistake. Not a night slept somewhere else, one in which the bed never ran, or one
    /// with only a few minutes in bed. 0 minutes still counts: a bed that can't tell who is in it has no time in bed.
    public static func toAskAbout(_ nights: [SleepNight]) -> SleepNight? {
        guard let n = nights.first, n.inProgress != true, n.hasData == true, n.idle != true, n.sleptAway != true else { return nil }
        let min = n.inBedMin ?? 0
        return min > 0 && min < 30 ? nil : n
    }
}

extension StageSource {
    /// The name on its button: "Bed estimate", or the device without what follows the dot.
    public var shortName: String { kind == "estimate" ? "Bed estimate" : firstName }

    /// "WHOOP · stage totals" → "WHOOP".
    public var firstName: String { (label ?? id).components(separatedBy: " · ").first ?? id }

    /// Each device once (two integrations can bring the same one).
    public static func unique(_ all: [StageSource]) -> [StageSource] {
        var seen = Set<String>()
        return all.filter { seen.insert($0.shortName.trimmingCharacters(in: .whitespaces).lowercased()).inserted }
    }

    /// The source to show: the one picked, the night's own, the first with a timeline, or the first.
    public static func shown(_ unique: [StageSource], picked: String?, night: String?) -> StageSource? {
        unique.first { $0.id == picked } ?? unique.first { $0.id == night } ?? unique.first { $0.kind != "summary" } ?? unique.first
    }
}
