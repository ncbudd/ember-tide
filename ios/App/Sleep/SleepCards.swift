import SwiftUI
import Charts
import EmberKit

// The cards under the charts: the ring's own verdict, naps, the check-in, and what happened when.

/// What the ring (or another wearable with a nightly verdict of its own) said, and a month of temperature.
struct SleepRingCard: View {
    @Environment(\.palette) private var palette
    let ring: RingNight
    let fahrenheit: Bool
    let date: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(SleepWords.ringTitle(ring.device)).accessibilityIdentifier("ring-title")
            let lines = ring.lines ?? []
            ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                if i > 0 { RowLine() }
                Row(title: l.label ?? "", detail: l.note) {
                    Text(SleepWords.ringValue(l, fahrenheit: fahrenheit))
                        .font(.body).monospacedDigit().foregroundStyle(tone(l.tone))
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("ring-\(l.key ?? "")")
                }
            }
            if let trend = ring.trend, trend.count >= 5 { SleepRingTrend(trend: trend, fahrenheit: fahrenheit, date: date) }
        }
        .card(palette)
    }

    private func tone(_ t: String?) -> Color {
        t == "good" ? palette.good : t == "warn" ? palette.warn : palette.text
    }
}

/// A month of "temperature against your normal": a dot per night, the normal as a line, about normal as a band.
private struct SleepRingTrend: View {
    @Environment(\.palette) private var palette
    let trend: [RingPoint]
    let fahrenheit: Bool
    let date: String

    var body: some View {
        let most = max(1, trend.map { abs($0.c) }.max() ?? 1) * 1.08
        let last = Double(trend.count) - 0.5
        VStack(alignment: .leading, spacing: 6) {
            Text("Temperature, last \(trend.count) nights").font(.subheadline)
            Chart {
                RectangleMark(xStart: .value("From", -0.5), xEnd: .value("To", last), yStart: .value("Low", -0.5), yEnd: .value("High", 0.5))
                    .foregroundStyle(palette.good.opacity(0.14))
                RuleMark(y: .value("Normal", 0.0)).foregroundStyle(palette.mute).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                ForEach(Array(trend.enumerated()), id: \.offset) { i, p in
                    LineMark(x: .value("Night", Double(i)), y: .value("Temperature", p.c))
                        .foregroundStyle(palette.acc.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }
                ForEach(Array(trend.enumerated()), id: \.offset) { i, p in
                    if p.date == date {
                        PointMark(x: .value("Night", Double(i)), y: .value("Temperature", p.c)).symbolSize(130).foregroundStyle(palette.text)
                    }
                    PointMark(x: .value("Night", Double(i)), y: .value("Temperature", p.c))
                        .symbolSize(p.date == date ? 60 : 22).foregroundStyle(p.c >= 1 ? palette.warn : palette.acc)
                }
            }
            .chartXScale(domain: -0.5...last)
            .chartYScale(domain: -most...most)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 100)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SleepWords.trendLabel(trend, fahrenheit: fahrenheit))
            .accessibilityIdentifier("ring-trend")
            Note("Compared with your normal (dashed line); the shaded band is about normal. A slow rise and fall over a few weeks is usually your cycle; a sudden spike is usually illness, alcohol or a late meal.")
        }
        .padding(.top, 6)
    }
}

/// Naps on the day before the night, and that day's sleep in all.
struct SleepNapsCard: View {
    @Environment(\.palette) private var palette
    let naps: [SleepNap]
    let night: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(SleepWords.napsTitle(naps.count)).accessibilityIdentifier("naps-title")
            ForEach(Array(naps.enumerated()), id: \.offset) { i, n in
                if i > 0 { RowLine() }
                Row(title: n.when ?? "", detail: n.whereWhy ?? n.device.map { "From \($0)" }) {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(n.asleepMin.flatMap { $0 == 0 ? nil : SleepWords.nap($0) } ?? "—").font(.body).monospacedDigit()
                        if let spot = place(n.where) { Text(spot).font(.footnote).foregroundStyle(palette.mute) }
                    }
                    .multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
            Note(SleepWords.napsTotal(naps, night: night)).accessibilityIdentifier("naps-total")
        }
        .card(palette)
    }

    private func place(_ w: String?) -> String? { w == "bed" ? "on the bed" : w == "away" ? "away from the bed" : nil }
}

/// How the night felt: the temperature, how rested, and a note in the person's own words.
struct SleepCheckIn: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let night: SleepNight
    let state: SleepNightState
    @State private var note: String
    @FocusState private var writing: Bool
    /// On its way from the button above the keyboard.
    @State private var sending = false

    init(night: SleepNight, state: SleepNightState) {
        self.night = night
        self.state = state
        _note = State(initialValue: night.feedback?.note ?? "")
    }

    private var saved: String { night.feedback?.note ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(night.voice?.checkin ?? "How was the temperature?").font(.body).accessibilityIdentifier("check-in-question")
            SleepFlow {
                ForEach(SleepWords.feels, id: \.self) { f in
                    SleepChip(label: SleepWords.feelNames[f] ?? f, on: night.feedback?.temp == f) { rate(temp: f) }
                        .accessibilityIdentifier("feel-\(f)")
                }
            }
            Text("How rested do you feel?").font(.body).padding(.top, 4)
            SleepFlow {
                ForEach(1...5, id: \.self) { k in
                    SleepChip(label: SleepWords.restedNames[k - 1], on: night.feedback?.rested == k) { rate(rested: k) }
                        .accessibilityIdentifier("rested-\(k)")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Anything else?").font(.body)
                Note("In your own words, like \"woke up hot around 3\" or \"feet were cold\".")
            }
            .padding(.top, 4)
            TextField("", text: $note, prompt: Text("How do you feel?").foregroundStyle(palette.faint), axis: .vertical)
                .lineLimit(3...10)
                .font(.body).foregroundStyle(palette.text)
                .focused($writing)
                // Return starts a new line, and a button under the field would be behind the keyboard: while the
                // person writes, the one to save with is above the keys
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        if writing {
                            Spacer()
                            Button(note == saved ? "Done" : "Save note") {
                                guard note != saved else { return writing = false }
                                Task {
                                    sending = true
                                    await saveNote()
                                    sending = false
                                }
                            }
                            .fontWeight(.semibold)
                            .accessibilityIdentifier("sleep-note-keys")
                        }
                    }
                }
                .padding(12)
                .background(palette.bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                .accessibilityLabel("Anything else?")
                .accessibilityIdentifier("sleep-note")
                .onChange(of: note) { _, now in if now.count > 2000 { note = String(now.prefix(2000)) } }
                .onChange(of: saved) { before, now in if note == before { note = now } }
            if note != saved && !writing && !sending {
                BusyButton(action: saveNote) { _ in Text("Save note") }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("sleep-note-save")
            }
        }
        .card(palette)
        .sensoryFeedback(.selection, trigger: night.feedback)
    }

    private func rate(temp: String? = nil, rested: Int? = nil) {
        Task { model.say(await state.rate(night.date, temp: temp, rested: rested) ? "Thanks. That helps tune your nights." : "Couldn't save that") }
    }

    private func saveNote() async {
        writing = false
        model.say(await state.rate(night.date, note: note) ? "Saved. It's used when tuning your nights." : "Couldn't save that")
    }
}

/// "The night": what happened, in order.
struct SleepMoments: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 66
    @ScaledMetric(relativeTo: .footnote) private var symbolWidth: CGFloat = 22
    let moments: [SleepMoment]
    let fahrenheit: Bool
    let tz: String?
    let clock: Fmt.Clock

    var body: some View {
        Fold(id: "sleep.moments", title: "The night", summary: SleepWords.momentsSummary(moments.count), defaultOpen: true) {
            if moments.isEmpty {
                Note("A quiet night: nothing changed.").accessibilityIdentifier("moments-none")
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(moments.enumerated()), id: \.offset) { i, m in
                        if i > 0 { RowLine() }
                        row(m).accessibilityIdentifier("moment-\(i)")
                    }
                }
            }
        }
    }

    private func row(_ m: SleepMoment) -> some View {
        let said = SleepWords.moment(m, fahrenheit: fahrenheit)
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return layout {
            Text(Fmt.clock(m.ts, tz: tz, style: clock)).font(.footnote).monospacedDigit().foregroundStyle(palette.mute)
                .frame(minWidth: size.isAccessibilitySize ? 0 : timeWidth, alignment: .leading)
                .padding(.top, 2)
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: Self.symbol(m)).font(.footnote).foregroundStyle(palette.mute)
                    .frame(width: symbolWidth).padding(.top, 2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(said.title).font(.subheadline)
                    if let detail = said.detail { Text(detail).font(.footnote).foregroundStyle(palette.mute) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private static func symbol(_ m: SleepMoment) -> String {
        switch m.kind ?? "" {
        case "rhythm_started", "rhythm_restarted": return "bed.double"
        case "room_cold": return "thermometer.snowflake"
        case "sleep": return "moon.zzz"
        case "active": return "eye"
        case "out_of_bed": return "figure.walk"
        case "corrected_stretch", "rhythm_changed": return "pencil"
        case "hot_flash": return "snowflake"
        case "cold_flash": return "sun.max"
        case "adjust": return "plusminus"
        case "adjust_cleared": return "arrow.counterclockwise"
        case "tonight_skip": return "power"
        case "tonight_end": return "stop"
        case "tonight_resume", "tonight_start_now": return "play"
        case "tonight_pause": return "pause"
        case "home_changed": return "house"
        case "pet": return "pawprint"
        default: return "circle"
        }
    }
}
