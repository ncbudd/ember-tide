import SwiftUI
import EmberKit

/// Autopilot: what it may do, how often its ideas show, and (when it is on) its limits.
struct SettingsAutopilot: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    let me: PersonView
    let ap: AutopilotPolicy

    private func change(_ edit: @escaping (inout AutopilotPolicy) -> Void) {
        desk.change { if $0.autopilot != nil { edit(&$0.autopilot!) } }
    }
    private var learning: SettingsLearning? { desk.learning[me.id].flatMap { $0.done == true ? nil : $0 } }

    var body: some View {
        let on = ap.mode != "off"
        SettingsCard {
            VStack(alignment: .leading, spacing: 10) {
                SettingChoice(id: "autopilot", about: "Autopilot", options: [("off", "Off"), ("suggest", "Suggest"), ("act", "Act")],
                              selected: ap.mode) { v in change { $0.mode = v } }
                Text(means).font(.footnote).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("autopilot-means")
            }
            .settingRow("autopilot")
            if on, let learning { learningRows(learning) }
        }
        // how far it is with learning: asked again whenever one of these is different on the server
        .task(id: "\(saved?.mode ?? "") \(saved?.learnNights ?? 0) \(saved?.learnSkip == true)") { await desk.lookAtLearning() }
        if on {
            suggestions
            AutopilotLimits(ap: ap, phases: me.phases, fahrenheit: me.settings.fahrenheit, change: change)
            AutopilotStartOver(name: me.name, nights: ap.learnNights ?? 7)
        }
        SettingsCard {
            StudioRow(path: "/studio/autopilot", title: "Autopilot details in Studio", detail: "Its decisions, what it trusts, replays and the AI review")
        }
    }

    private var saved: AutopilotPolicy? { model.me?.settings.autopilot }

    private var means: String {
        switch ap.mode {
        case "off": return "Never changes or suggests anything."
        case "suggest": return "Recommended. Ideas show up each morning; nothing changes overnight."
        default: return "Makes small changes overnight within the limits below, and tells you about them in the morning."
        }
    }

    // MARK: Learning

    @ViewBuilder private func learningRows(_ l: SettingsLearning) -> some View {
        RowLine().padding(.top, 12)
        SettingRow(id: "learning", title: "Learning your nights", detail: "\(l.have ?? 0) of \(l.need ?? 0) nights so far. Start now to skip the wait.",
                   tip: SettingTip(about: "What are learning nights?",
                                   text: "For the first nights Autopilot only watches, to learn what a normal night looks like for you. It changes and suggests nothing until then.")) {
            SettingPill("Start now", id: "learning-skip") { change { $0.learnSkip = true } }
        }
        if let left = l.leftOut, !left.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("Nights that didn't count:")
                ForEach(left.prefix(4), id: \.self) { night in Text("\(SleepTimes.day(night.date)) · \(night.why ?? "")") }
            }
            .font(.footnote).foregroundStyle(palette.mute)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("learning-left-out")
        }
    }

    // MARK: Suggestions

    private var suggestions: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 8) {
                TipLabel(text: "Suggestions", about: "How often suggestions show",
                         tip: "Ideas are saved up and shown on this schedule. A suggestion only appears once a pattern shows on several nights.")
                SettingChoice(id: "suggestions", about: "How often suggestions show",
                              options: [("morning", "Every morning"), ("weekly", "Weekly"), ("monthly", "Monthly"), ("off", "Off")],
                              selected: ap.suggestCadence) { v in change { $0.suggestCadence = v } }
                if ap.suggestCadence == "weekly" || ap.suggestCadence == "monthly" { whichMorning }
                Note(whenIdeasShow).accessibilityIdentifier("suggestions-when")
            }
            .settingRow("suggestions")
        }
    }

    private var weekday: Int { min(6, max(0, ap.suggestWeekday ?? 6)) }

    private var whichMorning: some View {
        HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { day in
                let on = weekday == day
                Button { change { $0.suggestWeekday = day } } label: {
                    Text(WorkDays.short[day]).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(on ? palette.bg : palette.text)
                        .background(on ? palette.acc : palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(WorkDays.long[day])
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("suggest-day-\(day)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Which morning")
        .sensoryFeedback(.selection, trigger: weekday)
    }

    private var whenIdeasShow: String {
        switch ap.suggestCadence {
        case "morning": return "Ideas wait for you each morning."
        case "weekly": return "Saved up and shown once a week, on \(WorkDays.long[weekday])."
        case "monthly": return "Saved up and shown on the first \(WorkDays.long[weekday]) of each month."
        default: return "No suggestions on the phone. Studio still shows them."
        }
    }
}

// MARK: Limits

private struct AutopilotLimits: View {
    @Environment(\.palette) private var palette
    let ap: AutopilotPolicy
    let phases: [PhaseView]?
    let fahrenheit: Bool
    let change: (@escaping (inout AutopilotPolicy) -> Void) -> Void

    private static let parts: [(id: String, name: String)] = [
        ("wind_down", "Wind-down"), ("fall_asleep", "Fall asleep"), ("deep", "Deep"), ("late", "Late night"), ("wake", "Warm wake"),
    ]
    private static let recommended = ["fall_asleep", "deep", "late"]

    var body: some View {
        let most = ap.maxDeltaC ?? 1.7, floor = ap.floorC ?? 14.5, ceiling = ap.ceilingC ?? 26.5
        let biggest = fahrenheit ? SettingsDegrees.whole(most * 9 / 5) : SettingsDegrees.half(most)
        Fold(id: "settings.autopilot.limits", title: "Limits",
             summary: "±\(fahrenheit ? Fmt.fixed(biggest) : Fmt.fixed(most, 1))° · \(ap.maxActions ?? 4) a night") {
            VStack(alignment: .leading, spacing: 0) {
                SettingRow(id: "max-change", title: "Biggest change from your rhythm") {
                    if fahrenheit {
                        SettingSteps(id: "max-change", label: "change", value: biggest, low: 1, high: 6, step: 1,
                                     text: { "±\(Fmt.fixed($0))°" }) { v in change { $0.maxDeltaC = v * 5 / 9 } }
                    } else {
                        SettingSteps(id: "max-change", label: "change", value: biggest, low: 0.5, high: 3.5, step: 0.5,
                                     text: { "±\(Fmt.fixed($0, 1))°" }) { v in change { $0.maxDeltaC = v } }
                    }
                }
                RowLine()
                SettingRow(id: "floor", title: "Never below") {
                    TemperatureSteps(id: "floor", label: "floor", c: floor, fahrenheit: fahrenheit,
                                     highF: SettingsDegrees.whole(Fmt.cToF(ceiling)) - 2) { v in change { $0.floorC = v } }
                }
                if let note = Fmt.limitPhaseNote(phases, boundC: floor, direction: .below, fahrenheit: fahrenheit) {
                    Note(note).padding(.bottom, 8).accessibilityIdentifier("floor-note")
                }
                RowLine()
                SettingRow(id: "ceiling", title: "Never above") {
                    TemperatureSteps(id: "ceiling", label: "ceiling", c: ceiling, fahrenheit: fahrenheit,
                                     lowF: SettingsDegrees.whole(Fmt.cToF(floor)) + 2) { v in change { $0.ceilingC = v } }
                }
                if let note = Fmt.limitPhaseNote(phases, boundC: ceiling, direction: .above, fahrenheit: fahrenheit) {
                    Note(note).padding(.bottom, 8).accessibilityIdentifier("ceiling-note")
                }
                RowLine()
                howOften
                whichParts
            }
        }
    }

    @ViewBuilder private var howOften: some View {
        SettingRow(id: "max-actions", title: "Changes per night, at most") {
            SettingSteps(id: "max-actions", label: "changes", value: Double(ap.maxActions ?? 4), low: 1, high: 10, step: 1,
                         text: { Fmt.fixed($0) }) { v in change { $0.maxActions = Int(v) } }
        }
        RowLine()
        SettingRow(id: "min-gap", title: "Gap between changes",
                   detail: "It waits this long to see if a change helped. Recommended: 20 min.") {
            SettingSteps(id: "min-gap", label: "gap", value: ap.minGapMin ?? 20, low: 10, high: 120, step: 5,
                         text: SettingsWords.minutes) { v in change { $0.minGapMin = v } }
        }
        RowLine()
        SettingRow(id: "respect-manual", title: "Your own change wins for",
                   detail: "After you press + or − or a flash, it keeps its hands off. Recommended: 30 min.") {
            SettingSteps(id: "respect-manual", label: "hands off", value: ap.respectManualMin ?? 30, low: 0, high: 180, step: 15,
                         text: SettingsWords.minutes) { v in change { $0.respectManualMin = v } }
        }
        RowLine()
        SettingRow(id: "quiet-wake", title: "No changes this close to wake") {
            SettingSteps(id: "quiet-wake", label: "quiet minutes", value: ap.quietBeforeWakeMin ?? 45, low: 0, high: 120, step: 15,
                         text: SettingsWords.minutes) { v in change { $0.quietBeforeWakeMin = v } }
        }
        RowLine()
    }

    @ViewBuilder private var whichParts: some View {
        let chosen = ap.phases ?? []
        SettingRow(id: "ap-phases", title: "Parts of the night it can adjust",
                   tip: SettingTip(about: "Why only some parts",
                                   text: "Autopilot only touches the parts switched on here. Recommended leaves wind-down and the warm wake alone, so bedtime and waking feel the same every night.")) {
            if Set(chosen) != Set(Self.recommended) {
                SettingPill("Back to recommended", id: "ap-phases-recommended") { change { $0.phases = Self.recommended } }
            }
        }
        ForEach(Self.parts, id: \.id) { part in
            RowLine()
            SettingToggle(id: "phase-\(part.id)", title: part.name, detail: Self.recommended.contains(part.id) ? "Recommended" : nil,
                          isOn: chosen.contains(part.id)) { on in
                change { ap in
                    let others = (ap.phases ?? []).filter { $0 != part.id }
                    ap.phases = on ? others + [part.id] : others
                }
            }
        }
    }
}

/// "Learn again from scratch", with a question first: what Autopilot has learned is gone after it.
private struct AutopilotStartOver: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    let name: String
    let nights: Int
    @State private var asking = false

    var body: some View {
        SettingsCard {
            SettingRow(id: "recalibrate", title: "Learn again from scratch",
                       tip: SettingTip(about: "What does this do?",
                                       text: "Autopilot forgets what it has learned about your nights, and its past suggestions and changes, then watches for a week again. Your sleep history, rhythm and settings stay.")) {
                if !asking { SettingPill("Start over", id: "recalibrate") { asking = true } }
            }
            if asking {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Start Autopilot over for \(name)?").font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    Note("It forgets what it has learned about these nights and its past suggestions and changes, then watches for \(nights == 0 ? 7 : nights) nights before suggesting anything. Sleep history, rhythm and other settings stay, and so does everything of \(model.partner?.name ?? "the partner")'s.")
                    BusyButton { await desk.startOver(); asking = false } label: { _ in Text("Yes, start over") }
                        .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("recalibrate-yes")
                    Button("Cancel") { asking = false }
                        .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("recalibrate-cancel")
                }
                .padding(.bottom, 6)
            }
        }
        .animation(.easeOut(duration: 0.18), value: asking)
    }
}
