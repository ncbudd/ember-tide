import Foundation

// MARK: - Stored sync state (Codable, persisted per phone)

/// Per-kind cursor state: only advanced after the server accepts the batch for that kind.
public struct KindCursor: Codable, Hashable, Sendable {
    /// Serialized anchor bytes (e.g. archived `HKQueryAnchor` map in `AppleHealth`, or token in `FakeHealth`).
    public var anchorData: Data?
    /// Timestamp of the last accepted sync for this kind.
    public var lastSyncedAt: Date?
    /// UUIDs of samples already accepted by the server → sample epoch seconds (pruned to retention window).
    public var sentUUIDs: [String: Double]
    /// Consecutive sync failures for this kind.
    public var consecutiveFailures: Int
    /// Earliest time an automatic sync should retry this kind after an error.
    public var nextRetryAt: Date?

    public init(
        anchorData: Data? = nil,
        lastSyncedAt: Date? = nil,
        sentUUIDs: [String: Double] = [:],
        consecutiveFailures: Int = 0,
        nextRetryAt: Date? = nil
    ) {
        self.anchorData = anchorData
        self.lastSyncedAt = lastSyncedAt
        self.sentUUIDs = sentUUIDs
        self.consecutiveFailures = consecutiveFailures
        self.nextRetryAt = nextRetryAt
    }
}

/// Complete persisted Apple Health sync state on this phone.
public struct HealthSyncState: Codable, Hashable, Sendable {
    /// True after the person has tapped Connect Apple Health and has not disconnected.
    public var connected: Bool
    /// The kinds the person chose to share (defaults to night kinds).
    public var enabledKinds: Set<HealthKind>
    /// Kinds for which HealthKit read access has already been requested.
    public var requestedKinds: Set<HealthKind>
    /// Per-kind anchors, sent sample UUIDs, and failure tracking.
    public var cursors: [HealthKind: KindCursor]
    /// Sleep sessions already sent (session key → stage content fingerprint), matching Android's `hc_sessions_sent`.
    public var sentSessions: [String: String]
    /// Timestamp of the last completed sync.
    public var lastSyncAt: Date?
    /// Report from the last completed sync, shown in Settings.
    public var lastReport: HealthSyncReport?
    /// Consecutive top-level sync failures for backoff.
    public var consecutiveFailures: Int
    /// Earliest time an automatic sync should run after a top-level failure.
    public var nextRetryAt: Date?
    /// Last error message from a failed sync (cleared on success).
    public var lastError: String?
    /// IANA time zone identifier seen during the previous sync (detects travel).
    public var lastTimeZoneId: String?
    /// Whether background delivery / refresh has been enabled.
    public var backgroundEnabled: Bool

    public init(
        connected: Bool = false,
        enabledKinds: Set<HealthKind> = HealthKind.defaultOn,
        requestedKinds: Set<HealthKind> = [],
        cursors: [HealthKind: KindCursor] = [:],
        sentSessions: [String: String] = [:],
        lastSyncAt: Date? = nil,
        lastReport: HealthSyncReport? = nil,
        consecutiveFailures: Int = 0,
        nextRetryAt: Date? = nil,
        lastError: String? = nil,
        lastTimeZoneId: String? = nil,
        backgroundEnabled: Bool = false
    ) {
        self.connected = connected
        self.enabledKinds = enabledKinds
        self.requestedKinds = requestedKinds
        self.cursors = cursors
        self.sentSessions = sentSessions
        self.lastSyncAt = lastSyncAt
        self.lastReport = lastReport
        self.consecutiveFailures = consecutiveFailures
        self.nextRetryAt = nextRetryAt
        self.lastError = lastError
        self.lastTimeZoneId = lastTimeZoneId
        self.backgroundEnabled = backgroundEnabled
    }

    /// Enabled kinds that have not yet been through the HealthKit authorization sheet.
    public var needsPermission: [HealthKind] {
        guard connected else { return [] }
        return HealthKind.allCases.filter { enabledKinds.contains($0) && !requestedKinds.contains($0) }
    }

    /// Ordered enabled kinds matching display order.
    public var orderedEnabledKinds: [HealthKind] {
        HealthKind.allCases.filter { enabledKinds.contains($0) }
    }
}

// MARK: - Sync report (matches HealthReport in web/src/native.ts & HealthConnect.tsx)

public struct HealthTallyDetail: Codable, Hashable, Sendable {
    public var kind: String
    public var from: String
    public var records: Int
    public var samples: Int
    public var firstMs: Int64?
    public var lastMs: Int64?

    public init(kind: String, from: String, records: Int, samples: Int, firstMs: Int64? = nil, lastMs: Int64? = nil) {
        self.kind = kind
        self.from = from
        self.records = records
        self.samples = samples
        self.firstMs = firstMs
        self.lastMs = lastMs
    }
}

public struct HealthSyncReport: Codable, Hashable, Sendable {
    /// Sync completion timestamp (epoch seconds).
    public var ts: Double
    /// Start of the sync window (epoch seconds).
    public var from: Double
    /// Start of the underlying query window (epoch seconds).
    public var queryFrom: Double
    /// Counts read per kind (`readKey`).
    public var read: [String: Int]
    /// Per-kind, per-app tallies.
    public var detail: [HealthTallyDetail]
    /// Counts stored by the server per metric (`hr`, `skin_temp`, ..., `sleep_sessions`).
    public var stored: [String: Int]
    /// Counts reported as already present by the server per metric.
    public var already: [String: Int]
    /// Readings dropped locally because a copy app duplicated an original app.
    public var copiesSkipped: Int
    /// Server warnings (deduplicated).
    public var warnings: [String]
    /// Server and local notes (deduplicated).
    public var notes: [String]
    /// Number of nights re-checked by Autopilot.
    public var nightsRechecked: Int

    public init(
        ts: Double,
        from: Double,
        queryFrom: Double,
        read: [String: Int] = [:],
        detail: [HealthTallyDetail] = [],
        stored: [String: Int] = [:],
        already: [String: Int] = [:],
        copiesSkipped: Int = 0,
        warnings: [String] = [],
        notes: [String] = [],
        nightsRechecked: Int = 0
    ) {
        self.ts = ts
        self.from = from
        self.queryFrom = queryFrom
        self.read = read
        self.detail = detail
        self.stored = stored
        self.already = already
        self.copiesSkipped = copiesSkipped
        self.warnings = warnings
        self.notes = notes
        self.nightsRechecked = nightsRechecked
    }

    public var totalRead: Int {
        read.values.reduce(0, +)
    }
}

// MARK: - Server responses

/// Response from `POST /api/people/{pid}/wearable`.
public struct WearableImportResponse: Sparable, Hashable, Sendable {
    public var ok: Bool?
    public var device: String?
    public var metric: String?
    public var platform: String?
    public var received: Int?
    public var stored: Int?
    public var notWorn: Bool?
    public var rejected: [String: Int]?
    public var shiftAppliedS: Double?
    public var nightsTouched: [String]?
    public var warnings: [String]?
    public var notes: [String]?
    public var rechecked: [RecheckedNight]?

    public struct RecheckedNight: Sparable, Hashable, Sendable {
        public var date: String?
    }
}

/// Response from `POST /api/people/{pid}/stages`.
public struct StagesImportResponse: Sparable, Hashable, Sendable {
    public var ok: Bool?
    public var stored: Int?
    public var rejected: Int?
    public var coverageInBed: Double?
    public var warnings: [String]?
}

/// One item from `GET /api/people/{pid}/wearable/nights?days=7`.
public struct WearableNight: Sparable, Hashable, Sendable, Identifiable {
    public var date: String
    public var text: String?
    public var stages: [String]?
    public var hr: [String: Double]?
    public var live: Double?
    public var notWorn: [String]?

    public var id: String { date }
}

// MARK: - Wording helpers (parity with web/src/screens/HealthConnect.tsx)

public enum HealthWords {
    /// Display names for metrics in the sync summary, matching `NAMES` in `HealthConnect.tsx`.
    public static let metricNames: [String: String] = [
        "hr": "heart rate",
        "skin_temp": "skin temperature",
        "hrv": "HRV",
        "resp_rate": "breathing",
        "spo2": "blood oxygen",
        "sleep_sessions": "sleep nights",
        "resting_hr": "resting heart rate",
        "body_temp": "body temperature",
        "exercise_min": "workouts",
        "steps": "hours of steps",
        "active_kcal": "hours of active calories",
        "caffeine_mg": "caffeine entries",
        "weight_kg": "weigh-ins",
    ]

    private static let displayOrder = [
        "skin_temp", "hr", "sleep_sessions", "hrv", "resp_rate", "spo2",
        "resting_hr", "body_temp", "exercise_min", "caffeine_mg", "steps",
        "active_kcal", "weight_kg",
    ]

    /// Formats the one-line sync summary exactly like `summary(r)` in `HealthConnect.tsx`.
    public static func reportSummary(_ r: HealthSyncReport, locale: Locale = Locale(identifier: "en_US")) -> String {
        let keys = orderedKeys(from: r.stored)
        let parts: [String] = keys.compactMap { k in
            guard let n = r.stored[k], n > 0 else { return nil }
            if k == "sleep_sessions" {
                return "\(n) sleep night\(n > 1 ? "s" : "")"
            }
            return "\(formatCount(n, locale: locale)) \(metricNames[k] ?? k)"
        }
        let had = r.already
            .filter { $0.value > 0 && $0.key != "sleep_sessions" }
            .reduce(0) { $0 + $1.value }
        let base = parts.isEmpty ? "Nothing new since the last sync." : "Added \(parts.joined(separator: ", "))."
        let withAlready = had > 0
            ? "\(base) \(formatCount(had, locale: locale)) reading\(had == 1 ? " was" : "s were") already here."
            : base
        if !r.warnings.isEmpty {
            return "\(withAlready) \(r.warnings.count) thing\(r.warnings.count > 1 ? "s" : "") to check."
        }
        return withAlready
    }

    /// Formats the "Read from Apple Health ..." detail line from `HealthConnect.tsx`.
    public static func readSummary(
        _ r: HealthSyncReport,
        tz: String? = nil,
        clock: Fmt.Clock = .auto,
        locale: Locale = .current
    ) -> String {
        let items = r.read
            .filter { $0.value > 0 }
            .sorted { $0.key < $1.key }
            .map { "\($0.key.replacingOccurrences(of: "_", with: " ")) \($0.value)" }
            .joined(separator: " · ")
        let since: String
        if r.from > 0 {
            let f = DateFormatter()
            f.locale = locale
            f.timeZone = tz.flatMap { TimeZone(identifier: $0) } ?? .current
            let timeTemplate: String
            switch clock {
            case .auto: timeTemplate = "EEEjmm"
            case .twelve: timeTemplate = "EEEhmm"
            case .twentyFour: timeTemplate = "EEEHmm"
            }
            f.setLocalizedDateFormatFromTemplate(timeTemplate)
            let formatted = f.string(from: Date(timeIntervalSince1970: r.from))
                .replacingOccurrences(of: "\u{202F}", with: " ")
                .replacingOccurrences(of: "\u{00A0}", with: " ")
            since = " (since \(formatted))"
        } else {
            since = ""
        }
        return "Read from Apple Health\(since): \(items.isEmpty ? "nothing" : items)"
    }

    /// Formats the "By app: ..." detail line from `HealthConnect.tsx`.
    public static func detailSummary(_ detail: [HealthTallyDetail]) -> String? {
        let items = detail
            .filter { $0.samples > 0 || $0.records > 0 }
            .map { "\($0.kind.replacingOccurrences(of: "_", with: " ")) from \($0.from) \($0.samples > 0 ? $0.samples : $0.records)" }
        guard !items.isEmpty else { return nil }
        return "By app: \(items.joined(separator: " · "))"
    }

    /// Formats a "YYYY-MM-DD" night date as "Mon, Dec 28" (matching `NIGHT_LABEL` in `HealthConnect.tsx`).
    public static func nightLabel(_ date: String, locale: Locale = Locale(identifier: "en_US")) -> String {
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.timeZone = TimeZone(identifier: "UTC")
        parse.dateFormat = "yyyy-MM-dd"
        guard let d = parse.date(from: date) else { return date }
        let out = DateFormatter()
        out.locale = locale
        out.timeZone = TimeZone(identifier: "UTC")
        out.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return out.string(from: d)
    }

    /// One-line summary for the closed "Watch or ring" fold, matching `HealthConnect.tsx`.
    public static func foldSummary(
        available: Bool,
        connected: Bool,
        lastSyncAt: Date?,
        trouble: Bool,
        now: Date = Date()
    ) -> String {
        let base: String
        if !available {
            base = "Not on this phone"
        } else if !connected {
            base = "Not connected"
        } else if let last = lastSyncAt {
            base = "Connected · synced \(Fmt.ago(max(0, now.timeIntervalSince(last))))"
        } else {
            base = "Connected · not synced yet"
        }
        return trouble ? "\(base) · needs a look" : base
    }

    /// Subtitle under "Apple Health" when connected, using `Fmt.ago`.
    public static func syncStatusLine(lastSyncAt: Date?, backgroundEnabled: Bool, now: Date = Date()) -> String {
        let synced = lastSyncAt.map { "Synced \(Fmt.ago(max(0, now.timeIntervalSince($0))))" } ?? "Not synced yet"
        let schedule = backgroundEnabled ? " · syncs every 6 hours" : " · syncs when you open the app"
        return synced + schedule
    }

    /// Plain list of kinds waiting for permission, lowercased, matching `HealthConnect.tsx`.
    public static func needsPermissionLine(_ kinds: [HealthKind]) -> String {
        let names = kinds.map { $0.label.lowercased() }.joined(separator: ", ")
        return "Not allowed yet: \(names)"
    }

    private static func orderedKeys(from dict: [String: Int]) -> [String] {
        var result = displayOrder.filter { dict[$0] != nil }
        for k in dict.keys.sorted() where !result.contains(k) {
            result.append(k)
        }
        return result
    }

    private static func formatCount(_ n: Int, locale: Locale) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = locale
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}
