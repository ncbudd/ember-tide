import Foundation

/// Whether a kind of health data is used overnight by Autopilot or during the day by the tuning guide.
public enum HealthGroup: String, Codable, Hashable, Sendable {
    case night
    case day
}

/// The unit a `HealthSample.value` is carried in before conversion for the server.
public enum HealthUnit: String, Codable, Hashable, Sendable {
    case countPerMinute = "count/min"
    case milliseconds = "ms"
    /// Blood oxygen as HealthKit stores it: 0.0...1.0 (multiplied by 100 for the server's 50...100 range).
    case percentFraction = "percent_fraction"
    case degreesCelsius = "degC"
    case minutes = "min"
    case count = "count"
    case kilocalories = "kcal"
    case milligrams = "mg"
    case kilograms = "kg"
    case sleepCategory = "sleep_category"
}

/// Every kind of Apple Health data Ember & Tide can read. Keys match Android's `HealthSync.kt` and `HealthConnect.tsx`.
public enum HealthKind: String, CaseIterable, Codable, Hashable, Sendable {
    case skinTemp = "skin_temp"
    case hr = "hr"
    case sleep = "sleep"
    case hrv = "hrv"
    case respRate = "resp_rate"
    case spo2 = "spo2"
    case restingHr = "resting_hr"
    case bodyTemp = "body_temp"
    case exercise = "exercise"
    case caffeine = "caffeine"
    case steps = "steps"
    case activeKcal = "active_kcal"
    case weight = "weight"

    public var group: HealthGroup {
        switch self {
        case .skinTemp, .hr, .sleep, .hrv, .respRate, .spo2, .restingHr, .bodyTemp:
            return .night
        case .exercise, .caffeine, .steps, .activeKcal, .weight:
            return .day
        }
    }

    /// The metric name sent to `POST /api/people/{pid}/wearable`, or `nil` for sleep stages (`POST .../stages`).
    public var serverMetric: String? {
        switch self {
        case .skinTemp: return "skin_temp"
        case .hr: return "hr"
        case .sleep: return nil
        case .hrv: return "hrv"
        case .respRate: return "resp_rate"
        case .spo2: return "spo2"
        case .restingHr: return "resting_hr"
        case .bodyTemp: return "body_temp"
        case .exercise: return "exercise_min"
        case .caffeine: return "caffeine_mg"
        case .steps: return "steps"
        case .activeKcal: return "active_kcal"
        case .weight: return "weight_kg"
        }
    }

    /// The key used in the sync report's `read` and `detail` tallies, matching `HealthSync.kt`.
    public var readKey: String {
        switch self {
        case .hr: return "heart_rate"
        case .respRate: return "breathing"
        default: return rawValue
        }
    }

    /// The unit expected on `HealthSample.value` for this kind.
    public var unit: HealthUnit {
        switch self {
        case .hr, .respRate, .restingHr: return .countPerMinute
        case .hrv: return .milliseconds
        case .spo2: return .percentFraction
        case .skinTemp, .bodyTemp: return .degreesCelsius
        case .exercise: return .minutes
        case .steps: return .count
        case .activeKcal: return .kilocalories
        case .caffeine: return .milligrams
        case .weight: return .kilograms
        case .sleep: return .sleepCategory
        }
    }

    /// Plain label shown in Settings (identical to `HealthConnect.tsx`).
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

    /// One-line explanation shown under the switch (identical to `HealthConnect.tsx`).
    public var why: String {
        switch self {
        case .skinTemp: return "The clearest sign you're running warm or cold."
        case .hr: return "Tells restless-and-warm apart from just restless."
        case .sleep: return "Lines up deep and REM sleep with your temperature plan."
        case .hrv: return "How settled your body is through the night."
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

    /// Whether samples for this kind are summed into complete hourly totals before sending.
    public var isHourlyCumulative: Bool {
        self == .steps || self == .activeKcal
    }

    /// Kinds that read complete windows rather than pure incremental deltas: hourly totals need every sample in an hour,
    /// and sleep stage merging needs every stage sample from all sources for a night.
    public var requiresWindowRead: Bool {
        isHourlyCumulative || self == .sleep
    }

    /// Kinds shown under "For the night" (in display order from `HealthConnect.tsx`).
    public static let nightKinds: [HealthKind] = allCases.filter { $0.group == .night }

    /// Kinds shown under "Your day, for the tuning guide" (in display order from `HealthConnect.tsx`).
    public static let dayKinds: [HealthKind] = allCases.filter { $0.group == .day }

    /// Enabled by default before the person customizes their switches: all night kinds.
    public static let defaultOn: Set<HealthKind> = Set(nightKinds)
}

/// Platform-independent mirror of `HKCategoryValueSleepAnalysis` raw values (iOS 16+).
public enum HealthSleepValue: Int, Codable, Hashable, Sendable, CaseIterable {
    case inBed = 0
    case asleepUnspecified = 1
    case awake = 2
    case asleepCore = 3
    case asleepDeep = 4
    case asleepREM = 5

    /// Maps to the server's stage name (`awake`, `light`, `deep`, `rem`), or `nil` for `inBed` (not a sleep stage).
    public var serverStage: HealthSleepStage? {
        switch self {
        case .inBed: return nil
        case .asleepUnspecified: return .light
        case .awake: return .awake
        case .asleepCore: return .light
        case .asleepDeep: return .deep
        case .asleepREM: return .rem
        }
    }

    /// True for Watch/ring detailed sleep stages (`asleepCore`, `asleepDeep`, `asleepREM`).
    public var isDetailedStage: Bool {
        switch self {
        case .asleepCore, .asleepDeep, .asleepREM: return true
        case .inBed, .asleepUnspecified, .awake: return false
        }
    }
}

/// The four sleep stage strings accepted by `POST /api/people/{pid}/stages` (`core/embertide/engine/stages.py`).
public enum HealthSleepStage: String, Codable, Hashable, Sendable, CaseIterable {
    case awake
    case light
    case deep
    case rem
}

/// A single plain health sample read from Apple Health (or a test fixture), free of HealthKit types.
public struct HealthSample: Codable, Hashable, Sendable {
    public var kind: HealthKind
    public var start: Date
    public var end: Date
    public var value: Double
    public var sourceId: String
    public var uuid: String
    /// Friendly device/source label (e.g. "Apple Watch", "Oura", "iPhone"). Derived from `sourceId` when `nil`.
    public var deviceName: String?
    /// Hardware product type from `HKSourceRevision.productType` (e.g. "Watch7,5", "iPhone16,2").
    public var productType: String?
    /// For `.skinTemp`: `true` if `value` is a deviation from baseline (°C), `false` if absolute °C, `nil` to infer.
    public var isRelative: Bool?
    /// For `.sleep`: HealthKit sleep analysis category value (when `nil`, derived from `Int(value)`).
    public var sleepStage: HealthSleepValue?
    /// Optional IANA time zone identifier from sample metadata (`HKMetadataKeyTimeZone`).
    public var timeZoneId: String?

    public init(
        kind: HealthKind,
        start: Date,
        end: Date? = nil,
        value: Double,
        sourceId: String,
        uuid: String,
        deviceName: String? = nil,
        productType: String? = nil,
        isRelative: Bool? = nil,
        sleepStage: HealthSleepValue? = nil,
        timeZoneId: String? = nil
    ) {
        self.kind = kind
        self.start = start
        self.end = end ?? start
        self.value = value
        self.sourceId = sourceId
        self.uuid = uuid
        self.deviceName = deviceName
        self.productType = productType
        self.isRelative = isRelative
        self.sleepStage = sleepStage
        self.timeZoneId = timeZoneId
    }

    /// Resolved sleep analysis value for `.sleep` samples.
    public var resolvedSleepValue: HealthSleepValue? {
        if let sleepStage { return sleepStage }
        guard kind == .sleep, value.isFinite else { return nil }
        return HealthSleepValue(rawValue: Int(value.rounded()))
    }
}

/// How sources are named and ranked so watch/ring originals beat iPhone estimates and third-party sync copiers.
public enum HealthSourceClassifier {
    /// Apps that copy data from another wearable app into the health store (same set as Android `HealthSync.kt`).
    public static let copyApps: Set<String> = [
        "nl.appyhapps.healthsync",
        "com.urbandroid.sleep",
        "com.healthsync",
    ]

    /// Bundle ID prefixes / exact matches for known dedicated watch or ring companion apps.
    private static let wearableApps: [(match: String, name: String)] = [
        ("com.ouraring.oura", "Oura"),
        ("com.garmin.connect", "Garmin"),
        ("com.withings.", "Withings"),
        ("com.whoop.", "WHOOP"),
        ("fi.polar.", "Polar"),
        ("com.fitbit.", "Fitbit"),
        ("com.samsung.", "Samsung Health"),
        ("com.sec.android.app.shealth", "Samsung Health"),
        ("com.tantsissa.autosleep", "AutoSleep"),
    ]

    public static func isCopyApp(_ sourceId: String) -> Bool {
        let lower = sourceId.lowercased()
        return copyApps.contains(lower) || lower.contains("healthsync")
    }

    public static func isAppleWatch(sourceId: String, productType: String?, deviceName: String?) -> Bool {
        if let pt = productType, pt.hasPrefix("Watch") { return true }
        if let name = deviceName?.lowercased(), name.contains("watch") { return true }
        return sourceId.lowercased().contains("watch")
    }

    public static func isPhoneSource(sourceId: String, productType: String?, deviceName: String?) -> Bool {
        if isAppleWatch(sourceId: sourceId, productType: productType, deviceName: deviceName) { return false }
        if let pt = productType, pt.hasPrefix("iPhone") || pt.hasPrefix("iPad") { return true }
        let lower = sourceId.lowercased()
        if lower == "com.apple.mobiletimer" || lower == "com.apple.clock" { return true }
        if lower.hasPrefix("com.apple.health") { return true }
        if let name = deviceName?.lowercased(), name == "iphone" || name == "ipad" { return true }
        return false
    }

    public static func isWearableSource(sourceId: String, productType: String?, deviceName: String?) -> Bool {
        if isAppleWatch(sourceId: sourceId, productType: productType, deviceName: deviceName) { return true }
        let lower = sourceId.lowercased()
        return wearableApps.contains { lower.hasPrefix($0.match) || lower.contains($0.match) }
    }

    /// Priority tier for choosing a sleep-stage source when multiple sources cover the same night (lower wins):
    /// 0 = watch/ring wearable, 1 = other non-copy sleep app, 2 = iPhone/Clock, 3 = copy/sync app.
    public static func sleepPriority(sourceId: String, productType: String?, deviceName: String?) -> Int {
        if isCopyApp(sourceId) { return 3 }
        if isWearableSource(sourceId: sourceId, productType: productType, deviceName: deviceName) { return 0 }
        if isPhoneSource(sourceId: sourceId, productType: productType, deviceName: deviceName) { return 2 }
        return 1
    }

    /// A friendly, stable device label (max 60 chars, never blank) for the server's `device` field.
    /// Avoids leaking personal device names such as "Alex's Apple Watch".
    public static func deviceLabel(sourceId: String, productType: String?, deviceName: String?) -> String {
        if isAppleWatch(sourceId: sourceId, productType: productType, deviceName: deviceName) {
            return "Apple Watch"
        }
        let lower = sourceId.lowercased()
        for entry in wearableApps where lower.hasPrefix(entry.match) || lower.contains(entry.match) {
            return entry.name
        }
        if isCopyApp(sourceId) { return "Health Sync" }
        if isPhoneSource(sourceId: sourceId, productType: productType, deviceName: deviceName) {
            return "iPhone"
        }
        if let raw = deviceName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return String(raw.prefix(60))
        }
        let tail = sourceId.split(separator: ".").last.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !tail.isEmpty { return String(tail.prefix(60)) }
        return "Apple Health"
    }
}
