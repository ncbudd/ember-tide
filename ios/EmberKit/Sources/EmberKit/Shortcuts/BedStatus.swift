import Foundation

/// One side of the bed as a widget, the Lock Screen, a Control Center button or Siri says it. The words are the
/// Tonight screen's (`TonightState` in the app says the same of the same snapshot), the short ones the Android
/// widget's; temperatures and times follow the units and clock of whoever is looking.
public struct BedStatus: Codable, Hashable, Sendable {
    /// A hot or cold flash that is running (not the easing back after it).
    public struct Flash: Codable, Hashable, Sendable {
        public var hot: Bool
        /// When it ends, on the server's clock.
        public var end: Double
        /// Seconds left when the server answered: what a countdown on this phone starts from.
        public var left: Double
        /// "+5 min" from the person's own flash settings; "More time" when the server does not say how long.
        public var more: String
        /// "Then back to Fall asleep"
        public var then: String

        public init(hot: Bool, end: Double, left: Double, more: String, then: String) {
            self.hot = hot
            self.end = end
            self.left = left
            self.more = more
            self.then = then
        }

        public var title: String { hot ? "Hot flash" : "Cold flash" }
        public var symbol: String { hot ? "snowflake" : "sun.max" }
    }

    public var personId: String
    public var name: String
    public var zone: String?
    /// The colour the person picked for themselves; empty when they have not.
    public var color: String
    /// "68°", or "–" for a side that is off.
    public var temp: String
    public var on: Bool
    /// "Fall asleep · cooling"
    public var state: String
    /// One or two words for the smallest places: "Cooling", "Off", "Paused", "Hot flash".
    public var short: String
    /// "Next: Deep at 11:09 PM · 63°"; empty when there is nothing to add.
    public var next: String
    public var flash: Flash?
    /// What the power button does to this side as it is now: "off_now", "off" or "on" (`BedAction`), never a toggle.
    /// nil when there is nothing for it to do.
    public var power: String?
    /// "Turn off", "Off tonight", "Back on", "Turn on for an hour"
    public var powerTitle: String?
    /// Warmer and Cooler change something: the side is on.
    public var canNudge: Bool
    /// Nothing can be pressed from outside the app: lent to a guest, off for a leak, or split off.
    public var lookOnly: Bool
    public var leak: Bool
    /// The bed itself is not answering the server.
    public var bedSilent: Bool
    /// Kept from an earlier answer because the server could not be reached just now.
    public var stale: Bool
    /// Seconds until this side changes by itself (a flash ends, the next phase, pre-conditioning, a pause runs out).
    public var changesIn: Double?

    public var powerAction: BedAction? { power.flatMap(BedAction.init(rawValue:)) }

    /// `viewer` is whose phone this is: their units and clock are used, also for the other person's side.
    public init(snapshot snap: Snapshot, person p: PersonView, viewer: PersonView? = nil, locale: Locale = .current) {
        let n = p.night
        let mine = viewer == nil || viewer?.id == p.id
        let fahrenheit = (viewer ?? p).settings.fahrenheit
        let style = Fmt.Clock(setting: (viewer ?? p).settings.clock)
        func clock(_ ts: Double?) -> String { Fmt.clock(ts, tz: snap.tz, style: style, locale: locale) }
        func temp(_ c: Double?) -> String { Fmt.temp(c, fahrenheit: fahrenheit) }

        let hold = snap.leakHold
        let shown = hold == nil ? Fmt.shownC(p) : nil
        let special = n.guest != nil || n.state == "split_off" || hold != nil
        var running: FlashState?
        if !special, let fl = n.flash, let end = fl.end, snap.now < end { running = fl }
        let byHand = n.override?.manual == true && n.targetC != nil

        var verb = "", doing = "On"
        if let tc = n.targetC, let m = p.bed?.measuredC {
            if tc < m - 0.4 { verb = " · cooling"; doing = "Cooling" }
            else if tc > m + 0.4 { verb = " · warming"; doing = "Warming" }
            else { doing = "Holding" }
        }

        personId = p.id
        name = p.name
        zone = p.zone
        color = p.settings.color ?? ""
        on = shown != nil
        self.temp = shown == nil ? "–" : temp(shown)
        leak = hold != nil
        bedSilent = snap.system?.online == false
        stale = false
        lookOnly = special
        canNudge = !special && n.targetC != nil

        // the flash, with what comes after it
        var card: Flash?
        if let fl = running, let end = fl.end {
            let hot = fl.kind != "cold"
            let minutes = (hot ? p.settings.hotFlash : p.settings.coldFlash)?.extendMin
            var more = "More time"
            if let m = minutes, m > 0 { more = "+\(m == m.rounded() ? Fmt.fixed(m, 0) : Fmt.fixed(m, 1)) min" }
            let then: String
            if n.state == "rhythm", let phase = n.phaseName, !phase.isEmpty { then = "Then back to \(phase)" }
            else if let back = n.baseC ?? n.override?.tempC { then = "Then back to \(temp(back))" }
            else { then = "Then off" }
            card = Flash(hot: hot, end: end, left: max(0, end - snap.now), more: more, then: then)
        }
        flash = card

        // the line that says what the side is doing
        let st = n.state ?? ""
        if hold != nil {
            state = "Possible leak: both sides turned off"
            short = "Leak"
        } else if n.guest != nil {
            state = Fmt.stateText["guest"] ?? "Lent to a guest"
            short = "Guest"
        } else if let card {
            state = card.title
            short = card.title
        } else {
            if byHand {
                state = n.override?.back == true ? "Back in bed\(verb)" : "On by hand\(verb)"
            } else if let phase = n.phaseName, !phase.isEmpty, st == "rhythm" {
                state = "\(phase)\(verb)"
            } else if st == "waiting", p.presence?.startsInS != nil {
                state = "Settling in"
            } else if st == "paused", let until = n.pauseUntil {
                state = "Paused until \(clock(until))"
            } else if st == "away", n.away != nil {
                state = mine ? "You're away" : "\(p.name) is away"
            } else {
                state = Fmt.stateText[st] ?? (st.isEmpty ? "Off" : st)
            }
            short = shown != nil ? doing : (st == "paused" ? "Paused" : "Off")
        }

        // the line under it
        let skipOver = n.skip == true && st == "done"
        if let hold {
            let sensor = hold.sensor ?? ""
            next = sensor.isEmpty ? "Check for water, then clear it in the app" : "\(sensor) reported water at \(clock(hold.since))"
        } else if let guest = n.guest {
            next = guest.on == true ? "" : "Guest side off"
        } else if st == "split_off" {
            next = ""
        } else if let card {
            next = card.then
        } else if n.flash != nil {
            next = "Easing back after the flash"
        } else if byHand {
            next = n.override?.endTs.map { "Until \(clock($0)), then off" } ?? "Until your night starts"
        } else if let ov = n.override, ov.manual != true, let dc = ov.deltaC, n.targetC != nil {
            next = "\(Fmt.delta(dc, fahrenheit: fahrenheit)) from your rhythm · \(ov.until == "night" ? "rest of the night" : "until the next phase")"
        } else if let phase = p.phases?.first(where: { $0.id == n.phaseId }), let planned = phase.tempC, let tc = n.targetC,
                  abs(planned - tc) > 0.25 {
            next = "Easing to \(temp(planned))"
        } else if st == "paused" {
            next = "Then back to your rhythm"
        } else if st == "not_set_up" {
            next = "It stays as it is until someone sets it up or uses it"
        } else if n.skipNext == true && n.away == nil {
            next = mine ? "Your side stays off tonight" : "Their side stays off tonight"
        } else if (n.skip == true && !skipOver) || n.away != nil {
            next = mine ? "Your side stays off" : "Their side stays off"
        } else if st == "day", let sched = p.schedule, let precool = sched.precool, snap.now < precool {
            next = "Starts pre-conditioning at \(clock(precool)) · bedtime \(clock(sched.bedtime))"
        } else if p.next?.whenSettled == true && st == "rhythm" {
            next = mine ? "In bed · waiting until you settle to sleep" : "In bed · waiting until \(p.name) settles to sleep"
        } else if let coming = p.next, let at = coming.at, at > snap.now {
            next = coming.tempC.map { "Next: \(coming.name ?? "") at \(clock(at)) · \(temp($0))" } ?? "Turns off at \(clock(at))"
        } else {
            next = ""
        }

        // the power button: what it does is decided here, from what the side is doing, and sent as exactly that
        if special || card != nil {
            power = nil
            powerTitle = nil
        } else if byHand {
            power = BedAction.offNow.rawValue
            powerTitle = "Turn off"
        } else if st == "skipped" || st == "paused" {
            power = BedAction.on.rawValue
            powerTitle = "Back on"
        } else if n.targetC != nil {
            power = BedAction.off.rawValue
            powerTitle = "Off tonight"
        } else if p.phases?.first?.tempC != nil {
            power = BedAction.on.rawValue
            powerTitle = "Turn on for an hour"
        } else {
            power = nil
            powerTitle = nil
        }

        var waits: [Double] = []
        if let card { waits.append(card.left + 5) }
        for ts in [p.next?.at, n.pauseUntil, n.override?.endTs, shown == nil ? p.schedule?.precool : nil] {
            if let ts, ts > snap.now { waits.append(ts - snap.now + 10) }
        }
        changesIn = waits.min()
    }

    /// The same reading, marked as not fresh: the server could not be reached just now.
    public func notUpdated() -> BedStatus {
        var copy = self
        copy.stale = true
        if !copy.state.hasSuffix(" · not updated") { copy.state += " · not updated" }
        return copy
    }

    /// What is on show, without what changes every second: when this differs, a widget is worth drawing again.
    public var face: String {
        [personId, name, color, temp, state, short, next, flash.map { "\($0.title) \(Int($0.end)) \($0.more)" } ?? "",
         power ?? "", canNudge ? "nudge" : "", stale ? "stale" : ""].joined(separator: "|")
    }

    /// One or two spoken sentences for "How is my bed?": the same words as on the screen, with the dots read as commas.
    public func spoken(mine: Bool = true) -> String {
        func plain(_ text: String) -> String { text.replacingOccurrences(of: " · ", with: ", ") }
        var parts: [String] = []
        if bedSilent { parts.append("The bed isn't answering right now") }
        if leak {
            parts.append(state)
            parts.append(plain(next))
            if !next.hasPrefix("Check") { parts.append("Check for water, then clear it in the app") }
            return parts.map { $0 + "." }.joined(separator: " ")
        }
        var main = "\(mine ? "Your side" : "\(name)'s side"): \(plain(state))"
        if let running = flash { main += ", \(Fmt.mins(running.left)) left" }
        if on { main += ", \(temp)" }
        parts.append(main)
        if !next.isEmpty { parts.append(plain(next)) }
        return parts.map { $0 + "." }.joined(separator: " ")
    }

    /// A stand-in for the widget gallery and for a locked phone: no name, no temperature and no time of anybody's.
    public static let placeholder: BedStatus = {
        var s = BedStatus()
        s.name = "Your side"
        s.temp = "68°"
        s.on = true
        s.state = "Following the rhythm"
        s.short = "Holding"
        s.canNudge = true
        s.power = BedAction.off.rawValue
        s.powerTitle = "Off tonight"
        return s
    }()

    /// A person as far as the app's palette needs one, to colour this side (`Palette.person`).
    public var swatch: PersonView {
        var settings = PersonSettings()
        settings.color = color
        return PersonView(id: personId, name: name, zone: zone, settings: settings, night: NightView())
    }

    private init() {
        personId = ""
        name = ""
        zone = "left"
        color = ""
        temp = "–"
        on = false
        state = ""
        short = ""
        next = ""
        flash = nil
        power = nil
        powerTitle = nil
        canNudge = false
        lookOnly = false
        leak = false
        bedSilent = false
        stale = false
        changesIn = nil
    }
}

public extension BedAction {
    /// The action's name on a button and in Shortcuts: the Tonight screen's own words.
    var title: String {
        switch self {
        case .hot: return "Hot flash"
        case .cold: return "Cold flash"
        case .extend: return "More time"
        case .stop: return "Stop the flash"
        case .warmer: return "Warmer"
        case .cooler: return "Cooler"
        case .off: return "Off tonight"
        case .offNow: return "Turn off"
        case .on: return "Turn on"
        case .pause: return "Pause for an hour"
        }
    }

    /// Its symbol (SF Symbols): the Tonight screen's where it has one.
    var symbol: String {
        switch self {
        case .hot: return "snowflake"
        case .cold: return "sun.max"
        case .extend: return "plus"
        case .stop: return "stop.fill"
        case .warmer: return "plus"
        case .cooler: return "minus"
        case .off: return "moon.zzz"
        case .offNow, .on: return "power"
        case .pause: return "pause"
        }
    }
}
