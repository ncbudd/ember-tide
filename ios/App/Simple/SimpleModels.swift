import SwiftUI
import EmberKit

// What only the Simple app and the night screen need: the black looks, the words for what a side is doing, the few
// things the Simple schedule changes in a rhythm, and when the night screen is up.

// MARK: The black looks of the night screen (theme.css `.amoled` and `.amoled.night`)

extension Palette {
    /// True black for OLED, softer text so nothing glows in the dark. Everything else is the dark look's.
    static let amoled = Palette(
        bg: Color(hex: 0x000000), surf: Color(hex: 0x0b0b0c), raise: Color(hex: 0x141416), edge: Color(hex: 0x1c1c1f),
        text: Color(hex: 0xe6ded2), mute: Color(hex: 0x8e8790), faint: Color(hex: 0x8d8590),
        cool: Color(hex: 0x5fb8b0), warm: Color(hex: 0xee8a55), acc: Color(hex: 0x5fb8b0),
        good: Color(hex: 0x8fbf9a), warn: Color(hex: 0xe0b45c), bad: Color(hex: 0xd9705f),
        line: Color(hex: 0xe6ded2, opacity: 0.07), line2: Color(hex: 0xe6ded2, opacity: 0.14), isLight: false)

    /// The same with a deep-red tint ("Red tint on the night screen" in Settings).
    static let amoledRed = Palette(
        bg: Color(hex: 0x000000), surf: Color(hex: 0x0f0806), raise: Color(hex: 0x170c09), edge: Color(hex: 0x22110d),
        text: Color(hex: 0xb9584c), mute: Color(hex: 0xa65548), faint: Color(hex: 0x8f473d),
        cool: Color(hex: 0xc4685b), warm: Color(hex: 0xa5544a), acc: Color(hex: 0xc4685b),
        good: Color(hex: 0x8a4a3f), warn: Color(hex: 0xe0b45c), bad: Color(hex: 0xd9705f),
        line: Color(hex: 0xb9584c, opacity: 0.12), line2: Color(hex: 0xb9584c, opacity: 0.24), isLight: false)

    /// The night screen's look for this person.
    static func night(_ settings: PersonSettings?) -> Palette { settings?.simpleRed == true ? .amoledRed : .amoled }

    /// One of the two black looks.
    var isNight: Bool { self == .amoled || self == .amoledRed }

    /// A person's colour on the night screen: with the red tint every person is the same red.
    func nightPerson(_ p: PersonView?) -> Color { self == .amoledRed ? text : person(p) }
}

// MARK: What the server answers

/// One of `GET /api/people/{id}/nights?count=2`, as far as the morning's "How did you sleep?" needs it.
struct SimpleNightItem: Decodable, Hashable, Sendable {
    var date: String?
    var inProgress: Bool?
    var hasData: Bool?
    var feedback: Feedback?

    struct Feedback: Decodable, Hashable, Sendable {
        var temp: String?
    }
}

// MARK: What a side is doing, in a few friendly words (`describe` in SimpleApp.tsx)

struct SimpleDescription: Equatable {
    /// The big number; nil shows `word` in its place.
    let tempC: Double?
    /// "Off" or "Away".
    let word: String
    let line: String
    let on: Bool
    /// "hot" or "cold" while a flash is running.
    let flashKind: String?

    private static func off(_ line: String, word: String = "Off") -> SimpleDescription {
        SimpleDescription(tempC: nil, word: word, line: line, on: false, flashKind: nil)
    }

    static func describe(_ person: PersonView, snap: Snapshot) -> SimpleDescription {
        let n = person.night
        let fahrenheit = person.settings.fahrenheit
        let style = Fmt.Clock(setting: person.settings.clock)
        func clock(_ ts: Double?) -> String { Fmt.clock(ts, tz: snap.tz, style: style) }

        if let f = n.flash, let end = f.end, snap.now < end {
            return SimpleDescription(tempC: f.targetC, word: "",
                                     line: "\(f.kind == "hot" ? "Cooling you off" : "Warming you up") · \(Fmt.mmss(end - snap.now)) left",
                                     on: true, flashKind: f.kind)
        }

        if let t = n.targetC {
            let m = person.bed?.measuredC
            let cooler = m.map { t < $0 - 0.4 } ?? false, warmer = m.map { t > $0 + 0.4 } ?? false
            var line = "Holding your temperature"
            if n.override?.manual == true {
                line = n.override?.endTs.map { "On until \(clock($0))" } ?? "On until bedtime"
            } else if n.state == "waiting" {
                line = cooler ? "Cooling down for bed" : warmer ? "Warming up for bed" : "Ready for bed"
            } else if n.state == "out_of_bed_hold" {
                line = "Keeping your side ready while you're up"
            } else if n.phaseId == "wake" {
                line = "Warming up gently for the morning"
            } else if cooler {
                line = "Cooling to \(Fmt.temp(t, fahrenheit: fahrenheit))"
            } else if warmer {
                line = "Warming to \(Fmt.temp(t, fahrenheit: fahrenheit))"
            }
            if let end = n.flash?.end, snap.now >= end { line = "Easing back to your temperature" }
            if let change = n.override, change.manual != true, let dc = change.deltaC, dc != 0 {
                line += " · \(dc < 0 ? "cooler" : "warmer") than usual"
            }
            return SimpleDescription(tempC: t, word: "", line: line, on: true, flashKind: nil)
        }

        switch n.state {
        case "skipped": return off("Off for tonight")
        case "paused": return off(n.pauseUntil.map { "Paused until \(clock($0))" } ?? "Paused")
        case "away": return off(n.away != nil ? "See you when you're back" : "It will wait until you're home", word: "Away")
        case "done": return off(n.skipNext == true ? "Off for tonight too" : "All done · see you tonight")
        case "out_of_bed": return off("Off while you're out of bed")
        case "missed": return off("It starts when you get into bed")
        case "not_set_up": return off("Not set up yet")
        case "no_rhythm": return off("No schedule yet")
        default: return off(person.schedule.map { "Starts at \(clock($0.precool))" } ?? "No schedule yet")
        }
    }
}

// MARK: What the Simple schedule changes in a rhythm

extension Rhythm {
    /// Minutes after noon ("22:15" is 615, "01:30" is 810): an evening and the small hours after it in one line.
    private static func eve(_ hm: String) -> Int {
        let parts = hm.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return 0 }
        return ((parts[0] < 12 ? parts[0] + 24 : parts[0]) - 12) * 60 + parts[1]
    }

    private static func fromEve(_ minutes: Int) -> String {
        let t = ((minutes % 1440) + 1440 + 720) % 1440
        return String(format: "%02d:%02d", t / 60, t % 60)
    }

    /// Bedtime moved: "earliest start" stays at least an hour before it, and "keep pre-conditioning until" a couple of
    /// hours after (`withBedtime` in SimpleApp.tsx).
    mutating func moveBedtime(to bed: String) {
        var s = schedule
        s.bedtime = bed
        let b = Self.eve(bed)
        if Self.eve(s.windowStart) > b - 60 { s.windowStart = Self.fromEve(max(0, b - 60)) }
        if Self.eve(s.windowEnd) < b + 120 { s.windowEnd = Self.fromEve(min(Self.eve(s.wake) - 60, b + 195)) }
        schedule = s
    }

    /// The whole night a step cooler or warmer, each phase held to what the bed can do.
    mutating func shiftTemperatures(by deltaC: Double, limits: ClosedRange<Double>) {
        phases = phases.map { phase in
            var p = phase
            p.tempC = BedCommand.hold(p.tempC + deltaC, to: limits)
            return p
        }
    }

    var coolestC: Double? { phases.map(\.tempC).min() }
}

// MARK: When the night screen is up (the "simple" state of Tonight.tsx)

/// The night screen is sticky: once it opens (by the setting, or because you got into bed) it stays until you leave
/// it, so turning your side off or a flash ending never changes the screen under you.
struct NightScreenGate: Equatable {
    /// Opened (true) or left (false) here; nil while neither has happened.
    private var open: Bool?
    /// "Night screen by default" opened it; nil until the setting has been looked at once.
    private var byDefault: Bool?

    /// `byDefault`: "Night screen by default" is on. `night`: "once I'm in bed" is on and they are in bed for the night.
    func shows(byDefault setting: Bool, night: Bool) -> Bool { open ?? (setting || night) }

    /// The setting or the night changed (or this is the first look at them).
    mutating func follow(byDefault setting: Bool, night: Bool) {
        if byDefault == nil { byDefault = setting }
        if open == nil && (setting || night) {
            if setting { byDefault = true }
            open = true
        } else if !setting && byDefault == true {
            // turning the setting off only closes a night screen the setting opened, never one opened by hand, and
            // not while it is night
            byDefault = false
            if open == true && !night { open = nil }
        }
    }

    mutating func enter() {
        byDefault = false
        open = true
    }

    mutating func leave() {
        byDefault = false
        open = false
    }
}
