import SwiftUI
import EmberKit

/// The last thirty nights, newest first, each with its check-in, whether it was reviewed and what was applied from
/// it. Tapping one opens it.
struct SleepHistoryPart: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let person: String
    /// Changes when the person comes back to this screen: read it again.
    let visit: Int
    let open: (String, [SleepNight]) -> Void

    private enum Show: String, CaseIterable, Identifiable {
        case all, feel, applied
        var id: String { rawValue }
        var label: String { self == .all ? "All nights" : self == .feel ? "Checked in" : "With changes" }
    }
    @State private var nights: [SleepNight]?
    @State private var failed = false
    @State private var refused: String?                 // the server keeps these nights to their person
    @State private var show = Show.all

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let nights {
                content(nights.filter { $0.inProgress != true })
            } else if failed, let refused {
                Note(refused).accessibilityIdentifier("sleep-refused")
            } else if failed {
                SleepRetry("Couldn't load your nights right now.") { await load() }
            } else {
                Note("Loading…")
            }
        }
        .task(id: visit) { await load() }
        .sensoryFeedback(.selection, trigger: show)
    }

    private func load() async {
        do {
            let list = try await model.api.get("/api/people/\(person)/nights?count=30", as: [SleepNight].self)
            guard !Task.isCancelled else { return }
            nights = list
            failed = false
            refused = nil
        } catch { if !Task.isCancelled { refused = Refusal.sentence(error); failed = true } }
    }

    private func shown(_ over: [SleepNight]) -> [SleepNight] {
        switch show {
        case .all: return over
        case .feel: return over.filter { !($0.feedback?.temp ?? "").isEmpty }
        case .applied: return over.filter { ($0.applied ?? 0) > 0 }
        }
    }

    @ViewBuilder private func content(_ over: [SleepNight]) -> some View {
        if let average = SleepWords.historyAverage(over) { Note(average).accessibilityIdentifier("history-average") }
        let staged = Array(over.filter { $0.away != true }.prefix(14).reversed())
        if staged.contains(where: { ($0.stageTotals?.sum ?? 0) > 0 }) { SleepStageHistory(nights: staged) }
        SleepFlow {
            ForEach(Show.allCases) { s in
                SleepChip(label: s.label, on: show == s) { show = s }.accessibilityIdentifier("history-\(s.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
        let list = shown(over)
        VStack(alignment: .leading, spacing: 0) {
            if list.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Note("No nights here yet.").accessibilityIdentifier("history-none")
                    if show != .all { Button("Show all nights") { show = .all }.buttonStyle(SoftButtonStyle()).accessibilityIdentifier("history-show-all") }
                }
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, n in
                if i > 0 { RowLine() }
                Group {
                    if n.canOpen {
                        Button { open(n.date, over) } label: { SleepHistoryRow(night: n) }.buttonStyle(.plain)
                    } else {
                        SleepHistoryRow(night: n)              // not a button that is off: that would fade its words
                    }
                }
                .accessibilityIdentifier("history-night-\(n.date)")
            }
        }
        .card(palette)
    }
}

private struct SleepHistoryRow: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .title3) private var dayWidth: CGFloat = 40
    let night: SleepNight

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        HStack(spacing: 8) {
            layout {
                VStack(alignment: size.isAccessibilitySize ? .leading : .center, spacing: 1) {
                    Text(SleepTimes.dayNumber(night.date)).font(.title3.weight(.semibold))
                    Text(SleepTimes.weekday(night.date)).font(.caption2).textCase(.uppercase).foregroundStyle(palette.mute)
                }
                .frame(minWidth: size.isAccessibilitySize ? nil : dayWidth)
                VStack(alignment: .leading, spacing: 5) {
                    Text(SleepWords.historyLine(night)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    if hasTags {
                        SleepFlow(spacing: 6, lineSpacing: 4) {
                            if let feel = night.feedback?.temp, let name = SleepWords.feelNames[feel] { tag(name, feelColor(feel)) }
                            if night.reviewed == true { tag("Reviewed", nil) }
                            if let n = night.applied, n > 0 { tag("\(n) applied", palette.good) }
                        }
                    }
                }
                .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if night.canOpen {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.faint).accessibilityHidden(true)
            }
        }
        .foregroundStyle(night.canOpen ? palette.text : palette.mute)
        .padding(.vertical, 8)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var hasTags: Bool { SleepWords.feelNames[night.feedback?.temp ?? ""] != nil || night.reviewed == true || (night.applied ?? 0) > 0 }

    private var spoken: String {
        [night.label ?? SleepTimes.day(night.date), SleepWords.historyLine(night), SleepWords.feelNames[night.feedback?.temp ?? ""],
         night.reviewed == true ? "Reviewed" : nil, (night.applied ?? 0) > 0 ? "\(night.applied ?? 0) applied" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func feelColor(_ feel: String) -> Color { feel == "cold" ? palette.cool : feel == "warm" ? palette.warm : palette.good }

    /// The words in the text colour (they stay readable on every background), what they mean as a dot beside them.
    private func tag(_ text: String, _ color: Color?) -> some View {
        HStack(spacing: 5) {
            if let color { Circle().fill(color).frame(width: 7, height: 7) }
            Text(text).font(.caption).foregroundStyle(night.canOpen ? palette.text : palette.mute)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(palette.line, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Two weeks of minutes per stage, for devices that give only those.
private struct SleepStageHistory: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .caption2) private var wide: CGFloat = 26
    let nights: [SleepNight]               // oldest first, 14 at most
    private let tall: CGFloat = 86

    private func total(_ n: SleepNight) -> Double { n.stageTotals?.sum ?? 0 }

    var body: some View {
        let devices = Set(nights.filter { total($0) > 0 }.compactMap { n in (n.stageTotalsFrom ?? "").isEmpty ? nil : n.stageTotalsFrom })
        let from = devices.count == 1 ? devices.first : nil
        let title = from.map { "\($0) stage totals" } ?? "Stage totals"
        let scale = nights.reduce(1) { max($0, total($1)) }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.weight(.semibold)).accessibilityIdentifier("stage-history-title")
                Spacer(minLength: 8)
                Text("Last 14 nights").font(.footnote).foregroundStyle(palette.mute)
            }
            Group {
                if size.isAccessibilitySize {
                    ScrollView(.horizontal) { HStack(alignment: .bottom, spacing: 4) { ForEach(nights) { bar($0, scale).frame(width: wide) } } }
                        .scrollIndicators(.hidden).defaultScrollAnchor(.trailing)
                } else {
                    HStack(alignment: .bottom, spacing: 4) { ForEach(nights) { bar($0, scale).frame(maxWidth: .infinity) } }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(title) by night")
            SleepStageKey()
            Note("Nightly duration totals only; \(from.map { "\($0) does" } ?? "these devices do") not provide stage timing for this chart.")
        }
        .card(palette)
    }

    private func spoken(_ n: SleepNight) -> String {
        guard let t = n.stageTotals, t.sum > 0 else { return "\(n.label ?? n.date) · no stage totals" }
        return "\(n.label ?? n.date) · \(SleepWords.stageLabel(t, from: n.stageTotalsFrom))"
    }

    private func bar(_ n: SleepNight, _ scale: Double) -> some View {
        VStack(spacing: 4) {
            ZStack(alignment: .bottom) {
                palette.bg
                if let t = n.stageTotals, t.sum > 0 { SleepStageColumn(totals: t, scale: scale, tall: tall) }
            }
            .frame(width: 12, height: tall)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(SleepTimes.dayNumber(n.date)).font(.caption2).monospacedDigit().foregroundStyle(palette.mute).lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(n))
        .accessibilityIdentifier("stage-history-\(n.date)")
    }
}
