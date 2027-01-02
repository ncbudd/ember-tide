import Foundation

/// Every kind of Apple Health data the app knows. The names are the ones the Android app uses for Health Connect.
public enum HealthKind: String, CaseIterable, Codable, CodingKeyRepresentable, Hashable, Sendable {
    case skinTemp = "skin_temp"
    case hr
    case sleep
    case hrv
    case respRate = "resp_rate"
    case spo2
    case restingHr = "resting_hr"
    case bodyTemp = "body_temp"
    case exercise
    case caffeine
    case steps
    case activeKcal = "active_kcal"
    case weight

    /// What a kind is for: the night, or the day before it (only the tuning guide looks at that).
    public enum Group: Sendable { case night, day }

    /// How a kind is read and sent.
    public enum Way: Sendable {
        /// Reading by reading, each one once.
        case readings
        /// One total for every whole hour.
        case hours
        /// Sleep stages, a night at a time.
        case nights
        /// One number a night, against the person's own earlier nights.
        case nightly
        /// Never asked for, read or sent.
        case never
    }

    public var group: Group {
        switch self {
        case .exercise, .caffeine, .steps, .activeKcal, .weight: return .day
        default: return .night
        }
    }

    public var way: Way {
        switch self {
        case .steps, .activeKcal: return .hours
        case .sleep: return .nights
        case .skinTemp: return .nightly
        // Apple gives SDNN, every other watch and ring the server hears from gives RMSSD. The server keeps them all
        // under one name and compares each night with one usual range, so the two would be mixed up.
        case .hrv: return .never
        default: return .readings
        }
    }

    public var canShare: Bool { way != .never }

    /// The server's name for it in `POST /api/people/{id}/wearable` (sleep stages have a route of their own).
    public var metric: String? {
        switch self {
        // One number for a whole night, not a reading at a moment: the server's `skin_temp` is a series that is
        // compared minute by minute, its `temp_dev` is exactly this ("skin temperature against your normal").
        case .skinTemp: return "temp_dev"
        case .exercise: return "exercise_min"
        case .caffeine: return "caffeine_mg"
        case .weight: return "weight_kg"
        case .sleep, .hrv: return nil
        default: return rawValue
        }
    }

    public var label: String {
        switch self {
        case .skinTemp: return "Skin temperature"
        case .hr: return "Heart rate"
        case .sleep: return "Sleep stages"
        case .hrv: return "Heart rate variability"
        case .respRate: return "Breathing rate"
        case .spo2: return "Blood oxygen"
        case .restingHr: return "Resting heart rate"
        case .bodyTemp: return "Body temperature"
        case .exercise: return "Exercise"
        case .caffeine: return "Caffeine"
        case .steps: return "Steps"
        case .activeKcal: return "Active calories"
        case .weight: return "Weight"
        }
    }

    /// One line on what it is good for.
    public var why: String {
        switch self {
        case .skinTemp: return "Apple Watch gives one number a night. It's sent as warmer or cooler than your own last nights, once there are \(HealthTemps.needed) of them."
        case .hr: return "Tells restless-and-warm apart from just restless."
        case .sleep: return "Lines up deep and REM sleep with your temperature plan."
        case .hrv: return "Not shared: Apple measures it in another way (SDNN) than other watches and rings (RMSSD), and the two can't be compared."
        case .respRate: return "Another sign of how deeply you're sleeping."
        case .spo2: return "Shown alongside your nights."
        case .restingHr: return "Your normal, so a raised night stands out."
        case .bodyTemp: return "Spots nights you run warm, like when you're unwell."
        case .exercise: return "A late workout can keep you warm at bedtime."
        case .caffeine: return "Late coffee can slow settling. Only if you log it."
        case .steps: return "How active the day was."
        case .activeKcal: return "Like steps, from your watch."
        case .weight: return "Helps a bed scale tell the two of you apart."
        }
    }

    public static let night = allCases.filter { $0.group == .night }
    public static let day = allCases.filter { $0.group == .day }
    /// Shared until the person says otherwise: everything for the night.
    public static let usual = Set(night.filter(\.canShare))
}

/// Who wrote a sample into Apple Health.
public struct HealthSource: Hashable, Sendable {
    /// The app's bundle id. Apple's own devices each have one that starts with `com.apple.health`.
    public let id: String
    public let name: String
    /// The hardware it ran on ("Watch7,5", "iPhone16,2").
    public let product: String?

    public init(id: String, name: String = "", product: String? = nil) {
        self.id = id
        self.name = name
        self.product = product
    }

    private var isApple: Bool { id.lowercased().hasPrefix("com.apple.") }

    /// Makers of watches and rings: a part of the bundle id, and the name the server already knows them by from their
    /// own cloud, so that a reading arriving both ways is recognised as the same one.
    private static let makers: [(parts: Set<String>, name: String)] = [
        (["ouraring", "oura"], "Oura"), (["garmin"], "Garmin"), (["withings"], "Withings"), (["whoop"], "WHOOP"),
        (["polar"], "Polar"), (["fitbit"], "Fitbit"), (["ultrahuman"], "Ultrahuman"), (["ringconn"], "RingConn"),
        (["huami", "zepp"], "Zepp"), (["coros"], "COROS"),
    ]
    private var maker: String? {
        let parts = Set(id.lowercased().split(separator: ".").map(String.init))
        return Self.makers.first { !$0.parts.isDisjoint(with: parts) }?.name
    }

    /// The name the server gets. Never the name a person gave their own watch or phone, which often holds theirs.
    public var device: String {
        if isApple {
            let product = product ?? ""
            if product.hasPrefix("Watch") || (product.isEmpty && name.lowercased().contains("watch")) { return "Apple Watch" }
            if product.hasPrefix("iPhone") { return "iPhone" }
            if product.hasPrefix("iPad") { return "iPad" }
            return "Apple Health"                     // typed in by hand, for one
        }
        if let maker { return maker }
        let words = Self.cut(name.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        return words.isEmpty ? "Another app" : words
    }

    /// No longer than the server takes, which counts code points (one emoji can be several), and never half a character.
    private static func cut(_ name: String) -> String {
        var out = "", long = 0
        for character in name {
            long += character.unicodeScalars.count
            if long > 60 { break }
            out.append(character)
        }
        return out
    }

    /// Whose sleep stages to believe when several cover the same night, lowest first: a watch or ring, then other
    /// apps, then what the phone itself made of it.
    public var rank: Int {
        switch device {
        case "Apple Watch": return 0
        case "iPhone", "iPad", "Apple Health": return 2
        default: return maker == nil ? 1 : 0
        }
    }
}

/// One sample out of Apple Health, free of HealthKit's own types. Times are seconds since 1970, so nothing here
/// depends on a time zone.
public struct HealthSample: Hashable, Sendable {
    public let id: String
    public let start: Double
    public let end: Double
    /// In HealthKit's unit for the kind: beats or breaths a minute, 0...1 for blood oxygen, °C, minutes, mg, kg, and
    /// the raw value of a sleep sample (`HealthSleep.Value`).
    public let value: Double
    public let source: HealthSource

    public init(id: String, start: Double, end: Double? = nil, value: Double, source: HealthSource) {
        self.id = id
        self.start = start
        self.end = max(start, end ?? start)
        self.value = value
        self.source = source
    }
}

/// The total of one hour, over every device, as Apple Health itself counts it (steps taken with a phone and a watch
/// on are counted once).
public struct HealthHour: Hashable, Sendable {
    public let start: Double
    public let total: Double
    public init(start: Double, total: Double) {
        self.start = start
        self.total = total
    }
}
