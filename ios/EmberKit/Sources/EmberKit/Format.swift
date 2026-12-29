import Foundation

/// How numbers, times and states are worded. Same rules as the web app's `format.ts`, so both apps say the same thing.
public enum Fmt {
    public static func cToF(_ c: Double) -> Double { c * 9 / 5 + 32 }
    public static func fToC(_ f: Double) -> Double { (f - 32) * 5 / 9 }

    /// A number with a fixed count of digits after the point; halves round away from zero.
    public static func fixed(_ value: Double, _ digits: Int = 0) -> String {
        let scale = pow(10.0, Double(max(0, digits)))
        var rounded = (value * scale).rounded(.toNearestOrAwayFromZero) / scale
        if rounded == 0 { rounded = 0 }                       // never "-0"
        return String(format: "%.\(max(0, digits))f", locale: Locale(identifier: "en_US_POSIX"), rounded)
    }

    /// "68°" in whole degrees unless digits are asked for; "—" when there is nothing to show.
    public static func temp(_ c: Double?, fahrenheit: Bool, digits: Int = 0) -> String {
        guard let c else { return "—" }
        return tempNumber(c, fahrenheit: fahrenheit, digits: digits) + "°"
    }
    public static func tempNumber(_ c: Double?, fahrenheit: Bool, digits: Int = 0) -> String {
        guard let c else { return "—" }
        return fixed(fahrenheit ? cToF(c) : c, digits)
    }

    /// One step on the controls: 1 °F or 0.5 °C, in °C.
    public static func stepC(fahrenheit: Bool) -> Double { fahrenheit ? 5.0 / 9.0 : 0.5 }

    /// A change, as "+2°" or "-1.5°".
    public static func delta(_ dc: Double, fahrenheit: Bool) -> String {
        let v = ((fahrenheit ? dc * 9 / 5 : dc) * 10).rounded(.toNearestOrAwayFromZero) / 10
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

    public static let stateText: [String: String] = [
        "day": "Off until wind-down", "waiting": "Pre-conditioning · ready for bed", "rhythm": "Following the rhythm",
        "out_of_bed_hold": "Out of bed · side kept ready", "out_of_bed": "Out of bed · side off",
        "away": "Not home yet · pre-condition waits", "missed": "Pre-condition stopped · starts when you get in",
        "guest": "Lent to a guest", "whole_bed": "Whole bed in use", "split_off": "Off for tonight",
        "not_set_up": "Not set up yet", "done": "Done for the night", "skipped": "Off tonight", "paused": "Paused",
        "no_rhythm": "No rhythm set",
    ]
}
