import SwiftUI
import EmberKit

/// "This morning" on Tonight: last night in brief with the check-in, its review (at once as "Reviewing your night…",
/// filled in when it is ready), and tonight's suggestions with their choices right on the card. Each card goes away with
/// a swipe or its ×, on every device. Like `web/src/components/MorningCards.tsx`.
struct MorningCardsView: View {
    @Environment(AppModel.self) private var model
    @Environment(TonightCards.self) private var cards
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let state: TonightState

    private var person: String { state.me.id }

    /// From 4 PM on it is no longer this morning, by the bed's clock.
    private var late: Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = state.snap.tz.flatMap(TimeZone.init(identifier:)) ?? .current
        return cal.component(.hour, from: Date(timeIntervalSince1970: state.snap.now)) >= 16
    }

    var body: some View {
        if state.betweenNights, let feed = cards.morning.feed(person), !feed.cards.isEmpty {
            let title = late ? "Last night" : "This morning"
            VStack(alignment: .leading, spacing: 10) {
                let head = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                head {
                    Text(title).font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("morning-title")
                    if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Text("Swipe a card away when you're done").font(.caption).foregroundStyle(palette.faint)
                }
                ForEach(feed.cards) { card in
                    MorningCardFrame(card: card) { Task { await cards.morning.putAway(card, person, model) } } content: {
                        switch card.kind {
                        case .night: MorningNight(card: card, night: feed.night, late: late, state: state)
                        case .review: MorningReview(card: card, state: state)
                        case .sugg: MorningSuggestions(card: card, state: state)
                        }
                    }
                    .showWhole(card.id == feed.cards.first?.id)
                }
            }
            .asGroup("morning-cards")
            .accessibilityLabel(title)
        }
    }
}

/// What every morning card has: its small heading with a coloured dot, and two ways to send it away.
private struct MorningCardFrame<Content: View>: View {
    @Environment(\.palette) private var palette
    let card: MorningCard
    let onAway: () -> Void
    @ViewBuilder var content: Content

    private var label: String {
        switch card.kind {
        case .night: "Last night"
        case .review: "Review"
        case .sugg: "Suggestion"
        }
    }
    private var dot: Color {
        switch card.kind {
        case .night: palette.warm
        case .review: palette.cool
        case .sugg: palette.good
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(dot).frame(width: 8, height: 8).accessibilityHidden(true)
                CardKicker(card.items.count > 1 ? "\(label) · \(card.items.count)" : label)
                Spacer(minLength: 4)
                Button(action: onAway) {
                    Image(systemName: "xmark").font(.subheadline.weight(.medium)).foregroundStyle(palette.mute)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -12).padding(.trailing, -12)
                .accessibilityLabel("Put away: \(label)")
                .accessibilityIdentifier("morning-away-\(card.kind.rawValue)")
            }
            content
        }
        .card(palette)
        .asGroup("morning-\(card.kind.rawValue)")
        .accessibilityLabel(label)
        .modifier(SwipeAway(onAway: onAway))
    }
}

/// "See the whole night ›": opens the place that has the rest.
private struct MoreLinkStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(palette.acc.opacity(configuration.isPressed ? 0.6 : 1))
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
    }
}

// MARK: The night

private struct MorningNight: View {
    @Environment(AppModel.self) private var model
    @Environment(TonightCards.self) private var cards
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let card: MorningCard
    let night: String
    let late: Bool
    let state: TonightState

    private static let question = "How did the temperature feel?"
    private static let thanks = ["cold": "Noted: too cold. It tunes Autopilot.", "right": "Noted: just right.",
                                 "warm": "Noted: too warm. It tunes Autopilot."]

    private var hello: String {
        let name = state.me.name
        if late { return name == "Me" ? "Your night" : "Last night, \(name)" }
        return name == "Me" ? "Good morning" : "Good morning, \(name)"
    }

    var body: some View {
        let large = textSize.isAccessibilitySize
        Text(hello).font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("morning-hello")
        let stats = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        stats {
            stat(SleepWords.hoursHistory(card.inBedMin), "in bed", id: "in-bed")
            if let settle = card.settleMin { stat("\(SleepWords.number(settle)) min", "to settle", id: "settle") }
            stat(SleepWords.number(card.timesUp), "times up", id: "times-up")
        }
        Text(card.feel.flatMap { Self.thanks[$0] } ?? Self.question)
            .font(.footnote).foregroundStyle(card.feel == nil ? palette.faint : palette.good)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("morning-felt")
        let choices = large ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        choices {
            ForEach(SleepWords.feels, id: \.self) { f in
                let on = card.feel == f
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                Button { feel(f) } label: {
                    Text(SleepWords.feelNames[f] ?? f)
                        .font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(on ? palette.acc : palette.text)
                        .background(on ? palette.acc.opacity(0.1) : .clear, in: shape)
                        .overlay(shape.strokeBorder(on ? palette.acc : palette.line2, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("morning-feel-\(f)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.question)
        Button("See the whole night ›") { model.openSleep(.night, night: night) }
            .buttonStyle(MoreLinkStyle())
            .accessibilityIdentifier("morning-see-night")
    }

    private func stat(_ value: String, _ what: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(what).font(.caption).foregroundStyle(palette.mute)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("morning-\(id)")
    }

    private func feel(_ f: String) {
        Task {
            // the Today note says how the night felt
            if await cards.morning.feel(f, card, night: night, state.me.id, model) { cards.today.again += 1 }
        }
    }
}

// MARK: Its review

private struct MorningReview: View {
    @Environment(AppModel.self) private var model
    @Environment(TonightCards.self) private var cards
    @Environment(\.palette) private var palette
    let card: MorningCard
    let state: TonightState

    /// "Suggested: Deep at 64°": the phase by its own name.
    private var suggested: String? {
        guard let id = card.proposal["phase_id"].string, !id.isEmpty, let to = card.proposal["to"].double else { return nil }
        let spaced = id.replacingOccurrences(of: "_", with: " ")
        let name = state.me.phases?.first(where: { $0.id == id })?.name ?? (spaced.prefix(1).uppercased() + spaced.dropFirst())
        return "Suggested: \(name) at \(Fmt.temp(to, fahrenheit: state.fahrenheit, digits: state.fahrenheit ? 0 : 1))"
    }

    var body: some View {
        if card.working {
            title("Reviewing your night…")
            Shimmer()
            Text("Usually ready a minute or two after you get up. This card fills in by itself.")
                .font(.footnote).foregroundStyle(palette.faint)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            title("Your night, reviewed")
            Text(card.answer).font(.subheadline).lineSpacing(3).lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("morning-review-text")
            if let suggested {
                SayAndDo {
                    Text(suggested).font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("morning-suggested")
                } buttons: {
                    BusyButton { await cards.morning.applyReview(card, state.me.id, model) } label: { _ in Text("Apply") }
                        .buttonStyle(PillButtonStyle(filled: true))
                        .accessibilityIdentifier("morning-review-apply")
                }
            }
            Button("Read the review and why ›") { model.openSleep(.review) }
                .buttonStyle(MoreLinkStyle())
                .accessibilityIdentifier("morning-read-review")
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("morning-review-title")
    }
}

/// Three grey lines where the review will be, breathing slowly unless motion is reduced.
private struct Shimmer: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var bright = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach([0.92, 0.78, 0.55], id: \.self) { share in
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.line2)
                        .frame(width: geo.size.width * share)
                }
                .frame(height: 12)
            }
        }
        .padding(.vertical, 2)
        .opacity(still || bright ? 1 : 0.45)
        .accessibilityHidden(true)
        .onAppear {
            guard !still else { return }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { bright = true }
        }
    }
}

// MARK: Tonight's suggestions

private struct MorningSuggestions: View {
    @Environment(AppModel.self) private var model
    @Environment(TonightCards.self) private var cards
    @Environment(\.palette) private var palette
    let card: MorningCard
    let state: TonightState

    private var person: String { state.me.id }

    var body: some View {
        ForEach(card.items) { s in
            if s.id != card.items.first?.id { RowLine().padding(.vertical, 2) }
            VStack(alignment: .leading, spacing: 8) {
                Text(s.title).font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("sugg-title-\(s.id)")
                if let change = SleepWords.change(s.proposal, fahrenheit: state.fahrenheit, style: state.clockStyle) {
                    Text(change).font(.subheadline.weight(.semibold)).foregroundStyle(palette.warm)
                        .accessibilityIdentifier("sugg-change-\(s.id)")
                }
                Text(s.detail).font(.subheadline).foregroundStyle(palette.mute)
                if cards.morning.isApplied(person, s) {
                    Text("Added to your rhythm. Change it any time under Rhythm.")
                        .font(.subheadline).foregroundStyle(palette.good)
                        .accessibilityIdentifier("sugg-applied-\(s.id)")
                } else {
                    FlowRow(spacing: 8, lineSpacing: 8) {
                        BusyButton {
                            await cards.morning.apply(s, person, model)
                            cards.today.again += 1
                        } label: { _ in Text("Apply") }
                            .buttonStyle(PillButtonStyle(filled: true))
                            .accessibilityIdentifier("sugg-apply-\(s.id)")
                        Button("Not now") { later(s) }
                            .buttonStyle(PillButtonStyle())
                            .accessibilityIdentifier("sugg-later-\(s.id)")
                        Button("Why? ›") { model.openSleep(.review) }
                            .buttonStyle(MoreLinkStyle())
                            .padding(.leading, 6)
                            .accessibilityIdentifier("sugg-why-\(s.id)")
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func later(_ s: ReviewSuggestion) {
        Task {
            await cards.morning.later(s, on: card, person, model)
            cards.today.again += 1                              // it may have been the Today note's too
        }
    }
}
