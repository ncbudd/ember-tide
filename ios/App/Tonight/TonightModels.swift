import Foundation
import EmberKit

// Answers from the server that only the Tonight screen reads.

/// `GET /api/people/{id}/phones`: the phones that sent something for this person in the last day.
struct PhonesInfo: Decodable, Hashable, Sendable {
    var phones: [ReportedPhone]?
    var multiple: Bool?
    var this: String?
    var priority: String?
}

struct ReportedPhone: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var device: String?
    var seen: Double?
}

/// `GET /api/people/{id}/autopilot`: what Autopilot is watching right now.
struct AutopilotNow: Decodable, Hashable, Sendable {
    var policy: AutopilotPolicy?
    var live: Live?
    var hasSkin: Bool?

    struct Live: Decodable, Hashable, Sendable {
        var direction: String?             // "cooler" | "warmer" | "none"
        var score: Double?
        var threshold: Double?
        var reasons: [Reason]?
        var signals: Signals?
    }
    struct Reason: Decodable, Hashable, Sendable {
        var signal: String?
        var label: String?
        var value: String?
        var detail: String?
    }
    struct Signals: Decodable, Hashable, Sendable {
        var roomC: Double?
        var humidity: Double?
    }
}

/// One of `GET /api/people/{id}/nights`, as far as the glance column needs it.
struct NightBrief: Decodable, Hashable, Sendable {
    var label: String?
    var inProgress: Bool?
    var hasData: Bool?
    var inBedMin: Double?
    var timeToSettleMin: Double?
    var hotFlashes: Double?
    var coldFlashes: Double?
    var timesUp: Double?
    var hrAvg: Double?
    var adjustments: Double?
    var feedback: Feedback?

    struct Feedback: Decodable, Hashable, Sendable {
        var temp: String?
        var rested: Double?
    }
}

/// `/api/move`: the code for moving in from the app without a server, and the last move that arrived.
struct MoveInState: Decodable, Hashable, Sendable {
    var code: String?
    var leftS: Double?
    var done: Done?
    struct Done: Decodable, Hashable, Sendable { var at: Double? }
}
