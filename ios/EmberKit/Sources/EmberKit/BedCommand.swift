import Foundation

/// What Siri, a widget, a Control Center button, the watch or a link asks of the bed.
///
/// Every one of these means exactly what it says, however often it is sent: `off` (off tonight) and `offNow`
/// (turn off) never turn a side on, and `on` never turns one off. There is no toggle here on purpose: a shortcut
/// that runs twice, a button tapped again while the first tap is still on its way, or an automation that repeats
/// itself must leave the bed as the person asked.
public enum BedAction: String, Sendable, CaseIterable, Hashable {
    case hot, cold, extend, stop, warmer, cooler
    /// Off tonight: the coming (or running) night is skipped.
    case off
    /// Turn off: ends what is on right now. On a side that is off anyway it changes nothing.
    case offNow = "off_now"
    case on, pause
}

/// The temperature a side that is off was last asked to go to. Its taps send a temperature, not a step, and the screen
/// still shows the old one until the server has answered: a second quick tap steps on from here, so that both count.
/// It holds only as long as the newest tap is on its way, however that one ends: a tap that was refused or got no
/// answer leaves nothing behind.
public struct AskedTemp: Sendable, Equatable {
    public private(set) var c: Double?
    private var tap = 0

    public init() {}

    /// A tap asks for this; give what it returns to `ended` once the server has answered, or has not.
    public mutating func ask(_ c: Double) -> Int {
        self.c = c
        tap += 1
        return tap
    }
    public mutating func ended(_ tap: Int) { if tap == self.tap { c = nil } }
}

/// One request to the server and the short line to show or say for it. `path` nil = only the line, nothing is sent.
public struct BedCommand: Sendable, Equatable {
    /// How the line is worded once the server has answered (from what the side is really doing then).
    enum Afterwards: Sendable, Equatable { case asSaid, turnedOff, backOn }

    public var path: String?
    public var body: JSONValue
    /// The line when nothing is known yet (or nothing was sent).
    public var say: String
    var afterwards: Afterwards

    init(_ path: String?, _ body: JSONValue = [:], say: String, afterwards: Afterwards = .asSaid) {
        self.path = path
        self.body = body
        self.say = say
        self.afterwards = afterwards
    }

    /// The line for a command that has been carried out, given this person's side as the server now reports it.
    /// "Back on" is only said of a side that is on.
    public func said(after person: PersonView?) -> String {
        guard let night = person?.night else { return say }
        switch afterwards {
        case .asSaid: return say
        case .turnedOff: return night.targetC == nil ? "Turned off" : "A flash is still running"
        case .backOn: return night.targetC != nil ? "Back on" : "Tonight is back on"
        }
    }
}

public extension Snapshot {
    /// The connected bed's own temperature range in °C (the web app's `bedRange.ts`): 10 to 45 until the server says.
    var bedLimits: ClosedRange<Double> {
        let h = household
        guard let lo = h?.minC ?? h?.userMinC, let hi = h?.maxC ?? h?.userMaxC, lo.isFinite, hi.isFinite, hi > lo else { return 10...45 }
        return lo...hi
    }
}

public extension BedCommand {
    /// A temperature held to the bed's range, rounded to 0.01 °C as the controls send it.
    static func hold(_ c: Double, to limits: ClosedRange<Double>) -> Double {
        min(limits.upperBound, max(limits.lowerBound, (c * 100 + 0.5).rounded(.down) / 100))
    }

    /// What one action does to this person's side right now: the request to send and the line to show, or nil when
    /// the action does not apply (nothing to extend, nothing to stop, already on). The same rules as the web app's
    /// `bedCommand.ts`. `source` says where it came from in the night's story: "app", "widget", "watch", "voice".
    static func make(_ action: BedAction, for p: PersonView, now: Double, source: String,
                     limits: ClosedRange<Double> = 10...45) -> BedCommand? {
        let base = "/api/people/\(p.id)"
        let n = p.night
        let step = Fmt.stepC(fahrenheit: p.settings.fahrenheit)

        if let g = n.guest {
            // a side lent to a guest: only its temperature and on/off; flashes, pause and the rest don't apply
            let path = "/api/guest/\(p.zone ?? "left")/set"
            let isOn = g.on ?? false
            switch action {
            case .warmer, .cooler:
                guard let at = g.tempC else { return nil }
                var body: [String: JSONValue] = ["temp_c": .number(hold(at + (action == .warmer ? step : -step), to: limits))]
                if !isOn { body["on"] = .bool(true) }
                return BedCommand(path, .object(body), say: action == .warmer ? "Guest side a little warmer" : "Guest side a little cooler")
            // off is off: sent again it must not turn the side on
            case .off, .offNow: return BedCommand(path, ["on": false], say: "Guest side off")
            case .on: return isOn ? nil : BedCommand(path, ["on": true], say: "Guest side on")
            default: return BedCommand(nil, say: "This side is lent to a guest: only its temperature and on or off can be changed")
            }
        }

        let skip = BedCommand("\(base)/tonight", ["action": "skip", "source": .string(source)], say: "Off for tonight")
        // a side that was on by hand; a server from before 0.1.56 left a flash running here, so say what is true
        let handOff = BedCommand("\(base)/adjust/clear?source=\(source)", say: "Turned off", afterwards: .turnedOff)
        let byHand = n.override?.manual == true

        switch action {
        case .hot, .cold:
            return BedCommand("\(base)/flash", ["kind": .string(action.rawValue), "source": .string(source)],
                              say: action == .hot ? "Hot flash" : "Cold flash")
        case .extend:
            guard let flash = n.flash, let end = flash.end, now < end else { return nil }
            let minutes = (flash.kind == "hot" ? p.settings.hotFlash : p.settings.coldFlash)?.extendMin
            let line: String
            if let minutes {
                let m = minutes == minutes.rounded() ? Fmt.fixed(minutes, 0) : Fmt.fixed(minutes, 1)
                line = minutes == 1 ? "1 more minute" : "\(m) more minutes"
            } else {
                line = "A few more minutes"
            }
            return BedCommand("\(base)/flash/extend?source=\(source)", say: line)
        case .stop:
            return n.flash == nil ? nil : BedCommand("\(base)/flash/stop?source=\(source)", say: "Flash stopped")
        case .warmer, .cooler:
            guard n.targetC != nil else { return BedCommand(nil, say: "Your side is off right now") }
            return BedCommand("\(base)/adjust",
                              ["delta_c": .number((action == .warmer ? 1 : -1) * step), "until": "next_phase", "source": .string(source)],
                              say: action == .warmer ? "A little warmer" : "A little cooler")
        case .off:
            // already off for tonight: the same request again (the server takes a repeated Off as nothing new, and it
            // still stops a flash started since). It never turns the side back on.
            return byHand ? handOff : skip
        case .offNow:
            // ends what is on: a side on by hand, or the night that is running. Sent again, or to a side that is off
            // anyway, it changes nothing: it must not cost the coming night
            if byHand { return handOff }
            return n.targetC == nil ? BedCommand(nil, say: "Your side is already off") : skip
        case .on:
            // resuming puts tonight's plan back; during the day that leaves the side off until wind-down, and saying
            // "Back on" then would be wrong
            if n.state == "skipped" || n.state == "paused" {
                return BedCommand("\(base)/tonight", ["action": "resume", "source": .string(source)], say: "Back on", afterwards: .backOn)
            }
            guard n.targetC == nil, let first = p.phases?.first?.tempC else { return nil }
            return BedCommand("\(base)/adjust", ["temp_c": .number(first), "minutes": 60, "until": "next_phase", "source": .string(source)],
                              say: "On for an hour")
        case .pause:
            return BedCommand("\(base)/tonight", ["action": "pause", "minutes": 60, "source": .string(source)], say: "Paused for an hour")
        }
    }
}
