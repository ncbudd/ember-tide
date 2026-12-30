import Foundation

// What the bed has learned about each pet (`GET /api/pets/learned`), and how the app says it. The words are those of
// the web app's PetLearned.tsx.

public struct PetsLearned: Decodable, Hashable, Sendable {
    public var pets: [PetLearned]
}

public struct PetLearned: Sparable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Its readings tell it apart from the people in the house; nil while nothing is learned.
    public var distinct: Bool?
    /// Only the visits on your own side are listed (someone else sees the rest).
    public var partial: Bool?
    public var learned: PetSignature?
    public var visits: [PetVisit]?
    public var waiting: PetWaiting?
}

public struct PetSignature: Sparable, Hashable, Sendable {
    public var hr: Double?
    public var br: Double?
    public var minutes: Double?
    public var stays: Double?
    public var updated: Double?
}

public struct PetVisit: Sparable, Hashable, Sendable, Identifiable {
    public var start: Double
    public var zone: String?
    public var seconds: Double?
    public var id: Double { start }
}

/// Visits that are only learned from after a while, in case the answer changes.
public struct PetWaiting: Sparable, Hashable, Sendable {
    public var count: Double?
    public var nextAt: Double?
}

public enum PetWords {
    /// "Heart rate around 92, breathing around 24 · learned from 3 visits · last updated yesterday"
    public static func learned(_ l: PetSignature, now: Double, tz: String?, locale: Locale = .current) -> String {
        let readings = [l.hr.map { "Heart rate around \(SleepWords.number($0))" }, l.br.map { "breathing around \(SleepWords.number($0))" }]
            .compactMap { $0 }.joined(separator: ", ")
        let basis: String
        if let stays = l.stays, stays != 0 {
            basis = "learned from \(SleepWords.number(stays)) visit\(stays == 1 ? "" : "s")"
        } else {
            basis = "learned from about \(SleepWords.number(max(1, l.minutes ?? 0))) minutes of readings"
        }
        var updated = ""
        if let at = l.updated, at != 0 { updated = " · last updated \(day(at, now: now, tz: tz, locale: locale))" }
        return "\(readings) · \(basis)\(updated)"
    }

    /// "Mon night" for an evening or the small hours after it, else "Mon daytime".
    public static func visit(_ ts: Double, tz: String?, locale: Locale = .current) -> String {
        let cal = calendar(tz)
        let at = Date(timeIntervalSince1970: ts), hour = cal.component(.hour, from: at)
        let evening = hour < 6 ? cal.date(byAdding: .day, value: -1, to: at) ?? at : at
        return "\(name(evening, "EEE", tz, locale)) \(hour < 6 || hour >= 18 ? "night" : "daytime")"
    }

    /// "today", "yesterday", the weekday, or the date from a week back.
    public static func day(_ ts: Double, now: Double, tz: String?, locale: Locale = .current) -> String {
        let cal = calendar(tz)
        let at = Date(timeIntervalSince1970: ts)
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: at), to: cal.startOfDay(for: Date(timeIntervalSince1970: now))).day ?? 0
        if days <= 0 { return "today" }
        if days == 1 { return "yesterday" }
        return name(at, days < 7 ? "EEEE" : "MMMd", tz, locale)
    }

    /// "2 visits waiting to be learned · the first is learned today around 2:10 PM"; nil when none wait.
    public static func waiting(_ w: PetWaiting?, now: Double, tz: String?, style: Fmt.Clock = .auto, locale: Locale = .current) -> String? {
        guard let count = w?.count, count > 0 else { return nil }
        let line = "\(SleepWords.number(count)) visit\(count == 1 ? "" : "s") waiting to be learned"
        guard let next = w?.nextAt, next != 0 else { return line }
        if next <= now { return line + " · the first is learned shortly" }
        return line + " · the first is learned \(day(next, now: now, tz: tz, locale: locale)) around \(Fmt.clock(next, tz: tz, style: style, locale: locale))"
    }

    private static func calendar(_ tz: String?) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz.flatMap { TimeZone(identifier: $0) } ?? .current
        return cal
    }

    private static func name(_ date: Date, _ template: String, _ tz: String?, _ locale: Locale) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = tz.flatMap { TimeZone(identifier: $0) } ?? .current
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }
}
