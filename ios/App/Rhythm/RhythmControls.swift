import SwiftUI
import EmberKit

// The controls of the Rhythm tab: times that move by a quarter of an hour (or to any minute, on a wheel) and chips.

/// A label with its control at the right, or under it (still at the right, by the thumb) when they do not fit beside
/// each other, and always with large text.
struct BesideOrBelow<Name: View, Control: View>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ViewBuilder var name: Name
    @ViewBuilder var control: Control

    var body: some View {
        Group {
            if textSize.isAccessibilitySize {
                below
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { name; Spacer(minLength: 0); control.layoutPriority(1) }
                    below
                }
            }
        }
        .padding(.vertical, 4)
        .frame(minHeight: 56)
    }

    private var below: some View {
        VStack(alignment: .leading, spacing: 4) { name; control.frame(maxWidth: .infinity, alignment: .trailing) }
    }
}

/// A label with a small "i" that explains it.
struct TipLabel: View {
    @Environment(\.palette) private var palette
    let text: String
    var muted = false
    let about: String
    let tip: String
    var body: some View {
        HStack(spacing: 0) {
            Text(text).font(.body).foregroundStyle(muted ? palette.mute : palette.text)
                .fixedSize(horizontal: false, vertical: true)
            RhythmTip(text: tip, label: about)
        }
    }
}

/// The shared `Tip`, in a popover as wide as the web app's: without a fixed width it is only as tall as one line, and
/// longer texts are cut off.
private struct RhythmTip: View {
    @Environment(\.palette) private var palette
    let text: String
    let label: String
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Image(systemName: "info.circle").font(.body).foregroundStyle(palette.mute)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint(text)
        .popover(isPresented: $showing) {
            Text(text).font(.subheadline).foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 260, alignment: .leading)
                .padding(16)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// Minus, a value, plus: one press is 15 minutes. `spoken` says what of, for VoiceOver.
struct QuarterStepper<Value: View>: View {
    @Environment(\.palette) private var palette
    let id: String
    let spoken: String
    let step: (Int) -> Void
    @ViewBuilder var value: Value

    var body: some View {
        HStack(spacing: 4) {
            button("minus", -15, "earlier")
            value
            button("plus", 15, "later")
        }
    }

    private func button(_ symbol: String, _ minutes: Int, _ way: String) -> some View {
        Button { step(minutes) } label: {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .foregroundStyle(palette.text)
                .background(palette.raise, in: Circle())
                .overlay(Circle().strokeBorder(palette.line2, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((spoken.isEmpty ? "" : spoken + " ") + "15 minutes \(way)")
        .accessibilityIdentifier("\(id)-\(way)")
    }
}

/// A time of day: a quarter of an hour earlier or later, or tap the time itself for a wheel.
struct TimeStepRow: View {
    @Environment(\.palette) private var palette
    @ScaledMetric(relativeTo: .body) private var valueWidth: CGFloat = 88
    let label: String
    let value: String
    let clock: Fmt.Clock
    let id: String
    var tip: String?
    var muted = false
    /// Change the time: is given how to get the new one from the newest one.
    let change: (@escaping (String) -> String) -> Void
    let pick: (TimePick) -> Void

    var body: some View {
        let shown = Fmt.hm12(value, style: clock)
        BesideOrBelow {
            if let tip {
                TipLabel(text: label, muted: muted, about: "About \(label.lowercased())", tip: tip)
            } else {
                Text(label).font(.body).foregroundStyle(muted ? palette.mute : palette.text)
            }
        } control: {
            QuarterStepper(id: id, spoken: label, step: { minutes in change { Rhythm.shifted($0, by: minutes) } }) {
                Button { pick(TimePick(id: id, title: label, start: value) { hm in change { _ in hm } }) } label: {
                    Text(shown).font(.body).monospacedDigit().foregroundStyle(palette.text)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(idealWidth: valueWidth, maxWidth: valueWidth, minHeight: 44)     // the buttons stay put
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label), \(shown)")
                .accessibilityHint("Opens a wheel to pick any time")
                .accessibilityIdentifier(id)
            }
        }
    }
}

/// A time being picked on a wheel.
struct TimePick: Identifiable {
    let id: String
    let title: String
    let start: String                    // "HH:MM"
    let set: (String) -> Void
}

struct TimePickSheet: View {
    let pick: TimePick
    let clock: Fmt.Clock
    @State private var date: Date

    /// Its own calendar, with a day that has all 24 hours wherever the phone is.
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return c
    }()

    init(pick: TimePick, clock: Fmt.Clock) {
        self.pick = pick
        self.clock = clock
        let parts = pick.start.split(separator: ":").compactMap { Int($0) }
        let minutes = parts.count >= 2 ? parts[0] * 60 + parts[1] : 0
        _date = State(initialValue: Date(timeIntervalSinceReferenceDate: Double(minutes) * 60))
    }

    /// The phone's language, with the person's choice of 12 or 24 hours.
    private var locale: Locale {
        guard clock != .auto else { return .current }
        var parts = Locale.Components(locale: .current)
        parts.hourCycle = clock == .twelve ? .oneToTwelve : .zeroToTwentyThree
        return Locale(components: parts)
    }

    var body: some View {
        SheetFrame(title: pick.title) {
            DatePicker(pick.title, selection: $date, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.calendar, Self.calendar)
                .environment(\.timeZone, Self.calendar.timeZone)
                .environment(\.locale, locale)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("time-wheel")
        }
        .presentationDetents([.medium])
        .onChange(of: date) { _, now in
            let t = Self.calendar.dateComponents([.hour, .minute], from: now)
            pick.set(String(format: "%02d:%02d", t.hour ?? 0, t.minute ?? 0))
        }
    }
}

/// A few choices in as many lines as they need, one of them chosen.
struct RhythmChips<Value: Hashable>: View {
    @Environment(\.palette) private var palette
    let id: String
    let options: [(value: Value, label: String)]
    let selected: Value
    let choose: (Value) -> Void

    var body: some View {
        RhythmFlow(spacing: 8, lineSpacing: 8) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selected
                Button { choose(option.value) } label: {
                    Text(option.label).font(.subheadline.weight(on ? .semibold : .regular))
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .frame(minWidth: 56, minHeight: 44)
                        .foregroundStyle(on ? palette.bg : palette.text)
                        .background(on ? palette.acc : palette.raise, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("\(id)-\(option.value)")
            }
        }
    }
}

/// Things in a line, going on to the next when it is full.
struct RhythmFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    private struct Line { var items: [(index: Int, size: CGSize)] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func lines(_ subviews: Subviews, _ width: CGFloat) -> [Line] {
        var all: [Line] = []
        var line = Line()
        for i in subviews.indices {
            var size = subviews[i].sizeThatFits(.unspecified)
            if size.width > width { size = subviews[i].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if !line.items.isEmpty && line.width + spacing + size.width > width {
                all.append(line)
                line = Line()
            }
            line.width += (line.items.isEmpty ? 0 : spacing) + size.width
            line.height = max(line.height, size.height)
            line.items.append((index: i, size: size))
        }
        if !line.items.isEmpty { all.append(line) }
        return all
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = lines(subviews, proposal.width ?? .infinity)
        return CGSize(width: all.map(\.width).max() ?? 0,
                      height: all.map(\.height).reduce(0, +) + CGFloat(max(0, all.count - 1)) * lineSpacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, bounds.width) {
            var x = bounds.minX
            for item in line.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + line.height / 2), anchor: .leading, proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }
}
