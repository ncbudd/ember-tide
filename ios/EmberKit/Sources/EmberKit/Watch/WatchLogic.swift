import Foundation

/// The watch app's thinking, kept free of screens so it can be tested: what the snapshot says (one side), the words
/// for it, the power button's rule, temperature steps and limits, and the flash countdown. The same decisions, words
/// and rounding as the Wear OS app's `WatchLogic.kt`; words the phone app already has (`Fmt`, `BedAction`) are taken
/// from there.
public enum WatchLogic {
    public static let defaultMinC = 12.0
    public static let defaultMaxC = 35.0
    public static let fallbackStartC = 21.1

    /// A flash on one side. `extendMin`: what "more time" adds, from the person's settings; nil when the server
    /// didn't say.
    public struct Flash: Equatable, Sendable {
        public var kind: String
        public var endS: Double
        public var easeEndS: Double
        public var extendMin: Int?

        public init(kind: String, endS: Double, easeEndS: Double, extendMin: Int? = nil) {
            self.kind = kind
            self.endS = endS
            self.easeEndS = easeEndS
            self.extendMin = extendMin
        }
    }

    /// One side of the bed, as far as the watch needs it.
    public struct Side: Equatable, Sendable {
        public var id: String
        public var name: String
        public var zone: String
        public var color: String
        public var fahrenheit: Bool
        public var state: String
        public var phaseName: String?
        public var targetC: Double?
        public var measuredC: Double?
        public var setpointC: Double?
        public var manual: Bool
        public var manualUntilS: Double?
        public var flash: Flash?
        public var nextName: String?
        public var nextAtS: Double?
        public var nextWhenSettled: Bool
        public var firstPhaseC: Double?
        public var awayKnown: Bool
        public var deltaC: Double?
        public var bedtimeS: Double?
        public var firstPhaseName: String?
        public var firstPhaseStartS: Double?
        public var inBed: Bool?
        public var simpleRed: Bool
        public var clock24: Bool

        public init(id: String, name: String, zone: String, color: String, fahrenheit: Bool, state: String, phaseName: String?,
                    targetC: Double?, measuredC: Double?, setpointC: Double?, manual: Bool, manualUntilS: Double?, flash: Flash?,
                    nextName: String?, nextAtS: Double?, nextWhenSettled: Bool, firstPhaseC: Double?, awayKnown: Bool, deltaC: Double?,
                    bedtimeS: Double? = nil, firstPhaseName: String? = nil, firstPhaseStartS: Double? = nil, inBed: Bool? = nil,
                    simpleRed: Bool = false, clock24: Bool = false) {
            self.id = id
            self.name = name
            self.zone = zone
            self.color = color
            self.fahrenheit = fahrenheit
            self.state = state
            self.phaseName = phaseName
            self.targetC = targetC
            self.measuredC = measuredC
            self.setpointC = setpointC
            self.manual = manual
            self.manualUntilS = manualUntilS
            self.flash = flash
            self.nextName = nextName
            self.nextAtS = nextAtS
            self.nextWhenSettled = nextWhenSettled
            self.firstPhaseC = firstPhaseC
            self.awayKnown = awayKnown
            self.deltaC = deltaC
            self.bedtimeS = bedtimeS
            self.firstPhaseName = firstPhaseName
            self.firstPhaseStartS = firstPhaseStartS
            self.inBed = inBed
            self.simpleRed = simpleRed
            self.clock24 = clock24
        }
    }

    /// The signed-in person's side and (if the server sent it) the other side, with the server's clock and limits.
    public struct Snap: Equatable, Sendable {
        public var nowS: Double
        public var tz: String
        public var minC: Double
        public var maxC: Double
        public var me: Side
        public var partner: Side?

        public init(nowS: Double, tz: String, minC: Double, maxC: Double, me: Side, partner: Side?) {
            self.nowS = nowS
            self.tz = tz
            self.minC = minC
            self.maxC = maxC
            self.me = me
            self.partner = partner
        }
    }

    // MARK: Reading the snapshot

    private static func filled(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s
    }

    public static func side(_ p: PersonView) -> Side {
        let n = p.night
        let zone = p.zone ?? ""
        let first = p.phases?.first
        let color = filled(p.settings.color) ?? (zone == "left" ? "teal" : "orange")
        var flash: Flash?
        if let fl = n.flash {
            let kind = fl.kind ?? ""
            let end = fl.end ?? .nan
            flash = Flash(kind: kind, endS: end, easeEndS: fl.easeEnd ?? end, extendMin: extendMin(p.settings, kind: kind))
        }
        return Side(
            id: p.id, name: p.name, zone: zone, color: color,
            fahrenheit: p.settings.units != "C",
            state: n.state ?? "", phaseName: filled(n.phaseName),
            targetC: n.targetC, measuredC: p.bed?.measuredC, setpointC: p.bed?.setpointC,
            manual: n.override?.manual == true, manualUntilS: n.override?.endTs,
            flash: flash,
            nextName: filled(p.next?.name), nextAtS: p.next?.at, nextWhenSettled: p.next?.whenSettled == true,
            firstPhaseC: first?.tempC,
            awayKnown: n.away != nil, deltaC: n.override?.deltaC,
            bedtimeS: p.schedule?.bedtime, firstPhaseName: filled(first?.name), firstPhaseStartS: first?.start,
            inBed: p.presence?.present,
            simpleRed: p.settings.simpleRed == true,
            clock24: clock24(p.settings))
    }

    /// The signed-in person's side and (if the server sent it) the other side. Never guesses what wasn't sent.
    public static func snap(_ snapshot: Snapshot, personId: String) -> Snap? {
        guard let me = snapshot.people.first(where: { $0.id == personId }) else { return nil }
        let other = snapshot.people.first { $0.id != personId }
        return Snap(nowS: snapshot.now, tz: snapshot.tz ?? "UTC",
                    minC: snapshot.household?.userMinC ?? defaultMinC, maxC: snapshot.household?.userMaxC ?? defaultMaxC,
                    me: side(me), partner: other.map(side))
    }

    // MARK: Words

    /// "81°" in whole degrees Fahrenheit, "27.2°" with one digit in Celsius.
    public static func degrees(_ c: Double, fahrenheit: Bool) -> String {
        Fmt.temp(c, fahrenheit: fahrenheit, digits: fahrenheit ? 0 : 1)
    }

    /// The person's clock setting, or (auto) 24 h with °C and 12 h with °F: the same rule as the server's texts.
    public static func clock24(_ settings: PersonSettings?) -> Bool {
        switch settings?.clock {
        case "24": return true
        case "12": return false
        default: return settings?.units == "C"
        }
    }

    /// A time of day in the server's zone (UTC when the zone is not known): "7:00 PM" or "19:00".
    public static func clock(_ tsS: Double, tz: String, h24: Bool = false) -> String {
        let zone = TimeZone(identifier: tz) == nil ? "UTC" : tz
        return Fmt.clock(tsS, tz: zone, style: h24 ? .twentyFour : .twelve, locale: Locale(identifier: "en_US"))
    }

    /// A whole number of milliseconds, cut off towards zero; 0 for what is not a number.
    static func wholeMs(_ ms: Double) -> Int64 {
        guard !ms.isNaN else { return 0 }
        if ms >= 9.0e18 { return Int64.max }
        if ms <= -9.0e18 { return Int64.min }
        return Int64(ms)
    }

    /// Time left on a flash in milliseconds, on the server's clock (`sinceFetchMs` is time passed on the watch).
    public static func flashLeftMs(_ s: Side, nowS: Double, sinceFetchMs: Int64 = 0) -> Int64 {
        guard let f = s.flash else { return 0 }
        if nowS >= f.endS { return 0 }
        return wholeMs((f.endS - nowS) * 1000) &- sinceFetchMs
    }

    /// Whole minutes left, rounded up; never 0 while a flash runs.
    public static func flashMinutes(_ leftMs: Int64) -> Int {
        max(1, Int((Double(leftMs) / 60000.0).rounded(.up)))
    }

    public static func flashing(_ s: Side, nowS: Double, sinceFetchMs: Int64 = 0) -> Bool {
        flashLeftMs(s, nowS: nowS, sinceFetchMs: sinceFetchMs) > 0
    }

    /// "Hot flash · 10 min"
    public static func flashLabel(_ kind: String, leftMs: Int64) -> String {
        "\((kind == "hot" ? BedAction.hot : BedAction.cold).title) · \(flashMinutes(leftMs)) min"
    }

    /// What one press of "more time" adds to a flash of this kind (Settings, Flashes); nil when it isn't known.
    public static func extendMin(_ settings: PersonSettings?, kind: String) -> Int? {
        guard let m = (kind == "hot" ? settings?.hotFlash : settings?.coldFlash)?.extendMin, m.isFinite, abs(m) < 1_000_000 else { return nil }
        let whole = Int(m)
        return whole > 0 ? whole : nil
    }

    public static func moreTime(_ min: Int?) -> String {
        guard let min else { return BedAction.extend.title }
        return min == 1 ? "1 more minute" : "\(min) more minutes"
    }

    public static func isOn(_ s: Side) -> Bool { s.targetC != nil }

    private static func stateWord(_ state: String) -> String { Fmt.stateText[state] ?? state }

    /// The line under the name: what the side is doing, in plain words.
    public static func stateLine(_ s: Side, nowS: Double, sinceFetchMs: Int64 = 0) -> String {
        let left = flashLeftMs(s, nowS: nowS, sinceFetchMs: sinceFetchMs)
        if left > 0, let f = s.flash { return flashLabel(f.kind, leftMs: left) }
        guard let t = s.targetC else {
            switch s.state {
            case "skipped", "paused", "done", "no_rhythm", "out_of_bed": return stateWord(s.state)
            case "away": return "Not home yet"
            case "missed": return "Waiting for you in bed"
            case "day": return "Not in bed yet"
            default: return "Off"
            }
        }
        if let f = s.flash, nowS < f.easeEndS { return "Easing back" }
        let temp = degrees(t, fahrenheit: s.fahrenheit)
        if s.manual { return "On by hand · \(temp)" }
        if s.state == "waiting" { return "Pre-conditioning" }
        if s.state == "out_of_bed_hold" { return "Ready while you're up" }
        if let phase = s.phaseName, !phase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "\(phase) · \(temp)" }
        return stateWord("rhythm")
    }

    /// `stateLine` with the clock for a timed by-hand session ("On until 7:30 AM").
    public static func stateLine(_ s: Side, _ snap: Snap, sinceFetchMs: Int64 = 0) -> String {
        if s.targetC != nil, s.manual, let until = s.manualUntilS, !flashing(s, nowS: snap.nowS, sinceFetchMs: sinceFetchMs) {
            return "On until \(clock(until, tz: snap.tz, h24: s.clock24))"
        }
        return stateLine(s, nowS: snap.nowS, sinceFetchMs: sinceFetchMs)
    }

    /// "Warm wake at 9:00 AM", or nil when nothing is coming up for this side.
    public static func nextLine(_ s: Side, _ snap: Snap) -> String? {
        if s.state == "skipped" || s.state == "done" || s.state == "paused" { return nil }
        guard let name = s.nextName, let at = s.nextAtS else { return nil }
        return s.nextWhenSettled ? "\(name) when you settle" : "\(name) at \(clock(at, tz: snap.tz, h24: s.clock24))"
    }

    /// The times line on the main page. Before bedtime: when the wind-down starts and the usual time in bed
    /// ("Wind-down 10:15 PM · In bed 11:00 PM"); waiting for a sign of sleep: "... when you settle"; otherwise the
    /// next change. Nothing when the side is off tonight, paused or done.
    public static func timesLine(_ s: Side, _ snap: Snap) -> String? {
        if s.state == "skipped" || s.state == "done" || s.state == "paused" { return nil }
        if s.nextWhenSettled { return nextLine(s, snap) }
        if let bed = s.bedtimeS, snap.nowS < bed {
            let inBed = "In bed \(clock(bed, tz: snap.tz, h24: s.clock24))"
            if let start = s.firstPhaseStartS, snap.nowS < start, start < bed {
                var name = "Wind-down"
                if let first = s.firstPhaseName, !first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = first }
                return "\(name) \(clock(start, tz: snap.tz, h24: s.clock24)) · \(inBed)"
            }
            if s.targetC == nil { return inBed }
        }
        return nextLine(s, snap)
    }

    public static func partnerLine(_ p: Side, _ snap: Snap) -> String {
        let base = stateLine(p, snap)
        guard let t = p.targetC.map({ degrees($0, fahrenheit: p.fahrenheit) }), !base.contains(t) else { return "\(p.name) · \(base)" }
        return "\(p.name) · \(base) · \(t)"
    }

    public static func bigTemp(_ s: Side, pendingSteps: Int, _ snap: Snap) -> String {
        guard let t = s.targetC else { return "Off" }
        return degrees(clampC(t + Double(pendingSteps) * stepC(s.fahrenheit), snap), fahrenheit: s.fahrenheit)
    }

    /// Idle (not running, not switched off for tonight): -/+ choose what "Turn on now" will start at; nothing is sent.
    public static func canPreset(_ s: Side) -> Bool { s.targetC == nil && s.state != "skipped" && s.state != "paused" }

    /// The temperature "Turn on now" starts at after `steps` presses of -/+ (first phase, else a mild default; within
    /// the limits).
    public static func startTemp(_ s: Side, _ snap: Snap, steps: Int) -> Double {
        clampC(turnOnTemp(s) + Double(steps) * stepC(s.fahrenheit), snap)
    }

    /// What the main page shows as the number: the running target, or (dimmed, labelled "Off") what it would run at.
    public static func shownTemp(_ s: Side, pendingSteps: Int, presetSteps: Int, _ snap: Snap) -> String {
        if s.targetC != nil { return bigTemp(s, pendingSteps: pendingSteps, snap) }
        return degrees(startTemp(s, snap, steps: canPreset(s) ? presetSteps : 0), fahrenheit: s.fahrenheit)
    }

    // MARK: Temperature

    /// One step on the controls: 1 °F or 0.5 °C, in °C.
    public static func stepC(_ fahrenheit: Bool) -> Double { Fmt.stepC(fahrenheit: fahrenheit) }

    public static func clampC(_ c: Double, _ snap: Snap) -> Double { min(snap.maxC, max(snap.minC, c)) }

    /// Can another step this way go? (A side that is off is handled by `canPresetStep`.)
    public static func canStep(_ s: Side, _ snap: Snap, pendingSteps: Int, dir: Int) -> Bool {
        guard let t = s.targetC else { return false }
        let next = t + Double(pendingSteps + dir) * stepC(s.fahrenheit)
        return next >= snap.minC - 0.01 && next <= snap.maxC + 0.01
    }

    public static func canPresetStep(_ s: Side, _ snap: Snap, presetSteps: Int, dir: Int) -> Bool {
        if !canPreset(s) { return false }
        let next = turnOnTemp(s) + Double(presetSteps + dir) * stepC(s.fahrenheit)
        return next >= snap.minC - 0.01 && next <= snap.maxC + 0.01
    }

    /// What to send for some steps (positive = warmer): the same "adjust" the phone and the widgets use.
    public enum Adjust: Equatable, Sendable {
        case delta(Double)
        case setTo(Double)
    }

    public static func adjustPlan(_ s: Side, _ snap: Snap, steps: Int) -> Adjust? {
        if steps == 0 { return nil }
        let step = Double(steps) * stepC(s.fahrenheit)
        if let t = s.targetC {
            let d = clampC(t + step, snap) - t
            return abs(d) < 0.01 ? nil : .delta(round2(d))
        }
        // paused / off tonight: the server resumes the night, then applies the change to the plan
        if s.state == "skipped" || s.state == "paused" { return .delta(round2(step)) }
        // idle: turn it on by hand around the bed's current setting (or the first phase's temperature)
        let base = s.setpointC ?? s.firstPhaseC ?? fallbackStartC
        return .setTo(round2(clampC(base + step, snap)))
    }

    /// The request body for an adjustment, written out exactly as the Wear OS app writes it.
    public static func adjustBody(_ a: Adjust) -> String {
        switch a {
        case .delta(let d): return "{\"delta_c\":\(d),\"until\":\"next_phase\",\"source\":\"watch\"}"
        case .setTo(let t): return "{\"temp_c\":\(t),\"until\":\"next_phase\",\"source\":\"watch\"}"
        }
    }

    /// To 0.01, a half going up.
    public static func round2(_ v: Double) -> Double { (v * 100 + 0.5).rounded(.down) / 100 }

    // MARK: The power button (same rules as the tile)

    public enum Power: Equatable, Sendable { case turnOffManual, offTonight, resume, turnOnNow }

    /// by hand -> off; running -> off tonight; off tonight / paused -> resume (then on by hand if still idle); else on now.
    public static func powerAction(_ s: Side) -> Power {
        if s.manual { return .turnOffManual }
        if s.targetC != nil && s.state != "skipped" && s.state != "paused" { return .offTonight }
        if s.state == "skipped" || s.state == "paused" { return .resume }
        return .turnOnNow
    }

    public static func powerLabel(_ s: Side) -> String {
        switch powerAction(s) {
        case .turnOffManual: return BedAction.offNow.title
        case .offTonight: return BedAction.off.title
        case .resume: return "Resume"
        case .turnOnNow: return "Turn on now"
        }
    }

    public static func powerDoneText(_ p: Power) -> String {
        switch p {
        case .turnOffManual: return "Turned off"
        case .offTonight: return "Off for tonight"
        case .resume: return "Back on"
        case .turnOnNow: return "On"
        }
    }

    /// The temperature "turn on now" starts at before any -/+: the first phase, else a mild default.
    public static func turnOnTemp(_ s: Side) -> Double { s.firstPhaseC ?? fallbackStartC }

    // MARK: The first page's two layouts

    public enum Layout: Equatable, Sendable { case inBed, full }

    /// How long "not in bed" must hold before the full layout comes back (a bit under one 30 s refresh), so a blip
    /// never flickers.
    public static let outHoldMs: Int64 = 25_000

    /// Which layout page 1 shows. In bed (the server's presence is true) switches at once; leaving bed only switches
    /// back after `absentMs` (time since the signal first said "not in bed") reaches the hold. Unknown presence counts
    /// as not in bed.
    public static func layoutFor(previous: Layout, inBed: Bool, absentMs: Int64) -> Layout {
        if inBed { return .inBed }
        if previous == .inBed && absentMs < outHoldMs { return .inBed }
        return .full
    }

    /// The on/off button's words in the in-bed layout: just "On" / "Off" (or "Resume" after being switched off for
    /// tonight).
    public static func bedPowerLabel(_ s: Side) -> String {
        switch powerAction(s) {
        case .turnOffManual, .offTonight: return "Off"
        case .resume: return "Resume"
        case .turnOnNow: return "On"
        }
    }

    /// Switching off (either kind) asks for a second tap in the in-bed layout.
    public static func needsOffConfirm(_ s: Side) -> Bool {
        let p = powerAction(s)
        return p == .turnOffManual || p == .offTonight
    }

    // MARK: Freshness

    public static let staleAfterMs: Int64 = 90_000

    public static func isStale(_ ageMs: Int64) -> Bool { ageMs > staleAfterMs }

    public static func ageText(_ ageMs: Int64) -> String {
        let m = ageMs / 60000
        if m < 1 { return "Updated just now" }
        return m == 1 ? "Updated 1 min ago" : "Updated \(m) min ago"
    }

    // MARK: Person colours (the server's palette, dark theme)

    /// 0xAARRGGBB
    public static func colorArgb(_ key: String) -> UInt32 {
        switch key {
        case "teal": return 0xFF5F_B8B0
        case "orange": return 0xFFEE_8A55
        case "blue": return 0xFF79_AEE8
        case "violet": return 0xFFAE_9AF0
        case "rose": return 0xFFEC_8FAE
        case "green": return 0xFF93_C47E
        case "gold": return 0xFFE0_B45C
        default: return 0xFF5F_B8B0
        }
    }
}

// MARK: The Wear OS app's own updates

// On Wear OS the watch app can fetch a newer version of itself from the project's releases. An Apple Watch gets its
// updates with the iPhone app, so nothing on it calls what follows; it is here so that every rule of the Wear OS
// app's logic exists, with its tests, in one place.
public extension WatchLogic {
    struct Offer: Equatable, Sendable {
        public var version: String
        public var versionCode: Int64
        public var url: String
        public var sha256: String
        public var size: Int64
    }

    private static let allowedUpdateUrlPrefix = "https://github.com/Ncbudd/ember-tide/releases/download/"
    private static let maxApkBytes: Int64 = 200 * 1024 * 1024

    private static func text(_ v: JSONValue) -> String? { filled(v.string) }

    private static func whole(_ v: JSONValue) -> Int64? {
        guard let d = v.double, d.isFinite, d == d.rounded(), abs(d) < 9.0e15 else { return nil }
        return Int64(d)
    }

    static func validWearEntry(url: String?, sha256: String?, size: Int64) -> Bool {
        guard let url, url.count <= 500, url.lowercased().hasPrefix(allowedUpdateUrlPrefix.lowercased()) else { return false }
        for u in url.unicodeScalars where u.properties.isWhitespace || u.value < 32 { return false }
        guard let sha256, sha256.utf8.count == 64, sha256.unicodeScalars.allSatisfy({ u in
            (u >= "0" && u <= "9") || (u >= "a" && u <= "f") || (u >= "A" && u <= "F")
        }) else { return false }
        return size > 0 && size < maxApkBytes
    }

    static func offer(_ json: String, installedVersionCode: Int64) -> Offer? {
        guard let root = try? JSONValue(data: Data(json.utf8)), root.object != nil else { return nil }
        guard let versionCode = whole(root["version_code"]), versionCode > installedVersionCode else { return nil }
        guard let version = text(root["latest"]) else { return nil }
        let wear = root["android"]["wear"]
        guard wear.object != nil else { return nil }
        let url = text(wear["url"])
        let sha256 = text(wear["sha256"])
        let size = whole(wear["size"]) ?? -1
        guard validWearEntry(url: url, sha256: sha256, size: size), let url, let sha256 else { return nil }
        return Offer(version: version, versionCode: versionCode, url: url, sha256: sha256, size: size)
    }

    static func isUpToDate(_ json: String, installedVersionCode: Int64) -> Bool {
        guard let root = try? JSONValue(data: Data(json.utf8)), root.object != nil else { return false }
        if root["enabled"].bool == false { return false }
        if text(root["error"]) != nil { return false }
        guard let versionCode = whole(root["version_code"]) else { return false }
        return versionCode <= installedVersionCode
    }
}
