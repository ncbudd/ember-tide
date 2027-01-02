import SwiftUI
import Charts
import EmberKit

/// The temperature of the bed through the night against the plan, with the heart rate under it. Two charts on one
/// line of hours: slide along either to see the values at that moment in both.
struct SleepNightChart: View {
    @Environment(\.palette) private var palette
    let curves: NightCurves
    let fahrenheit: Bool
    let tz: String?
    let clock: Fmt.Clock
    @State private var at: Date?

    private var near: SleepPoint? { at.flatMap { curves.near($0.timeIntervalSince1970) } }
    private func date(_ ts: Double) -> Date { Date(timeIntervalSince1970: ts) }
    private var hours: ClosedRange<Date> { date(curves.start)...date(max(curves.end, curves.start + 60)) }
    private func degrees(_ c: Double?) -> String { Fmt.temp(c, fahrenheit: fahrenheit, digits: 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                readout
                temperature
                if !curves.heart.isEmpty { heart }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Bed temperature and heart rate through the night. Slide along it to see values.")
            .accessibilityValue(near.map(spoken) ?? curves.spoken(fahrenheit: fahrenheit))
            .accessibilityAdjustableAction { step($0) }
            .accessibilityIdentifier("night-chart")
            legend
        }
        .card(palette)
    }

    // MARK: The two charts

    private var temperature: some View {
        let low = curves.lowest - 0.5, high = curves.highest + 0.5
        return Chart {
            ForEach(curves.inBed, id: \.start) { span in
                RectangleMark(xStart: .value("From", date(span.start)), xEnd: .value("To", date(span.end)), yStart: .value("Low", low), yEnd: .value("High", high))
                    .foregroundStyle(palette.acc.opacity(0.1))
            }
            ForEach(curves.bed) { p in
                LineMark(x: .value("Time", date(p.ts)), y: .value("Temperature", p.value), series: .value("Line", "bed"))
                    .foregroundStyle(palette.text.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            ForEach(curves.plan) { p in
                LineMark(x: .value("Time", date(p.ts)), y: .value("Temperature", p.value), series: .value("Line", "plan"))
                    .foregroundStyle(palette.acc)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let near { cross(near.ts) }
        }
        .chartYScale(domain: low...high)
        .chartYAxis(.hidden)
        .chartXScale(domain: hours)
        .modifier(SleepHours(start: curves.start, end: curves.end, tz: tz, clock: clock))
        .modifier(SleepScrub(at: $at))
        .frame(height: 150)
        .overlay(alignment: .topTrailing) { edge("\(Fmt.tempNumber(curves.highest, fahrenheit: fahrenheit))°") }
        .overlay(alignment: .bottomTrailing) { edge("\(Fmt.tempNumber(curves.lowest, fahrenheit: fahrenheit))°").padding(.bottom, 18) }
    }

    private var heart: some View {
        let values = curves.heart.map(\.value)
        let low = (values.min() ?? 0) - 2, high = (values.max() ?? 0) + 2
        return VStack(alignment: .leading, spacing: 2) {
            Text("heart rate").font(.caption2).foregroundStyle(palette.mute)
            Chart {
                ForEach(curves.heart) { p in
                    LineMark(x: .value("Time", date(p.ts)), y: .value("Heart rate", p.value))
                        .foregroundStyle(palette.warm)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
                if let near { cross(near.ts) }
            }
            .chartYScale(domain: low...high)
            .chartYAxis(.hidden)
            .chartXScale(domain: hours)
            .chartXAxis(.hidden)
            .modifier(SleepScrub(at: $at))
            .frame(height: 48)
        }
    }

    private func cross(_ ts: Double) -> some ChartContent {
        RuleMark(x: .value("Now", date(ts))).foregroundStyle(palette.text.opacity(0.55)).lineStyle(StrokeStyle(lineWidth: 1))
    }

    private func edge(_ text: String) -> some View {
        Text(text).font(.caption2).monospacedDigit().foregroundStyle(palette.mute)
            .padding(.horizontal, 3).background(palette.surf.opacity(0.8))
            .allowsHitTesting(false)
    }

    // MARK: In words

    private var readout: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let near {
                HStack(spacing: 8) {
                    Text(Fmt.clock(near.ts, tz: tz, style: clock)).fontWeight(.semibold).monospacedDigit()
                    Text((near.occupied ?? 0) > 0.5 ? "in bed" : "out of bed").foregroundStyle(palette.mute)
                }
                Text(values(near)).monospacedDigit()
            } else {
                // two lines, like the values that take their place
                Text("Slide along it to see values.").foregroundStyle(palette.mute)
                Text(" ").accessibilityHidden(true)
            }
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func values(_ p: SleepPoint) -> String {
        let temps = "plan \(degrees(p.target)) · bed \(degrees(p.measured))"
        return curves.heart.isEmpty ? temps : "\(temps) · heart rate \(p.hr.map { Fmt.fixed($0) } ?? "—")"
    }

    private func spoken(_ p: SleepPoint) -> String {
        "\(Fmt.clock(p.ts, tz: tz, style: clock)), \((p.occupied ?? 0) > 0.5 ? "in bed" : "out of bed"), \(values(p))"
    }

    /// VoiceOver's swipe up and down: half an hour at a time.
    private func step(_ direction: AccessibilityAdjustmentDirection) {
        let here = at?.timeIntervalSince1970 ?? curves.start
        let to = here + (direction == .decrement ? -1800 : 1800)
        at = date(min(max(to, curves.start), curves.end))
    }

    private var legend: some View {
        SleepFlow(spacing: 14, lineSpacing: 6) {
            line(palette.acc, "plan")
            line(palette.text.opacity(0.55), "bed")
            if !curves.heart.isEmpty { line(palette.warm, "heart rate") }
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(palette.acc.opacity(0.22)).frame(width: 12, height: 10)
                Text("in bed")
            }
        }
        .font(.footnote).foregroundStyle(palette.mute)
        .accessibilityHidden(true)
    }

    private func line(_ color: Color, _ name: String) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 14, height: 2)
            Text(name)
        }
    }
}
