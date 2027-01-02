import Foundation

extension Fmt {
    /// Weight unit a person prefers to see ("lb" or "kg").
    public enum WeightUnit: String, Hashable, Sendable {
        case lb, kg
    }

    /// One colour choice for a person's side: its server key and display name.
    public struct ColorOption: Hashable, Sendable {
        public let key: String
        public let name: String

        public init(key: String, name: String) {
            self.key = key
            self.name = name
        }
    }

    /// Which side of an Autopilot limit a rhythm phase crosses.
    public enum LimitDirection: String, Hashable, Sendable {
        case below, above
    }

    private static let lbPerKg = 2.20462
    private static let nightDays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    private static let nightDayOrder = [6, 0, 1, 2, 3, 4, 5]

    /// The available person colour choices, in display order.
    public static let colors: [ColorOption] = [
        ColorOption(key: "teal", name: "Teal"),
        ColorOption(key: "orange", name: "Orange"),
        ColorOption(key: "blue", name: "Blue"),
        ColorOption(key: "violet", name: "Violet"),
        ColorOption(key: "rose", name: "Rose"),
        ColorOption(key: "green", name: "Green"),
        ColorOption(key: "gold", name: "Gold"),
    ]

    /// Picks a person's weight unit ("lb" or "kg"), falling back to lb with °F and kg with °C.
    public static func weightUnit(_ settings: PersonSettings?) -> WeightUnit {
        if let chosen = settings?.weightUnits, let unit = WeightUnit(rawValue: chosen) {
            return unit
        }
        return (settings?.units ?? "F") == "F" ? .lb : .kg
    }

    /// Converts a weight in kilograms to the chosen unit.
    public static func kgTo(_ kg: Double, _ unit: WeightUnit) -> Double {
        unit == .lb ? kg * lbPerKg : kg
    }

    /// Converts a weight in the chosen unit back to kilograms.
    public static func toKg(_ value: Double, _ unit: WeightUnit) -> Double {
        unit == .lb ? value / lbPerKg : value
    }

    /// Formats a weight in kilograms as "165 lb" or "75 kg", or "—" when missing or not finite.
    public static func weight(_ kg: Double?, _ unit: WeightUnit, digits: Int = 0) -> String {
        guard let kg, kg.isFinite else { return "—" }
        return "\(fixed(kgTo(kg, unit), digits)) \(unit.rawValue)"
    }

    /// Returns a person's colour key: their own pick, or the side default (left teal, right orange).
    public static func colorKey(_ person: PersonView) -> String {
        if let color = person.settings.color, !color.isEmpty { return color }
        return person.zone == "left" ? "teal" : "orange"
    }

    /// Reports whether the person is currently in bed for the night, more than 15 minutes before wake time.
    public static func isNight(_ person: PersonView, _ snapshot: Snapshot) -> Bool {
        guard let wake = person.schedule?.wake else { return false }
        let state = person.night.state
        return (state == "rhythm" || state == "out_of_bed_hold") && snapshot.now < wake - 15 * 60
    }

    /// Returns one calm line about where someone is before the night starts, or nil when nothing needs saying.
    public static func contextText(
        _ night: NightView,
        now: Double,
        tz: String?,
        style: Clock = .auto,
        locale: Locale = .current
    ) -> String? {
        guard let context = night.context, night.started != true else { return nil }
        if context.headingHome == true, let eta = context.etaMin, let mins = jsRoundInt(eta) {
            return "On the way home · about \(max(1, mins)) min"
        }
        if night.state == "away" {
            return night.away != nil ? nil : "Not home yet · pre-condition waits"
        }
        let until = context.eventEnd ?? context.busyUntil
        if let until, until != 0, until > now {
            return "Out until \(clock(until, tz: tz, style: style, locale: locale))"
        }
        if let earlyStart = context.earlyStart, earlyStart != 0, earlyStart > now {
            return "Early start tomorrow · \(clock(earlyStart, tz: tz, style: style, locale: locale)) · from your calendar"
        }
        return nil
    }

    /// Converts °C readings and deltas inside Autopilot text to °F when the household uses Fahrenheit.
    public static func inUnits(_ text: String, fahrenheit: Bool) -> String {
        guard fahrenheit else { return text }
        let num = #"([0-9]+(?:\.[0-9]+)?)"#
        let at: (String) -> String = { v in
            guard let value = Double(v) else { return v }
            return fixed(cToF(value), 1)
        }
        let diff: (String) -> String = { v in
            guard let value = Double(v) else { return v }
            let f = value * 9 / 5
            return "\(f < 0 ? "-" : "+")\(fixed(abs(f), 1))"
        }
        let mag: (String) -> String = { v in
            guard let value = Double(v) else { return v }
            return fixed(value * 9 / 5, 1)
        }

        var out = replaceMatches(in: text, pattern: "\(num)–\(num) °C") { g in
            guard g.count >= 2 else { return "" }
            return "\(at(g[0]))–\(at(g[1])) °F"
        }
        out = replaceMatches(in: out, pattern: "±\(num) °C") { g in
            guard let a = g.first else { return "" }
            return "±\(mag(a)) °F"
        }
        out = replaceMatches(in: out, pattern: #"([+-][0-9]+(?:\.[0-9]+)?) °C"#) { g in
            guard let a = g.first else { return "" }
            return "\(diff(a)) °F"
        }
        out = replaceMatches(in: out, pattern: #"\#(num) °C \(([+-][0-9]+(?:\.[0-9]+)?)\)"#) { g in
            guard g.count >= 2 else { return "" }
            return "\(at(g[0])) °F (\(diff(g[1])))"
        }
        out = replaceMatches(in: out, pattern: "\(num) °C") { g in
            guard let a = g.first else { return "" }
            return "\(at(a)) °F"
        }
        return out
    }

    /// Returns a short calm note saying why tonight's wake moved from the usual rhythm, or nil when it matches.
    public static func wakeSourceText(_ source: String?) -> String? {
        switch source {
        case "alarm": return "from your alarm"
        case "calendar": return "from your calendar"
        case "hand": return "set by hand"
        default: return nil
        }
    }

    /// Formats an "HH:MM" time as "10:15 PM" or "22:15" according to the clock style and locale.
    public static func hm12(_ hm: String, style: Clock = .auto, locale: Locale = .current) -> String {
        let parts = hm.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2,
              let h = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let m = Int(parts[1].trimmingCharacters(in: .whitespaces))
        else { return hm }

        let use12: Bool
        switch style {
        case .twelve: use12 = true
        case .twentyFour: use12 = false
        case .auto: use12 = localeUses12Hour(locale)
        }

        if !use12 {
            return String(format: "%02d:%02d", h, m)
        }
        let hour12 = h % 12 == 0 ? 12 : h % 12
        return "\(hour12):" + String(format: "%02d", m) + " \(h < 12 ? "AM" : "PM")"
    }

    /// Explains where a change came from in plain words, or returns nil for the app itself or unknown sources.
    public static func sourceText(_ source: String?) -> String? {
        switch source {
        case "widget": return "from the widget"
        case "tile": return "from the quick settings tile"
        case "watch": return "from the watch"
        case "notification": return "from a notification"
        case "dial": return "from the bedside dial"
        case "ha": return "from a bedside dial or Home Assistant"
        case "voice": return "by voice"
        case "keyboard": return "from the keyboard"
        case "launcher": return "from a launcher shortcut"
        case "autopilot": return "by Autopilot"
        case "studio": return "from Studio"
        case "suggestion", "guide": return "from a suggestion"
        case "schedule": return "on schedule"
        default: return nil
        }
    }

    /// Summarises rhythm evenings (0 = Monday) in plain words, such as "Every night" or "Sun–Thu nights".
    public static func nightsText(_ days: [Int]) -> String {
        if days.count == 7 { return "Every night" }
        let daySet = Set(days)
        let sorted = nightDayOrder.filter { daySet.contains($0) }
        var runs: [[Int]] = []
        for day in sorted {
            if let lastDay = runs.last?.last,
               let prevIndex = nightDayOrder.firstIndex(of: lastDay),
               let currIndex = nightDayOrder.firstIndex(of: day),
               currIndex == prevIndex + 1 {
                runs[runs.count - 1].append(day)
            } else {
                runs.append([day])
            }
        }
        let parts = runs.map { run -> String in
            if run.count > 2, let first = run.first, let last = run.last {
                return "\(nightDays[first])–\(nightDays[last])"
            }
            return run.map { nightDays[$0] }.joined(separator: " & ")
        }
        return parts.joined(separator: ", ") + " nights"
    }

    /// Turns one raw server event row into plain words for the event list.
    public static func eventText(_ event: JSONValue, fahrenheit: Bool = true, bedFromFoot: Bool = false) -> String {
        let side: String
        if let zone = event["zone"].string {
            if zone == "left" || zone == "right" {
                let lieLeft = (zone == "left") != bedFromFoot
                side = lieLeft ? "left side" : "right side"
            } else {
                side = zone
            }
        } else {
            side = ""
        }

        let min: String
        if let minutes = event["minutes"].double, let rounded = jsRoundInt(minutes) {
            min = " · \(rounded) min"
        } else {
            min = ""
        }

        let kind = event["kind"].string ?? ""
        switch kind {
        case "hot_flash": return "Hot flash\(min)"
        case "cold_flash": return "Cold flash\(min)"
        case "flash_extended": return "Flash made 5 min longer"
        case "flash_stopped": return "Flash stopped"
        case "adjust":
            if let deltaC = event["delta_c"].double {
                return "Made \(deltaC < 0 ? "cooler" : "warmer") (\(delta(deltaC, fahrenheit: fahrenheit)))"
            }
            return "Temperature changed"
        case "adjust_cleared": return "Back to the rhythm"
        case "adjust_ended": return "Change ended, back to the rhythm"
        case "rhythm_started": return isTruthy(event["reason"]) ? "Night started on schedule" : "In bed · night started"
        case "rhythm_restarted": return "Back in bed · night started again from the beginning"
        case "rhythm_changed": return "Rhythm edited"
        case "tonight_skip": return "Turned off for the night"
        case "tonight_end": return "Night ended by hand"
        case "maker_session_ended":
            return event["ok"].bool == false
                ? "Orion's sleep tracking could not be ended"
                : "Orion's sleep tracking ended with your night"
        case "lie_in_paused": return "Up while lying in · side off"
        case "lie_in_resumed": return "Back in bed · lying in carried on"
        case "back_in_bed": return "In bed again after the night ended · your side came back on"
        case "back_in_bed_ended": return "Up again · side off"
        case "tonight_resume": return "Turned back on"
        case "tonight_pause": return "Paused\(min)"
        case "tonight_start_now": return "Started by hand"
        case "tonight_delay": return "Start delayed\(min)"
        case "wake_from_alarm": return "Wake time set from the phone's alarm"
        case "tonight_timer", "timer": return "On by hand with a timer\(min)"
        case "home_changed":
            if event["home"].bool == false { return "Left home" }
            if event["home"].bool == true { return "Back home" }
            return "Home or away not known"
        case "feel":
            let feel = event["feel"]
            let wording = feel.string == "too_hot"
                ? "too warm"
                : jsString(feel).replacingOccurrences(of: "_", with: " ")
            return "Said it feels \(wording)".trimmingCharacters(in: .whitespacesAndNewlines)
        case "feedback": return "Morning check-in"
        case "autopilot":
            if event["status"].string == "applied" { return "Autopilot made a small change" }
            if event["status"].string == "suggested" { return "Autopilot suggested a change" }
            return "Autopilot checked in"
        case "notification":
            if let title = event["title"].string { return "Sent: \(title)" }
            return "Notification sent"
        case "notification_action":
            if let label = event["label"].string { return "Tapped \u{201C}\(label)\u{201D} in a notification" }
            return "Tapped a notification button"
        case "pet_suspected":
            let pet = event["pet"].string.flatMap { $0.isEmpty ? nil : $0 } ?? "a pet"
            let action = isTruthy(event["with_person"]) ? "joined someone on the" : "on the"
            return "Looked like \(pet) \(action) \(side), ignored"
        case "pet_cleared": return "Pet gone from the \(side)"
        case "start_taken_back":
            let pet = event["pet"].string ?? ""
            return "Night start taken back: it was probably \(pet.isEmpty ? "a pet" : pet)"
        case "guest_started": return "Guest on the \(side)"
        case "guest_stopped": return "Guest left the \(side)"
        case "guest_side_off": return "Guest side turned off"
        case "sides_swapped": return "Sides swapped"
        case "device_health":
            let name = event["name"].string ?? "A device"
            let status = event["status"].string == "ok" ? "working normally again" : "acting oddly"
            return "\(name): \(status)"
        case "leak_detected":
            let sensor = event["sensor"].string.flatMap { $0.isEmpty ? nil : $0 } ?? "water sensor"
            return "Leak detected (\(sensor)): bed turned off"
        case "leak_cleared": return "Leak hold cleared"
        case "account_created": return "Account created"
        case "account_deleted": return "Account deleted"
        case "console": return "Bed console command"
        case "care":
            switch event["action"].string {
            case "done": return "Care job marked done"
            case "snooze": return "Care job put off"
            case "edit": return "Care job changed"
            case "add": return "Care job added"
            case "delete": return "Care job removed"
            default: return "Care list changed"
            }
        case "hub_action":
            switch event["action"].string {
            case "light": return "Hub light changed"
            case "quiet_fan": return "Hub fan setting changed"
            case "restart": return "Hub restart requested"
            case "water_fill": return "Hub fill mode started"
            default: return "Hub maintenance"
            }
        default:
            let spaced = kind.replacingOccurrences(of: "_", with: " ")
            guard let first = spaced.first else { return "" }
            return "\(first.uppercased())\(spaced.dropFirst())"
        }
    }

    /// Returns a faint note when any rhythm phase sits past Autopilot's floor or ceiling, in the person's units.
    public static func limitPhaseNote(
        _ phases: [PhaseView]?,
        boundC: Double,
        direction: LimitDirection,
        fahrenheit: Bool
    ) -> String? {
        guard let phases, !phases.isEmpty else { return nil }
        let displayDegree: (Double) -> Double = { shownTemp($0, fahrenheit: fahrenheit) }
        let limit = displayDegree(boundC)
        let past = phases.compactMap { phase -> (name: String, tempC: Double)? in
            guard let tempC = phase.tempC else { return nil }
            let d = displayDegree(tempC)
            let crosses = direction == .above ? d > limit : d < limit
            guard crosses else { return nil }
            return (phase.name ?? "", tempC)
        }
        guard let first = past.first else { return nil }
        let peak = past.dropFirst().reduce(first) { best, phase in
            let isMoreExtreme = direction == .above ? phase.tempC > best.tempC : phase.tempC < best.tempC
            return isMoreExtreme ? phase : best
        }
        return "Your rhythm goes \(direction.rawValue) this (\(peak.name) \(temp(peak.tempC, fahrenheit: fahrenheit))). Autopilot won't go past it; your own rhythm still can."
    }

    // MARK: Private helpers

    private static func jsRoundInt(_ value: Double) -> Int? {
        guard value.isFinite else { return nil }
        let rounded = (value + 0.5).rounded(.down)
        guard abs(rounded) < Double(Int.max / 2) else { return nil }
        return Int(rounded)
    }

    private static func isTruthy(_ value: JSONValue) -> Bool {
        switch value {
        case .null: return false
        case .bool(let b): return b
        case .number(let n): return n != 0 && !n.isNaN
        case .string(let s): return !s.isEmpty
        case .array, .object: return true
        }
    }

    private static func jsString(_ value: JSONValue) -> String {
        switch value {
        case .null: return ""
        case .bool(let b): return b ? "true" : "false"
        case .number(let n):
            if n.isFinite, n == n.rounded(), abs(n) < 9_007_199_254_740_992 {
                return String(Int64(n))
            }
            return String(n)
        case .string(let s): return s
        case .array(let a): return a.map { jsString($0) }.joined(separator: ",")
        case .object: return "[object Object]"
        }
    }

    private static func localeUses12Hour(_ locale: Locale) -> Bool {
        guard let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) else {
            return false
        }
        var inQuotes = false
        for ch in format {
            if ch == "'" {
                inQuotes.toggle()
            } else if !inQuotes, ch == "a" || ch == "h" || ch == "K" {
                return true
            }
        }
        return false
    }

    private static func replaceMatches(
        in text: String,
        pattern: String,
        transform: ([String]) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        if matches.isEmpty { return text }
        var result = ""
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                result += nsText.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            }
            var groups: [String] = []
            for idx in 1..<match.numberOfRanges {
                let range = match.range(at: idx)
                groups.append(range.location != NSNotFound ? nsText.substring(with: range) : "")
            }
            result += transform(groups)
            cursor = match.range.location + match.range.length
        }
        if cursor < nsText.length {
            result += nsText.substring(from: cursor)
        }
        return result
    }
}
