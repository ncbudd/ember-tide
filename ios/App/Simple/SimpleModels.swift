import SwiftUI
import EmberKit

// Models, palettes, and state helpers used only by the Simple app and the black night screen.

// MARK: Palettes for the black night screen (theme.css .amoled and .night)

extension Palette {
    /// True black for OLED, softer text so nothing glows in the dark.
    static let amoled = Palette(
        bg: Color(hex: 0x000000), surf: Color(hex: 0x0b0b0c), raise: Color(hex: 0x141416), edge: Color(hex: 0x1c1c1f),
        text: Color(hex: 0xe6ded2), mute: Color(hex: 0x8e8790), faint: Color(hex: 0x8d8590),
        cool: Color(hex: 0x5fb8b0), warm: Color(hex: 0xee8a55), acc: Color(hex: 0x5fb8b0),
        good: Color(hex: 0x8fbf9a), warn: Color(hex: 0xe0b45c), bad: Color(hex: 0xd9705f),
        line: Color(hex: 0xe6ded2, opacity: 0.07), line2: Color(hex: 0xe6ded2, opacity: 0.14), isLight: false)

    /// Optional deep-red tint on the black night screen.
    static let amoledRed = Palette(
        bg: Color(hex: 0x000000), surf: Color(hex: 0x0f0806), raise: Color(hex: 0x170c09), edge: Color(hex: 0x22110d),
        text: Color(hex: 0xb9584c), mute: Color(hex: 0xa65548), faint: Color(hex: 0x8f473d),
        cool: Color(hex: 0xc4685b), warm: Color(hex: 0xa5544a), acc: Color(hex: 0xc4685b),
        good: Color(hex: 0x8a4a3f), warn: Color(hex: 0xe0b45c), bad: Color(hex: 0xd9705f),
        line: Color(hex: 0xb9584c, opacity: 0.12), line2: Color(hex: 0xb9584c, opacity: 0.24), isLight: false)

    /// One person-colour swatch by server key ("teal", "orange", …), matching Theme.swift.
    func swatch(_ key: String) -> Color {
        let darkMap: [String: UInt32] = [
            "teal": 0x5fb8b0, "orange": 0xee8a55, "blue": 0x79aee8, "violet": 0xae9af0,
            "rose": 0xec8fae, "green": 0x93c47e, "gold": 0xe0b45c,
        ]
        let lightMap: [String: UInt32] = [
            "teal": 0x176963, "orange": 0x9c4517, "blue": 0x1e5794, "violet": 0x5a4398,
            "rose": 0x9a2c52, "green": 0x386629, "gold": 0x76540c,
        ]
        return Color(hex: (isLight ? lightMap : darkMap)[key] ?? (isLight ? 0x176963 : 0x5fb8b0))
    }
}

// MARK: Server answer types for Simple

/// One item from `GET /api/people/{id}/nights?count=2`, for the Simple morning check-in.
struct SimpleNightItem: Decodable, Hashable, Sendable {
    var date: String?
    var inProgress: Bool?
    var hasData: Bool?
    var feedback: Feedback?

    struct Feedback: Decodable, Hashable, Sendable {
        var temp: String?
    }
}

/// `GET /api/bed-orientation`: whether the bed labels its sides from the foot instead of as you lie.
struct BedOrientationAnswer: Decodable, Hashable, Sendable {
    var fromFoot: Bool?
}

/// One rhythm from `GET /api/people/{id}/rhythms`, kept as raw `JSONValue` so `PUT /api/people/{id}/rhythms/{rid}`
/// never drops fields the Simple schedule screen does not edit.
struct SimpleRhythm: Identifiable, Hashable, Sendable {
    var raw: JSONValue

    var id: String { raw["id"].string ?? "" }
    var name: String { raw["name"].string ?? "" }
    var days: [Int] { (raw["days"].array ?? []).compactMap(\.int) }
    var nights: String? { raw["nights"].string }

    var bedtime: String { raw["schedule"]["bedtime"].string ?? "22:15" }
    var wake: String { raw["schedule"]["wake"].string ?? "06:30" }
    var windowStart: String { raw["schedule"]["window_start"].string ?? "21:00" }
    var windowEnd: String { raw["schedule"]["window_end"].string ?? "01:30" }

    var coolestC: Double? {
        (raw["phases"].array ?? []).compactMap { $0["temp_c"].double }.min()
    }

    /// Bedtime moved: keep "earliest start" an hour before it and "keep pre-conditioning until" a couple of hours
    /// after, matching `withBedtime` in `web/src/screens/SimpleApp.tsx`.
    func withBedtime(_ bed: String) -> SimpleRhythm {
        var copy = self
        copy.setSchedule("bedtime", .string(bed))
        let b = Self.eve(bed)
        if Self.eve(copy.windowStart) > b - 60 {
            copy.setSchedule("window_start", .string(Self.fromEve(max(0, b - 60))))
        }
        if Self.eve(copy.windowEnd) < b + 120 {
            copy.setSchedule("window_end", .string(Self.fromEve(min(Self.eve(copy.wake) - 60, b + 195))))
        }
        return copy
    }

    func withWake(_ newWake: String) -> SimpleRhythm {
        var copy = self
        copy.setSchedule("wake", .string(newWake))
        return copy
    }

    /// Shift every phase's temperature by `deltaC`, held to the connected bed's range.
    func shiftedTemps(by deltaC: Double, limits: ClosedRange<Double>) -> SimpleRhythm {
        var copy = self
        guard var root = copy.raw.object, let phases = root["phases"]?.array else { return copy }
        let updated: [JSONValue] = phases.map { item in
            guard var phase = item.object, let temp = phase["temp_c"]?.double else { return item }
            phase["temp_c"] = .number(BedCommand.hold(temp + deltaC, to: limits))
            return .object(phase)
        }
        root["phases"] = .array(updated)
        copy.raw = .object(root)
        return copy
    }

    private mutating func setSchedule(_ key: String, _ value: JSONValue) {
        guard var root = raw.object else { return }
        var sched = root["schedule"]?.object ?? [:]
        sched[key] = value
        root["schedule"] = .object(sched)
        raw = .object(root)
    }

    /// Minutes after noon (e.g. "22:15" -> 615, "01:30" -> 810).
    static func eve(_ hm: String) -> Int {
        let parts = hm.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return 0 }
        let h = parts[0], m = parts[1]
        return ((h < 12 ? h + 24 : h) - 12) * 60 + m
    }

    /// Back from minutes after noon to "HH:MM".
    static func fromEve(_ x: Int) -> String {
        let t = ((x % 1440) + 1440 + 720) % 1440
        return String(format: "%02d:%02d", t / 60, t % 60)
    }
}

// MARK: Friendly status wording for Simple Home (`describe` in SimpleApp.tsx)

struct SimpleDescription: Equatable {
    let tempC: Double?
    let word: String?          // "Off" or "Away" when tempC is nil
    let line: String
    let on: Bool
    let flashKind: String?     // "hot" | "cold" while a flash is active

    static func describe(_ person: PersonView, snap: Snapshot) -> SimpleDescription {
        let n = person.night
        let fahrenheit = person.settings.fahrenheit
        let clockStyle = Fmt.Clock(setting: person.settings.clock)
        let clock: (Double?) -> String = { Fmt.clock($0, tz: snap.tz, style: clockStyle) }

        if let f = n.flash, let end = f.end, snap.now < end {
            let doing = f.kind == "hot" ? "Cooling you off" : "Warming you up"
            return SimpleDescription(
                tempC: f.targetC,
                word: nil,
                line: "\(doing) · \(Fmt.mmss(end - snap.now)) left",
                on: true,
                flashKind: f.kind
            )
        }

        if let t = n.targetC {
            let m = person.bed?.measuredC
            var line = "Holding your temperature"
            if n.override?.manual == true {
                line = n.override?.endTs.map { "On until \(clock($0))" } ?? "On until bedtime"
            } else if n.state == "waiting" {
                if let m, t < m - 0.4 { line = "Cooling down for bed" }
                else if let m, t > m + 0.4 { line = "Warming up for bed" }
                else { line = "Ready for bed" }
            } else if n.state == "out_of_bed_hold" {
                line = "Keeping your side ready while you're up"
            } else if n.phaseId == "wake" {
                line = "Warming up gently for the morning"
            } else if let m, t < m - 0.4 {
                line = "Cooling to \(Fmt.temp(t, fahrenheit: fahrenheit))"
            } else if let m, t > m + 0.4 {
                line = "Warming to \(Fmt.temp(t, fahrenheit: fahrenheit))"
            }
            if let f = n.flash, let end = f.end, snap.now >= end {
                line = "Easing back to your temperature"
            }
            if let ov = n.override, ov.manual != true, let dc = ov.deltaC, dc != 0 {
                line += " · \(dc < 0 ? "cooler" : "warmer") than usual"
            }
            return SimpleDescription(tempC: t, word: nil, line: line, on: true, flashKind: nil)
        }

        let starts = person.schedule.map { "Starts at \(clock($0.precool))" } ?? "No schedule yet"
        switch n.state {
        case "skipped":
            return SimpleDescription(tempC: nil, word: "Off", line: "Off for tonight", on: false, flashKind: nil)
        case "paused":
            let line = n.pauseUntil.map { "Paused until \(clock($0))" } ?? "Paused"
            return SimpleDescription(tempC: nil, word: "Off", line: line, on: false, flashKind: nil)
        case "away":
            let line = n.away != nil ? "See you when you're back" : "It will wait until you're home"
            return SimpleDescription(tempC: nil, word: "Away", line: line, on: false, flashKind: nil)
        case "done":
            let line = n.skipNext == true ? "Off for tonight too" : "All done · see you tonight"
            return SimpleDescription(tempC: nil, word: "Off", line: line, on: false, flashKind: nil)
        case "out_of_bed":
            return SimpleDescription(tempC: nil, word: "Off", line: "Off while you're out of bed", on: false, flashKind: nil)
        case "missed":
            return SimpleDescription(tempC: nil, word: "Off", line: "It starts when you get into bed", on: false, flashKind: nil)
        case "not_set_up":
            return SimpleDescription(tempC: nil, word: "Off", line: "Not set up yet", on: false, flashKind: nil)
        case "no_rhythm":
            return SimpleDescription(tempC: nil, word: "Off", line: "No schedule yet", on: false, flashKind: nil)
        default:
            return SimpleDescription(tempC: nil, word: "Off", line: starts, on: false, flashKind: nil)
        }
    }
}

// MARK: Sticky state for entering/leaving the black night screen from Tonight

/// Tracks whether the black night screen (`SimpleNightView`) is showing in place of `TonightView`.
/// Matches the sticky rules in `web/src/screens/Tonight.tsx`: once opened (by default or because you got in bed)
/// it stays until you leave it, so turning your side off or a flash ending never changes the screen under you.
struct SimpleNightGate: Equatable {
    private var chosen: Bool?
    private var byDefault = false

    func isNight(me: PersonView, snap: Snapshot) -> Bool {
        me.settings.simpleAtNight == true && Fmt.isNight(me, snap)
    }

    func isShowing(me: PersonView, snap: Snapshot) -> Bool {
        if let chosen { return chosen }
        return me.settings.simpleDefault == true || isNight(me: me, snap: snap)
    }

    mutating func sync(me: PersonView, snap: Snapshot) {
        let night = isNight(me: me, snap: snap)
        let def = me.settings.simpleDefault == true
        if night && chosen == nil {
            chosen = true
        }
        if def && chosen == nil {
            byDefault = true
            chosen = true
        } else if !def && byDefault {
            byDefault = false
            if chosen == true && !night {
                chosen = nil
            }
        }
    }

    mutating func enter() {
        byDefault = false
        chosen = true
    }

    mutating func exit() {
        byDefault = false
        chosen = false
    }
}
