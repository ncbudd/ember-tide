import SwiftUI
import EmberKit

/// Which person's night Tonight is showing: yours, both side by side, or your partner's.
enum TonightViewMode: String, Hashable, CaseIterable {
    case me, both, partner

    init(setting: String?) {
        self = TonightViewMode(rawValue: setting ?? "me") ?? .me
    }
}

/// How long a manual Cooler / Warmer nudge lasts.
enum AdjustUntil: String, Hashable {
    case nextPhase = "next_phase"
    case night = "night"
}

/// The connected bed's temperature range (°C), from the server's snapshot (same rules as `web/src/bedRange.ts`).
struct BedRange: Equatable {
    let minC: Double
    let maxC: Double

    init(snapshot: Snapshot?) {
        let h = snapshot?.household
        let lo = h?.minC ?? h?.userMinC
        let hi = h?.maxC ?? h?.userMaxC
        if let lo, let hi, lo.isFinite, hi.isFinite, hi > lo {
            minC = lo
            maxC = hi
        } else {
            minC = 10.0
            maxC = 45.0
        }
    }

    /// Hold a temperature to the bed's range, rounded to 0.01 °C.
    func clamp(_ c: Double) -> Double {
        min(maxC, max(minC, (c * 100).rounded() / 100))
    }

    /// At (or past) the upper limit: Warmer does nothing more.
    func atMax(_ c: Double?) -> Bool {
        guard let c else { return false }
        return c >= maxC - 0.05
    }

    /// At (or past) the lower limit: Cooler does nothing more.
    func atMin(_ c: Double?) -> Bool {
        guard let c else { return false }
        return c <= minC + 0.05
    }
}

/// Derived state for the Tonight screen, matching `web/src/screens/Tonight.tsx`.
struct TonightState {
    let snap: Snapshot
    let me: PersonView
    let partner: PersonView?
    let mode: TonightViewMode
    let target: PersonView
    let isOwner: Bool
    let connected: Bool

    var fahrenheit: Bool { me.settings.fahrenheit }
    var clockStyle: Fmt.Clock { Fmt.Clock(setting: me.settings.clock) }
    var night: NightView { target.night }
    var basePath: String { "/api/people/\(target.id)" }
    var others: Bool { target.id != me.id }
    var whose: String { others ? "\(target.name)'s" : "your" }
    var canAdjust: Bool { !others || target.settings.partnerCanAdjust == true }
    var canFlash: Bool { !others || target.settings.partnerCanFlash == true }
    var stepC: Double { Fmt.stepC(fahrenheit: fahrenheit) }
    var bedRange: BedRange { BedRange(snapshot: snap) }

    var activeFlash: FlashState? {
        guard let fl = night.flash, let end = fl.end, snap.now < end else { return nil }
        return fl
    }
    var flashOn: Bool { activeFlash != nil }
    var manualOn: Bool { night.override?.manual == true && night.targetC != nil }
    var sideOff: Bool { night.state == "split_off" }

    var idle: Bool {
        guard night.targetC == nil, night.flash == nil else { return false }
        let st = night.state ?? ""
        return ["day", "done", "missed", "out_of_bed", "away", "not_set_up"].contains(st)
    }

    var showTurnOn: Bool { idle && canAdjust }
    var canEnd: Bool { canAdjust && night.running == true && night.skip != true }
    var morning: Bool { canEnd && (night.lieIn == true || night.phaseId == "wake") }
    var held: Bool { night.settle?.gate == false && night.started != true && target.presence?.present == true }
    var skipOver: Bool { night.skip == true && night.state == "done" }
    var offNext: Bool { night.skipNext == true && night.away == nil }

    /// Lent to a guest, or split with this side off: the side has its own card, and nothing else applies to it.
    var special: Bool { sideOff || night.guest != nil }

    /// Shown while nothing is running: what "Turn on" starts from (the first phase's temperature).
    var firstPhaseC: Double { target.phases?.first?.tempC ?? 21.1 }

    /// "Wake up earlier tonight": an early start in the calendar that tonight's wake is too late for. The offer is a
    /// warm wake 45 minutes before it.
    var earlyWake: (start: Double, wake: Double)? {
        guard canAdjust, let start = night.context?.earlyStart, start != 0,
              let wake = target.schedule?.wake, wake > start - 2700 else { return nil }
        return (start, start - 45 * 60)
    }

    /// Phases that are still to come, the current one first.
    var phasesAhead: [PhaseView] {
        let all = target.phases ?? []
        return all.indices.filter { i in
            let next = i + 1 < all.count ? (all[i + 1].start ?? .infinity) : .infinity
            return next > snap.now
        }.map { all[$0] }
    }

    /// Cooler and Warmer do something: a side you may change, that is on, about to be, or waiting behind "Turn on".
    var canNudge: Bool {
        connected && canAdjust && !sideOff
            && (showTurnOn || night.targetC != nil || night.state == "paused" || night.state == "skipped")
    }

    func clock(_ ts: Double?) -> String { Fmt.clock(ts, tz: snap.tz, style: clockStyle) }
    func temp(_ c: Double?) -> String { Fmt.temp(c, fahrenheit: fahrenheit) }

    var doing: String {
        guard let tc = night.targetC, let m = target.bed?.measuredC else { return "On" }
        if tc < m - 0.4 { return "On · Cooling" }
        if tc > m + 0.4 { return "On · Warming" }
        return "On · Holding"
    }

    var verb: String {
        guard let tc = night.targetC, let m = target.bed?.measuredC else { return "" }
        if tc < m - 0.4 { return " · cooling" }
        if tc > m + 0.4 { return " · warming" }
        return ""
    }

    var nextText: String {
        if target.next?.whenSettled == true && night.state == "rhythm" {
            return others
                ? "In bed · waiting until \(target.name) settles to sleep"
                : "In bed · waiting until you settle to sleep"
        }
        if let next = target.next, let at = next.at, at > snap.now {
            if let tc = next.tempC {
                return "Next: \(next.name ?? "") at \(clock(at)) · \(temp(tc))"
            }
            return "Turns off at \(clock(at))"
        }
        return ""
    }

    var heroMain: String {
        if let fl = activeFlash {
            return "\(fl.kind == "hot" ? "Hot" : "Cold") flash"
        }
        if manualOn {
            return night.override?.back == true ? "Back in bed\(verb)" : "On by hand\(verb)"
        }
        if let phaseName = night.phaseName, !phaseName.isEmpty, night.state == "rhythm" {
            return "\(phaseName)\(verb)"
        }
        if night.state == "waiting", target.presence?.startsInS != nil {
            return "Settling in"
        }
        if night.state == "paused", let until = night.pauseUntil {
            return "Paused until \(clock(until))"
        }
        if night.state == "away", night.away != nil {
            return others ? "\(target.name) is away" : "You're away"
        }
        let st = night.state ?? ""
        return Fmt.stateText[st] ?? st
    }

    var heroNext: String {
        if activeFlash != nil {
            if night.state == "rhythm", let phaseName = night.phaseName, !phaseName.isEmpty {
                return "Then back to \(phaseName)"
            }
            if let backC = night.baseC ?? night.override?.tempC {
                return "Then back to \(temp(backC))"
            }
            return "Then off"
        }
        if night.flash != nil {
            return "Easing back after the flash"
        }
        if manualOn {
            if let endTs = night.override?.endTs {
                return "Until \(clock(endTs)), then off"
            }
            return "Until your night starts"
        }
        if let ov = night.override, ov.manual != true, let dc = ov.deltaC, night.targetC != nil {
            return "\(Fmt.delta(dc, fahrenheit: fahrenheit)) from your rhythm · \(ov.until == "night" ? "rest of the night" : "until the next phase")"
        }
        if let ph = target.phases?.first(where: { $0.id == night.phaseId }),
           let phTemp = ph.tempC,
           let tc = night.targetC,
           abs(phTemp - tc) > 0.25 {
            return "Easing to \(temp(phTemp))"
        }
        if night.state == "paused" {
            return "Then back to your rhythm"
        }
        if night.state == "not_set_up" {
            return "It stays as it is until someone sets it up or uses it"
        }
        if offNext {
            return others ? "Their side stays off tonight" : "Your side stays off tonight"
        }
        if (night.skip == true && !skipOver) || night.away != nil {
            return others ? "Their side stays off" : "Your side stays off"
        }
        if night.state == "day", let sched = target.schedule, let precool = sched.precool, snap.now < precool {
            return "Starts pre-conditioning at \(clock(precool)) · bedtime \(clock(sched.bedtime))"
        }
        return nextText
    }

    static func wholeBedSolo(_ snap: Snapshot) -> Bool {
        guard let layout = snap.layout, layout.usual == "whole", layout.live == "whole" else { return false }
        return snap.person(layout.sleeper) != nil
    }
}

// MARK: Small shared pieces

/// Pieces that sit side by side and wrap onto the next line when they do not fit, so nothing clips at large text sizes.
struct FlowRow: Layout {
    var spacing: CGFloat = 10
    var lineSpacing: CGFloat = 6
    var centered = false

    private struct Line { var items: [(index: Int, size: CGSize)] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func lines(_ subviews: Subviews, width: CGFloat) -> [Line] {
        var out: [Line] = []
        var line = Line()
        for i in subviews.indices {
            var size = subviews[i].sizeThatFits(.unspecified)
            if size.width > width { size = subviews[i].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if !line.items.isEmpty, line.width + spacing + size.width > width {
                out.append(line)
                line = Line()
            }
            line.width += (line.items.isEmpty ? 0 : spacing) + size.width
            line.height = max(line.height, size.height)
            line.items.append((i, size))
        }
        if !line.items.isEmpty { out.append(line) }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = lines(subviews, width: proposal.width ?? .infinity)
        let height = all.map(\.height).reduce(0, +) + CGFloat(max(0, all.count - 1)) * lineSpacing
        let widest = all.map(\.width).max() ?? 0
        return CGSize(width: centered ? (proposal.width ?? widest) : widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, width: bounds.width) {
            var x = bounds.minX + (centered ? max(0, (bounds.width - line.width) / 2) : 0)
            for item in line.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + line.height / 2), anchor: .leading,
                                           proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }
}

/// What a card says on the left and its buttons on the right; under each other at the very large text sizes.
struct SayAndDo<Words: View, Buttons: View>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ViewBuilder var words: Words
    @ViewBuilder var buttons: Buttons

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) { words; buttons }
        } else {
            HStack(alignment: .center, spacing: 12) { words; Spacer(minLength: 4); buttons }
        }
    }
}

/// A small button (Stop, +30 min, a choice in a note): 44 points tall, the whole pill takes the tap.
struct PillButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    /// The one choice that matters most, filled.
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(filled ? palette.bg : palette.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 15)
            .frame(minHeight: 44)
            .background(filled ? palette.acc.opacity(configuration.isPressed ? 0.8 : 1)
                        : configuration.isPressed ? palette.edge : palette.raise.opacity(0.6), in: Capsule())
            .overlay(Capsule().strokeBorder(filled ? .clear : palette.line2, lineWidth: 1))
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.4)
    }
}

/// The one filled button of a card (Turn on, Resume), as wide as its words.
struct GoButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(palette.bg)
            .lineLimit(1)
            .padding(.horizontal, 24)
            .frame(minHeight: 52)
            .background(palette.acc.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.4)
    }
}

extension View {
    /// A group of separate things (a card with words and buttons) that tests and VoiceOver can also find as one.
    /// Without `contain`, SwiftUI would hand the group's identifier to everything inside it.
    func asGroup(_ id: String) -> some View {
        accessibilityElement(children: .contain).accessibilityIdentifier(id)
    }
}
