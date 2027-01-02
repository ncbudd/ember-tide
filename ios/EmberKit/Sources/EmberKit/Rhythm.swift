import Foundation

/// One rhythm of one person: its phases and when they run. It keeps everything the server sent, also what this app
/// does not know: saving replaces the whole rhythm there, so a field left out here would be lost.
public struct Rhythm: Hashable, Sendable, Identifiable {
    public let id: String
    public private(set) var json: JSONValue

    /// Nil when this is not a rhythm (it has no id).
    public init?(_ json: JSONValue) {
        guard let id = json["id"].string else { return nil }
        self.id = id
        self.json = json
    }

    public var name: String { json["name"].string ?? id }
    /// The evenings its nights start on, 0 = Monday.
    public var days: [Int] { (json["days"].array ?? []).compactMap(\.int) }
    /// "work" or "off": it follows the person's work days; "" (or nothing): exactly `days`.
    public var nights: String? { json["nights"].string }

    public var schedule: Schedule {
        get { Schedule(json: json["schedule"]) }
        set { json = json.with("schedule", newValue.json) }
    }
    public var phases: [Phase] {
        get { (json["phases"].array ?? []).map(Phase.init(json:)) }
        set { json = json.with("phases", .array(newValue.map(\.json))) }
    }

    /// When a night starts and ends, and how the bed gets ready for it. Times are "HH:MM".
    public struct Schedule: Hashable, Sendable {
        var json: JSONValue

        public var bedtime: String {
            get { json["bedtime"].string ?? "22:15" }
            set { json = json.with("bedtime", .string(newValue)) }
        }
        public var wake: String {
            get { json["wake"].string ?? "06:30" }
            set { json = json.with("wake", .string(newValue)) }
        }
        /// The earliest that getting in bed starts the night.
        public var windowStart: String {
            get { json["window_start"].string ?? "21:00" }
            set { json = json.with("window_start", .string(newValue)) }
        }
        /// An empty side is kept ready until then.
        public var windowEnd: String {
            get { json["window_end"].string ?? "01:30" }
            set { json = json.with("window_end", .string(newValue)) }
        }
        public var precoolLeadMin: Int {
            get { json["precool_lead_min"].int ?? 45 }
            set { json = json.with("precool_lead_min", .number(Double(newValue))) }
        }
        public var startOnPresence: Bool {
            get { json["start_on_presence"].bool ?? true }
            set { json = json.with("start_on_presence", .bool(newValue)) }
        }
        public var waitForSleep: Bool {
            get { json["wait_for_sleep"].bool ?? true }
            set { json = json.with("wait_for_sleep", .bool(newValue)) }
        }
    }

    public struct Phase: Hashable, Sendable, Identifiable {
        var json: JSONValue

        public var id: String { json["id"].string ?? "" }
        public var name: String { json["name"].string ?? id }
        public var tempC: Double {
            get { json["temp_c"].double ?? 21 }
            set { json = json.with("temp_c", .number(newValue)) }
        }
        /// How long the change from the phase before takes.
        public var rampMin: Int {
            get { json["ramp_min"].int ?? 10 }
            set { json = json.with("ramp_min", .number(Double(newValue))) }
        }
        public var start: Start {
            get { Start(json: json["start"]) }
            set { json = json.with("start", newValue.json) }
        }
    }

    /// When a phase starts: at a time of day, or so many minutes from bedtime, getting in bed or waking up.
    public struct Start: Hashable, Sendable {
        var json: JSONValue

        public var kind: String { json["kind"].string ?? "bedtime" }      // "bedtime" | "in_bed" | "clock" | "wake"
        public var offsetMin: Int {
            get { json["offset_min"].int ?? 0 }
            set { json = json.with("offset_min", .number(Double(newValue))) }
        }
        public var time: String {
            get { json["time"].string ?? "03:00" }
            set { json = json.with("time", .string(newValue)) }
        }
    }
}

extension JSONValue {
    /// This object with one value changed.
    func with(_ key: String, _ value: JSONValue) -> JSONValue {
        var all = object ?? [:]
        all[key] = value
        return .object(all)
    }
}

// MARK: Two copies

extension Rhythm {
    /// What the person changed (`from` → `mine`), put on a newer copy from the server. What was changed there since
    /// stays as it is there. (The Rhythm tab changes only the schedule and the phases.)
    ///
    /// `sent`: older copies of `mine` whose saves got no answer. Each of them may have arrived all the same, so a value
    /// from one of them is no change made elsewhere: the person's newest one goes on top of it, also when that is how it
    /// was in the beginning.
    static func merged(from: Rhythm, mine: Rhythm, onto newer: Rhythm, sent: [Rhythm] = []) -> Rhythm {
        func pick(_ known: [JSONValue], _ b: JSONValue, _ c: JSONValue) -> JSONValue {
            var out = c.object ?? [:]
            for (key, value) in b.object ?? [:] where value != c[key] && known.contains(where: { $0[key] == c[key] }) { out[key] = value }
            return .object(out)
        }
        let known = [from] + sent
        var out = newer
        out.schedule.json = pick(known.map(\.schedule.json), mine.schedule.json, newer.schedule.json)
        out.phases = newer.phases.map { p in
            guard let b = mine.phases.first(where: { $0.id == p.id }) else { return p }
            return Phase(json: pick(known.compactMap { r in r.phases.first { $0.id == p.id }?.json }, b.json, p.json))
        }
        return out
    }
}

// MARK: In words

extension Rhythm {
    /// "22:15" and 15 minutes later: "22:30". Goes round at midnight.
    public static func shifted(_ hm: String, by minutes: Int) -> String {
        let parts = hm.split(separator: ":").map { Int($0) }
        guard parts.count >= 2, let h = parts[0], let m = parts[1] else { return hm }
        let t = ((h * 60 + m + minutes) % 1440 + 1440) % 1440
        return String(format: "%02d:%02d", t / 60, t % 60)
    }

    /// How long before bedtime the bed can start getting ready: the usual choices, and the one that is set.
    public static func leadChoices(_ now: Int) -> [Int] { Array(Set([15, 30, 45, 60, now])).sorted() }
}

extension Rhythm.Schedule {
    /// The timing details in one line. `canFeel`: this bed can notice someone getting in.
    public func summary(canFeel: Bool = true) -> String {
        guard canFeel else { return "Ready \(precoolLeadMin) min before" }
        return "\(startOnPresence ? "Starts when you get in" : "Starts at bedtime") · ready \(precoolLeadMin) min before"
    }
}

extension Rhythm.Start {
    private func away(from what: String) -> String {
        offsetMin == 0 ? "at \(what)" : "\(abs(offsetMin)) min \(offsetMin < 0 ? "before" : "after") \(what)"
    }

    /// Under a phase's name, and between the two buttons that move it: "at 3:00 AM", "45 min before bedtime", "when you get in bed". `feels`: this bed notices
    /// someone getting in (without that, the night starts by itself).
    public func text(feels: Bool = true, clock: Fmt.Clock = .auto, locale: Locale = .current) -> String {
        switch kind {
        case "clock": return "at \(Fmt.hm12(time, style: clock, locale: locale))"
        case "bedtime": return away(from: "bedtime")
        case "in_bed":
            if offsetMin == 0 { return feels ? "when you get in bed" : "when your night starts" }
            return away(from: feels ? "getting in bed" : "your night starts")
        default: return away(from: "wake")
        }
    }
}
