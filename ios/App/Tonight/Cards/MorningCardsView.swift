import SwiftUI
import EmberKit

/// The last morning cards seen per person while the app is open, so returning to Tonight shows them immediately
/// while refreshing quietly in the background.
@MainActor
private enum MorningFeedCache {
    static var feeds: [String: MorningFeed] = [:]
}

/// "This morning" on Tonight: last night in brief with the check-in, its review (shown at once as "Reviewing your
/// night…" and filled in when ready), and tonight's suggestions with their choices right on the card. Each card goes
/// away with a swipe or its × button, on every device (the server keeps it). Matches `web/src/components/MorningCards.tsx`.
struct MorningCardsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    let state: TonightState

    @State private var feed: MorningFeed?
    @State private var loadedFor: String?

    private var person: String { state.me.id }
    private var visible: Bool { Self.morningVisible(state.me.night.state) }
    private var working: Bool {
        feed?.cards.contains { $0.kind == "review" && $0.state == "working" } == true
    }

    /// The morning cards show between getting up and the next night starting.
    static func morningVisible(_ nightState: String?) -> Bool {
        nightState != "rhythm" && nightState != "out_of_bed_hold"
    }

    /// A phase's own name ("Fall asleep"), not its id ("fall_asleep").
    static func phaseLabel(_ id: String, phases: [PhaseView]) -> String {
        if let name = phases.first(where: { $0.id == id })?.name, !name.isEmpty { return name }
        let spaced = id.replacingOccurrences(of: "_", with: " ")
        guard let first = spaced.first else { return "" }
        return first.uppercased() + spaced.dropFirst()
    }

    private var late: Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = state.snap.tz.flatMap(TimeZone.init(identifier:)) ?? .current
        let hour = cal.component(.hour, from: Date(timeIntervalSince1970: state.snap.now))
        return hour >= 16
    }

    var body: some View {
        let activeFeed = loadedFor == person ? feed : MorningFeedCache.feeds[person]
        let title = late ? "Last night" : "This morning"

        Group {
            if visible, let activeFeed, !activeFeed.cards.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.text)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("morning-cards-title")
                        Spacer(minLength: 4)
                        Text("Swipe a card away when you're done")
                            .font(.caption)
                            .foregroundStyle(palette.faint)
                            .multilineTextAlignment(.trailing)
                    }

                    ForEach(activeFeed.cards) { card in
                        MorningCardShell(card: card, onAway: { away(card.id) }) {
                            switch card.kind {
                            case "night":
                                MorningNightBody(
                                    card: card,
                                    name: state.me.name,
                                    late: late,
                                    person: person,
                                    night: activeFeed.night,
                                    onFeel: { f in patch(card.id) { $0.feel = f } },
                                    onDone: { away(card.id) }
                                )
                            case "review":
                                MorningReviewBody(
                                    card: card,
                                    person: person,
                                    fahrenheit: state.fahrenheit,
                                    phases: state.me.phases ?? []
                                )
                            case "sugg":
                                MorningSuggBody(
                                    card: card,
                                    person: person,
                                    fahrenheit: state.fahrenheit,
                                    clockStyle: state.clockStyle,
                                    onLeft: { left in
                                        if left.isEmpty {
                                            away(card.id)
                                        } else {
                                            patch(card.id) { $0.items = left }
                                        }
                                    }
                                )
                            default:
                                EmptyView()
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
                .asGroup("morning-cards")
                .accessibilityLabel(title)
            }
        }
        .onChange(of: person, initial: true) { _, now in
            loadedFor = now
            feed = MorningFeedCache.feeds[now]
        }
        .task(id: "\(person)-\(visible)-\(working)") {
            guard visible else { return }
            let interval: UInt64 = working ? 30_000_000_000 : 120_000_000_000
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(nanoseconds: interval)
            }
        }
        .onChange(of: scenePhase) { _, now in
            if now == .active && visible { Task { await load() } }
        }
    }

    private func load() async {
        let targetPerson = person
        guard let json = try? await model.api.json("GET", "/api/people/\(targetPerson)/morning"),
              !Task.isCancelled, targetPerson == person,
              let parsed = MorningFeed(json) else { return }
        MorningFeedCache.feeds[targetPerson] = parsed
        loadedFor = targetPerson
        feed = parsed
    }

    private func updateFeed(_ transform: (inout MorningFeed) -> Void) {
        guard var current = (loadedFor == person ? feed : MorningFeedCache.feeds[person]) else { return }
        transform(&current)
        MorningFeedCache.feeds[person] = current
        loadedFor = person
        feed = current
    }

    private func away(_ id: String) {
        withAnimation(.easeOut(duration: 0.2)) {
            updateFeed { $0.cards.removeAll { $0.id == id } }
        }
        let targetPerson = person
        Task {
            _ = try? await model.api.json("POST", "/api/people/\(targetPerson)/morning/dismiss", body: ["id": .string(id)])
        }
    }

    private func patch(_ id: String, _ mutate: (inout MorningCard) -> Void) {
        updateFeed { f in
            guard let i = f.cards.firstIndex(where: { $0.id == id }) else { return }
            mutate(&f.cards[i])
        }
    }
}

// MARK: Card frame with swipe-to-dismiss and × button

private struct MorningCardShell<Content: View>: View {
    @Environment(\.palette) private var palette
    let card: MorningCard
    let onAway: () -> Void
    @ViewBuilder var content: Content

    @State private var offsetX: CGFloat = 0
    @State private var draggingHorizontal = false

    private var kick: (label: String, color: Color) {
        switch card.kind {
        case "night": return ("Last night", palette.warm)
        case "review": return ("Review", palette.cool)
        default: return ("Suggestion", palette.good)
        }
    }

    var body: some View {
        let countSuffix = card.kind == "sugg" && card.items.count > 1 ? " · \(card.items.count)" : ""
        let label = kick.label

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(kick.color).frame(width: 8, height: 8).accessibilityHidden(true)
                Text("\(label)\(countSuffix)")
                    .font(.caption.weight(.medium))
                    .textCase(.uppercase)
                    .tracking(0.8)
                    .foregroundStyle(palette.faint)
                Spacer(minLength: 4)
                Button(action: onAway) {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.mute)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -10)
                .padding(.trailing, -10)
                .accessibilityLabel("Put away: \(label)")
                .accessibilityIdentifier("morning-dismiss-\(card.id)")
            }

            content
        }
        .card(palette)
        .offset(x: offsetX)
        .opacity(max(0.25, 1.0 - Double(abs(offsetX)) / 240.0))
        .simultaneousGesture(
            DragGesture(minimumDistance: 24, coordinateSpace: .local)
                .onChanged { value in
                    let dx = value.translation.width, dy = value.translation.height
                    if !draggingHorizontal {
                        if abs(dx) > abs(dy) * 1.4 {
                            draggingHorizontal = true
                        } else {
                            return
                        }
                    }
                    offsetX = dx
                }
                .onEnded { value in
                    defer { draggingHorizontal = false }
                    guard draggingHorizontal else {
                        offsetX = 0
                        return
                    }
                    let dx = value.translation.width
                    let predicted = value.predictedEndTranslation.width
                    if abs(dx) > 90 || abs(predicted) > 160 {
                        withAnimation(.easeOut(duration: 0.18)) {
                            offsetX = dx >= 0 ? 320 : -320
                        }
                        onAway()
                    } else {
                        withAnimation(.easeOut(duration: 0.2)) {
                            offsetX = 0
                        }
                    }
                }
        )
        .asGroup("morning-card-\(card.id)")
        .accessibilityLabel(label)
        .accessibilityAction(named: "Put away") { onAway() }
    }
}

// MARK: Night summary & check-in card

private struct MorningNightBody: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let card: MorningCard
    let name: String
    let late: Bool
    let person: String
    let night: String
    let onFeel: (String?) -> Void
    let onDone: () -> Void

    @State private var dismissTask: Task<Void, Never>?

    private static let thanks: [String: String] = [
        "cold": "Noted: too cold. It tunes Autopilot.",
        "right": "Noted: just right.",
        "warm": "Noted: too warm. It tunes Autopilot.",
    ]

    private var heading: String {
        if late { return name == "Me" ? "Your night" : "Last night, \(name)" }
        return name == "Me" ? "Good morning" : "Good morning, \(name)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.title3.weight(.semibold))
                .foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("morning-night-title")

            let statsLayout = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            statsLayout {
                stat(SleepWords.hoursHistory(card.inBedMin), "in bed")
                if let settle = card.settleMin {
                    stat("\(SleepWords.number(settle)) min", "to settle")
                }
                stat(SleepWords.number(card.timesUp ?? 0), "times up")
            }

            Text(card.feel.flatMap { Self.thanks[$0] } ?? "How did the temperature feel?")
                .font(.footnote)
                .foregroundStyle(card.feel != nil ? palette.good : palette.faint)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("morning-feel-status")

            let feelLayout = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            feelLayout {
                ForEach(SleepWords.feels, id: \.self) { id in
                    let on = card.feel == id
                    Button {
                        Task { await pickFeel(id) }
                    } label: {
                        Text(SleepWords.feelNames[id] ?? id)
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(on ? palette.acc : palette.text)
                            .background(on ? palette.acc.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? palette.acc : palette.line2, lineWidth: 1))
                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("morning-feel-\(id)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("How did the temperature feel?")

            Button {
                model.openSleep(.night, night: night)
            } label: {
                Text("See the whole night ›")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.acc)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("morning-see-night")
        }
        .onDisappear { dismissTask?.cancel() }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(palette.text)
            Text(label).font(.caption).foregroundStyle(palette.mute)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func pickFeel(_ f: String) async {
        let previous = card.feel
        onFeel(f)
        dismissTask?.cancel()
        do {
            _ = try await model.api.json("POST", "/api/people/\(person)/feedback", body: ["date": .string(night), "temp": .string(f)])
        } catch {
            onFeel(previous)
            model.say("Couldn't save that")
            return
        }
        dismissTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if !Task.isCancelled { onDone() }
        }
    }
}

// MARK: Review card (working shimmer or ready)

private struct MorningReviewBody: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let card: MorningCard
    let person: String
    let fahrenheit: Bool
    let phases: [PhaseView]

    @State private var pulse = false

    var body: some View {
        if card.state == "working" {
            VStack(alignment: .leading, spacing: 10) {
                Text("Reviewing your night…")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.text)
                    .accessibilityIdentifier("morning-review-working")

                VStack(alignment: .leading, spacing: 8) {
                    shimmerBar(0.92)
                    shimmerBar(0.78)
                    shimmerBar(0.55)
                }
                .padding(.vertical, 2)
                .accessibilityHidden(true)
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                        pulse = true
                    }
                }

                Text("Usually ready a minute or two after you get up. This card fills in by itself.")
                    .font(.footnote)
                    .foregroundStyle(palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Your night, reviewed")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.text)
                    .accessibilityIdentifier("morning-review-title")

                if let answer = card.answer, !answer.isEmpty {
                    Text(answer)
                        .font(.subheadline)
                        .foregroundStyle(palette.text)
                        .lineSpacing(3)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("morning-review-text")
                }

                if let phaseId = card.proposal["phase_id"].string, !phaseId.isEmpty,
                   let to = card.proposal["to"].double {
                    SayAndDo {
                        Text("Suggested: \(MorningCardsView.phaseLabel(phaseId, phases: phases)) at \(Fmt.temp(to, fahrenheit: fahrenheit, digits: fahrenheit ? 0 : 1))")
                            .font(.footnote)
                            .foregroundStyle(palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("morning-review-proposal")
                    } buttons: {
                        BusyButton { await applyProposal() } label: { _ in Text("Apply") }
                            .buttonStyle(PillButtonStyle(filled: true))
                            .accessibilityIdentifier("morning-review-apply")
                    }
                }

                Button {
                    model.openSleep(.review)
                } label: {
                    Text("Read the review and why ›")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.acc)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("morning-review-more")
            }
        }
    }

    private func shimmerBar(_ fraction: CGFloat) -> some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.line2)
                .frame(width: geo.size.width * fraction, height: 12)
                .opacity(reduceMotion ? 0.7 : (pulse ? 1.0 : 0.45))
        }
        .frame(height: 12)
    }

    private func applyProposal() async {
        await model.rhythmEdits.settled(person)
        do {
            let res = try await model.api.json(
                "POST",
                "/api/people/\(person)/insights/apply",
                body: ["proposal": card.proposal, "source": "autopilot"]
            )
            model.say("Applied: \(res["applied"].string ?? "")")
        } catch {
            model.say("Couldn't apply: \(error.localizedDescription)")
        }
    }
}

// MARK: Suggestions card

private struct MorningSuggBody: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let card: MorningCard
    let person: String
    let fahrenheit: Bool
    let clockStyle: Fmt.Clock
    let onLeft: ([MorningSugg]) -> Void

    @State private var done: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(card.items.enumerated()), id: \.element.id) { idx, item in
                if idx > 0 { RowLine() }
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("morning-sugg-title-\(item.id)")

                    if let line = SleepWords.change(item.proposal, fahrenheit: fahrenheit, style: clockStyle) {
                        Text(line)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.warm)
                            .accessibilityIdentifier("morning-sugg-change-\(item.id)")
                    }

                    if !item.detail.isEmpty {
                        Text(item.detail)
                            .font(.subheadline)
                            .foregroundStyle(palette.mute)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let said = done[item.id] {
                        Text(said)
                            .font(.subheadline)
                            .foregroundStyle(palette.good)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("morning-sugg-done-\(item.id)")
                    } else {
                        FlowRow(spacing: 8, lineSpacing: 8) {
                            BusyButton { await apply(item) } label: { _ in Text("Apply") }
                                .buttonStyle(PillButtonStyle(filled: true))
                                .accessibilityIdentifier("morning-sugg-apply-\(item.id)")

                            Button("Not now") { later(item) }
                                .buttonStyle(PillButtonStyle())
                                .accessibilityIdentifier("morning-sugg-later-\(item.id)")

                            Button {
                                model.openSleep(.review)
                            } label: {
                                Text("Why? ›")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.acc)
                                    .padding(.horizontal, 6)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("morning-sugg-why-\(item.id)")
                        }
                    }
                }
            }
        }
    }

    private func apply(_ item: MorningSugg) async {
        await model.rhythmEdits.settled(person)
        do {
            _ = try await model.api.json(
                "POST",
                "/api/people/\(person)/insights/apply",
                body: ["proposal": item.proposal, "insight_id": .string(item.id), "source": .string(item.source)]
            )
            done[item.id] = "Added to your rhythm. Change it any time under Rhythm."
        } catch {
            model.say("Couldn't do that: \(error.localizedDescription)")
        }
    }

    private func later(_ item: MorningSugg) {
        onLeft(card.items.filter { $0.id != item.id })
        let targetPerson = person
        Task {
            if item.source == "guide" {
                _ = try? await model.api.json(
                    "POST",
                    "/api/people/\(targetPerson)/insights/dismiss",
                    body: ["id": .string(item.id), "sig": .string(SleepWords.signature(item.proposal))]
                )
            } else {
                _ = try? await model.api.json(
                    "POST",
                    "/api/people/\(targetPerson)/autopilot/suggestions/\(item.id)/dismiss",
                    body: ["forever": false]
                )
            }
        }
    }
}
