import SwiftUI
import EmberKit

/// Schedule of the Simple app (`Schedule` and `ScheduleCard` in `web/src/screens/SimpleApp.tsx`): for each rhythm its
/// bedtime, its wake-up time and the whole night a little cooler or warmer. An edit shows at once and is saved after a
/// moment by `model.rhythmEdits`, the same that saves the Rhythm tab's, which outlives this view.
struct SimpleScheduleView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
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
        return Screen(title: "Your schedule") {
            // TODO(solo): "at your bedtime" for a bed that can't notice someone getting in
            words("Your side cools down before bed and warms up gently before you wake. It starts when you get into bed.", "simple-schedule-about")
            if let list, list.isEmpty {
                words("No schedule yet. Ask the person who set up Ember & Tide to add one in Studio.", "simple-schedule-none")
            } else if let list {
                ForEach(list) { rhythm in
                    SimpleScheduleCard(person: me, rhythm: rhythm, limits: model.snapshot?.bedLimits ?? 10...45,
                                       pick: { picking = $0 }, tapped: { taps += 1 })
                }
            } else if couldNotLoad {
                words("Couldn't load your schedule right now.", "simple-schedule-load-error")
                Button("Try again") { Task { await load(me.id) } }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityIdentifier("simple-schedule-load-again")
            } else {
                words("Loading…", "simple-schedule-loading")
            }
            // TODO(solo): "the full app" in place of "Studio"
            Text("The exact temperatures through the night can be fine-tuned in Studio.")
                .font(.footnote).foregroundStyle(palette.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .refreshable { await load(me.id) }
        .sheet(item: $picking) { TimePickSheet(pick: $0, clock: Fmt.Clock(setting: me.settings.clock)) }
        .sensoryFeedback(.selection, trigger: taps)
        .task(id: me.id) { await load(me.id) }
        .onChange(of: model.connected) { _, now in
            // in touch again: what could not be saved is sent again
            if now { Task { await load(me.id, keepRefused: true) } }
        }
        // an edit still waiting for its moment is saved at once when the screen or the app is left, not lost
        .onChange(of: me.id) { before, _ in edits.flush(before) }
        .onChange(of: scenePhase) { _, now in
            if now == .active { Task { await load(me.id, keepRefused: true) } } else { edits.flush(me.id) }
        }
        .onDisappear { edits.flush(me.id) }
    }

    private func words(_ text: String, _ id: String) -> some View {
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
        } catch {
            if mine == loads { couldNotLoad = true }                      // only shows while there is nothing to show
        }
    }
}

/// One rhythm: when it is used, its two times, and its temperatures as a whole.
private struct SimpleScheduleCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let person: PersonView
    let rhythm: Rhythm
    let limits: ClosedRange<Double>
    let pick: (TimePick) -> Void
    let tapped: () -> Void
    /// Something was changed here since the screen opened.
    @State private var changed = false

    private var clock: Fmt.Clock { Fmt.Clock(setting: person.settings.clock) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rhythm.name).font(.body.weight(.medium))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("simple-rhythm-\(rhythm.id)")
                Text(WorkDays.rhythmNights(days: rhythm.days, nights: rhythm.nights))
                    .font(.footnote).foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("simple-nights-\(rhythm.id)")
            }
            .padding(.bottom, 12)
            RowLine()
            time("Bedtime", "bedtime", rhythm.schedule.bedtime) { r, hm in r.moveBedtime(to: hm) }
            RowLine()
            time("Wake up", "wake", rhythm.schedule.wake) { r, hm in r.schedule.wake = hm }
            RowLine()
            overall
            if !status.isEmpty {
                Text(status).font(.footnote).foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .accessibilityIdentifier("simple-status-\(rhythm.id)")
            }
        }
        .card(palette)
        .asGroup("simple-schedule-\(rhythm.id)")
    }

    private func change(_ change: (inout Rhythm) -> Void) {
        model.rhythmEdits.edit(person.id, rhythm.id, change)
        changed = true
        tapped()
    }

    /// "Saving…" from an edit until the server has it, as on the web.
    private var status: String {
        if let problem = model.rhythmEdits.problem(person.id, rhythm.id) { return "Couldn't save: \(problem.why)" }
        guard changed else { return "" }
        return model.rhythmEdits.unsaved(person.id) ? "Saving…" : "Saved"
    }

    /// A time of day: tap it for a wheel.
    private func time(_ label: String, _ id: String, _ value: String, _ set: @escaping (inout Rhythm, String) -> Void) -> some View {
        let shown = Fmt.hm12(value, style: clock)
        let wheel = TimePick(id: "simple-\(id)-\(rhythm.id)", title: label, start: value) { hm in
            change { set(&$0, hm) }
        }
        return BesideOrBelow {
            Text(label).font(.body)
        } control: {
            Button { pick(wheel) } label: {
                Text(shown).font(.title3).monospacedDigit().foregroundStyle(palette.text)
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(label), \(rhythm.name), \(shown)")
            .accessibilityHint("Opens a wheel to pick the time")
            .accessibilityIdentifier("simple-\(id)-\(rhythm.id)")
        }
    }

    private var overall: some View {
        let fahrenheit = person.settings.fahrenheit
        let step = Fmt.stepC(fahrenheit: fahrenheit)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Overall temperature").font(.body)
                Text("Coolest part of the night \(Fmt.temp(rhythm.coolestC, fahrenheit: fahrenheit))")
                    .font(.footnote).foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("simple-coolest-\(rhythm.id)")
            }
            HStack(spacing: 10) {
                shift("Cooler", "minus", palette.cool, -step)
                shift("Warmer", "plus", palette.warm, step)
            }
        }
        .padding(.top, 12)
    }

    private func shift(_ name: String, _ symbol: String, _ tint: Color, _ deltaC: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            change { $0.shiftTemperatures(by: deltaC, limits: limits) }
        } label: {
            Label(name, systemImage: symbol).font(.callout).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(palette.bg, in: shape)
                .overlay(shape.strokeBorder(palette.line2, lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name), \(rhythm.name)")
        .accessibilityIdentifier("simple-\(name.lowercased())-\(rhythm.id)")
    }
}
