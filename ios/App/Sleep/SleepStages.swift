import SwiftUI
import Charts
import EmberKit

/// The colours of the sleep stages: the web app's in the dark, and a step darker on the light background, where the
/// web app's own would hardly show (each at least 3:1 against a card).
enum SleepStage {
    static let order = SleepWords.stages                       // deep, light, rem, awake
    static let rows = ["awake", "rem", "light", "deep"]        // from the top, in the chart through the night

    static func color(_ stage: String, _ palette: Palette) -> Color {
        let hex: UInt32
        switch stage {
        case "deep": hex = palette.isLight ? 0x1f4f96 : 0x3f6fb5
        case "light": hex = palette.isLight ? 0x3f8aa6 : 0x7fb6cc
        case "rem": hex = palette.isLight ? 0x8f5fc4 : 0xa08be2
        default: hex = palette.isLight ? 0xae6d18 : 0xe3b37a
        }
        return Color(hex: hex)
    }
}

/// One night's minutes per stage as a standing bar, deep at the bottom.
struct SleepStageColumn: View {
    @Environment(\.palette) private var palette
    let totals: StageTotals
    /// Minutes that would fill `tall`.
    let scale: Double
    let tall: CGFloat

    var body: some View {
        let parts = SleepStage.order.reversed().filter { (totals[$0] ?? 0) > 0 }
        let height: CGFloat = tall * CGFloat(min(1, totals.sum / max(1, scale)))
        let room: CGFloat = max(0, height - CGFloat(max(0, parts.count - 1)))
        VStack(spacing: 1) {
            ForEach(parts, id: \.self) { s in
                SleepStage.color(s, palette).frame(height: max(1, room * CGFloat((totals[s] ?? 0) / max(1, totals.sum))))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The same lying down, across the whole width.
struct SleepStageLine: View {
    @Environment(\.palette) private var palette
    let totals: StageTotals

    var body: some View {
        let parts = SleepStage.order.filter { (totals[$0] ?? 0) > 0 }
        GeometryReader { g in
            let room: CGFloat = max(0, g.size.width - 2 * CGFloat(max(0, parts.count - 1)))
            HStack(spacing: 2) {
                ForEach(parts, id: \.self) { s in
                    SleepStage.color(s, palette).frame(width: max(1, room * CGFloat((totals[s] ?? 0) / max(1, totals.sum))))
                }
            }
        }
        .frame(height: 10)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Which colour is which stage, with the minutes of each when given.
struct SleepStageKey: View {
    @Environment(\.palette) private var palette
    var totals: StageTotals?
    var inBed = false
    var last: String?

    var body: some View {
        SleepFlow(spacing: 14, lineSpacing: 6) {
            if inBed { item(palette.acc.opacity(0.45), "In bed", nil) }
            ForEach(SleepStage.order, id: \.self) { s in
                item(SleepStage.color(s, palette), SleepWords.stageName(s), totals.map { SleepWords.hours($0[s] ?? 0) })
            }
            if let last { Text(last) }
        }
        .font(.footnote).foregroundStyle(palette.mute)
    }

    private func item(_ color: Color, _ name: String, _ value: String?) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(name)
            if let value { Text(value).fontWeight(.medium).foregroundStyle(palette.text) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Sleep stages": the minutes in each, the chart through the night, and which device it comes from.
struct SleepStagesFold: View {
    @Environment(\.palette) private var palette
    let night: SleepNight
    let sources: [StageSource]             // each device once, never empty
    let tz: String?
    let clock: Fmt.Clock
    @State private var picked: String?

    var body: some View {
        if let src = StageSource.shown(sources, picked: picked, night: night.stages?.id) {
            let t = src.totals ?? StageTotals()
            Fold(id: "sleep.stages", title: "Sleep stages", summary: "deep \(SleepWords.hours(t.deep ?? 0)) · REM \(SleepWords.hours(t.rem ?? 0))",
                 defaultOpen: true) {
                about(src)
                SleepStageLine(totals: t)
                SleepStageKey(totals: t)
                if src.kind != "summary", let segments = src.segments, !segments.isEmpty {
                    SleepHypnogram(segments: segments, totals: t, tz: tz, clock: clock).id(src.id)
                }
                if sources.count > 1 {
                    SleepFlow(spacing: 8, lineSpacing: 8) {
                        ForEach(sources) { s in
                            SleepChip(label: s.shortName, on: s.id == src.id) { picked = s.id }.accessibilityIdentifier("stage-source-\(s.id)")
                        }
                    }
                }
                Note(SleepWords.stagesFrom(src, first: sources.first)).accessibilityIdentifier("stages-from")
            }
            .sensoryFeedback(.selection, trigger: picked)
        }
    }

    @ViewBuilder private func about(_ src: StageSource) -> some View {
        switch src.kind {
        case "estimate":
            HStack(alignment: .center, spacing: 4) {
                Note("Bed estimate: a rough guide, worked out from the bed's heart rate, breathing and movement readings")
                Tip(text: "Ember & Tide works these stages out itself from what the bed senses. Lying still and awake can look like light sleep, so take it as a rough guide, not a measurement. When something better has stages for a night (your watch or ring, or the bed maker's own sleep staging), that is shown instead, unless you chose to trust the bed more. You can turn the bed estimate off in Settings, under Sleep data.",
                    label: "What the bed estimate is")
            }
        case "summary":
            Note("\(src.firstName) reports minutes per stage, but not when each stage happened, so there's no timeline.")
        case "wearable":
            Note(SleepWords.wearableNote(src))
        default:
            EmptyView()
        }
    }
}

/// The stages through the night. Slide along it to see each one.
struct SleepHypnogram: View {
    @Environment(\.palette) private var palette
    let segments: [StageSegment]
    let totals: StageTotals
    let tz: String?
    let clock: Fmt.Clock
    @State private var at: Date?
    /// The height of one stage's row, growing with its name.
    @ScaledMetric(relativeTo: .caption2) private var row: CGFloat = 22

    private var start: Double { segments.first?.start ?? 0 }
    private var end: Double { max(start + 60, segments.last?.end ?? 0) }
    private var current: StageSegment? {
        at.flatMap { a in segments.first { $0.start <= a.timeIntervalSince1970 && $0.end > a.timeIntervalSince1970 } }
    }
    private func time(_ ts: Double) -> String { Fmt.clock(ts, tz: tz, style: clock) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            readout
            HStack(alignment: .top, spacing: 8) {
                // the names beside the chart, a row each: as labels of its axis they would lie over the first stages
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(SleepStage.rows, id: \.self) { s in
                        Text(SleepWords.stageName(s)).font(.caption2).foregroundStyle(palette.mute).lineLimit(1).frame(height: row)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                chart
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sleep stages through the night. Slide along it to see each stage.")
        .accessibilityValue(at == nil ? SleepWords.stageLabel(totals, from: nil) : spoken)
        .accessibilityAdjustableAction { step($0) }
        .accessibilityIdentifier("stages-chart")
    }

    private var chart: some View {
        Chart {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, s in
                RectangleMark(xStart: .value("From", Date(timeIntervalSince1970: s.start)), xEnd: .value("To", Date(timeIntervalSince1970: s.end)),
                              y: .value("Stage", SleepWords.stageName(s.stage)), height: .fixed(row * 0.64))
                    .foregroundStyle(SleepStage.color(s.stage, palette))
                    .cornerRadius(2)
            }
            if let at {
                RuleMark(x: .value("Now", at)).foregroundStyle(palette.text.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartYScale(domain: SleepStage.rows.map(SleepWords.stageName))
        .chartYAxis { AxisMarks { _ in AxisGridLine().foregroundStyle(palette.line) } }
        .chartXScale(domain: Date(timeIntervalSince1970: start)...Date(timeIntervalSince1970: end))
        .modifier(SleepHours(start: start, end: end, tz: tz, clock: clock))
        .modifier(SleepScrub(at: $at))
        .chartPlotStyle { $0.frame(height: row * CGFloat(SleepStage.rows.count)) }
    }

    @ViewBuilder private var readout: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let at {
                Text(time(at.timeIntervalSince1970)).fontWeight(.semibold).monospacedDigit()
                if let current {
                    RoundedRectangle(cornerRadius: 2).fill(SleepStage.color(current.stage, palette)).frame(width: 10, height: 10)
                    Text(SleepWords.stageName(current.stage)).fontWeight(.medium)
                    Text("\(time(current.start)) – \(time(current.end))").foregroundStyle(palette.mute)
                } else {
                    Text("no data").foregroundStyle(palette.mute)
                }
            } else {
                Text("Slide along it to see each stage.").foregroundStyle(palette.mute)
            }
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var spoken: String {
        guard let at else { return "" }
        let now = time(at.timeIntervalSince1970)
        guard let current else { return "\(now), no data" }
        return "\(now), \(SleepWords.stageName(current.stage)), \(time(current.start)) – \(time(current.end))"
    }

    /// VoiceOver's swipe up and down: from one stage to the next.
    private func step(_ direction: AccessibilityAdjustmentDirection) {
        let here = at?.timeIntervalSince1970 ?? start - 1
        let to = direction == .decrement ? segments.last { $0.end <= here } : segments.first { $0.start > here }
        if let to { at = Date(timeIntervalSince1970: (to.start + to.end) / 2) }
    }
}

// MARK: What both charts share

/// The hours under a chart of a night, on the home's clock.
struct SleepHours: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    let start: Double
    let end: Double
    let tz: String?
    let clock: Fmt.Clock

    func body(content: Content) -> some View {
        let all = SleepTimes.ticks(from: start, to: end, tz: tz)
        // every second hour; every fourth when the text is very large
        let shown = size.isAccessibilitySize ? all.enumerated().filter { $0.offset % 2 == 0 }.map(\.element) : all
        // an hour right at the edge keeps its line, but there is no room to write it out
        let edge = (end - start) * (size.isAccessibilitySize ? 0.16 : 0.07)
        content.chartXAxis {
            AxisMarks(values: shown.map { Date(timeIntervalSince1970: $0) }) { value in
                AxisGridLine().foregroundStyle(palette.line)
                AxisValueLabel(anchor: .top) {
                    if let d = value.as(Date.self), d.timeIntervalSince1970 >= start + edge, d.timeIntervalSince1970 <= end - edge {
                        Text(SleepTimes.hour(d.timeIntervalSince1970, tz: tz, style: clock)).font(.caption2).foregroundStyle(palette.mute)
                    }
                }
            }
        }
    }
}

/// A finger sliding along a chart. Its place stays for a moment after it lifts, so the values can be read.
struct SleepScrub: ViewModifier {
    @Binding var at: Date?
    @State private var finger: Date?

    func body(content: Content) -> some View {
        content
            .chartXSelection(value: $finger)
            .onChange(of: finger) { _, now in if let now { at = now } }
            .task(id: finger) {
                guard finger == nil, at != nil else { return }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if !Task.isCancelled { at = nil }
            }
    }
}

/// Pieces side by side, in as many lines as they need.
struct SleepFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    private func lines(_ width: CGFloat, _ subviews: Subviews) -> (places: [CGPoint], size: CGSize) {
        var places: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + s.width > width + 0.5 {
                x = 0
                y += tall + lineSpacing
                tall = 0
            }
            places.append(CGPoint(x: x, y: y))
            x += s.width + spacing
            widest = max(widest, x - spacing)
            tall = max(tall, s.height)
        }
        return (places, CGSize(width: min(widest, width), height: y + tall))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        lines(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = lines(bounds.width, subviews).places
        for (v, p) in zip(subviews, places) {
            v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

/// One choice among a few, as a rounded button.
struct SleepChip: View {
    @Environment(\.palette) private var palette
    let label: String
    let on: Bool
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            Text(label)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(minWidth: 44, minHeight: 44)
                .foregroundStyle(on ? palette.bg : palette.text)
                .background(on ? palette.acc : palette.raise, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
