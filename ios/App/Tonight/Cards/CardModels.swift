import Foundation
import Observation
import EmberKit

// Answers from the server that only the Tonight cards read (and small shared state between them).

// MARK: Morning cards (`GET /api/people/{id}/morning`)

struct MorningSugg: Hashable, Sendable, Identifiable {
    let id: String
    let source: String                  // "suggestion" | "guide"
    let kind: String?
    let title: String
    let detail: String
    /// Kept as raw JSON so applying it sends back the exact keys the server wrote.
    let proposal: JSONValue

    init?(_ json: JSONValue) {
        guard let id = json["id"].string else { return nil }
        self.id = id
        source = json["source"].string ?? "suggestion"
        kind = json["kind"].string
        title = json["title"].string ?? ""
        detail = json["detail"].string ?? ""
        proposal = json["proposal"]
    }
}

struct MorningCard: Hashable, Sendable, Identifiable {
    let id: String
    let kind: String                    // "night" | "review" | "sugg"
    var line: String?
    var inBedMin: Double?
    var settleMin: Double?
    var timesUp: Double?
    var feel: String?
    var state: String?                  // "ready" | "working"
    var answer: String?
    var model: String?
    var proposal: JSONValue
    var items: [MorningSugg]

    init?(_ json: JSONValue) {
        guard let id = json["id"].string, let kind = json["kind"].string else { return nil }
        self.id = id
        self.kind = kind
        line = json["line"].string
        inBedMin = json["in_bed_min"].double
        settleMin = json["settle_min"].double
        timesUp = json["times_up"].double
        feel = json["feel"].string
        state = json["state"].string
        answer = json["answer"].string
        model = json["model"].string
        proposal = json["proposal"]
        items = (json["items"].array ?? []).compactMap(MorningSugg.init)
    }
}

struct MorningFeed: Hashable, Sendable {
    var night: String
    var cards: [MorningCard]

    init?(_ json: JSONValue) {
        guard let night = json["night"].string else { return nil }
        self.night = night
        cards = (json["cards"].array ?? []).compactMap(MorningCard.init)
    }
}

// MARK: Today card (`GET /api/people/{id}/autopilot/suggestions`)

struct TodaySuggestionItem: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: String?
    var title: String
    var detail: String?
}

struct TodayLearning: Decodable, Hashable, Sendable {
    var need: Int?
    var have: Int?
    var done: Bool?
    var skipped: Bool?
    var paused: Bool?
}

struct TodaySuggestions: Decodable, Hashable, Sendable {
    var items: [TodaySuggestionItem]?
    var waiting: Int?
    var cadence: String?
    var next: String?
    var learning: TodayLearning?
}

// MARK: Care (`GET /api/care`)

struct CareTask: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var why: String?
    var steps: [String]?
    var supplies: String?
    var note: String?
    var intervalDays: Int?
    var defaultIntervalDays: Int?
    var source: String?
    var sourceLabel: String?
    var url: String?
    var custom: Bool?
    var trigger: String?
    var enabled: Bool?
    var lastDone: String?
    var countingFrom: String?
    var dueDate: String?
    var daysUntil: Int?
    var status: String?
    var statusText: String?
    var due: Bool?
    var dueNow: Bool?
    var snoozedUntil: String?
}

struct CareData: Decodable, Hashable, Sendable {
    var tasks: [CareTask]?
    var today: String?
    var since: String?
    var canAdd: Bool?
}

// MARK: Pet question (`GET /api/people/{id}/pet-question`)

struct PetQuestionChoice: Hashable, Sendable, Identifiable {
    let answer: String                  // "yes" | "me" | "unsure"
    let pet: String?
    let label: String
    var id: String { answer + (pet ?? "") }

    init?(_ json: JSONValue) {
        guard let answer = json["answer"].string, let label = json["label"].string else { return nil }
        self.answer = answer
        pet = json["pet"].string
        self.label = label
    }
}

struct PetQuestionData: Hashable, Sendable, Identifiable {
    let id: String
    let zone: String
    let kind: String                    // "pet" | "unexplained" | "live"
    let status: String
    let answer: String?
    let title: String
    let detail: String
    let start: Double
    let end: Double?
    let choices: [PetQuestionChoice]

    init?(_ json: JSONValue) {
        guard let id = json["id"].string,
              let title = json["title"].string,
              let start = json["start"].double else { return nil }
        self.id = id
        zone = json["zone"].string ?? ""
        kind = json["kind"].string ?? "pet"
        status = json["status"].string ?? "open"
        answer = json["answer"].string
        self.title = title
        detail = json["detail"].string ?? ""
        self.start = start
        end = json["end"].double
        choices = (json["choices"].array ?? []).compactMap(PetQuestionChoice.init)
    }
}

// MARK: Pet learned (`GET /api/pets/learned`, `DELETE /api/pets/{id}/learned`)

struct PetLearnedStats: Decodable, Hashable, Sendable {
    var hr: Double?
    var hrSd: Double?
    var br: Double?
    var brSd: Double?
    var readings: Int?
    var minutes: Int?
    var stays: Int?
    var updated: Double?
}

struct PetVisit: Decodable, Hashable, Sendable, Identifiable {
    var start: Double
    var end: Double
    var zone: String
    var seconds: Double
    var id: Double { start }
}

struct PetWaiting: Decodable, Hashable, Sendable {
    var count: Int?
    var nextAt: Double?
}

struct PetReport: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var distinct: Bool?
    var partial: Bool?
    var learned: PetLearnedStats?
    var visits: [PetVisit]?
    var waiting: PetWaiting?
}

struct PetLearnedResponse: Decodable, Hashable, Sendable {
    var pets: [PetReport]?
}

// MARK: Bed orientation (`GET /api/bed-orientation`)

struct BedOrientationAnswer: Decodable, Hashable, Sendable {
    var fromFoot: Bool?
}

/// Which way the bed names its sides (`GET /api/bed-orientation`), remembered on this phone so labels stay right
/// even while offline. Zones stay the bed's own names ("left" / "right"); only labels follow this.
@MainActor @Observable
final class BedSideNaming {
    static let shared = BedSideNaming()
    private static let key = "et.bedFromFoot"

    private(set) var fromFoot: Bool

    init() {
        fromFoot = UserDefaults.standard.bool(forKey: Self.key)
    }

    func refresh(using api: APIClient) async {
        guard let answer = try? await api.get("/api/bed-orientation", as: BedOrientationAnswer.self),
              let value = answer.fromFoot else { return }
        set(value)
    }

    func set(_ value: Bool) {
        if fromFoot != value { fromFoot = value }
        UserDefaults.standard.set(value, forKey: Self.key)
    }

    private func other(_ zone: String) -> String { zone == "left" ? "right" : "left" }

    /// The side as you lie for one of the bed's zones.
    func lieSide(_ zone: String) -> String {
        let z = zone == "right" ? "right" : "left"
        return fromFoot ? other(z) : z
    }

    /// Screen order, seen from the foot of the bed: the right side as you lie sits on the left of the drawing.
    var screenZones: [String] {
        ["right", "left"].map { fromFoot ? other($0) : $0 }
    }

    /// "Left side" or "Right side", as you lie in bed.
    func sideTitle(_ zone: String) -> String {
        lieSide(zone) == "left" ? "Left side" : "Right side"
    }

    /// "left side" or "right side", for the middle of a sentence.
    func sideLower(_ zone: String) -> String {
        lieSide(zone) == "left" ? "left side" : "right side"
    }
}

/// Tracks whether a banner or calm note is currently shown on Tonight, so `TodayCardView` can quiet its bold
/// suggestion line when something higher-priority already asks for attention (matching theme.css `.notes` rules).
@MainActor @Observable
final class TonightNotePresence {
    static let shared = TonightNotePresence()

    /// True while the lowest-priority slot (PetQuestion / CareTonight) is mounted: false means a banner,
    /// TwoPhonesNote, AwayQuestion or AwayNote took precedence.
    var secondarySlotMounted = false
    /// True while PetQuestion or CareTonight itself is showing a card in that slot.
    var secondaryShowing = false

    /// A banner or any calm note is up right now.
    var quietTodaySuggestion: Bool { !secondarySlotMounted || secondaryShowing }
}
