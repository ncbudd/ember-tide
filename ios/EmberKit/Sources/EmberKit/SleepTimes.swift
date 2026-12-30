import Foundation

/// Dates and times of nights. A night is known by the date of its evening; its times are wall-clock times in the
/// home's time zone, wherever the phone is.
public enum SleepTimes {
    private static func calendar(_ tz: String?) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz.flatMap { TimeZone(identifier: $0) } ?? .current
        return c
    }

    /// "2026-11-05" as year, month and day.
    static func parts(_ date: String) -> (year: Int, month: Int, day: Int)? {
        let p = date.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard p.count == 3, let y = p[0], let m = p[1], let d = p[2] else { return nil }
        return (y, m, d)
    }

    /// The time "HH:MM" on the night of `date`. Times before noon are the next morning; for waking and getting up
    /// (`morning`) that goes on until 6 PM, so a lie-in to 12:30 PM still lands after the night.
    public static func seconds(_ date: String, _ hm: String, tz: String?, morning: Bool = false) -> Double? {
        let p = hm.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard let d = parts(date), p.count == 2, let h = p[0], let m = p[1], (0...23).contains(h), (0...59).contains(m) else { return nil }
        let c = calendar(tz)
        // the calendar turns a day past the end of the month into the first of the next
        let day = d.day + (h < (morning ? 18 : 12) ? 1 : 0)
        return c.date(from: DateComponents(year: d.year, month: d.month, day: day, hour: h, minute: m))?.timeIntervalSince1970
    }

    /// "HH:MM" (24 hours) of a moment; "" when there is none.
    public static func hm(_ ts: Double?, tz: String?) -> String {
        guard let ts, ts != 0 else { return "" }
        let t = calendar(tz).dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: ts))
        return String(format: "%02d:%02d", t.hour ?? 0, t.minute ?? 0)
    }

    private static func text(_ date: String, _ template: String, locale: Locale) -> String {
        guard let d = parts(date), let utc = TimeZone(secondsFromGMT: 0) else { return date }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = utc
        guard let noon = c.date(from: DateComponents(year: d.year, month: d.month, day: d.day, hour: 12)) else { return date }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = utc
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: noon)
    }

    /// "M", for under a bar.
    public static func weekdayLetter(_ date: String, locale: Locale = .current) -> String { text(date, "ccccc", locale: locale) }
    /// "Mon".
    public static func weekday(_ date: String, locale: Locale = .current) -> String { text(date, "ccc", locale: locale) }
    /// "Mon, Dec 28": for a night the server has not named.
    public static func day(_ date: String, locale: Locale = .current) -> String { text(date, "EEEMMMd", locale: locale) }
    /// "28".
    public static func dayNumber(_ date: String) -> String { parts(date).map { "\($0.day)" } ?? "" }

    /// The hour marks under a chart: every second full hour of the home's clock.
    public static func ticks(from start: Double, to end: Double, tz: String?) -> [Double] {
        guard end > start, end - start < 3 * 86400 else { return [] }
        let zone = tz.flatMap { TimeZone(identifier: $0) } ?? .current
        let shift = Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: start)))
        return Array(stride(from: ((start + shift) / 7200).rounded(.up) * 7200 - shift, to: end, by: 7200))
    }

    /// "2 AM" or "02".
    public static func hour(_ ts: Double, tz: String?, style: Fmt.Clock = .auto, locale: Locale = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = tz.flatMap { TimeZone(identifier: $0) } ?? .current
        f.setLocalizedDateFormatFromTemplate(style == .auto ? "j" : style == .twelve ? "h" : "H")
        return f.string(from: Date(timeIntervalSince1970: ts))
            .replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}

/// What the temperature chart of a night draws, worked out once from the five-minute points.
public struct NightCurves: Equatable, Sendable {
    public struct Point: Equatable, Sendable, Identifiable {
        public let ts: Double
        public let value: Double
        public var id: Double { ts }
    }
    public let points: [SleepPoint]
    public let plan: [Point]
    public let bed: [Point]
    public let heart: [Point]
    public let lowest: Double              // of both curves, in °C
    public let highest: Double
    /// The stretches in bed.
    public let inBed: [NightSpan]
    public var start: Double { points.first?.ts ?? 0 }
    public var end: Double { points.last?.ts ?? 0 }

    /// Nil when there is too little to draw: fewer than three points, or no temperatures yet.
    public init?(_ series: [SleepPoint]?) {
        let s = (series ?? []).sorted { $0.ts < $1.ts }
        let temps = s.flatMap { [$0.target, $0.measured].compactMap { $0 } }
        guard s.count >= 3, let lo = temps.min(), let hi = temps.max() else { return nil }
        points = s
        plan = s.compactMap { p in p.target.map { Point(ts: p.ts, value: $0) } }
        bed = s.compactMap { p in p.measured.map { Point(ts: p.ts, value: $0) } }
        heart = s.compactMap { p in p.hr.map { Point(ts: p.ts, value: $0) } }
        lowest = lo
        highest = hi
        var runs: [NightSpan] = []
        var from: Double?
        for (i, p) in s.enumerated() {
            let there = (p.occupied ?? 0) > 0.5
            if there && from == nil { from = p.ts }
            if !there || i == s.count - 1, let a = from {
                runs.append(NightSpan(start: a, end: p.ts))
                from = nil
            }
        }
        inBed = runs
    }

    /// The point closest to a moment.
    public func near(_ ts: Double) -> SleepPoint? { points.min { abs($0.ts - ts) < abs($1.ts - ts) } }

    /// The chart in words, for someone who can't see it.
    public func spoken(fahrenheit: Bool) -> String {
        func range(_ p: [Point]) -> String? {
            guard let lo = p.map(\.value).min(), let hi = p.map(\.value).max() else { return nil }
            let a = Fmt.temp(lo, fahrenheit: fahrenheit), b = Fmt.temp(hi, fahrenheit: fahrenheit)
            return a == b ? a : "\(a) to \(b)"
        }
        var parts: [String] = []
        if let r = range(plan) { parts.append("plan \(r)") }
        if let r = range(bed) { parts.append("bed \(r)") }
        if let lo = heart.map(\.value).min(), let hi = heart.map(\.value).max() {
            parts.append("heart rate \(SleepWords.round(lo)) to \(SleepWords.round(hi))")
        }
        return parts.joined(separator: ", ")
    }
}

/// "Fix this night" while it is being filled in: what the person says about their night, over what the bed and the
/// watch recorded. `body` is what goes to the server.
public struct NightFixEdit: Equatable, Sendable {
    public enum Time: String, CaseIterable, Sendable, Identifiable {
        case inBed = "in_bed_at", asleep = "asleep_at", woke = "woke_at", out = "out_at"
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .inBed: return "Got into bed"
            case .asleep: return "Fell asleep"
            case .woke: return "Woke up"
            case .out: return "Got up"
            }
        }
        /// These are in the morning, so they count as the next day until 6 PM.
        public var morning: Bool { self == .woke || self == .out }
        func recorded(_ t: NightTimes?) -> NightTime? {
            switch self { case .inBed: return t?.inBedAt; case .asleep: return t?.asleepAt; case .woke: return t?.wokeAt; case .out: return t?.outAt }
        }
        func fixed(_ f: NightFix?) -> Double? {
            switch self { case .inBed: return f?.inBedAt; case .asleep: return f?.asleepAt; case .woke: return f?.wokeAt; case .out: return f?.outAt }
        }
    }
    public enum Kind: String, CaseIterable, Sendable { case up, pet, me }

    /// "HH:MM", or "" for a time nobody knows.
    public var times: [Time: String] = [:]
    public private(set) var wrong: [NightSpan]
    public private(set) var added: [NightSpan]
    public private(set) var stretches: [NightStretch]

    private let compare: NightCompare
    private let tz: String?

    public init(_ compare: NightCompare, tz: String?) {
        self.compare = compare
        self.tz = tz
        wrong = compare.fix?.upsWrong ?? []
        added = compare.fix?.upsAdded ?? []
        stretches = compare.fix?.stretches ?? []
        for t in Time.allCases { times[t] = SleepTimes.hm(t.fixed(compare.fix) ?? t.recorded(compare.times)?.ts, tz: tz) }
    }

    /// "from your fix", "from watch"; nil when there is no such time.
    public func from(_ t: Time) -> String? {
        t.recorded(compare.times).map { "from \($0.source == "you" ? "your fix" : $0.source ?? "")" }
    }

    /// What the bed or the watch says about a time; "" when they say nothing, or when the time is the person's own.
    private func recorded(_ t: Time) -> String {
        t.fixed(compare.fix) == nil ? SleepTimes.hm(t.recorded(compare.times)?.ts, tz: tz) : ""
    }

    /// The person's own word on a time, now or from before: it can be taken back.
    public func isOwn(_ t: Time) -> Bool { (times[t] ?? "") != recorded(t) }
    public mutating func takeBack(_ t: Time) { times[t] = recorded(t) }

    private static func covers(_ s: NightSpan, _ ts: Double) -> Bool { s.start - 300 <= ts && ts <= s.end + 300 }

    /// "I wasn't up" for a time the bed saw them up.
    public func isWrong(_ ts: Double) -> Bool { wrong.contains { Self.covers($0, ts) } }
    public mutating func setWrong(_ up: SleepMoment, _ on: Bool) {
        guard let ts = up.ts else { return }
        if on {
            if !isWrong(ts) { wrong.append(NightSpan(start: ts, end: ts + (up.minutes ?? 1) * 60)) }
        } else {
            wrong.removeAll { Self.covers($0, ts) }
        }
    }

    /// Saved "I wasn't up" marks: those moments are gone from the night, so they are listed to undo one by one.
    public func goneUps(_ ups: [SleepMoment]) -> [NightSpan] {
        wrong.filter { w in !ups.contains { Self.covers(w, $0.ts ?? 0) } }
    }
    public mutating func wasUp(_ span: NightSpan) { wrong.removeAll { $0 == span } }

    /// Adds a stretch of time; returns what is wrong with it, or nil when it was added.
    public mutating func add(_ kind: Kind, from: String, to: String, pet: String?, date: String) -> String? {
        guard let a = SleepTimes.seconds(date, from, tz: tz), let b = SleepTimes.seconds(date, to, tz: tz), b > a else {
            return "Pick a start and an end after it."
        }
        if kind == .up {
            added.append(NightSpan(start: a, end: b))
        } else {
            stretches.append(NightStretch(start: a, end: b, who: kind.rawValue, pet: kind == .pet ? pet : nil))
        }
        return nil
    }
    public mutating func remove(_ span: NightSpan) { added.removeAll { $0 == span } }
    public mutating func remove(_ stretch: NightStretch) { stretches.removeAll { $0 == stretch } }

    /// The whole correction (it replaces the one before). A time goes along only when it was changed, or was the
    /// person's own already: the rest stays as the bed and the watch say.
    public func body(date: String) -> JSONValue {
        func span(_ s: NightSpan) -> JSONValue { ["start": .number(s.start), "end": .number(s.end)] }
        var o: [String: JSONValue] = [
            "date": .string(date), "ups_wrong": .array(wrong.map(span)), "ups_added": .array(added.map(span)),
            "stretches": .array(stretches.map {
                ["start": .number($0.start), "end": .number($0.end), "who": .string($0.who), "pet": $0.pet.map(JSONValue.string) ?? .null]
            }),
        ]
        for t in Time.allCases {
            let now = times[t] ?? ""
            guard !now.isEmpty, now != SleepTimes.hm(t.recorded(compare.times)?.ts, tz: tz) || t.fixed(compare.fix) != nil,
                  let ts = SleepTimes.seconds(date, now, tz: tz, morning: t.morning) else { continue }
            o[t.rawValue] = .number(ts)
        }
        return .object(o)
    }
}
