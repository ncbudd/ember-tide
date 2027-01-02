import Foundation

/// The wording of the Sleep tab: the same sentences as the web app's Sleep screen and its cards (SleepScreen.tsx,
/// SleepStageBar, SleepHistory, SleepReview, NightFix, RingCard, NapsCard), which keep them outside format.ts.
public enum SleepWords {
    // MARK: Numbers

    /// A number as JavaScript writes it: "56", "13.1".
    public static func number(_ n: Double) -> String {
        n.isFinite && n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : "\(n)"
    }
    /// Under the number of times someone got up in a night (away from the bed a watch can only tell that they woke).
    public static func timesUp(_ n: Double, away: Bool = false) -> String {
        "\(n == 1 ? "time" : "times") \(away ? "awake" : "up")"
    }
    /// JavaScript's Math.round: a half goes up.
    static func round(_ n: Double) -> Int { n.isFinite ? Int((n + 0.5).rounded(.down)) : 0 }

    /// "8 h 6 min", "45 min"; "—" when not known.
    public static func hours(_ minutes: Double?) -> String {
        guard let m = minutes else { return "—" }
        return m >= 60 ? "\(Int(m / 60)) h \(number(m.truncatingRemainder(dividingBy: 60))) min" : "\(number(m)) min"
    }

    /// Under a bar in the week strip: "8½ h", "45 min".
    public static func hoursShort(_ minutes: Double?) -> String {
        guard let m = minutes else { return "—" }
        if m < 60 { return "\(round(m)) min" }
        let halves = round(m / 30)
        return "\(halves / 2)\(halves % 2 == 1 ? "½" : "") h"
    }

    /// In the history: "8 h 06".
    public static func hoursHistory(_ minutes: Double?) -> String {
        guard let m = minutes.map(round) else { return "—" }
        return "\(m / 60) h " + String(format: "%02d", m % 60)
    }

    /// For how long something went on: "45 min", "1 h", "1 h 20 min".
    static func span(_ m: Double) -> String {
        if m < 60 { return "\(number(m)) min" }
        let rest = m.truncatingRemainder(dividingBy: 60)
        return "\(Int(m / 60)) h" + (rest != 0 ? " \(number(rest)) min" : "")
    }

    /// A nap: "38 min", "1 h 5 min".
    public static func nap(_ minutes: Double) -> String {
        let m = round(minutes)
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }

    // MARK: The night in a sentence or two

    public static func story(_ n: SleepNight, tz: String?, style: Fmt.Clock = .auto, locale: Locale = .current) -> String {
        func clock(_ ts: Double?) -> String { Fmt.clock(ts, tz: tz, style: style, locale: locale) }
        let inProgress = n.inProgress == true, away = n.sleptAway == true
        let gotIn = (n.inBedAt ?? 0) != 0
        var parts: [String] = []
        var range = clock(n.inBedAt)
        if !inProgress, let out = n.outAt, out != 0 { range += " to \(clock(out))" }
        if away {
            parts.append(gotIn ? "Slept away · \(range), \(hours(n.inBedMin)) in all." : "Slept away.")
        } else if inProgress {
            parts.append(gotIn ? "In bed since \(range) (\(hours(n.inBedMin)) so far)." : "Not in bed yet tonight.")
        } else {
            parts.append("In bed \(range), \(hours(n.inBedMin)) in all.")
        }
        var s: [String] = []
        if let settled = n.settledMin, settled > 0 { s.append("asleep about \(hours(settled))") }
        if let drift = n.timeToSettleMin { s.append(drift <= 10 ? "drifted off quickly" : "took about \(hours(drift)) to drift off") }
        let up = n.timesUp ?? 0
        if away {
            if up != 0 { s.append(up == 1 ? "woke once" : "woke \(number(up)) times") }
        } else if !inProgress || up != 0 {
            s.append(up == 0 ? "didn't get up" : up == 1 ? "got up once" : "got up \(number(up)) times")
        }
        if !s.isEmpty {
            let joined = s.joined(separator: ", ")
            parts.append(joined.prefix(1).uppercased() + joined.dropFirst() + ".")
        }
        if !away, let outage = n.outageMin, outage != 0 {
            parts.append("Nothing was recorded for about \(hours(outage)) of it, while the bed couldn't be reached.")
        }
        return parts.joined(separator: " ") + flashes(n)
    }

    static func flashes(_ n: SleepNight) -> String {
        let fl = (n.hotFlashes ?? 0) + (n.coldFlashes ?? 0)
        return fl == 0 ? "" : " \(fl == 1 ? "One flash" : "\(number(fl)) flashes") along the way."
    }

    // MARK: Moments

    public struct Moment: Equatable, Sendable {
        public let title: String
        public let detail: String?
    }

    public static func moment(_ m: SleepMoment, fahrenheit: Bool) -> Moment {
        let (title, sub) = base(m, fahrenheit: fahrenheit)
        let from = ["rhythm_changed", "home_changed", "pet"].contains(m.kind ?? "") ? nil : Fmt.sourceText(m.source)
        let detail = [sub, from].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return Moment(title: title, detail: detail.isEmpty ? nil : detail)
    }

    private static func base(_ m: SleepMoment, fahrenheit: Bool) -> (String, String?) {
        let kind = m.kind ?? ""
        func longer() -> String { m.extended.flatMap { $0 == 0 ? nil : " (+\(number($0 * 5)))" } ?? "" }
        let minutes = m.minutes.flatMap { $0 == 0 ? nil : $0 }
        switch kind {
        case "rhythm_started":
            return ("Got into bed · your night started",
                    m.fitted == true ? "later than usual, so the plan was squeezed to fit before your warm wake" : nil)
        case "room_cold": return (m.text ?? "The room was cold", "the plan wasn't changed for it")
        case "sleep": return (m.text ?? "The night moved on", "until then your side held the getting-into-bed temperature")
        case "active":
            return (m.text ?? "Active, not sleeping yet", minutes.map { "\(span($0)) · not counted as sleep" } ?? "not counted as sleep")
        case "out_of_bed":
            return ("Out of bed \(m.minutes.map(number) ?? "") min", m.corrected == true ? "you corrected this" : "your side stayed ready")
        case "corrected_stretch": return (m.who == "pet" ? "That was the pet" : "That was me", "you corrected this")
        case "hot_flash":
            return ("Hot flash \(round(m.minutes ?? 15)) min\(longer())", (m.stoppedAt ?? 0) != 0 ? "stopped early" : nil)
        case "cold_flash": return ("Cold flash \(round(m.minutes ?? 15)) min\(longer())", nil)
        case "adjust":
            // a burst of taps is one entry: which stage, how many taps, and what they added up to
            let way = (m.deltaC ?? 0) < 0 ? "cooler" : "warmer"
            let what = (m.phaseName ?? "").isEmpty ? "Made it \(way)" : "Made \(m.phaseName ?? "") \(way)"
            let taps = (m.count ?? 0) > 1 ? "\(m.count ?? 0) taps, " : ""
            if let set = m.tempC { return (what, "\(taps)set to \(Fmt.tempNumber(set, fahrenheit: fahrenheit))°") }
            return (what, "\(taps)\(Fmt.delta(m.deltaC ?? 0, fahrenheit: fahrenheit)) in all")
        case "adjust_cleared": return ("Went back to the rhythm", nil)
        case "tonight_skip": return ("Turned off for the night", nil)
        case "tonight_end": return ("Ended the night by hand", nil)
        case "tonight_resume": return ("Turned back on", nil)
        case "tonight_pause": return ("Paused for an hour", nil)
        case "tonight_start_now": return ("Started by hand", nil)
        case "rhythm_changed": return ((m.count ?? 0) > 1 ? "Rhythm changed \(m.count ?? 0) times" : "Rhythm changed", nil)
        case "rhythm_restarted": return (m.text ?? "Back in bed · your night carried on", nil)
        case "home_changed":
            let why = (m.why ?? "").isEmpty ? nil : m.why
            if m.home == false { return ("Left home", why ?? "pre-condition waits while you're out") }
            return (m.home == true ? "Back home" : "Home or away not known", why)
        case "pet":
            return (m.text ?? "Looked like a pet on the bed",
                    [minutes.map { "for \(span($0))" }, m.withPerson == true ? "its moving about isn't counted as yours" : "didn't start or end your night"]
                        .compactMap { $0 }.joined(separator: " · "))
        default: return (kind.replacingOccurrences(of: "_", with: " "), nil)
        }
    }

    /// "6 moments", "a quiet night".
    public static func momentsSummary(_ count: Int) -> String {
        count == 0 ? "a quiet night" : "\(count) moment\(count == 1 ? "" : "s")"
    }

    // MARK: Stages

    public static let stages = ["deep", "light", "rem", "awake"]
    public static func stageName(_ stage: String) -> String { stage == "rem" ? "REM" : stage.prefix(1).uppercased() + stage.dropFirst() }

    /// "WHOOP stage totals: Deep 71 min, Light 231 min".
    public static func stageLabel(_ totals: StageTotals, from: String?) -> String {
        let device = (from ?? "").isEmpty ? "Stage totals" : "\(from ?? "") stage totals"
        return "\(device): " + stages.compactMap { s in
            guard let m = totals[s], m > 0 else { return nil }
            return "\(stageName(s)) \(round(m)) min"
        }.joined(separator: ", ")
    }

    /// Under the stages: where they came from, and how far that agrees with the first source.
    public static func stagesFrom(_ source: StageSource, first: StageSource?) -> String {
        let agrees = source.agreeWithFirst.map { " · agrees \(round($0 * 100))% with \(first?.firstName ?? "")" } ?? ""
        return "From \(source.label ?? source.id)\(agrees)"
    }

    /// A watch, or a ring by its name.
    public static func wearableNote(_ source: StageSource) -> String {
        let ring = ["ring", "oura"].contains { (source.label ?? "").lowercased().contains($0) }
        return "From your \(ring ? "ring" : "watch") (\(source.firstName))"
    }

    /// The bed's maker still has the night open. Ends where a link to the setting that prevents it follows, when
    /// that setting is off (`linked`).
    public static func stillRecording(_ maker: String, linked: Bool) -> String {
        "\(maker) is still recording this night, so its sleep stages aren't here yet. They arrive by themselves once \(maker) closes the night. To get them now, end sleep tracking in the \(maker) app"
            + (linked ? ", or have it ended with your night from now on:" : ".")
    }

    /// How "asleep, about" was worked out.
    public static func asleepTip(_ n: SleepNight) -> String {
        if n.timesFrom == "orion" { return "From Orion's own sleep stages for this night, not a medical measurement." }
        let asleep = ["light", "deep", "rem"].compactMap { n.stages?.totals?[$0] }.reduce(0, +)
        if n.timesFrom == "watch", n.stages?.kind == "wearable", asleep > 0 {
            return "From your watch or ring's sleep stages, not a medical measurement."
        }
        return "An estimate from the bed's sensors (how still you were and your heart rate), not a medical measurement."
    }

    /// "±0.7°": how far the bed was from the plan, on average.
    public static func tracking(_ c: Double?, fahrenheit: Bool) -> String {
        c.map { "±\(Fmt.fixed(fahrenheit ? $0 * 1.8 : $0, 1))°" } ?? "—"
    }

    // MARK: The week and the history

    /// A night in the week strip, for someone who can't see the bars.
    public static func weekLabel(_ n: SleepNight, minutes: Double?) -> String {
        var parts = [n.label ?? n.date]
        if let minutes { parts.append("\(hoursShort(minutes)) \(n.sleptAway == true ? "slept away" : "in bed")") }
        if n.hasData == true, let t = n.stageTotals, t.sum > 0 { parts.append(stageLabel(t, from: n.stageTotalsFrom)) }
        return parts.joined(separator: " · ")
    }

    public static func historyAverage(_ done: [SleepNight]) -> String? {
        let week = done.prefix(7).filter { $0.canOpen && $0.sleptAway != true }.map { $0.inBedMin ?? 0 }
        guard !week.isEmpty else { return nil }
        let mean = week.reduce(0, +) / Double(week.count)
        return "Last \(week.count) nights: \(hoursHistory(mean)) in bed on average."
    }

    public static func historyLine(_ n: SleepNight) -> String {
        if n.away == true { return "Away" }
        if !n.canOpen { return "Nothing recorded" }
        if n.sleptAway == true { return "Slept away · \(hoursHistory(n.inBedMin))" }
        let settled = n.timeToSettleMin.map { " · settled \(number($0)) min" } ?? ""
        let up = n.timesUp.flatMap { $0 == 0 ? nil : " · up \(number($0))×" } ?? ""
        return "\(hoursHistory(n.inBedMin)) in bed\(settled)\(up)"
    }

    public static let feelNames = ["cold": "Too cold", "right": "Just right", "warm": "Too warm"]
    public static let feels = ["cold", "right", "warm"]
    public static let restedNames = ["Wrecked", "Tired", "OK", "Good", "Great"]

    // MARK: The review

    public static let feelSaved = [
        "cold": "Saved: too cold. If more nights feel cold, you get a suggestion here.", "right": "Saved: just right.",
        "warm": "Saved: too warm. If more nights feel warm, you get a suggestion here.",
    ]

    /// What a suggestion would change: "72° → 70°", "Bedtime 11:15 PM → 10:30 PM".
    public static func change(_ proposal: JSONValue, fahrenheit: Bool, style: Fmt.Clock = .auto, locale: Locale = .current) -> String? {
        guard proposal.object != nil else { return nil }
        if let schedule = proposal["schedule"].string, !schedule.isEmpty {
            func hm(_ v: JSONValue) -> String { Fmt.hm12(v.string ?? "", style: style, locale: locale) }
            let from = (proposal["from"].string ?? "").isEmpty ? "" : "\(hm(proposal["from"])) → "
            return "\(schedule == "bedtime" ? "Bedtime" : "Wake") \(from)\(hm(proposal["to"]))"
        }
        guard let to = proposal["to"].double else { return nil }
        let from = proposal["from"].double.map { "\(Fmt.temp($0, fahrenheit: fahrenheit)) → " } ?? ""
        return from + Fmt.temp(to, fahrenheit: fahrenheit)
    }

    /// What "Not now" on a bedtime or wake suggestion is remembered by: the same one is not shown again.
    public static func signature(_ proposal: JSONValue) -> String {
        proposal["to"].string ?? proposal["to"].double.map(number) ?? ""
    }

    /// Said in place of a suggestion's buttons once it was put away.
    public static func putAway(_ s: ReviewSuggestion, forever: Bool) -> String {
        if !forever { return "Okay, not tonight" }
        return s.kind == "manual" ? "Won't suggest your own changes again. Turn it back on in Studio → Autopilot." : "Won't suggest this again"
    }

    // MARK: Ring and naps

    public static func ringTitle(_ device: String?) -> String { "From your \(device == "Oura" ? "Oura ring" : device ?? "Ring")" }

    /// A line's value; the temperature against normal is sent in °C and shown in the person's unit.
    public static func ringValue(_ l: RingLine, fahrenheit: Bool) -> String {
        guard l.key == "temp_dev", let c = l.c, fahrenheit else { return l.value ?? "" }
        return "\(c >= 0 ? "+" : "−")\(Fmt.fixed(abs(c * 1.8), 1)) °F"
    }

    /// Temperature against normal: "+0.4°", "−0.2°".
    public static func deviation(_ c: Double, fahrenheit: Bool) -> String {
        "\(c >= 0 ? "+" : "−")\(Fmt.fixed(abs(c * (fahrenheit ? 1.8 : 1)), 1))°"
    }

    public static func trendLabel(_ trend: [RingPoint], fahrenheit: Bool) -> String {
        let all = trend.map(\.c)
        return "Temperature compared with your normal, from \(deviation(all.min() ?? 0, fahrenheit: fahrenheit)) to \(deviation(all.max() ?? 0, fahrenheit: fahrenheit))"
    }

    public static func napsTitle(_ count: Int) -> String { count == 1 ? "Nap that day" : "\(count) naps that day" }

    public static func napsTotal(_ naps: [SleepNap], night: Double?) -> String {
        guard let night, night != 0 else { return "A long or late nap can make it harder to fall asleep that night." }
        let napped = naps.reduce(0) { $0 + ($1.asleepMin ?? 0) }
        return "Asleep that day and night: \(nap(night + napped)) (\(nap(night)) night + \(nap(napped)) \(naps.count == 1 ? "nap" : "naps"))"
    }

    // MARK: The bed next to the watch

    public static func compareTitle(_ c: NightCompare) -> String {
        if c.sleptAway == true { return "Slept away · \(c.wearableName ?? "Watch")" }
        return c.hasWearable == true ? "Bed and \(c.wearableName?.lowercased() ?? "watch")" : "Your night's times"
    }
}

extension StageTotals {
    public subscript(stage: String) -> Double? {
        switch stage {
        case "deep": return deep
        case "light": return light
        case "rem": return rem
        case "awake": return awake
        default: return nil
        }
    }

    /// All minutes, leaving out anything that is not a real amount.
    public var sum: Double {
        SleepWords.stages.reduce(0) { $0 + (self[$1].flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0) }
    }
}
