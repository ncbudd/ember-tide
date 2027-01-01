import Foundation

/// What the Health part of Settings says (the wording of web/src/screens/HealthConnect.tsx where it has any).
public enum HealthWords {
    private static let names: [(metric: String, one: String, many: String)] = [
        ("temp_dev", "night of skin temperature", "nights of skin temperature"), ("hr", "heart rate", "heart rate"),
        ("sleep_sessions", "sleep night", "sleep nights"), ("resp_rate", "breathing", "breathing"), ("spo2", "blood oxygen", "blood oxygen"),
        ("resting_hr", "resting heart rate", "resting heart rate"), ("body_temp", "body temperature", "body temperature"),
        ("exercise_min", "workout", "workouts"), ("caffeine_mg", "caffeine entry", "caffeine entries"),
        ("steps", "hour of steps", "hours of steps"), ("active_kcal", "hour of active calories", "hours of active calories"),
        ("weight_kg", "weigh-in", "weigh-ins"),
    ]

    /// "Added 1,204 heart rate, 1 sleep night. 3 readings were already here."
    public static func summary(_ r: HealthReport, locale: Locale = .current) -> String {
        let parts = names.compactMap { name -> String? in
            guard let n = r.stored[name.metric], n > 0 else { return nil }
            return "\(whole(n, locale)) \(n == 1 ? name.one : name.many)"
        }
        var text = parts.isEmpty ? "Nothing new since the last sync." : "Added \(parts.joined(separator: ", "))."
        if r.already > 0 { text += " \(whole(r.already, locale)) reading\(r.already == 1 ? " was" : "s were") already here." }
        if !r.warnings.isEmpty { text += " \(r.warnings.count) thing\(r.warnings.count > 1 ? "s" : "") to check." }
        return text
    }

    /// "By app: heart rate from Apple Watch 1,204 · sleep stages from Oura 1"
    public static func sources(_ r: HealthReport, locale: Locale = .current) -> String {
        let all = r.sources.map { s in
            "\((HealthKind(rawValue: s.kind)?.label ?? s.kind).lowercased()) from \(s.device) \(whole(s.count, locale))"
        }
        return all.isEmpty ? "Read from Apple Health: nothing" : "Read from Apple Health: \(all.joined(separator: " · "))"
    }

    public static func rechecked(_ r: HealthReport) -> String? {
        let n = r.rechecked.count
        return n == 0 ? nil : "Autopilot re-checked \(n) night\(n > 1 ? "s" : "") with the new data."
    }

    private static func whole(_ n: Int, _ locale: Locale) -> String { n.formatted(.number.locale(locale)) }

    /// "Synced 5 min ago · also in the background"
    public static func status(synced: Double?, background: Bool, now: Double) -> String {
        "\(synced.map { "Synced \(ago(now - $0))" } ?? "Not synced yet") · \(background ? "also in the background" : "when you open the app")"
    }

    /// The row of the Settings tab.
    public static func row(available: Bool, connected: Bool, synced: Double?, now: Double) -> String {
        if !available { return "Not on this phone" }
        if !connected { return "Not connected" }
        return synced.map { "Synced \(ago(now - $0))" } ?? "Not synced yet"
    }

    static func ago(_ s: Double) -> String {
        func r(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }
        if s < 120 { return "just now" }
        if s < 3600 { return "\(r(s / 60)) min ago" }
        if s < 86400 { return "\(r(s / 3600)) h ago" }
        return "\(r(s / 86400)) days ago"
    }

    /// The only thing an app can know about a kind of health data is what arrived: "Last reading 7:12 AM", with the day
    /// when that was not today, or "Nothing yet".
    public static func newest(_ at: Double?, now: Double, tz: String?, style: Fmt.Clock, locale: Locale = .current) -> String {
        guard let at else { return "Nothing yet" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz.flatMap { TimeZone(identifier: $0) } ?? .current
        let day = Date(timeIntervalSince1970: at), today = Date(timeIntervalSince1970: now)
        let time = Fmt.clock(at, tz: tz, style: style, locale: locale)
        if calendar.isDate(day, inSameDayAs: today) { return "Last reading \(time)" }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(now - at < 6 * 86400 ? "EEE" : "MMMd")
        return now - at < 6 * 86400 ? "Last reading \(f.string(from: day)) \(time)" : "Last reading \(f.string(from: day))"
    }

    /// "Mon, Dec 28" for the evening a night began on ("2026-12-28").
    public static func night(_ date: String, locale: Locale = .current) -> String {
        let read = DateFormatter()
        read.locale = Locale(identifier: "en_US_POSIX")
        read.timeZone = TimeZone(identifier: "UTC")
        read.dateFormat = "yyyy-MM-dd"
        guard let day = read.date(from: date) else { return date }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = read.timeZone
        f.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return f.string(from: day)
    }

    // MARK: Whose readings

    /// For whom this phone's Apple Health may be read, as `.mine(person)`. With sign-in on these are the signed-in
    /// account's own readings, whichever side of the bed the app shows (`me`); with sign-in off they are the person's
    /// this phone was said to be used by. Anything else: nothing is read. (Never `.other`: that depends on what the app
    /// shows, see `blocked`.)
    public static func reader(signInOn: Bool?, role: String?, account: String?, me: String?, demo: Bool) -> HealthWriteWords.Standing {
        if demo { return .demo }
        guard let signInOn else { return .unknown }
        let me = me.flatMap { $0.isEmpty ? nil : $0 }
        if signInOn {
            guard let role else { return .signedOut }
            if role == "viewer" { return .viewer }                               // the server takes nothing from it
            // (signing out, the app lets go of the person first; that nobody is signed in the server says later)
            if let account, !account.isEmpty { return me == nil ? .signedOut : .mine(account) }
            // without a side of its own the owner's account may send for either: for whom the app was said to be used by
            if role != "owner" { return .noSide }
        }
        guard let me else { return .unknown }
        return .mine(me)
    }

    /// Why there is no button and there are no switches while the app shows `showing`. Nil: there are, or there is
    /// nothing to say.
    public static func blocked(_ reader: HealthWriteWords.Standing, showing: String?) -> String? {
        switch reader {
        case .unknown, .signedOut: return nil
        case .mine(let person) where person == showing: return nil
        case .mine, .other: return "You are looking at the other side of the bed. This phone's Apple Health is shared only with your own side."
        case .viewer: return "This account can only look, so it can't share readings from Apple Health."
        case .noSide: return "Your account has no side of the bed, so there is no side to share your readings with."
        case .demo: return "This is the demo. Your own readings don't belong here, so nothing is read from Apple Health."
        }
    }

    /// The server explains what a night still lacks in the Android app's terms.
    public static func here(_ text: String) -> String { text.replacingOccurrences(of: "Health Connect", with: "Apple Health") }
}

/// One item of `GET /api/people/{id}/wearable/nights`.
public struct WearableNight: Sparable, Hashable, Sendable, Identifiable {
    public var date: String
    public var text: String?
    public var stages: [String]?
    public var id: String { date }
}
