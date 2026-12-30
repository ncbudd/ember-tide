import SwiftUI
import EmberKit

// First-time welcome: one friendly question per screen, a good answer already picked on each, every one changeable
// later in Settings. Saves each step on Next; skips steps already in settings.setup_steps; reads and writes rhythms
// strictly through `model.rhythmEdits` (after `settled(person)`).
// Mirrors web/src/screens/Welcome.tsx.

struct WelcomeView: View {
    private enum StepKey: String, Hashable {
        case hi, persona, you, bedlayout, staysover, style, times, autopilot, notify, wearable, pets, done

        var isCore: Bool {
            switch self {
            case .persona, .you, .bedlayout, .staysover, .style, .times, .autopilot, .notify: return true
            default: return false
            }
        }

        var isOptional: Bool {
            self == .wearable || self == .pets
        }

        var title: String {
            switch self {
            case .hi: return "Welcome"
            case .persona: return "Warm or cool"
            case .you: return "About you"
            case .bedlayout: return "The bed"
            case .staysover: return "Someone staying over"
            case .style: return "App style"
            case .times: return "Bedtime"
            case .autopilot: return "Autopilot"
            case .notify: return "Notifications"
            case .wearable: return "Watch or ring"
            case .pets: return "Pets"
            case .done: return "You're set"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var basePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    let me: PersonView
    let onDone: () -> Void

    @State private var stepIndex = 0
    @State private var saving = false
    @State private var error: String?
    @State private var skippedAll = false
    @State private var showMoveIn = false
    @State private var finaleShowing = false
    @State private var finaleCovering = false
    @State private var initialized = false

    // Choices (seeded once from `me` and `model.snapshot` on appear)
    @State private var doneInitial: Set<String> = []
    @State private var doneSteps: Set<String> = []
    @State private var named = false
    @State private var name = ""
    @State private var units = "F"
    @State private var side: BedSide = .left
    @State private var mode = "full"
    @State private var persona: ScenePersona = .neutral
    @State private var workDays: [Int] = [0, 1, 2, 3, 4]
    @State private var times: WelcomeTimes?
    @State private var apMode = "suggest"
    @State private var notify: [String: Bool] = [:]
    @State private var wearable = ""
    @State private var trust = "wearable"
    @State private var pets: [PetItem]?
    @State private var sources: [SourceSummary] = []
    @State private var bedUse = "sides"
    @State private var stayOther = "off"
    @State private var stayBack = true

    private var isOwner: Bool { model.auth?.enabled != true || model.isOwner }
    private var partner: PersonView? { model.snapshot?.people.first { $0.id != me.id } }
    private var currentMe: PersonView { model.snapshot?.person(me.id) ?? me }
    private var clockStyle: Fmt.Clock { Fmt.Clock(setting: currentMe.settings.clock) }

    /// Accent follows the chosen persona (Tide cool / Ember warm) through the rest of setup.
    private var palette: Palette {
        var p = basePalette
        if persona == .tide { p.acc = p.cool }
        else if persona == .ember { p.acc = p.warm }
        return p
    }

    private var shownName: String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        return named ? me.name : ""
    }

    private var allStepKeys: [StepKey] {
        var list: [StepKey] = [.hi, .persona, .you]
        if isOwner && model.snapshot?.layout != nil {
            list.append(.bedlayout)
            if bedUse == "whole" { list.append(.staysover) }
        }
        list.append(contentsOf: [.style, .times, .autopilot, .notify])
        // TODO(push): PhoneSources / WebNotifications step skipped on native iOS for now
        list.append(.wearable)
        if isOwner || (pets?.isEmpty == false) {
            list.append(.pets)
        }
        return list
    }

    /// Steps shown in this run (skipping those already in `doneInitial`; `hi` and `done` always show).
    private var flow: [StepKey] {
        let active = allStepKeys.filter { $0 == .hi || !doneInitial.contains($0.rawValue) }
        return active + [.done]
    }

    private var currentStep: StepKey {
        let f = flow
        return f[min(max(0, stepIndex), f.count - 1)]
    }

    private var coreSteps: [StepKey] { flow.filter(\.isCore) }
    private var extraSteps: [StepKey] { flow.filter(\.isOptional) }

    private var progressText: String {
        let cur = currentStep
        if let idx = coreSteps.firstIndex(of: cur) { return "Step \(idx + 1) of \(coreSteps.count)" }
        if let idx = extraSteps.firstIndex(of: cur) { return "Optional · \(idx + 1) of \(extraSteps.count)" }
        if cur == .done { return "Done" }
        return ""
    }

    private var sceneMode: SceneMode {
        switch currentStep {
        case .hi: return .brand
        case .persona: return .hero
        case .done: return .done
        default: return .quiet
        }
    }

    var body: some View {
        let cur = currentStep
        let isLast = cur == .done

        ZStack {
            palette.bg.ignoresSafeArea()
            PersonaSceneView(persona: cur == .hi ? .neutral : persona, mode: sceneMode)

            VStack(spacing: 0) {
                topBar(cur: cur, isLast: isLast)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            Color.clear.frame(height: 1).id("welcome-top")
                            if cur.isOptional {
                                Text("Optional · you can do this later")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(palette.mute)
                                    .accessibilityIdentifier("welcome-optional-eyebrow")
                            }
                            stepBody(cur)
                            if let error {
                                Text(error)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.warn)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("welcome-error")
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                        .padding(.bottom, 24)
                        .frame(maxWidth: 560, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: stepIndex) { _, _ in
                        proxy.scrollTo("welcome-top", anchor: .top)
                    }
                }

                navBar(cur: cur, isLast: isLast)
            }

            if finaleShowing {
                FinaleOverlayView(persona: persona, name: shownName, covering: finaleCovering)
            }
        }
        .environment(\.palette, palette)
        .foregroundStyle(palette.text)
        .tint(palette.acc)
        .sheet(isPresented: $showMoveIn) {
            MoveInSheetView().environment(\.palette, palette)
        }
        .task(id: me.id) {
            seedIfNeeded()
            await loadInitialData()
        }
    }

    // MARK: Top & bottom chrome

    private func topBar(cur: StepKey, isLast: Bool) -> some View {
        HStack(spacing: 12) {
            if cur != .hi {
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(coreSteps, id: \.self) { st in
                            let idx = flow.firstIndex(of: st) ?? 0
                            Capsule()
                                .fill(idx == stepIndex ? palette.acc : idx < stepIndex ? palette.acc.opacity(0.45) : palette.line2)
                                .frame(width: idx == stepIndex ? 22 : 8, height: 8)
                        }
                        if !extraSteps.isEmpty {
                            Spacer().frame(width: 5)
                            ForEach(extraSteps, id: \.self) { st in
                                let idx = flow.firstIndex(of: st) ?? 0
                                let on = idx == stepIndex
                                let past = idx < stepIndex
                                Capsule()
                                    .fill(on ? palette.acc : past ? palette.acc.opacity(0.45) : .clear)
                                    .overlay(Capsule().strokeBorder((on || past) ? .clear : palette.line2, lineWidth: 1.5))
                                    .frame(width: on ? 18 : 7, height: 7)
                            }
                        }
                    }
                    .accessibilityHidden(true)

                    Text(progressText)
                        .font(.footnote)
                        .foregroundStyle(palette.mute)
                        .lineLimit(1)
                        .accessibilityIdentifier("welcome-progress")
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(progressText.isEmpty ? cur.title : "\(progressText): \(cur.title)")
            }
            Spacer(minLength: 8)
            if !isLast {
                Button("Skip setup") {
                    error = nil
                    skippedAll = true
                    stepIndex = max(0, flow.count - 1)
                }
                .buttonStyle(LinkButtonStyle())
                .disabled(saving || finaleShowing)
                .accessibilityIdentifier("welcome-skip-all")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 44)
    }

    private func navBar(cur: StepKey, isLast: Bool) -> some View {
        HStack(spacing: 10) {
            if stepIndex > 0 {
                Button {
                    error = nil
                    skippedAll = false
                    stepIndex = max(0, stepIndex - 1)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.subheadline.weight(.semibold))
                        Text("Back").font(.callout.weight(.medium))
                    }
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .background(palette.raise, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.line2, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(saving || finaleShowing)
                .accessibilityIdentifier("welcome-back")
            }

            Spacer(minLength: 8)

            if cur.isOptional {
                Button("Skip") {
                    error = nil
                    stepIndex = min(flow.count - 1, stepIndex + 1)
                }
                .buttonStyle(LinkButtonStyle())
                .disabled(saving || finaleShowing)
                .accessibilityIdentifier("welcome-skip")
            }

            let nextLabel: String = {
                if isLast { return saving ? "Saving…" : "Start" }
                if saving { return "Saving…" }
                return cur == .hi ? "Let's start" : "Next"
            }()

            Button {
                Task { await handleNext() }
            } label: {
                Text(nextLabel)
                    .font(.headline)
                    .foregroundStyle(palette.bg)
                    .padding(.horizontal, 24)
                    .frame(minWidth: 140, minHeight: 52)
                    .background(palette.acc.opacity((saving || finaleShowing) ? 0.5 : 1), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(saving || finaleShowing)
            .accessibilityIdentifier("welcome-next")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    // MARK: Step body switch

    @ViewBuilder
    private func stepBody(_ key: StepKey) -> some View {
        switch key {
        case .hi:
            WelcomeHiStep(
                greeting: named ? "Hi \(me.name)" : "Hi there",
                showMoveIn: model.auth?.demo != true,
                onMoveIn: { showMoveIn = true }
            )
        case .persona:
            WelcomePersonaStep(persona: $persona, units: units)
        case .you:
            WelcomeYouStep(
                name: $name,
                side: $side,
                units: $units,
                named: named,
                currentZone: currentMe.zone,
                meColor: palette.person(currentMe),
                partner: partner
            )
        case .bedlayout:
            WelcomeBedLayoutStep(bedUse: $bedUse)
        case .staysover:
            WelcomeStaysOverStep(side: side, stayOther: $stayOther, stayBack: $stayBack)
        case .style:
            WelcomeStyleStep(mode: $mode)
        case .times:
            WelcomeTimesStep(times: $times, workDays: $workDays, clock: clockStyle)
        case .autopilot:
            WelcomeAutopilotStep(mode: $apMode)
        case .notify:
            WelcomeNotifyStep(notify: $notify)
        case .wearable:
            wearableStep
        case .pets:
            petsStep
        case .done:
            WelcomeDoneStep(
                skippedAll: skippedAll,
                shownName: shownName,
                isOwner: isOwner,
                items: summaryItems(),
                alreadyInHome: alreadySetUpText(),
                onChangeStep: { idx in
                    error = nil
                    skippedAll = false
                    stepIndex = idx
                },
                onOpenStudioHelp: {
                    Task {
                        await finish(fade: false)
                        if let url = URL(string: model.session.server + "/studio/help") {
                            openURL(url)
                        }
                    }
                }
            )
        }
    }

    private var wearableStep: some View {
        let hasWearable = !wearable.isEmpty && wearable != "none" && wearable != "other"
        return VStack(alignment: .leading, spacing: 14) {
            Text("Do you wear a watch or ring to bed?")
                .font(.title.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-title")
            Text("It's not needed: the bed can tell when you're asleep by itself. A watch or ring adds a little more.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
            WearablePickerView(person: me.id, value: $wearable, collapsible: true)
            if hasWearable {
                VStack(alignment: .leading, spacing: 8) {
                    Text("If it and the bed disagree, trust").font(.subheadline.weight(.medium))
                    TrustPickerView(value: $trust)
                }
            }
        }
    }

    private var petsStep: some View {
        var unitSettings = currentMe.settings
        unitSettings.units = units
        let wUnit = Fmt.weightUnit(unitSettings)
        return VStack(alignment: .leading, spacing: 14) {
            Text((pets?.isEmpty == false) ? "Pets on the bed" : "Any pets on the bed?")
                .font(.title.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-title")
            Text("A cat or dog on the bed can look like a person to the bed. Pets you add here are ignored.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
            if isOwner {
                PetsEditorView(weightUnit: wUnit) { updated in pets = updated }
            } else if let pets, !pets.isEmpty {
                PetsReadOnlyView(pets: pets, weightUnit: wUnit)
            }
        }
    }

    // MARK: Summaries for the Done step

    private func summaryText(for key: StepKey) -> String? {
        let orient = BedOrientationStore.shared
        switch key {
        case .hi, .done:
            return nil
        case .persona:
            return persona == .ember ? "Ember, runs cold" : persona == .tide ? "Tide, runs hot" : "In between"
        case .you:
            let who = shownName.isEmpty ? orient.sideTitle(side) : "\(shownName) · \(orient.sideLower(side))"
            return "\(who) · °\(units)"
        case .bedlayout:
            return bedUse == "whole" ? "Just me, the whole bed" : "A side each"
        case .staysover:
            return stayOther == "off" ? "Their side off, still tracking" : "Their own temperature"
        case .style:
            return mode == "simple" ? "Simple app" : "Full app"
        case .times:
            if let times {
                return "\(WorkDays.text(workDays)): \(Fmt.hm12(times.work.bedtime, style: clockStyle))–\(Fmt.hm12(times.work.wake, style: clockStyle)) · days off \(Fmt.hm12(times.off.bedtime, style: clockStyle))–\(Fmt.hm12(times.off.wake, style: clockStyle))"
            }
            return WorkDays.text(workDays)
        case .autopilot:
            return apMode == "off" ? "Off" : apMode == "act" ? "Act" : "Suggest"
        case .notify:
            let count = WelcomeNotifyStep.items.filter { notify[$0.key] ?? true }.count
            return "\(count) of \(WelcomeNotifyStep.items.count) on"
        case .wearable:
            return WearableBrand.find(wearable)?.name ?? "None"
        case .pets:
            let n = pets?.count ?? 0
            return n > 0 ? "\(n) pet\(n > 1 ? "s" : "")" : "None"
        }
    }

    private func summaryItems() -> [WelcomeSummaryItem] {
        let currentFlow = flow
        return allStepKeys.compactMap { key in
            guard let summary = summaryText(for: key) else { return nil }
            let idx = currentFlow.firstIndex(of: key)
            return WelcomeSummaryItem(key: key.rawValue, title: key.title, summary: summary, stepIndex: idx)
        }
    }

    private func alreadySetUpText() -> String? {
        let myCalendars = sources.filter {
            $0.role == "calendar" && $0.enabled == true
                && ($0.person == me.id || ($0.person == nil && ($0.zone == nil || $0.zone == currentMe.zone)))
        }
        let household = sources.filter { $0.enabled == true && $0.driver != "sim" && $0.role != "calendar" }
        var parts: [String] = []
        if !myCalendars.isEmpty {
            parts.append("your calendar (\(myCalendars.map(\.name).joined(separator: ", ")))")
        }
        if !household.isEmpty {
            parts.append("\(household.count) device\(household.count > 1 ? "s" : "")")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Initial seeding & loading

    private func seedIfNeeded() {
        guard !initialized else { return }
        initialized = true
        let s0 = me.settings
        let initial = Set(s0.setupSteps ?? [])
        doneInitial = initial
        doneSteps = initial
        named = !FirstRunRules.isPlaceholderName(me.name)
        name = named ? me.name : ""
        units = s0.welcomed == true ? (s0.units ?? "F") : FirstRunRules.localeUnits()
        side = BedSide(rawValue: me.zone ?? "left") ?? .left
        mode = s0.appMode == "simple" ? "simple" : "full"
        persona = ScenePersona(rawValue: me.persona ?? "neutral") ?? .neutral
        workDays = s0.workDays ?? [0, 1, 2, 3, 4]
        apMode = s0.autopilot?.mode ?? "suggest"
        notify = s0.notify?.on ?? [:]
        wearable = s0.wearable ?? ""
        trust = s0.autopilot?.trustMore ?? "wearable"
        bedUse = model.snapshot?.layout?.usual ?? "sides"
        stayOther = model.snapshot?.layout?.other ?? "off"
        stayBack = model.snapshot?.layout?.backToWhole ?? true
    }

    private func loadInitialData() async {
        async let orientTask: Void = BedOrientationStore.shared.refresh(using: model.api)
        async let petsTask = try? await model.api.get("/api/pets", as: PetsAnswer.self)
        async let sourcesTask = try? await model.api.get("/api/sources", as: SourcesAnswer.self)

        // Wait for any in-flight rhythm edits before reading rhythms, then load via model.rhythmEdits.
        await model.rhythmEdits.settled(me.id)
        try? await model.rhythmEdits.load(me.id)
        let rs = model.rhythmEdits.rhythms(me.id) ?? []
        let work = rs.first { $0.nights == "work" } ?? rs.first
        let off = rs.first { $0.nights == "off" } ?? (rs.count > 1 ? rs[1] : rs.first)
        if let work, let off {
            times = WelcomeTimes(
                work: WelcomeTimePair(bedtime: work.schedule.bedtime, wake: work.schedule.wake),
                off: WelcomeTimePair(bedtime: off.schedule.bedtime, wake: off.schedule.wake)
            )
        }

        _ = await orientTask
        pets = (await petsTask)?.pets ?? []
        sources = (await sourcesTask)?.sources ?? []
    }

    // MARK: Saving each step

    private func handleNext() async {
        let cur = currentStep
        if cur == .done {
            await finish(fade: true)
            return
        }
        error = nil
        saving = true
        do {
            try await saveStep(cur)
            if cur != .hi { doneSteps.insert(cur.rawValue) }
            saving = false
            stepIndex = min(flow.count - 1, stepIndex + 1)
        } catch {
            saving = false
            self.error = "Couldn't save that: \(error.localizedDescription). You can skip it and change it later in Settings."
        }
    }

    private func saveStep(_ key: StepKey) async throws {
        switch key {
        case .hi, .pets, .done:
            return
        case .persona:
            let changed = persona.rawValue != (currentMe.persona ?? "neutral")
            _ = try await model.api.put(
                "/api/people/\(me.id)/profile",
                ["persona": .string(persona.rawValue), "persona_temps": .bool(changed)],
                as: Snapshot.self
            )
            await model.refresh()
        case .you:
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed != currentMe.name {
                _ = try await model.api.put("/api/people/\(me.id)/profile", ["name": .string(trimmed)], as: Snapshot.self)
            }
            let clockAuto = currentMe.settings.clock == nil || currentMe.settings.clock == "auto"
            if units != currentMe.settings.units || clockAuto {
                var body: [String: JSONValue] = ["units": .string(units)]
                if clockAuto { body["clock"] = .string(FirstRunRules.localeClock()) }
                _ = try await model.api.patch("/api/people/\(me.id)/settings", .object(body), as: Snapshot.self)
            }
            let nowZone = currentMe.zone ?? me.zone
            if side.rawValue != nowZone {
                if let p = partner, p.zone == side.rawValue {
                    await model.act("/api/household/swap-sides")
                } else {
                    _ = try await model.api.put("/api/people/\(me.id)/profile", ["zone": .string(side.rawValue)], as: Snapshot.self)
                }
            }
            await model.refresh()
        case .bedlayout:
            let body: JSONValue = bedUse == "whole"
                ? ["usual": .string("whole"), "sleeper": .string(me.id)]
                : ["usual": .string("sides")]
            _ = try await model.api.put("/api/layout", body, as: Snapshot.self)
            await model.refresh()
        case .staysover:
            let body: JSONValue = ["other": .string(stayOther), "back_to_whole": .bool(stayBack)]
            _ = try await model.api.put("/api/layout", body, as: Snapshot.self)
            await model.refresh()
        case .style:
            _ = try await model.api.patch("/api/people/\(me.id)/settings", ["app_mode": .string(mode)], as: Snapshot.self)
            await model.refresh()
        case .times:
            _ = try await model.api.patch(
                "/api/people/\(me.id)/settings",
                ["work_days": .array(workDays.map { .number(Double($0)) })],
                as: Snapshot.self
            )
            doneSteps.insert("workdays")
            try await saveTimesThroughRhythmEdits()
            await model.refresh()
        case .autopilot:
            let ap = FirstRunRules.autopilotJSON(currentMe.settings.autopilot, mode: apMode)
            _ = try await model.api.patch("/api/people/\(me.id)/settings", ["autopilot": ap], as: Snapshot.self)
            await model.refresh()
        case .notify:
            let n = FirstRunRules.notifyJSON(currentMe.settings.notify, updates: notify)
            _ = try await model.api.patch("/api/people/\(me.id)/settings", ["notify": n], as: Snapshot.self)
            await model.refresh()
        case .wearable:
            let ap = FirstRunRules.autopilotJSON(currentMe.settings.autopilot, mode: apMode, trustMore: trust)
            _ = try await model.api.patch(
                "/api/people/\(me.id)/settings",
                ["wearable": .string(wearable), "autopilot": ap],
                as: Snapshot.self
            )
            await model.refresh()
        }
    }

    /// Reads fresh rhythms after saving `work_days` and saves bedtime/wake strictly via `model.rhythmEdits`.
    private func saveTimesThroughRhythmEdits() async throws {
        guard let times else { return }
        await model.rhythmEdits.settled(me.id)
        try await model.rhythmEdits.load(me.id)
        let fresh = model.rhythmEdits.rhythms(me.id) ?? []
        let targets: [(kind: String, fallback: Int, pair: WelcomeTimePair)] = [
            ("work", 0, times.work),
            ("off", 1, times.off),
        ]
        var editedIds: [String] = []
        for target in targets {
            guard let r = fresh.first(where: { $0.nights == target.kind }) ?? (target.fallback < fresh.count ? fresh[target.fallback] : nil) else {
                continue
            }
            if target.pair.bedtime == r.schedule.bedtime && target.pair.wake == r.schedule.wake { continue }
            let bed = FirstRunRules.eveningMinutes(target.pair.bedtime)
            let wakeEv = FirstRunRules.eveningMinutes(target.pair.wake)
            model.rhythmEdits.edit(me.id, r.id) { rhythm in
                rhythm.schedule.bedtime = target.pair.bedtime
                rhythm.schedule.wake = target.pair.wake
                if FirstRunRules.eveningMinutes(rhythm.schedule.windowStart) > bed - 60 {
                    rhythm.schedule.windowStart = FirstRunRules.fromEveningMinutes(bed - 75)
                }
                if FirstRunRules.eveningMinutes(rhythm.schedule.windowEnd) < bed + 120 {
                    rhythm.schedule.windowEnd = FirstRunRules.fromEveningMinutes(min(bed + 195, wakeEv - 60))
                }
            }
            editedIds.append(r.id)
        }
        guard !editedIds.isEmpty else { return }
        model.rhythmEdits.flush(me.id)
        await model.rhythmEdits.settled(me.id)
        for rid in editedIds {
            if let problem = model.rhythmEdits.problem(me.id, rid) {
                throw Say(problem.why)
            }
        }
    }

    private func finish(fade: Bool) async {
        saving = true
        var body: [String: JSONValue] = [
            "welcomed": .bool(true),
            "setup_steps": .array(Array(doneSteps).sorted().prefix(30).map { .string($0) }),
        ]
        if !doneSteps.contains("you") && units != currentMe.settings.units {
            body["units"] = .string(units)
        }
        await model.saveSettings(.object(body), for: me.id)
        saving = false
        if !fade || reduceMotion {
            onDone()
            return
        }
        finaleShowing = true
        finaleCovering = true
        try? await Task.sleep(nanoseconds: 950_000_000)
        onDone()
    }
}
