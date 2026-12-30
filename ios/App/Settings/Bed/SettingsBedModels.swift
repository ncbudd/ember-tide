import Foundation
import EmberKit

// Server answer types and small formatters used only by the bed & household Settings pages.

// MARK: Bed hub (GET /api/hub)

struct HubDetailAnswer: Sparable, Hashable, Sendable {
    struct Fault: Sparable, Hashable, Sendable {
        var code: String?
        var name: String?
        var advice: String?
        var zone: String?
    }

    struct Wifi: Sparable, Hashable, Sendable {
        var dbm: Double?
        var words: String?
        var name: String?
        var address: String?
    }

    struct Firmware: Sparable, Hashable, Sendable {
        var version: String?
        var build: String?
        var panel: String?
    }

    struct Fan: Sparable, Hashable, Sendable {
        var rpm: [String: Double]?
        var pwm: Double?
    }

    var available: Bool?
    var capabilities: [String]?
    var untried: [String]?
    var line: String?
    var ok: Bool?
    var waterOk: Bool?
    var safetyOk: Bool?
    var commandReceived: Bool?
    var faults: [Fault]?
    var waterRaw: [String: Double]?
    var wifi: Wifi?
    var uptimeS: Double?
    var firmware: Firmware?
    var lastCommand: String?
    var fan: Fan?
    var humidity: Double?
    var roomC: Double?
}

enum HubFormat {
    /// "just now", "12 minutes ago", "3 hours ago", "2 days ago" (matching `web/src/studio/Hub.tsx`).
    static func ago(_ seconds: Double) -> String {
        let m = Int((seconds / 60 + 0.5).rounded(.down))
        if m < 2 { return "just now" }
        if m < 120 { return "\(m) minutes ago" }
        let h = Int((Double(m) / 60 + 0.5).rounded(.down))
        return h < 48 ? "\(h) hours ago" : "\(Int((Double(h) / 24 + 0.5).rounded(.down))) days ago"
    }

    /// Plain names for raw water sensor keys (EmberJSON converts snake_case keys to camelCase).
    static func waterRawText(_ raw: [String: Double]?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        let names = [
            "reservoir": "reservoir",
            "ctankLeft": "left tank",
            "ctank_left": "left tank",
            "ctankRight": "right tank",
            "ctank_right": "right tank",
        ]
        return raw.keys.sorted().map { k in
            let label = names[k] ?? k.replacingOccurrences(of: "_", with: " ")
            let v = raw[k] ?? 0
            return "\(label) \(Fmt.fixed(v, v == v.rounded() ? 0 : 1))"
        }.joined(separator: ", ")
    }
}

// MARK: Care (GET /api/care)

struct HubLightGuide: Sparable, Hashable, Sendable {
    var title: String?
    var source: String?
    var items: [[String]]?
    var note: String?
}

struct CareJob: Sparable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var why: String?
    var steps: [String]?
    var supplies: String?
    var note: String?
    var intervalDays: Int?
    var defaultIntervalDays: Int?
    var source: String?                  // "maker" | "default" | "custom"
    var sourceLabel: String?
    var url: String?
    var custom: Bool?
    var trigger: String?                 // "interval" | "hub_water"
    var enabled: Bool?
    var lastDone: String?
    var countingFrom: String?
    var dueDate: String?
    var daysUntil: Int?
    var status: String?                  // "ok" | "soon" | "due" | "overdue" | "water" | "off"
    var statusText: String?
    var due: Bool?
    var dueNow: Bool?
    var snoozedUntil: String?
}

struct CareListAnswer: Sparable, Hashable, Sendable {
    var tasks: [CareJob]?
    var today: String?
    var since: String?
    var hubGuide: HubLightGuide?
    var canAdd: Bool?
}

enum CareDateFormat {
    /// Parses a "YYYY-MM-DD" day string at local noon so timezone shifts never move it a day.
    static func date(from iso: String?, tz: String? = nil) -> Date? {
        guard let iso else { return nil }
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz.flatMap(TimeZone.init(identifier:)) ?? .current
        return cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// Formats a `Date` as "YYYY-MM-DD" in the home's time zone.
    static func iso(_ date: Date, tz: String? = nil) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz.flatMap(TimeZone.init(identifier:)) ?? .current
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Formats a "YYYY-MM-DD" day string as "30 Sep 2026" (matching `Care.tsx`).
    static func day(_ iso: String?, tz: String? = nil) -> String {
        guard let iso else { return "" }
        guard let d = date(from: iso, tz: tz) else { return iso }
        let f = DateFormatter()
        f.timeZone = tz.flatMap(TimeZone.init(identifier:)) ?? .current
        f.setLocalizedDateFormatFromTemplate("dMMMyyyy")
        return f.string(from: d)
    }
}
