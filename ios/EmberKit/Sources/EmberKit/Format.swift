import Foundation

/// How numbers, times and states are worded. Same rules as the web app's `format.ts`, so both apps say the same thing.
public enum Fmt {
    public static func cToF(_ c: Double) -> Double { c * 9 / 5 + 32 }
    public static func fToC(_ f: Double) -> Double { (f - 32) * 5 / 9 }

    /// A number with a fixed count of digits after the point. Rounds exactly like JavaScript's `toFixed` (on the
    /// number's exact value, a half going away from zero), so this app and the web app never differ by a degree.
    /// The one difference: a value that rounds to zero is "0", never "-0".
    public static func fixed(_ value: Double, _ digits: Int = 0) -> String {
        guard value.isFinite else { return "—" }
        let digits = max(0, min(20, digits))
        // the exact decimal expansion, far past the digits kept, then rounded by hand
        // (C's own printf: it writes the exact digits, which String(format:) with a locale does not)
        var buffer = [CChar](repeating: 0, count: 400)
        _ = withVaList([abs(value)]) { vsnprintf(&buffer, buffer.count, "%.40f", $0) }
        let exact = String(cString: buffer)
        let parts = exact.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let whole = String(parts.first ?? "0")
        let frac = parts.count > 1 ? String(parts[1]) : ""
        var kept = Array((whole + frac.prefix(digits)).utf8)
        let next = frac.dropFirst(digits).utf8.first ?? UInt8(ascii: "0")
        if next >= UInt8(ascii: "5") {
            var i = kept.count - 1
            while i >= 0 {
                if kept[i] == UInt8(ascii: "9") { kept[i] = UInt8(ascii: "0"); i -= 1 } else { kept[i] += 1; break }
            }
            if i < 0 { kept.insert(UInt8(ascii: "1"), at: 0) }
        }
        let all = String(decoding: kept, as: UTF8.self)
        let text = digits == 0 ? all : all.dropLast(digits) + "." + all.suffix(digits)
        let zero = !kept.contains { $0 != UInt8(ascii: "0") }
        return (value < 0 && !zero ? "-" : "") + text
    }

    /// °F in whole degrees ("68°"). °C with the tenth that is there ("20.5°") and no ".0" on a whole degree: the controls
    /// move °C by half a degree. `digits` asks for a fixed number of them; "—" when there is nothing to show.
    public static func temp(_ c: Double?, fahrenheit: Bool, digits: Int? = nil) -> String {
        guard let c else { return "—" }
        return tempNumber(c, fahrenheit: fahrenheit, digits: digits) + "°"
    }
    public static func tempNumber(_ c: Double?, fahrenheit: Bool, digits: Int? = nil) -> String {
        guard let c else { return "—" }
        if fahrenheit { return fixed(cToF(c), digits ?? 0) }
        if let digits { return fixed(c, digits) }
        let text = fixed(c, 1)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    /// A temperature as a number, the way it is shown: for comparing what two settings say.
    public static func shownTemp(_ c: Double, fahrenheit: Bool) -> Double {
        Double(tempNumber(c, fahrenheit: fahrenheit)) ?? c
    }

    /// A difference between two temperatures, without its sign: whole °F, °C with the tenth that is there ("1.5", "2").
    public static func degreeDifference(_ c: Double, fahrenheit: Bool) -> String {
        fahrenheit ? fixed((c * 9 / 5 + 0.5).rounded(.down)) : tempNumber(c, fahrenheit: false)
    }

    /// One step on the controls: 1 °F or 0.5 °C, in °C.
    public static func stepC(fahrenheit: Bool) -> Double { fahrenheit ? 5.0 / 9.0 : 0.5 }

    /// A saved temperature one step warmer or cooler: the next whole °F or half °C after the one shown, so 21.1 °C goes
    /// to 21.5 and then 22, and what was once set in °F doesn't keep its odd tenths for good.
    public static func stepTemp(_ c: Double, warmer: Bool, fahrenheit: Bool) -> Double {
        if fahrenheit { return fToC((cToF(c) + 0.5).rounded(.down) + (warmer ? 1 : -1)) }
        let halves = (c * 10 + 0.5).rounded(.down) / 5              // as shown, counted in half degrees
        return (warmer ? (halves + 1e-6).rounded(.down) + 1 : (halves - 1e-6).rounded(.up) - 1) / 2
    }

    /// A change, as "+2°" or "-1.5°".
    public static func delta(_ dc: Double, fahrenheit: Bool) -> String {
        // rounded the way the web app does it (a half goes up), so both always show the same number
        var v = ((fahrenheit ? dc * 9 / 5 : dc) * 10 + 0.5).rounded(.down) / 10
        if v == 0 { v = 0 }                                   // never "-0°"
        let text = v == v.rounded() ? fixed(v, 0) : fixed(v, 1)
        return (v > 0 ? "+" : "") + text + "°"
    }

    public enum Clock: String, Sendable {
        case auto, twelve = "12", twentyFour = "24"
        public init(setting: String?) { self = Clock(rawValue: setting ?? "auto") ?? .auto }
    }

    /// A time of day in the home's time zone, e.g. "10:15 PM" or "22:15". "—" when there is none.
    public static func clock(_ ts: Double?, tz: String?, style: Clock = .auto, locale: Locale = .current) -> String {
        guard let ts else { return "—" }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = tz.flatMap { TimeZone(identifier: $0) } ?? .current
        switch style {
        case .auto: f.setLocalizedDateFormatFromTemplate("jmm")
        case .twelve: f.setLocalizedDateFormatFromTemplate("hmm")
        case .twentyFour: f.setLocalizedDateFormatFromTemplate("Hmm")
        }
        // a plain space, not the narrow no-break space some systems put before AM/PM (it reads the same, and tests
        // and VoiceOver get one spelling)
        return f.string(from: Date(timeIntervalSince1970: ts))
            .replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// "45 min", "1 h", "1 h 20 min".
    public static func mins(_ seconds: Double) -> String {
        let m = max(0, Int((seconds / 60).rounded(.toNearestOrAwayFromZero)))
        if m >= 60 { return "\(m / 60) h" + (m % 60 != 0 ? " \(m % 60) min" : "") }
        return "\(m) min"
    }

    /// "4:05" (minutes and seconds).
    public static func mmss(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.toNearestOrAwayFromZero)))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    /// "just now", "12 min ago", "3 h ago", "2 days ago", from elapsed seconds.
    public static func ago(_ s: Double) -> String {
        func r(_ x: Double) -> Int { Int(x.rounded(.toNearestOrAwayFromZero)) }
        if s < 90 { return "just now" }
        if s < 5400 { return "\(r(s / 60)) min ago" }
        if s < 172_800 { return "\(r(s / 3600)) h ago" }
        return "\(r(s / 86400)) days ago"
    }

    /// What to show for a side: its target, or, for a side nobody has set up here, what it is running by itself.
    public static func shownC(_ p: PersonView) -> Double? {
        if let t = p.night.targetC { return t }
        if p.night.state == "not_set_up", p.bed?.on == true { return p.bed?.setpointC }
        return nil
    }

    /// The state in words, for next to a side's temperature. On by hand comes first: the rhythm behind it may well be
    /// off ("Off until wind-down", next to a number, for a side that is running).
    public static func stateWords(_ n: NightView) -> String {
        if n.override?.manual == true, n.targetC != nil { return n.override?.back == true ? "Back in bed" : "On by hand" }
        let st = n.state ?? ""
        return stateText[st] ?? st
    }

    public static let stateText: [String: String] = [
        "day": "Off until wind-down", "waiting": "Pre-conditioning · ready for bed", "rhythm": "Following the rhythm",
        "out_of_bed_hold": "Out of bed · side kept ready", "out_of_bed": "Out of bed · side off",
        "away": "Not home yet · pre-condition waits", "missed": "Pre-condition stopped · starts when you get in",
        "guest": "Lent to a guest", "whole_bed": "Whole bed in use", "split_off": "Off for tonight",
        "not_set_up": "Not set up yet", "done": "Done for the night", "skipped": "Off tonight", "paused": "Paused",
        "no_rhythm": "No rhythm set",
    ]
}
