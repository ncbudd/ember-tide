import SwiftUI
import UIKit
import EmberKit

/// The welcome's screens, in order (`settings.setup_steps` keeps these names).
enum WelcomeStep: String, Hashable {
    case hi, persona, you, bedlayout, staysover, style, times, autopilot, notify, wearable, pets, done

    /// Extras after the core questions, which say so.
    var optional: Bool { self == .wearable || self == .pets }
    var core: Bool { !optional && self != .hi && self != .done }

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

/// Everything chosen on the way. Each choice starts on what is already saved, so Next always works.
struct WelcomeChoices {
    struct Night: Equatable { var bedtime: String; var wake: String }

    var persona: ScenePersona
    var name: String
    var side: BedSide
    var units: String
    var bedUse: String                          // "sides" | "whole"
    var guestSide: String                       // "off" | "own_temp"
    var backToWhole: Bool
    var style: String                           // "full" | "simple"
    var workDays: [Int]
    var work: Night?                            // before a work day; nil until the rhythms are here
    var off: Night?
    var autopilot: String                       // "off" | "suggest" | "act"
    var notify: [String: Bool]
    var wearable: String
    var trust: String

    init(me: PersonView, layout: BedLayout?) {
        let s = me.settings
        persona = ScenePersona(rawValue: me.persona ?? "") ?? .neutral
        name = FirstRunRules.isPlaceholderName(me.name) ? "" : me.name
        side = BedSide(rawValue: me.zone ?? "") ?? .left
        units = SetupAgain.startUnits(welcomed: s.welcomed, units: s.units, steps: s.setupSteps, region: FirstRunRules.localeUnits())   // a new person starts on their region's unit
        bedUse = layout?.usual ?? "sides"
        guestSide = layout?.other ?? "off"
        backToWhole = layout?.backToWhole ?? true
        style = s.appMode == "simple" ? "simple" : "full"
        workDays = s.workDays ?? [0, 1, 2, 3, 4]
        autopilot = s.autopilot?.mode ?? "suggest"
        notify = s.notify?.on ?? [:]
        wearable = s.wearable ?? ""
        trust = s.autopilot?.trustMore ?? "wearable"
    }

    var typedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// What a tap has picked, for a light touch of the haptics.
    var tapped: [String] { [persona.rawValue, side.rawValue, units, bedUse, guestSide, style, autopilot, wearable, trust] }
}

/// First-time setup (web/src/screens/Welcome.tsx): one friendly question per screen, a good answer already picked on
/// each, every one changeable later in Settings. A few core questions ("Step 2 of 7"), then optional extras that say
/// so. For the owner and for an invited person alike; things of the household (how the bed is used, pets) are only
/// the owner's to change. Each step saves on Next, so leaving halfway keeps what was chosen, and steps already done
/// (`settings.setup_steps`) are skipped next time.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var base
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.openURL) private var openURL
    let me: PersonView
    let layout: BedLayout?
    /// Ends the welcome: the last settings to save, and the goodbye (nil: straight to the tabs).
    let finish: @MainActor (JSONValue, Farewell?) async -> Void

    @State private var step = WelcomeStep.hi
    @State private var forward = true
    @State private var pick: WelcomeChoices
    @State private var pets: [PetItem]?
    @State private var sources: [SourceSummary] = []
    /// Steps done in an earlier run: skipped in this one.
    @State private var started: Set<String>
    /// ... and those with the ones done now, in order.
    @State private var doneNow: [String]
    @State private var skippedAll = false
    @State private var saving = false
    @State private var error: String?
    @State private var movingIn = false

    init(me: PersonView, layout: BedLayout?, finish: @escaping @MainActor (JSONValue, Farewell?) async -> Void) {
        self.me = me
        self.layout = layout
        self.finish = finish
        let earlier = SetupAgain.stepsDone(me.settings.setupSteps)
        _started = State(initialValue: Set(earlier))
        _doneNow = State(initialValue: earlier)
        _pick = State(initialValue: WelcomeChoices(me: me, layout: layout))
    }

    // MARK: Which steps there are

    private var owner: Bool { model.auth?.enabled != true || model.isOwner }
    private var partner: PersonView? { model.snapshot?.people.first { $0.id != me.id } }

    private var all: [WelcomeStep] {
        var list: [WelcomeStep] = [.hi, .persona, .you]          // the persona first: its colours carry through the rest
        if owner && layout != nil {
            list.append(.bedlayout)
            if pick.bedUse == "whole" { list.append(.staysover) }
        }
        list += [.style, .times, .autopilot, .notify]
        // TODO(health): "This phone": what the phone itself may tell the bed (PhoneSources), before the watch or ring
        list.append(.wearable)
        if owner || pets?.isEmpty == false { list.append(.pets) }
        return list
    }
    /// The steps of this run: the first and the last always, the others when they have not been done before.
    private var flow: [WelcomeStep] { all.filter { $0 == .hi || !started.contains($0.rawValue) } + [.done] }
    private var at: Int { flow.firstIndex(of: step) ?? flow.count - 1 }

    private var whereText: String {
        let core = flow.filter(\.core), extra = flow.filter(\.optional)
        if let k = core.firstIndex(of: step) { return "Step \(k + 1) of \(core.count)" }
        if let k = extra.firstIndex(of: step) { return "Optional · \(k + 1) of \(extra.count)" }
        return step == .done ? "Done" : ""
    }

    private func go(_ to: WelcomeStep) {
        forward = (flow.firstIndex(of: to) ?? 0) >= at
        step = to
    }

    // MARK: What is on the screen

    /// The app's accent becomes the chosen person's colour for the rest of setup.
    private var palette: Palette {
        var p = base
        if pick.persona == .tide { p.acc = p.cool }
        if pick.persona == .ember { p.acc = p.warm }
        return p
    }
    private var scene: SceneMode {
        switch step {
        case .hi: return .brand
        case .persona: return .hero
        case .done: return .done
        default: return .quiet
        }
    }
    /// The name to call them by: what they typed, or the one they had. Never "Left" or "Right".
    private var shownName: String {
        if !pick.typedName.isEmpty { return pick.typedName }
        return FirstRunRules.isPlaceholderName(me.name) ? "" : me.name
    }

    var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()
            PersonaSceneView(persona: step == .hi ? .neutral : pick.persona, mode: scene)
            VStack(spacing: 0) {
                topBar
                page
                navBar
            }
            .frame(maxWidth: 560)
        }
        .environment(\.palette, palette)
        .foregroundStyle(palette.text)
        .tint(palette.acc)
        .sensoryFeedback(.selection, trigger: pick.tapped)
        .sheet(isPresented: $movingIn) {
            MoveInSheet().environment(model).environment(\.palette, palette)
                .presentationDetents([.fraction(0.68), .large])
        }
        .task { await load() }
        .task {
            guard UserDefaults.standard.bool(forKey: "et-redraw") else { return }
            while !Task.isCancelled { await model.refresh(); try? await Task.sleep(nanoseconds: 5_000_000) }
        }
    }

    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { progress(dots: true); Spacer(minLength: 8); skipAll }
            HStack(spacing: 10) { progress(dots: false); Spacer(minLength: 8); skipAll }
            VStack(alignment: .leading, spacing: 0) { progress(dots: false); skipAll }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    @ViewBuilder private func progress(dots: Bool) -> some View {
        if step != .hi {
            HStack(spacing: 10) {
                if dots { WelcomeDots(steps: flow, at: at) }
                Text(whereText).font(.footnote).foregroundStyle(palette.mute).lineLimit(1).fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(whereText): \(step == .done && skippedAll ? "Ready to explore" : step.title)")
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("welcome-progress")
        }
    }

    @ViewBuilder private var skipAll: some View {
        if step != .done {
            Button("Skip setup") {
                error = nil
                skippedAll = true
                go(.done)
            }
            .buttonStyle(LinkButtonStyle())
            .fixedSize()
            .disabled(saving)
            .accessibilityIdentifier("welcome-skip-all")
        }
    }

    private var page: some View {
        GeometryReader { space in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if step.optional {
                            Text("Optional · you can do this later").font(.footnote.weight(.medium)).foregroundStyle(palette.mute)
                        }
                        question
                        if let error {
                            Text(error).font(.subheadline).foregroundStyle(palette.warn)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("welcome-error")
                                .padding(.bottom, 20)                          // scrolled to clear of the fade
                                .id("error")
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 24)
                    .modifier(WelcomeEntrance(forward: forward))
                    .frame(maxWidth: .infinity, minHeight: space.size.height)      // in the middle when it fits
                }
                .id(step)                                                          // each screen starts at its top
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicatorsFlash(onAppear: true)                             // says when there is more below
                .scrollDismissesKeyboard(.interactively)
                .mask(alignment: .bottom) {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [palette.text.opacity(0), palette.text], startPoint: .top, endPoint: .bottom).frame(height: 10)
                        Rectangle()
                        LinearGradient(colors: [palette.text, palette.text.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 20)
                    }
                }
                .onChange(of: error) { _, now in
                    guard let now else { return }
                    withAnimation { scroll.scrollTo("error", anchor: .bottom) }
                    UIAccessibility.post(notification: .announcement, argument: now)
                }
            }
        }
    }

    private var navBar: some View {
        let big = textSize.isAccessibilitySize
        return VStack(spacing: 2) {
            if big && step.optional { skip }
            HStack(spacing: 10) {
                if step != .hi {
                    Button {
                        error = nil
                        skippedAll = false
                        if at > 0 { go(flow[at - 1]) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.subheadline.weight(.semibold))
                            Text("Back").lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    .buttonStyle(WelcomeButtonStyle(filled: false))
                    .accessibilityIdentifier("welcome-back")
                }
                Spacer(minLength: 0)
                if !big && step.optional { skip }
                Button { Task { await next() } } label: {
                    Text(saving ? "Saving…" : step == .done ? "Start" : step == .hi ? "Let's start" : "Next")
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .buttonStyle(WelcomeButtonStyle(filled: true))
                .accessibilityIdentifier("welcome-next")
            }
        }
        .disabled(saving)
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 10)
    }

    private var skip: some View {
        Button("Skip") {
            error = nil
            go(flow[min(at + 1, flow.count - 1)])
        }
        .buttonStyle(LinkButtonStyle())
        .padding(.horizontal, 8)
        .accessibilityIdentifier("welcome-skip")
    }

    @ViewBuilder private var question: some View {
        switch step {
        case .hi:
            WelcomeHi(name: FirstRunRules.isPlaceholderName(me.name) ? nil : me.name,
                      moveIn: model.auth?.demo == true ? nil : { movingIn = true })
        case .persona:
            WelcomePersona(persona: $pick.persona, celsius: pick.units == "C")
        case .you:
            WelcomeYou(pick: $pick, me: me, partner: partner, shownName: shownName)
        case .bedlayout:
            WelcomeBedLayout(use: $pick.bedUse)
        case .staysover:
            WelcomeStaysOver(side: pick.side, guestSide: $pick.guestSide, backToWhole: $pick.backToWhole)
        case .style:
            WelcomeAppStyle(style: $pick.style)
        case .times:
            WelcomeTimes(pick: $pick, clock: clock)
        case .autopilot:
            WelcomeAutopilot(mode: $pick.autopilot)
        case .notify:
            WelcomeNotify(notify: $pick.notify)
        case .wearable:
            WelcomeWearable(person: me.id, wearable: $pick.wearable, trust: $pick.trust)
        case .pets:
            WelcomePets(owner: owner, weightUnit: weightUnit, pets: $pets)
        case .done:
            WelcomeDone(skippedAll: skippedAll, name: shownName, owner: owner, rows: rows, already: already,
                        change: { error = nil; skippedAll = false; go($0) }, help: { Task { await openHelp() } })
        }
    }

    // MARK: What the last screen says

    private var clock: Fmt.Clock { Fmt.Clock(setting: me.settings.clock) }
    private var weightUnit: Fmt.WeightUnit {
        var s = me.settings
        s.units = pick.units
        return Fmt.weightUnit(s)
    }

    private var rows: [WelcomeDone.Row] {
        let here = Set(flow)
        return all.filter { $0 != .hi }.map { WelcomeDone.Row(step: $0, text: summary($0), here: here.contains($0)) }
    }

    private func summary(_ step: WelcomeStep) -> String {
        let bed = BedOrientationStore.shared
        switch step {
        case .hi, .done: return ""
        case .persona: return pick.persona == .ember ? "Ember, runs cold" : pick.persona == .tide ? "Tide, runs hot" : "In between"
        case .you: return (shownName.isEmpty ? bed.sideTitle(pick.side) : "\(shownName) · \(bed.sideLower(pick.side))") + " · °\(pick.units)"
        case .bedlayout: return pick.bedUse == "whole" ? "Just me, the whole bed" : "A side each"
        case .staysover: return pick.guestSide == "off" ? "Their side off, still tracking" : "Their own temperature"
        case .style: return pick.style == "simple" ? "Simple app" : "Full app"
        case .times:
            guard let work = pick.work, let off = pick.off else { return WorkDays.text(pick.workDays) }
            func span(_ n: WelcomeChoices.Night) -> String { "\(Fmt.hm12(n.bedtime, style: clock))–\(Fmt.hm12(n.wake, style: clock))" }
            return "\(WorkDays.text(pick.workDays)): \(span(work)) · days off \(span(off))"
        case .autopilot: return pick.autopilot == "off" ? "Off" : pick.autopilot == "act" ? "Act" : "Suggest"
        case .notify: return "\(WelcomeNotify.items.filter { pick.notify[$0.key] ?? true }.count) of \(WelcomeNotify.items.count) on"
        case .wearable: return WearableBrand.find(pick.wearable)?.name ?? "None"
        case .pets:
            let n = pets?.count ?? 0
            return n == 0 ? "None" : "\(n) pet\(n > 1 ? "s" : "")"
        }
    }

    /// "Already set up in this home": this person's calendars, and how many devices.
    private var already: String? {
        let on = sources.filter { $0.enabled == true }
        let calendars = on.filter { $0.role == "calendar" && ($0.person == me.id || ($0.person == nil && ($0.zone == nil || $0.zone == me.zone))) }
        let devices = on.filter { $0.role != "calendar" && $0.driver != "sim" }.count
        var parts: [String] = []
        if !calendars.isEmpty { parts.append("your calendar (\(calendars.map(\.name).joined(separator: ", ")))") }
        if devices > 0 { parts.append("\(devices) device\(devices > 1 ? "s" : "")") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Reading

    private func load() async {
        let api = model.api
        async let petList = try? await api.get("/api/pets", as: PetsAnswer.self)
        async let sourceList = try? await api.get("/api/sources", as: SourcesAnswer.self)
        await loadTimes()
        await BedOrientationStore.shared.refresh(model)
        pets = (await petList)?.pets ?? pets ?? []
        sources = (await sourceList)?.sources ?? []
    }

    private func loadTimes() async {
        let edits = model.rhythmEdits
        await edits.settled(me.id)
        try? await edits.load(me.id)
        let list = edits.rhythms(me.id) ?? []
        guard pick.work == nil, let work = rhythm("work", in: list) ?? list.first, let off = rhythm("off", in: list) ?? list.first else { return }
        pick.work = WelcomeChoices.Night(bedtime: work.schedule.bedtime, wake: work.schedule.wake)
        pick.off = WelcomeChoices.Night(bedtime: off.schedule.bedtime, wake: off.schedule.wake)
    }

    /// The rhythm for the nights before a work day ("work") or a day off ("off"); of older ones, the first and second.
    private func rhythm(_ nights: String, in list: [Rhythm]) -> Rhythm? {
        list.first { $0.nights == nights } ?? (nights == "work" ? list.first : list.dropFirst().first)
    }

    // MARK: Saving

    private func next() async {
        guard !saving else { return }
        if step == .done { return await end(Farewell(persona: pick.persona, name: shownName)) }
        error = nil
        let from = step
        if from != .hi {
            saving = true
            defer { saving = false }
            do {
                try await save(from)
                note(from.rawValue)
            } catch {
                let why = error.localizedDescription
                self.error = "Couldn't save that: \(why.hasSuffix(".") ? String(why.dropLast()) : why). You can skip it and change it later in Settings."
                return
            }
        }
        go(flow[min(at + 1, flow.count - 1)])
    }

    private func note(_ done: String) { if !doneNow.contains(done) { doneNow.append(done) } }

    private func save(_ step: WelcomeStep) async throws {
        let person = "/api/people/\(me.id)"
        switch step {
        case .hi, .pets, .done:
            return                                                       // pets are saved as they are added
        case .persona:
            try await send("PUT", person + "/profile", ["persona": .string(pick.persona.rawValue), "persona_temps": .bool(pick.persona.rawValue != me.persona)])
        case .you:
            if !pick.typedName.isEmpty && pick.typedName != me.name {
                try await send("PUT", person + "/profile", ["name": .string(pick.typedName)])
            }
            let clockOpen = (me.settings.clock ?? "auto") == "auto"      // first time: pin this phone's own clock style
            if pick.units != me.settings.units || clockOpen {
                var changes: [String: JSONValue] = ["units": .string(pick.units)]
                if clockOpen { changes["clock"] = .string(FirstRunRules.localeClock()) }
                try await send("PATCH", person + "/settings", .object(changes))
            }
            // the other half: swap with the partner, or (alone) just move to that side
            if pick.side.rawValue != me.zone {
                if partner?.zone == pick.side.rawValue {
                    try await send("POST", "/api/household/swap-sides", [:])
                } else {
                    try await send("PUT", person + "/profile", ["zone": .string(pick.side.rawValue)])
                }
            }
        case .bedlayout:
            try await send("PUT", "/api/layout", pick.bedUse == "whole" ? ["usual": "whole", "sleeper": .string(me.id)] : ["usual": "sides"])
        case .staysover:
            try await send("PUT", "/api/layout", ["other": .string(pick.guestSide), "back_to_whole": .bool(pick.backToWhole)])
        case .style:
            try await send("PATCH", person + "/settings", ["app_mode": .string(pick.style)])
        case .times:
            await model.rhythmEdits.settled(me.id)                       // saving the work days moves the rhythms' days
            try await send("PATCH", person + "/settings", ["work_days": .array(pick.workDays.map { .number(Double($0)) })])
            note("workdays")
            try await saveTimes()
        case .autopilot:
            try await send("PATCH", person + "/settings", ["autopilot": try await group("autopilot", ["mode": .string(pick.autopilot)])])
        case .notify:
            var on: [String: JSONValue] = [:]
            for item in WelcomeNotify.items { on[item.key] = .bool(pick.notify[item.key] ?? true) }
            try await send("PATCH", person + "/settings", ["notify": try await group("notify", on)])
        case .wearable:
            let policy = try await group("autopilot", ["mode": .string(pick.autopilot), "trust_more": .string(pick.trust)])
            try await send("PATCH", person + "/settings", ["wearable": .string(pick.wearable), "autopilot": policy])
        }
    }

    private func send(_ method: String, _ path: String, _ body: JSONValue) async throws {
        _ = try await model.api.json(method, path, body: body)
        await model.refresh()
    }

    /// The server replaces a group of settings as a whole: the newest one, with only these fields changed.
    private func group(_ key: String, _ changes: [String: JSONValue]) async throws -> JSONValue {
        let snapshot = try await model.api.json("GET", "/api/snapshot")
        let mine = snapshot["people"].array?.first { $0["id"].string == me.id }
        guard let settings = mine?["settings"].object else { throw APIError("the server's answer couldn't be read", write: true) }
        return .object((settings[key]?.object ?? [:]).merging(changes) { _, new in new })
    }

    private func saveTimes() async throws {
        let edits = model.rhythmEdits
        guard pick.work != nil || pick.off != nil else { return }
        try await edits.load(me.id)                                      // with the days (and names) the server just gave them
        let list = edits.rhythms(me.id) ?? []
        var touched: [String] = []
        for (nights, night) in [("work", pick.work), ("off", pick.off)] {
            guard let night, let r = rhythm(nights, in: list) else { continue }
            touched.append(r.id)
            guard night.bedtime != r.schedule.bedtime || night.wake != r.schedule.wake else { continue }
            edits.edit(me.id, r.id) { FirstRunRules.move(&$0, bedtime: night.bedtime, wake: night.wake) }
        }
        edits.flush(me.id)
        await edits.settled(me.id)
        guard let problem = touched.compactMap({ edits.problem(me.id, $0) }).first else { return }
        if problem.refused { try? await edits.load(me.id) }              // drops it, so the Rhythm tab doesn't show it as theirs
        throw Say(problem.why)
    }

    private func end(_ goodbye: Farewell?) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        var last: [String: JSONValue] = ["welcomed": true, "setup_steps": .array(doneNow.prefix(30).map { .string($0) })]
        // skipped past "About you": still keep the region's unit the last screen showed
        if !doneNow.contains(WelcomeStep.you.rawValue) && pick.units != me.settings.units { last["units"] = .string(pick.units) }
        await finish(.object(last), goodbye)
    }

    private func openHelp() async {
        let page = URL(string: model.session.server + "/studio/help")
        await end(nil)
        if let page { openURL(page) }
    }
}

/// How far along: a dot for each core question, then smaller ones for the optional ones.
private struct WelcomeDots: View {
    @Environment(\.palette) private var palette
    let steps: [WelcomeStep]
    let at: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(steps.enumerated()), id: \.element) { k, step in
                if step.core {
                    Capsule().fill(k == at ? palette.acc : k < at ? palette.acc.opacity(0.45) : palette.line2)
                        .frame(width: k == at ? 20 : 7, height: 7)
                } else if step.optional {
                    Capsule().fill(k == at ? palette.acc : k < at ? palette.acc.opacity(0.45) : .clear)
                        .overlay(Capsule().strokeBorder(k <= at ? .clear : palette.line2, lineWidth: 1.5))
                        .frame(width: k == at ? 16 : 7, height: 7)
                        .padding(.leading, step == steps.first(where: \.optional) ? 5 : 0)
                }
            }
        }
        .animation(.easeOut(duration: 0.45), value: at)
    }
}

/// Each screen slides in a little from the side it comes from and fades in; with Reduce Motion it only fades.
private struct WelcomeEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let forward: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(x: shown || reduceMotion ? 0 : forward ? 32 : -32)
            .onAppear {
                withAnimation(reduceMotion ? .easeOut(duration: 0.35) : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.5)) { shown = true }
                UIAccessibility.post(notification: .screenChanged, argument: nil)
            }
    }
}

private struct WelcomeButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    let filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(filled ? .headline : .callout.weight(.medium))
            .foregroundStyle(filled ? palette.bg : palette.text)
            .padding(.leading, filled ? 24 : 14).padding(.trailing, filled ? 24 : 18)
            .frame(minWidth: filled ? 140 : 0, minHeight: 52)
            .background(filled ? palette.acc : palette.raise, in: Capsule())
            .overlay(Capsule().strokeBorder(filled ? .clear : palette.line2, lineWidth: 1))
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
    }
}
