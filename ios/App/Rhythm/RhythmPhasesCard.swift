import SwiftUI
import EmberKit

/// The phases of a rhythm, one row each; tapping one opens its temperature, its start and how gradually it changes.
struct RhythmPhasesCard: View {
    @Environment(\.palette) private var palette
    @ScaledMetric(relativeTo: .subheadline) private var startWidth: CGFloat = 158
    let r: Rhythm
    /// The phase running now, when this is tonight's rhythm.
    let now: String?
    let fahrenheit: Bool
    let clock: Fmt.Clock
    let range: ClosedRange<Double>
    @Binding var open: String?
    let editor: RhythmEditor
    let pick: (TimePick) -> Void

    private let feels = true                                              // TODO(solo): see RhythmTimesCard

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(r.phases) { p in
                if p.id != r.phases.first?.id { RowLine() }
                row(p)
                if open == p.id { details(p) }
            }
        }
        .card(palette)
    }

    private func id(_ p: Rhythm.Phase) -> String { "phase-" + p.id.replacingOccurrences(of: "_", with: "-") }
    /// As precise as the stepper that changes it.
    private func temp(_ p: Rhythm.Phase) -> String { Fmt.temp(p.tempC, fahrenheit: fahrenheit, digits: fahrenheit ? 0 : 1) }

    private func row(_ p: Rhythm.Phase) -> some View {
        let isOpen = open == p.id
        let when = p.start.text(feels: feels, clock: clock)
        return Button {
            withAnimation(.easeOut(duration: 0.18)) { open = isOpen ? nil : p.id }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(Text(p.name))\(Text(p.id == now ? " · now" : "").font(.footnote).foregroundStyle(palette.mute))")
                        .font(.body).foregroundStyle(palette.text)
                    Text(when).font(.footnote).foregroundStyle(palette.mute)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(temp(p)).font(.title2.weight(.light)).monospacedDigit()
                    .foregroundStyle(p.id == "wake" ? palette.warm : palette.text)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(p.name)\(p.id == now ? ", now" : ""), \(when), \(temp(p))")
        .accessibilityValue(isOpen ? "open" : "closed")
        .accessibilityHint(isOpen ? "Closes this phase" : "Opens this phase to change it")
        .accessibilityIdentifier(id(p))
    }

    @ViewBuilder
    private func details(_ p: Rhythm.Phase) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            BesideOrBelow {
                Text("Temperature").font(.body).foregroundStyle(palette.mute)
            } control: {
                TempStepper(label: p.name, valueC: Binding(get: {
                    editor.latest.phases.first { $0.id == p.id }?.tempC ?? p.tempC
                }, set: { c in
                    editor.phase(p.id) { $0.tempC = min(range.upperBound, max(range.lowerBound, (c * 100).rounded() / 100)) }
                }), fahrenheit: fahrenheit, range: range)
            }
            if p.start.kind == "clock" {
                TimeStepRow(label: "Starts at", value: p.start.time, clock: clock, id: "\(id(p))-start", muted: true, change: { next in
                    editor.phase(p.id) { $0.start.time = next($0.start.time) }
                }, pick: pick)
            } else {
                BesideOrBelow {
                    Text("Starts").font(.body).foregroundStyle(palette.mute)
                } control: {
                    QuarterStepper(id: "\(id(p))-start", spoken: "", step: { minutes in
                        editor.phase(p.id) { $0.start.offsetMin += minutes }
                    }) {
                        Text(p.start.stepText(feels: feels)).font(.subheadline).monospacedDigit()
                            .multilineTextAlignment(.center)
                            .frame(idealWidth: startWidth, maxWidth: startWidth)     // the buttons stay put when the words change
                            .accessibilityIdentifier("\(id(p))-start")
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                TipLabel(text: "Change over gradually", muted: true, about: "About changing over gradually",
                         tip: "How long the bed takes to glide from the previous temperature to this one. Now means straight away.")
                RhythmChips(id: "\(id(p))-ramp", options: [0, 10, 20, 30].map { (value: $0, label: $0 == 0 ? "now" : "\($0) min") },
                            selected: p.rampMin) { m in editor.phase(p.id) { $0.rampMin = m } }
            }
        }
        .padding(.top, 4).padding(.bottom, 16)
    }
}

/// What the connected bed can do, in °C (the web app's `bedRange.ts`): Warmer and Cooler stop there.
func rhythmBedRange(_ snapshot: Snapshot?) -> ClosedRange<Double> {
    let h = snapshot?.household
    guard let low = h?.minC ?? h?.userMinC, let high = h?.maxC ?? h?.userMaxC,
          low.isFinite, high.isFinite, high > low else { return 10...45 }
    return low...high
}
