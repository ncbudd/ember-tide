import Foundation

/// What a widget, Siri, Control Center, or Live Activity says about one side of the bed right now.
///
/// Built from a `Snapshot` using the same wording rules as `Fmt` and the Tonight screen (`TonightState`), so
/// the phone app, widgets, Live Activities, and Siri never disagree on temperatures, units, or state lines.
public struct BedStatus: Codable, Hashable, Sendable {
    /// A hot or cold flash currently running (not yet easing back).
    public struct FlashSummary: Codable, Hashable, Sendable {
        public let kind: String               // "hot" | "cold"
        public let startTs: Double
        public let endTs: Double
        public let easeEndTs: Double?
        public let targetC: Double?
        public let extendMin: Double?
        public let remainingSeconds: Double
        public let thenText: String

        public var isHot: Bool { kind == "hot" }
        public var title: String { isHot ? "Hot flash" : "Cold flash" }
        public var shortPrefix: String { isHot ? "Hot" : "Cold" }
        public var symbolName: String { isHot ? "snowflake" : "sun.max" }

        public var minutesLeft: Int {
            max(1, Int(ceil(max(0, remainingSeconds) / 60)))
        }

        public var countdownText: String {
            Fmt.mmss(max(0, remainingSeconds))
        }

        /// `"+5 min"` (from the person's own flash setting), or `"More time"` when not set.
        public var extendLabel: String {
            guard let m = extendMin, m > 0 else { return "More time" }
            let num = m == m.rounded() ? Fmt.fixed(m, 0) : Fmt.fixed(m, 1)
            return "+\(num) min"
        }

        /// Anchors the flash window to the device's wall clock using the server's remaining duration, so a
        /// simulator clock or drifting server clock still counts down the real time left.
        public func wallInterval(relativeTo wallNow: Date = Date()) -> ClosedRange<Date> {
            let total = max(1, endTs - startTs)
            let left = max(0, remainingSeconds)
            let end = wallNow.addingTimeInterval(left)
            let start = min(wallNow, end.addingTimeInterval(-total))
            return start...end
        }
    }

    public let personId: String
    public let name: String
    public let zone: String?
    public let colorKey: String
    public let fahrenheit: Bool
    public let clockStyleRaw: String

    public let isOn: Bool
    public let tempC: Double?
    /// `"68°"` when on, `"Off"` when off.
    public let tempText: String
    /// `"68°"` when on, `"–"` when off (for compact widgets).
    public let compactTempText: String
    public let measuredC: Double?
    public let measuredText: String?

    /// The main state line, matching Tonight's hero (`heroMain`).
    public let stateText: String
    /// A tight 1–2 word summary for small/lock-screen widgets (`"Hot · 12m"`, `"Cooling"`, `"Off"`, …).
    public let shortStateText: String
    /// What happens next, matching Tonight's `heroNext`.
    public let nextText: String?

    public let nextAtTs: Double?
    public let precoolAtTs: Double?
    public let flash: FlashSummary?
    public let isEasingAfterFlash: Bool
    public let isGuest: Bool
    public let isSideOff: Bool
    public let isNightRunning: Bool
    public let isManualOn: Bool
    public let isPaused: Bool
    public let isSkipped: Bool
    public let inBed: Bool
    public let phaseName: String?
    public let bedOnline: Bool
    public let leakHold: Bool
    public let leakSensor: String?
    public let snapshotNow: Double
    public let stale: Bool

    public var clockStyle: Fmt.Clock { Fmt.Clock(setting: clockStyleRaw) }
    public var hasActiveFlash: Bool { flash != nil }

    /// Build a `BedStatus` for `person` from `snapshot`.
    ///
    /// Pass `fahrenheit` to override the unit (e.g. showing a partner's side in the viewer's preferred units);
    /// leaving it `nil` uses `person.settings.fahrenheit`.
    public init(
        snapshot: Snapshot,
        person: PersonView,
        isOther: Bool = false,
        fahrenheit: Bool? = nil,
        clockStyle: Fmt.Clock? = nil,
        locale: Locale = .current,
        stale: Bool = false
    ) {
        let useF = fahrenheit ?? person.settings.fahrenheit
        let style = clockStyle ?? Fmt.Clock(setting: person.settings.clock)
        let n = person.night
        let now = snapshot.now

        func clock(_ ts: Double?) -> String {
            Fmt.clock(ts, tz: snapshot.tz, style: style, locale: locale)
        }
        func temp(_ c: Double?) -> String {
            Fmt.temp(c, fahrenheit: useF)
        }

        self.personId = person.id
        self.name = person.name
        self.zone = person.zone
        self.colorKey = Fmt.colorKey(person)
        self.fahrenheit = useF
        self.clockStyleRaw = style.rawValue
        self.snapshotNow = now
        self.stale = stale
        self.bedOnline = snapshot.system?.online ?? true
        self.leakHold = snapshot.leakHold != nil
        self.leakSensor = snapshot.leakHold?.sensor
        self.isGuest = n.guest != nil
        self.isSideOff = n.state == "split_off"
        self.isNightRunning = n.running == true && n.skip != true
        let isManualOn = n.override?.manual == true && n.targetC != nil
        self.isManualOn = isManualOn
        self.isPaused = n.state == "paused"
        self.isSkipped = n.state == "skipped" || n.skip == true
        self.inBed = person.presence?.present == true
        self.phaseName = n.phaseName
        self.measuredC = person.bed?.measuredC
        self.measuredText = person.bed?.measuredC.map { temp($0) }
        self.nextAtTs = person.next?.at
        self.precoolAtTs = person.schedule?.precool

        // Active flash (not yet easing back)
        let activeFlash: FlashState?
        if let fl = n.flash, let end = fl.end, now < end {
            activeFlash = fl
        } else {
            activeFlash = nil
        }
        let isEasingAfterFlash = activeFlash == nil && n.flash != nil
        self.isEasingAfterFlash = isEasingAfterFlash

        // Shown temperature
        let effectiveTempC: Double?
        if let guest = n.guest {
            effectiveTempC = guest.on == true ? (guest.tempC ?? n.targetC) : nil
        } else if snapshot.leakHold != nil || n.state == "split_off" {
            effectiveTempC = nil
        } else {
            effectiveTempC = Fmt.shownC(person)
        }
        self.tempC = effectiveTempC
        self.isOn = effectiveTempC != nil
        self.tempText = effectiveTempC != nil ? temp(effectiveTempC) : "Off"
        self.compactTempText = effectiveTempC != nil ? temp(effectiveTempC) : "–"

        // Cooling / warming verb matching TonightSupport.swift
        let verb: String
        let shortVerb: String
        if let tc = n.targetC, let m = person.bed?.measuredC {
            if tc < m - 0.4 {
                verb = " · cooling"
                shortVerb = "Cooling"
            } else if tc > m + 0.4 {
                verb = " · warming"
                shortVerb = "Warming"
            } else {
                verb = ""
                shortVerb = "Holding"
            }
        } else {
            verb = ""
            shortVerb = effectiveTempC != nil ? "On" : "Off"
        }

        // Flash summary
        let flashSummary: FlashSummary?
        if let fl = activeFlash, let end = fl.end {
            let kind = fl.kind == "cold" ? "cold" : "hot"
            let extendMin = (kind == "hot" ? person.settings.hotFlash : person.settings.coldFlash)?.extendMin
            let thenText: String
            if n.state == "rhythm", let phase = n.phaseName, !phase.isEmpty {
                thenText = "Then back to \(phase)"
            } else if let backC = n.baseC ?? n.override?.tempC {
                thenText = "Then back to \(temp(backC))"
            } else {
                thenText = "Then off"
            }
            flashSummary = FlashSummary(
                kind: kind,
                startTs: fl.start ?? now,
                endTs: end,
                easeEndTs: fl.easeEnd,
                targetC: fl.targetC ?? n.targetC,
                extendMin: extendMin,
                remainingSeconds: max(0, end - now),
                thenText: thenText
            )
        } else {
            flashSummary = nil
        }
        self.flash = flashSummary

        // Main state line (`heroMain`) + compact label (`shortStateText`)
        if snapshot.leakHold != nil {
            self.stateText = "Possible leak: both sides turned off"
            self.shortStateText = "Leak alert"
        } else if let guest = n.guest {
            self.stateText = Fmt.stateText["guest"] ?? "Lent to a guest"
            self.shortStateText = guest.on == true ? "Guest" : "Off"
        } else if n.state == "split_off" {
            self.stateText = Fmt.stateText["split_off"] ?? "Off for tonight"
            self.shortStateText = "Off"
        } else if let fl = flashSummary {
            self.stateText = "\(fl.title) · \(fl.minutesLeft) min"
            self.shortStateText = "\(fl.shortPrefix) · \(fl.minutesLeft)m"
        } else if isManualOn {
            self.stateText = n.override?.back == true ? "Back in bed\(verb)" : "On by hand\(verb)"
            self.shortStateText = shortVerb
        } else if let phase = n.phaseName, !phase.isEmpty, n.state == "rhythm" {
            self.stateText = "\(phase)\(verb)"
            self.shortStateText = shortVerb
        } else if n.state == "waiting", person.presence?.startsInS != nil {
            self.stateText = "Settling in"
            self.shortStateText = "Settling"
        } else if n.state == "paused", let until = n.pauseUntil {
            self.stateText = "Paused until \(clock(until))"
            self.shortStateText = "Paused"
        } else if n.state == "away", n.away != nil {
            self.stateText = isOther ? "\(person.name) is away" : "You're away"
            self.shortStateText = "Away"
        } else {
            let st = n.state ?? ""
            self.stateText = Fmt.stateText[st] ?? (st.isEmpty ? "Off" : st)
            if effectiveTempC != nil {
                self.shortStateText = shortVerb
            } else if st == "paused" {
                self.shortStateText = "Paused"
            } else if st == "away" {
                self.shortStateText = "Away"
            } else {
                self.shortStateText = "Off"
            }
        }

        // Next line (`heroNext`)
        let skipOver = n.skip == true && n.state == "done"
        let offNext = n.skipNext == true && n.away == nil

        if snapshot.leakHold != nil {
            self.nextText = "Check for water, then clear it in the app"
        } else if let guest = n.guest {
            if guest.on == true {
                if let ends = guest.ends, ends > now {
                    self.nextText = "Until \(clock(ends))"
                } else {
                    self.nextText = "Guest side on"
                }
            } else {
                self.nextText = "Guest side off"
            }
        } else if n.state == "split_off" {
            self.nextText = nil
        } else if let fl = flashSummary {
            self.nextText = fl.thenText
        } else if isEasingAfterFlash {
            self.nextText = "Easing back after the flash"
        } else if isManualOn {
            if let endTs = n.override?.endTs {
                self.nextText = "Until \(clock(endTs)), then off"
            } else {
                self.nextText = "Until your night starts"
            }
        } else if let ov = n.override, ov.manual != true, let dc = ov.deltaC, n.targetC != nil {
            let span = ov.until == "night" ? "rest of the night" : "until the next phase"
            self.nextText = "\(Fmt.delta(dc, fahrenheit: useF)) from your rhythm · \(span)"
        } else if let ph = person.phases?.first(where: { $0.id == n.phaseId }),
                  let phTemp = ph.tempC,
                  let tc = n.targetC,
                  abs(phTemp - tc) > 0.25 {
            self.nextText = "Easing to \(temp(phTemp))"
        } else if n.state == "paused" {
            self.nextText = "Then back to your rhythm"
        } else if n.state == "not_set_up" {
            self.nextText = "It stays as it is until someone sets it up or uses it"
        } else if offNext {
            self.nextText = isOther ? "Their side stays off tonight" : "Your side stays off tonight"
        } else if (n.skip == true && !skipOver) || n.away != nil {
            self.nextText = isOther ? "Their side stays off" : "Your side stays off"
        } else if n.state == "day", let sched = person.schedule, let precool = sched.precool, now < precool {
            self.nextText = "Starts pre-conditioning at \(clock(precool)) · bedtime \(clock(sched.bedtime))"
        } else if person.next?.whenSettled == true && n.state == "rhythm" {
            self.nextText = isOther
                ? "In bed · waiting until \(person.name) settles to sleep"
                : "In bed · waiting until you settle to sleep"
        } else if let next = person.next, let at = next.at, at > now {
            if let tc = next.tempC {
                self.nextText = "Next: \(next.name ?? "") at \(clock(at)) · \(temp(tc))"
            } else {
                self.nextText = "Turns off at \(clock(at))"
            }
        } else {
            self.nextText = nil
        }
    }

    /// Returns a copy marked stale (used when a widget keeps the last good reading through a brief blip).
    public func markedStale() -> BedStatus {
        let updatedState = stateText.hasSuffix(" · not updated") ? stateText : "\(stateText) · not updated"
        return BedStatus(
            personId: personId,
            name: name,
            zone: zone,
            colorKey: colorKey,
            fahrenheit: fahrenheit,
            clockStyleRaw: clockStyleRaw,
            isOn: isOn,
            tempC: tempC,
            tempText: tempText,
            compactTempText: compactTempText,
            measuredC: measuredC,
            measuredText: measuredText,
            stateText: updatedState,
            shortStateText: shortStateText,
            nextText: nextText,
            nextAtTs: nextAtTs,
            precoolAtTs: precoolAtTs,
            flash: flash,
            isEasingAfterFlash: isEasingAfterFlash,
            isGuest: isGuest,
            isSideOff: isSideOff,
            isNightRunning: isNightRunning,
            isManualOn: isManualOn,
            isPaused: isPaused,
            isSkipped: isSkipped,
            inBed: inBed,
            phaseName: phaseName,
            bedOnline: bedOnline,
            leakHold: leakHold,
            leakSensor: leakSensor,
            snapshotNow: snapshotNow,
            stale: true
        )
    }

    private init(
        personId: String,
        name: String,
        zone: String?,
        colorKey: String,
        fahrenheit: Bool,
        clockStyleRaw: String,
        isOn: Bool,
        tempC: Double?,
        tempText: String,
        compactTempText: String,
        measuredC: Double?,
        measuredText: String?,
        stateText: String,
        shortStateText: String,
        nextText: String?,
        nextAtTs: Double?,
        precoolAtTs: Double?,
        flash: FlashSummary?,
        isEasingAfterFlash: Bool,
        isGuest: Bool,
        isSideOff: Bool,
        isNightRunning: Bool,
        isManualOn: Bool,
        isPaused: Bool,
        isSkipped: Bool,
        inBed: Bool,
        phaseName: String?,
        bedOnline: Bool,
        leakHold: Bool,
        leakSensor: String?,
        snapshotNow: Double,
        stale: Bool
    ) {
        self.personId = personId
        self.name = name
        self.zone = zone
        self.colorKey = colorKey
        self.fahrenheit = fahrenheit
        self.clockStyleRaw = clockStyleRaw
        self.isOn = isOn
        self.tempC = tempC
        self.tempText = tempText
        self.compactTempText = compactTempText
        self.measuredC = measuredC
        self.measuredText = measuredText
        self.stateText = stateText
        self.shortStateText = shortStateText
        self.nextText = nextText
        self.nextAtTs = nextAtTs
        self.precoolAtTs = precoolAtTs
        self.flash = flash
        self.isEasingAfterFlash = isEasingAfterFlash
        self.isGuest = isGuest
        self.isSideOff = isSideOff
        self.isNightRunning = isNightRunning
        self.isManualOn = isManualOn
        self.isPaused = isPaused
        self.isSkipped = isSkipped
        self.inBed = inBed
        self.phaseName = phaseName
        self.bedOnline = bedOnline
        self.leakHold = leakHold
        self.leakSensor = leakSensor
        self.snapshotNow = snapshotNow
        self.stale = stale
    }

    // MARK: Spoken summary for Siri ("How is my bed?")

    /// A natural spoken sentence describing this side right now, in the person's own temperature units.
    public func spokenSummary(asOwnSide: Bool = true) -> String {
        if leakHold {
            if let sensor = leakSensor, !sensor.isEmpty {
                return "Possible leak: both sides are off because \(sensor) reported water. Check for water, then clear it in the app."
            }
            return "Possible leak: both sides are off. Check for water, then clear it in the app."
        }

        let subject = asOwnSide ? "Your side" : "\(name)'s side"
        let offlinePrefix = bedOnline ? "" : "The bed isn't answering right now. "

        if let fl = flash {
            let sidePhrase = asOwnSide ? "your side" : "\(name)'s side"
            let left = Fmt.mins(fl.remainingSeconds)
            return "\(offlinePrefix)\(fl.title) on \(sidePhrase), \(left) left, set to \(tempText). \(fl.thenText)."
        }

        if isGuest {
            if isOn {
                return "\(offlinePrefix)\(subject) is lent to a guest, set to \(tempText)."
            }
            return "\(offlinePrefix)\(subject) is lent to a guest and is off."
        }

        if isSideOff {
            return "\(offlinePrefix)\(subject) is off for tonight."
        }

        let spokenState = stateText.replacingOccurrences(of: " · ", with: ", ")
        var parts: [String] = []
        if isOn {
            var main = "\(subject) is \(spokenState), set to \(tempText)"
            if let measuredText {
                main += ", bed at \(measuredText)"
            }
            parts.append(main + ".")
        } else {
            parts.append("\(subject) is \(spokenState).")
        }

        if let nextText, !nextText.isEmpty {
            let cleanNext = nextText.replacingOccurrences(of: " · ", with: ", ")
            parts.append(cleanNext.hasSuffix(".") ? cleanNext : cleanNext + ".")
        }

        return offlinePrefix + parts.joined(separator: " ")
    }

    // MARK: Widget refresh scheduling

    /// When WidgetKit should next refresh this status:
    /// - During a flash: 5 s after the flash ends, or in 5 min, whichever comes sooner (at least 30 s).
    /// - While on / running: 10 min, or shortly after the next scheduled phase change if sooner.
    /// - While off / daytime: 30 min, or shortly after pre-conditioning starts if sooner.
    public func nextRefreshDate(from now: Date = Date()) -> Date {
        let minWait: TimeInterval = 30
        if let fl = flash {
            let wait = max(minWait, min(fl.remainingSeconds + 5, 5 * 60))
            return now.addingTimeInterval(wait)
        }
        let defaultWait: TimeInterval = isOn ? 10 * 60 : 30 * 60
        var wait = defaultWait
        if let nextAtTs {
            let untilNext = nextAtTs - snapshotNow + 10
            if untilNext > 60 && untilNext < wait { wait = untilNext }
        }
        if !isOn, let precoolAtTs {
            let untilPrecool = precoolAtTs - snapshotNow + 10
            if untilPrecool > 60 && untilPrecool < wait { wait = untilPrecool }
        }
        return now.addingTimeInterval(max(minWait, wait))
    }

    // MARK: Privacy-safe placeholder

    /// Generic placeholder with no real person name, temperature, or schedule — safe for the lock screen and
    /// the widget gallery.
    public static let placeholder = BedStatus(
        personId: "placeholder",
        name: "Ember & Tide",
        zone: "left",
        colorKey: "teal",
        fahrenheit: true,
        clockStyleRaw: "auto",
        isOn: true,
        tempC: 20.0,
        tempText: "68°",
        compactTempText: "68°",
        measuredC: 20.0,
        measuredText: "68°",
        stateText: "Following the rhythm",
        shortStateText: "Holding",
        nextText: "Next: Deep · 63°",
        nextAtTs: nil,
        precoolAtTs: nil,
        flash: nil,
        isEasingAfterFlash: false,
        isGuest: false,
        isSideOff: false,
        isNightRunning: true,
        isManualOn: false,
        isPaused: false,
        isSkipped: false,
        inBed: false,
        phaseName: "Fall asleep",
        bedOnline: true,
        leakHold: false,
        leakSensor: nil,
        snapshotNow: 0,
        stale: false
    )
}
