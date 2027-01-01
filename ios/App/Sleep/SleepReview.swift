import SwiftUI
import EmberKit

/// The review of one night: how it felt, what the review says and on what it is based, tonight's suggestions (only
/// for the night that just ended), and what was changed from it.
struct SleepReviewPart: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    let person: String
    let date: String?
    let label: String
    /// Changes when the person comes back to this screen: read it again.
    let visit: Int
    let older: String?
    let newer: String?
    let go: (String) -> Void

    @State private var page: ReviewPage?
    @State private var failed = false
    @State private var refused: String?                 // the server keeps this review to its person
    @State private var why = false
    @State private var done: [String: String] = [:]
    /// What was applied here, as it was then: the server words the same suggestion anew from the changed rhythm.
    @State private var kept: [String: ReviewSuggestion] = [:]
    @State private var worked = 0

    private var clock: Fmt.Clock { .init(setting: model.me?.settings.clock) }
    private var fahrenheit: Bool { model.me?.settings.fahrenheit ?? true }
    private var path: String { "/api/people/\(person)" }
    /// What to read: another night, or the same one once more.
    private var wanted: String { "\(person) \(date ?? "") \(visit)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SleepDayNav(title: label, sub: date == nil ? " " : "night of", older: older, newer: newer, go: go)
            // the night before stays up until the one asked for is here
            if let page, !failed || date == nil || page.date == date {
                if page.hasData { felt(page) }
                review(page)
                if page.last { suggestions(page) }
                if !page.applied.isEmpty { applied(page) }
            } else if failed, let refused {
                Note(refused).accessibilityIdentifier("sleep-refused")
            } else if failed {
                SleepRetry("Couldn't load your nights right now.") { await load() }
            } else {
                Note("Loading…")
            }
        }
        .task(id: wanted) { await load() }
        .task(id: "\(date ?? "") \(page?.reviewing == true)") {
            // the review is being written: look again every half minute
            while page?.reviewing == true {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Task.isCancelled { return }
                await load()
            }
        }
        .onChange(of: date) {
            done = [:]
            kept = [:]
            why = false
        }
        .sensoryFeedback(.selection, trigger: page?.feel)
        .sensoryFeedback(.success, trigger: worked)
    }

    private func load() async {
        let asked = date
        await model.rhythmEdits.settled(person)                        // the suggestions are worked out from the rhythm
        do {
            let answer = try await model.api.json("GET", "\(path)/review" + (asked.map { "?date=\($0)" } ?? ""))
            guard asked == date, !Task.isCancelled else { return }
            guard let p = ReviewPage(answer) else { failed = true; return }
            page = p
            failed = false
            refused = nil
        } catch {
            guard asked == date, !Task.isCancelled else { return }
            refused = Refusal.sentence(error)
            failed = true
        }
    }

    // MARK: How it felt

    private func felt(_ p: ReviewPage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("How it felt")
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                ForEach(SleepWords.feels, id: \.self) { f in
                    let on = p.feel == f
                    Button { Task { await feel(f) } } label: {
                        Text(SleepWords.feelNames[f] ?? f)
                            .font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(on ? palette.acc : palette.text)
                            .background(on ? palette.acc.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? palette.acc : palette.line2, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("review-feel-\(f)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("How did the temperature feel?")
            Text(p.feel.flatMap { SleepWords.feelSaved[$0] } ?? "Tap how it felt. It tunes Autopilot.")
                .font(.footnote).foregroundStyle(p.feel == nil ? palette.mute : palette.good)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review-feel-said")
        }
        .card(palette)
    }

    private func feel(_ f: String) async {
        guard let p = page else { return }
        page?.feel = f
        do {
            _ = try await model.api.json("POST", "\(path)/feedback", body: ["date": .string(p.date), "temp": .string(f)])
        } catch {
            if page?.date == p.date { page?.feel = p.feel }            // not saved, so not shown as if it were
            model.say("Couldn't save that")
        }
    }

    // MARK: What it says

    private func review(_ p: ReviewPage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Review")
            if let answer = p.answer {
                Text(answer).font(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled).accessibilityIdentifier("review-text")
                if !p.basis.isEmpty {
                    Button(why ? "Hide what this is based on" : "What is this based on?") { withAnimation(.easeOut(duration: 0.18)) { why.toggle() } }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("review-why")
                    if why {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(p.basis.enumerated()), id: \.offset) { i, b in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("•").accessibilityHidden(true)
                                    Text(b).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("review-basis-\(i)")
                                }
                            }
                        }
                        .font(.footnote).foregroundStyle(palette.mute)
                    }
                }
                if let by = p.writtenBy { Note("Written by \(by)").accessibilityIdentifier("review-by") }
            } else {
                Note(p.reviewing ? "Reviewing your night… This fills in by itself in a minute or two."
                     : !p.reviewOn ? "Morning reviews are off. Turn them on in Studio → Autopilot (\"Every morning\")."
                     : "No review for this night.")
                    .accessibilityIdentifier("review-none")
            }
        }
        .card(palette)
    }

    // MARK: Tonight's suggestions

    /// Without those already applied from this night: a server before 0.1.56 still offers them, another step further,
    /// and a second tap would change the bed twice. What was applied on this screen stays on it, saying so; a newer
    /// server no longer sends it, so it is put back from what was kept.
    private func open(_ p: ReviewPage) -> [ReviewSuggestion] {
        let applied = Set(p.applied.map(\.id))
        let offered = p.suggestions.compactMap { s in kept[s.id] ?? (applied.contains(s.id) ? nil : s) }
        let shown = Set(offered.map(\.id))
        let gone = kept.values.filter { !shown.contains($0.id) }.sorted { $0.id < $1.id }
        return gone + offered
    }

    @ViewBuilder private func suggestions(_ p: ReviewPage) -> some View {
        let list = open(p)
        SectionHeader("Suggestions for tonight")
        if list.isEmpty {
            Note(p.applied.isEmpty ? "Nothing to change tonight." : "Nothing else to change tonight.").accessibilityIdentifier("suggestions-none")
        }
        ForEach(list) { s in
            VStack(alignment: .leading, spacing: 8) {
                Text(s.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                if let line = SleepWords.change(s.proposal, fahrenheit: fahrenheit, style: clock) {
                    Text(line).font(.subheadline.weight(.semibold)).foregroundStyle(palette.warm).accessibilityIdentifier("change-\(s.id)")
                }
                Text(s.detail).font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
                if let said = done[s.id] {
                    Text(said).font(.subheadline).foregroundStyle(palette.good).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("done-\(s.id)")
                } else {
                    VStack(spacing: 8) {
                        BusyButton { await apply(s) } label: { _ in Text("Apply") }
                            .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("apply-\(s.id)")
                        BusyButton { await putAway(s, forever: false) } label: { _ in Text("Not now") }
                            .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("later-\(s.id)")
                        if s.source != "guide" {
                            BusyButton { await putAway(s, forever: true) } label: { _ in Text("Don't suggest this") }
                                .buttonStyle(LinkButtonStyle()).accessibilityIdentifier("never-\(s.id)")
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .card(palette)
        }
    }

    private func apply(_ s: ReviewSuggestion) async {
        await model.rhythmEdits.settled(person)                        // or an edit on its way would write over the change
        do {
            _ = try await model.api.json("POST", "\(path)/insights/apply", body: ["proposal": s.proposal, "insight_id": .string(s.id), "source": .string(s.source)])
            kept[s.id] = s
            done[s.id] = "Applied for tonight"
            worked += 1
            await load()
        } catch { model.say("Couldn't do that: \(error.localizedDescription)") }
    }

    private func putAway(_ s: ReviewSuggestion, forever: Bool) async {
        do {
            if s.source == "guide" {
                _ = try await model.api.json("POST", "\(path)/insights/dismiss", body: ["id": .string(s.id), "sig": .string(SleepWords.signature(s.proposal))])
            } else {
                _ = try await model.api.json("POST", "\(path)/autopilot/suggestions/\(s.id)/dismiss", body: ["forever": .bool(forever)])
            }
            done[s.id] = SleepWords.putAway(s, forever: forever)
        } catch { model.say("Couldn't do that: \(error.localizedDescription)") }
    }

    // MARK: What was changed from it

    private func applied(_ p: ReviewPage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader("Changed from this night")
            ForEach(Array(p.applied.enumerated()), id: \.element.id) { i, a in
                if i > 0 { RowLine() }
                Row(title: a.change ?? "A suggestion was applied") {
                    if a.canUndo {
                        BusyButton { await undo(a) } label: { _ in
                            Text("Undo").font(.subheadline.weight(.medium))
                                .padding(.horizontal, 16).frame(minHeight: 44)
                                .background(palette.raise, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("undo-\(a.id)")
                    }
                }
            }
            Note(p.applied.contains(where: \.canUndo) ? "Changes can be undone here for 7 days, or changed any time under Rhythm." : "Change it any time under Rhythm.")
        }
        .card(palette)
    }

    private func undo(_ a: ReviewApplied) async {
        await model.rhythmEdits.settled(person)
        do {
            let r = try await model.api.json("POST", "\(path)/insights/undo", body: ["insight_id": .string(a.id)])
            model.say("Undone: \(r["undone"].string ?? "")")
            done[a.id] = nil                                           // the suggestion can come back as new
            kept[a.id] = nil
            await load()
        } catch { model.say(error.localizedDescription) }
    }
}
