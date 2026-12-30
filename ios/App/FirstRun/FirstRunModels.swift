import Foundation
import Observation
import EmberKit

// Types for server answers that only FirstRun reads (not public, not in EmberKit), plus shared rules and the
// bed orientation cache (GET /api/bed-orientation).

// MARK: Server answer types

struct TokenAnswer: Decodable, Sendable {
    let ok: Bool?
    let token: String?
}

struct ForgotAnswer: Decodable, Sendable {
    let ok: Bool?
    let logHint: String?
}

struct InviteInfo: Decodable, Sendable {
    let person: String?
    let personName: String?
    let role: String?
    let resetFor: String?
}

struct OrientationAnswer: Decodable, Sendable {
    let fromFoot: Bool?
}

struct PetItem: Codable, Hashable, Sendable, Identifiable {
    var id: String?
    var name: String
    var kind: String                   // "dog" | "cat" | "other"
    var weightKg: Double
    var size: String?                  // "small" | "medium" | "large" | nil
    var sleepsOnBed: String            // "yes" | "sometimes" | "no"
    var side: String                   // "left" | "right" | "both" | "either"

    var stableId: String { id ?? "\(name)-\(kind)-\(weightKg)" }

    var json: JSONValue {
        var obj: [String: JSONValue] = [
            "name": .string(name),
            "kind": .string(kind),
            "weight_kg": .number(weightKg),
            "sleeps_on_bed": .string(sleepsOnBed),
            "side": .string(side),
        ]
        if let id { obj["id"] = .string(id) }
        if let size { obj["size"] = .string(size) } else { obj["size"] = .null }
        return .object(obj)
    }
}

struct PetsAnswer: Decodable, Sendable {
    let pets: [PetItem]?
    let ignore: Bool?
}

struct SourceSummary: Decodable, Hashable, Sendable, Identifiable {
    let id: String
    let name: String
    let role: String
    let person: String?
    let zone: String?
    let enabled: Bool?
    let driver: String?
}

struct SourcesAnswer: Decodable, Sendable {
    let sources: [SourceSummary]?
}

struct MoveDoneInfo: Decodable, Hashable, Sendable {
    let at: Double?
    let nights: Int?
}

struct MoveState: Decodable, Hashable, Sendable {
    let code: String?
    let leftS: Int?
    let done: MoveDoneInfo?
}

struct CloudAccountStatus: Decodable, Hashable, Sendable {
    let available: Bool?
    let connected: Bool?
    let needsReconnect: Bool?
    let connectedAt: Double?
    let lastSync: Double?
    let lastError: String?
    let connect: String?               // "signin" | "key"
    let keyExpires: String?
    let keyExpiresSoon: Bool?
}

struct CloudConnectAnswer: Decodable, Sendable {
    let url: String?
}

// MARK: Bed orientation (GET /api/bed-orientation)

enum BedSide: String, Hashable, CaseIterable, Sendable {
    case left
    case right

    var other: BedSide { self == .left ? .right : .left }
}

/// Which way this bed names its sides. Most name them as you lie; some from the foot of the bed, so the bed's "left"
/// zone is the right side as you lie. Zones stay the bed's own names; only labels and drawing order follow this.
@MainActor @Observable
final class BedOrientationStore {
    static let shared = BedOrientationStore()
    private static let key = "et.bedFromFoot"

    private(set) var fromFoot: Bool
    @ObservationIgnored private var loading = false

    private init() {
        fromFoot = UserDefaults.standard.bool(forKey: Self.key)
    }

    func refresh(using api: APIClient) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        if let r = try? await api.get("/api/bed-orientation", as: OrientationAnswer.self),
           let v = r.fromFoot {
            set(v)
        }
    }

    func set(_ value: Bool) {
        fromFoot = value
        UserDefaults.standard.set(value, forKey: Self.key)
    }

    /// The side as you lie for one of the bed's zones.
    func lieSide(_ zone: BedSide) -> BedSide {
        fromFoot ? zone.other : zone
    }

    /// Screen order, seen from the foot of the bed: the right side as you lie is on the left of the drawing.
    var screenZones: [BedSide] {
        [BedSide.right, BedSide.left].map { fromFoot ? $0.other : $0 }
    }

    func sideTitle(_ zone: BedSide) -> String {
        lieSide(zone) == .left ? "Left side" : "Right side"
    }

    /// "left side" / "right side" as you lie, for the middle of a sentence.
    func sideLower(_ zone: BedSide) -> String {
        lieSide(zone) == .left ? "left side" : "right side"
    }

    func sideLower(_ zoneString: String) -> String {
        sideLower(zoneString == "right" ? .right : .left)
    }

    func sideAria(_ zone: BedSide) -> String {
        "\(sideTitle(zone)) as you lie in bed"
    }
}

// MARK: Pending link (setup code or invite code pasted on ServerPick)

/// Holds a `#setup=...` or `/join#...` code extracted when someone pastes a full invite or setup link on the first
/// screen, so Setup or Join opens pre-filled once the server answers.
@MainActor @Observable
final class FirstRunPendingLink {
    static let shared = FirstRunPendingLink()
    var setupCode: String?
    var inviteCode: String?

    func capture(from raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed.contains("://") ? trimmed : "http://" + trimmed),
              let fragment = parts.fragment, !fragment.isEmpty else { return }
        if fragment.hasPrefix("setup=") {
            let value = String(fragment.dropFirst("setup=".count))
            let code = value.split(separator: "&", maxSplits: 1).first.map(String.init) ?? ""
            let decoded = code.removingPercentEncoding ?? code
            if (4...40).contains(decoded.count) {
                setupCode = decoded
            }
        } else if parts.path.lowercased().hasSuffix("/join") {
            let decoded = fragment.removingPercentEncoding ?? fragment
            if !decoded.isEmpty {
                inviteCode = decoded
            }
        }
    }

    /// Extracts an invite code from either a raw code or a full `/join#<code>` link.
    static func extractInviteCode(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = trimmed.firstIndex(of: "#") {
            let after = String(trimmed[trimmed.index(after: hash)...])
            return (after.removingPercentEncoding ?? after).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }
}

// MARK: Rules and helpers

enum FirstRunRules {
    /// Same rule as `needsWelcome` in `web/src/screens/Welcome.tsx`:
    /// shown until `settings.welcomed == true`; with sign-in on, only for the signed-in person themselves.
    static func needsWelcome(_ me: PersonView?, auth: AuthState?) -> Bool {
        guard let me, me.settings.welcomed != true else { return false }
        let enabled = auth?.enabled == true
        return !enabled || auth?.me?.person == me.id
    }

    /// The names a new household starts with ("Left", "Right"): not someone's name, so do not greet them with it.
    static func isPlaceholderName(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "left" || lower == "right"
    }

    /// This device's time zone, unless it cannot say or only says UTC / GMT (mirrors `deviceZone()` in `auth.tsx`).
    static func deviceZone(_ timeZone: TimeZone = .current) -> String? {
        let id = timeZone.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        let bare = id.lowercased().hasPrefix("etc/") ? String(id.lowercased().dropFirst(4)) : id.lowercased()
        let generic: Set<String> = ["utc", "uct", "gmt", "gmt0", "gmt+0", "gmt-0", "greenwich", "universal", "zulu", "unknown", "factory"]
        return generic.contains(bare) ? nil : id
    }

    /// Units for a brand-new person, from the phone's region: °F in the US (and its territories), Liberia and Myanmar,
    /// °C elsewhere (mirrors `localeUnits()` in `format.ts`).
    private static let fahrenheitRegions: Set<String> = [
        "US", "LR", "MM", "PR", "GU", "VI", "AS", "MP", "UM", "BS", "BZ", "KY", "PW", "FM", "MH",
    ]

    static func localeUnits(_ locale: Locale = .current) -> String {
        let region = locale.region?.identifier.uppercased() ?? ""
        return fahrenheitRegions.contains(region) ? "F" : "C"
    }

    /// Whether the phone's locale uses a 12-hour clock ("12" or "24", mirrors `localeClock()` in `format.ts`).
    static func localeClock(_ locale: Locale = .current) -> String {
        guard let fmt = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) else { return "24" }
        var inQuotes = false
        for ch in fmt {
            if ch == "'" { inQuotes.toggle() }
            else if !inQuotes, ch == "a" || ch == "h" || ch == "K" { return "12" }
        }
        return "24"
    }

    /// Minutes since noon, so 01:00 sorts after 23:00 (mirrors `evening()` in `Welcome.tsx`).
    static func eveningMinutes(_ hm: String) -> Int {
        let parts = hm.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return 0 }
        return (parts[0] * 60 + parts[1] + 12 * 60) % 1440
    }

    /// Inverse of `eveningMinutes` back to `"HH:MM"`.
    static func fromEveningMinutes(_ minutes: Int) -> String {
        let t = ((minutes - 12 * 60) % 1440 + 1440) % 1440
        return String(format: "%02d:%02d", t / 60, t % 60)
    }

    /// Serializes a person's `AutopilotPolicy` preserving every existing field so a PATCH does not reset siblings.
    static func autopilotJSON(_ existing: AutopilotPolicy?, mode: String? = nil, trustMore: String? = nil) -> JSONValue {
        var obj: [String: JSONValue] = [:]
        if let e = existing {
            if let v = e.mode { obj["mode"] = .string(v) }
            if let v = e.maxDeltaC { obj["max_delta_c"] = .number(v) }
            if let v = e.floorC { obj["floor_c"] = .number(v) }
            if let v = e.ceilingC { obj["ceiling_c"] = .number(v) }
            if let v = e.sensitivity { obj["sensitivity"] = .string(v) }
            if let v = e.suggestCadence { obj["suggest_cadence"] = .string(v) }
            if let v = e.learnNights { obj["learn_nights"] = .number(Double(v)) }
            if let v = e.learnSkip { obj["learn_skip"] = .bool(v) }
            if let v = e.trustMore { obj["trust_more"] = .string(v) }
            if let v = e.maxActions { obj["max_actions"] = .number(Double(v)) }
            if let v = e.minGapMin { obj["min_gap_min"] = .number(v) }
            if let v = e.phases { obj["phases"] = .array(v.map { .string($0) }) }
            if let v = e.quietBeforeWakeMin { obj["quiet_before_wake_min"] = .number(v) }
            if let v = e.signals { obj["signals"] = .array(v.map { .string($0) }) }
            if let v = e.respectManualMin { obj["respect_manual_min"] = .number(v) }
            if let v = e.aiReview { obj["ai_review"] = .bool(v) }
            if let v = e.suggestManual { obj["suggest_manual"] = .bool(v) }
            if let v = e.suggestWeekday { obj["suggest_weekday"] = .number(Double(v)) }
            if let v = e.trust { obj["trust"] = .object(v.mapValues { .number($0) }) }
        }
        if let mode { obj["mode"] = .string(mode) }
        if let trustMore { obj["trust_more"] = .string(trustMore) }
        return .object(obj)
    }

    /// Serializes a person's `notify` switches preserving every existing key so a PATCH does not reset siblings.
    static func notifyJSON(_ existing: Switches?, updates: [String: Bool]) -> JSONValue {
        var merged = existing?.on ?? [:]
        for (k, v) in updates { merged[k] = v }
        return .object(merged.mapValues { .bool($0) })
    }

    /// Private IPv4 check used by MoveInSheet to decide whether to show the local server address.
    static func isPrivateIPv4Host(_ host: String) -> Bool {
        if host.hasPrefix("10.") || host.hasPrefix("192.168.") { return true }
        if host.hasPrefix("172.") {
            let parts = host.split(separator: ".")
            if parts.count > 1, let second = Int(parts[1]), (16...31).contains(second) { return true }
        }
        return false
    }
}
