import SwiftUI
import UIKit
import EmberKit

/// The Rhythm tab (`web/src/screens/RhythmScreen.tsx`): when a night starts and ends, how the bed gets ready for it,
/// and the temperature of each phase. An edit shows at once and is saved after a moment by `model.rhythmEdits`, which
/// outlives this view.
struct RhythmView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var chosen: String?
    @State private var openPhase: String?
    @State private var couldNotLoad = false
    @State private var loads = 0
    @State private var picking: TimePick?
    @State private var taps = 0

    var body: some View {
        if let me = model.me { screen(me) }
    }

    private func screen(_ me: PersonView) -> some View {
        let edits = model.rhythmEdits
        let list = edits.rhythms(me.id)
        let shown = list.flatMap { all in all.first { $0.id == chosen } ?? all.first }
        return Screen(title: "Rhythm") {
            if let list, let shown {
                loaded(shown, of: list, me)
            } else if list != nil {
                quiet("No rhythm yet. Run first-time setup again from Settings, or make one in Studio's Rhythm editor.", "rhythm-none")
            } else if couldNotLoad {
                quiet("Couldn't load your rhythm right now.", "rhythm-load-error")
                Button("Try again") { Task { await load(me.id) } }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityIdentifier("rhythm-load-again")
            } else {
                quiet("Loading your rhythm…", "rhythm-loading")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let list, let problem = notSaved(me.id, list, first: shown?.id) {
                NotSavedBar(problem: problem) { await load(me.id) }
            }
        }
        .refreshable { await load(me.id) }
        .sheet(item: $picking) { TimePickSheet(pick: $0, clock: Fmt.Clock(setting: me.settings.clock)) }
        .sensoryFeedback(.selection, trigger: taps)
        .task(id: me.id) { await load(me.id) }
        .onChange(of: model.connected) { _, now in
            // in touch again: what could not be saved is sent again, and what changed elsewhere meanwhile is shown
            if now { Task { await load(me.id, keepRefused: true) } }
        }
        .onChange(of: me.id) { before, _ in edits.flush(before) }
        .onChange(of: scenePhase) { _, now in
            if now == .active { Task { await load(me.id, keepRefused: true) } } else { edits.flush(me.id) }
        }
        .onDisappear { edits.flush(me.id) }
    }

    private func quiet(_ text: String, _ id: String) -> some View {
        Text(text).font(.body).foregroundStyle(palette.mute)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }

    /// Fetch this person's rhythms; an edit that is not saved yet stays on top and is sent again.
    private func load(_ person: String, keepRefused: Bool = false) async {
        loads += 1
        let mine = loads
        couldNotLoad = false
        do {
            try await model.rhythmEdits.load(person, keepRefused: keepRefused)
            let list = model.rhythmEdits.rhythms(person) ?? []
            if !list.contains(where: { $0.id == chosen }) { chosen = model.me?.schedule?.rhythmId ?? list.first?.id }
        } catch {
            if mine == loads { couldNotLoad = true }                      // only shows while there is nothing to show
        }
    }

    private func notSaved(_ person: String, _ list: [Rhythm], first shown: String?) -> RhythmEdits.Problem? {
        let edits = model.rhythmEdits
        return shown.flatMap { edits.problem(person, $0) } ?? list.lazy.compactMap { edits.problem(person, $0.id) }.first
    }

    // MARK: The rhythm

    @ViewBuilder
    private func loaded(_ r: Rhythm, of list: [Rhythm], _ me: PersonView) -> some View {
        let tonight = me.schedule?.rhythmId == r.id
        let clock = Fmt.Clock(setting: me.settings.clock)
        let editor = RhythmEditor(edits: model.rhythmEdits, person: me.id, shown: r) { taps += 1 }

        VStack(alignment: .leading, spacing: 2) {
            Text(r.name).font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("rhythm-name")
            RhythmFlow(spacing: 10, lineSpacing: 0) {
                Text(WorkDays.rhythmNights(days: r.days, nights: r.nights) + (tonight ? " · tonight" : ""))
                    .font(.footnote).foregroundStyle(palette.mute)
                    .accessibilityIdentifier("rhythm-nights")
                if !(r.nights ?? "").isEmpty { SettingLink(id: "workdays", label: "Work days") }
            }
        }

        if list.count > 1 { chooser(list, r.id) }

        SectionHeader("Bedtime and wake")
        RhythmTimesCard(r: r, clock: clock, editor: editor) { picking = $0 }

        SectionHeader("Phases · tap one to change it")
        RhythmPhasesCard(r: r, now: tonight ? me.night.phaseId : nil, fahrenheit: me.settings.fahrenheit, clock: clock,
                         range: model.snapshot?.bedLimits ?? 10...45, open: $openPhase, editor: editor) { picking = $0 }

        studioNote                                                        // TODO(solo): there is no Studio on a phone alone
    }

    /// Two or three rhythms side by side, more of them (or large text) in as many lines as they need.
    @ViewBuilder
    private func chooser(_ list: [Rhythm], _ shown: String) -> some View {
        Group {
            if list.count <= 3 && !textSize.isAccessibilitySize {
                Choice(options: list.map { (value: $0.id, label: $0.name) },
                       selection: Binding(get: { shown }, set: { chosen = $0; taps += 1 }))
            } else {
                RhythmChips(id: "rhythm", options: list.map { (value: $0.id, label: $0.name) }, selected: shown) {
                    chosen = $0
                    taps += 1
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rhythm")
    }

    /// The whole sentence is the link, so it is easy to hit.
    @ViewBuilder
    private var studioNote: some View {
        let words = Text("This is the same rhythm as in \(Text("Studio").underline().foregroundStyle(palette.acc)): a change in one shows in the other. Studio has more, such as what each phase starts from and past nights to compare with.")
            .font(.footnote).foregroundStyle(palette.mute)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44)
        if let studio = URL(string: model.session.server + "/studio/rhythm") {
            Link(destination: studio) { words }.accessibilityIdentifier("rhythm-studio")
        } else {
            words
        }
    }
}

/// The rhythm on the screen: changes go to its newest copy, never to an older one a view may still hold.
@MainActor
struct RhythmEditor {
    let edits: RhythmEdits
    let person: String
    let shown: Rhythm
    let tapped: () -> Void

    var latest: Rhythm { edits.rhythm(person, shown.id) ?? shown }

    func change(_ change: (inout Rhythm) -> Void) {
        edits.edit(person, shown.id, change)
        tapped()
    }

    func phase(_ id: String, _ change: (inout Rhythm.Phase) -> Void) {
        self.change { r in
            guard let i = r.phases.firstIndex(where: { $0.id == id }) else { return }
            change(&r.phases[i])
        }
    }
}

/// The newest edits are not on the server: why, and a way to try again (not when the server said no: then only
/// another edit helps). It floats above the tabs, so the buttons being tapped stay where they are.
private struct NotSavedBar: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let problem: RhythmEdits.Problem
    let again: () async -> Void

    private var words: String { "Couldn't save: \(problem.why)" }

    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Text(words).font(.subheadline.weight(.medium)).foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("rhythm-not-saved")
            if !problem.refused {
                BusyButton(action: again) { busy in Text("Try again").opacity(busy ? 0.5 : 1) }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("rhythm-save-again")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(minHeight: 56)
        .background(palette.raise, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(palette.bad, lineWidth: 1))
        .frame(maxWidth: 560)
        .padding(.horizontal, 18).padding(.bottom, 8)
        .onChange(of: words, initial: true) { _, now in UIAccessibility.post(notification: .announcement, argument: now) }
    }
}
