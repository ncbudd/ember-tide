import SwiftUI
import EmberKit

/// Tonight: what a side is doing right now, the night as a curve and a list, and the few things you change at night.
/// The same screen as the web app's `web/src/screens/Tonight.tsx`.
struct TonightView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var textSize

    /// Whose night is showing; nil until chosen here, then the person's own default applies.
    @State private var chosen: TonightViewMode?
    /// On "Both": the side the plan and the controls act on.
    @State private var acting: String?
    @State private var until = AdjustUntil.nextPhase
    /// What "Turn on" will use; nil is the first phase's temperature.
    @State private var onC: Double?
    /// The side whose "Turn on" is on its way: from then on Cooler and Warmer are steps from what it asked for.
    @State private var starting: String?
    @State private var onMinutes: Int? = 60
    @State private var menu = false
    @State private var askingEnd = false
    @State private var lost = false
    @State private var phones: PhonesInfo?
    @State private var nudges = 0
    @State private var bigTaps = 0
    @State private var measured = ColumnMeasure.Value()
    @State private var dockHeight: CGFloat = 0

    var body: some View {
        if let me = model.me, let snap = model.snapshot {
            let state = derive(me, snap)
            // TODO(tonight-cards): the keys of a hardware keyboard
            screen(state)
                .modifier(TonightCardsLoader(state: state))
                .background(palette.bg)
                .sheet(isPresented: $menu) {
                    TonightSheet(state: state, askingEnd: $askingEnd) { endNight(state) }
                        .environment(model).environment(\.palette, palette)
                        // with little to offer (their side, not shared) half the screen is enough
                        .presentationDetents(state.canAdjust ? [.large] : [.medium, .large])
                }
                .onChange(of: menu) { askingEnd = false }
                .onChange(of: chosen) { askingEnd = false }
                .onChange(of: acting) { askingEnd = false }
                .onChange(of: state.target.id) { onC = nil; starting = nil }       // a temperature picked for one side stays with it
                .task(id: model.connected) { await watchConnection() }
                .task(id: me.id) { await watchPhones(me.id) }
                .sensoryFeedback(.selection, trigger: nudges)
                .sensoryFeedback(.impact(weight: .medium), trigger: bigTaps)
                .modifier(NightScreen(me: me, partner: model.partner, snap: snap))    // in place of all this while it is up
        }
    }

    private func derive(_ me: PersonView, _ snap: Snapshot) -> TonightState {
        // one person with the whole bed: there is only one night to show until it is split
        let mode: TonightViewMode = TonightState.wholeBedSolo(snap) ? .me
            : (chosen ?? TonightViewMode(setting: me.settings.defaultView))
        let target: PersonView
        switch mode {
        case .me: target = me
        case .partner: target = model.partner ?? me
        case .both: target = snap.person(acting) ?? me
        }
        return TonightState(snap: snap, me: me, partner: model.partner, mode: mode, target: target,
                            isOwner: model.isOwner, connected: model.connected)
    }

    // MARK: Layout

    /// The web app's `?layout=tablet`, for the tests: the glance column on any screen (launch argument `-et-layout tablet`).
    private var forcedWide: Bool {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "et-layout") == "tablet"
        #else
        return false
        #endif
    }

    @ViewBuilder private func screen(_ state: TonightState) -> some View {
        if widthClass == .regular {
            GeometryReader { geo in
                if geo.size.width > geo.size.height {
                    HStack(spacing: 10) {
                        column(state)
                        ScrollView { PartnerGlance(state: state).padding(.vertical, 14).padding(.trailing, 24) }
                            .frame(width: min(geo.size.width * 0.38, 420))
                    }
                } else {
                    column(state)
                }
            }
        } else {
            column(state)
        }
    }

    /// The controls stay under the thumb at the bottom while the rest scrolls. At the very large text sizes they would
    /// leave no room for anything else, so there they come last instead.
    private func column(_ state: TonightState) -> some View {
        let docked = state.mode == .both || !state.special
        let pinned = docked && !textSize.isAccessibilitySize
        return GeometryReader { geo in
            let sizes = TonightSizes(state: state, measured: measured, room: pinned && dockHeight > 0 ? geo.size.height - dockHeight : 0)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    content(state, sizes)
                    if docked && !pinned { dock(state) }
                    if forcedWide && widthClass != .regular { PartnerGlance(state: state) }
                    Color.clear.frame(height: 0).measured { .init(all: $0.maxY) }
                }
                .padding(.horizontal, 18).padding(.top, 2).padding(.bottom, 6)
                .coordinateSpace(.named(ColumnMeasure.space))
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onPreferenceChange(ColumnMeasure.self) { measured = $0 }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if pinned {
                    dock(state)
                        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 6)
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity)
                        .background(palette.bg)
                        .overlay(alignment: .top) {
                            LinearGradient(colors: [palette.bg.opacity(0), palette.bg], startPoint: .top, endPoint: .bottom)
                                .frame(height: 14).offset(y: -14).allowsHitTesting(false)
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockHeight = $0 }
                }
            }
            // what scrolls away goes under the status bar, not through its clock
            .overlay(alignment: .top) {
                Color.clear.frame(height: 0).background(palette.bg, ignoresSafeAreaEdges: .top)
            }
        }
    }

    @ViewBuilder private func content(_ state: TonightState, _ sizes: TonightSizes) -> some View {
        top(state)
        if let hold = state.snap.leakHold { LeakNote(state: state, hold: hold) }
        LayoutSwitch(state: state)
        if !TonightState.wholeBedSolo(state.snap) { whose(state) }

        if state.mode != .both && state.special {
            special(state)
        } else {
            if state.mode == .both {
                BothSidesView(state: state) { acting = $0 }
            } else {
                TonightHero(state: state, size: sizes.number)
            }
            HorizonView(people: state.mode == .both ? state.snap.people : [state.target], now: state.snap.now,
                        tz: state.snap.tz, fahrenheit: state.fahrenheit, clockStyle: state.clockStyle,
                        gradient: state.mode != .both, height: sizes.chart, showsKey: sizes.key)
            // TODO(tonight-cards): SoloNote (top)
            if state.mode == .me { MorningCardsView(state: state) }
            if !bannerShows(state.snap) {
                TonightNotes(state: state, phones: phones) { await loadPhones(state.me.id) }
            }
            if state.special {
                special(state)
            } else {
                // the question takes the plan's place, so it is in front of you and not under the controls
                if !(state.morning && askingEnd && !menu) { now(state) }
                if state.morning {
                    GettingUp(state: state, asking: $askingEnd) { endNight(state) }.showWhole()
                }
            }
        }
    }

    private func top(_ state: TonightState) -> some View {
        let snap = state.snap
        let dot = !state.connected ? palette.faint : snap.system?.online == true ? palette.good : palette.bad
        let speed = snap.speed ?? 1
        return HStack(spacing: 8) {
            // the screen's name is only read out, as on the web: the clock says enough
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel("Tonight")
                .accessibilityAddTraits([.isHeader, .isStaticText])
                .accessibilityIdentifier("screen-title")
            Circle().fill(dot).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(state.clock(snap.now)
                 + (speed != 1 && snap.system?.driver == "sim" ? " · sim ×\(Fmt.fixed(speed, speed == speed.rounded() ? 0 : 1))" : ""))
                .font(.subheadline).monospacedDigit().foregroundStyle(palette.mute)
                .accessibilityIdentifier("tonight-clock")
            Spacer(minLength: 0)
            NightScreenButton()
        }
        .frame(minHeight: 26)
    }

    private func whose(_ state: TonightState) -> some View {
        Segments(label: "Whose night", options: [
            .init(id: "view-me", label: "Me", on: state.mode == .me) { chosen = .me },
            .init(id: "view-both", label: "Both", on: state.mode == .both, enabled: state.partner != nil) { chosen = .both },
            .init(id: "view-partner", label: state.partner?.name ?? "Partner", on: state.mode == .partner,
                  enabled: state.partner != nil) { chosen = .partner },
        ], trough: palette.surf)
    }

    /// Lent to a guest, or split with this side off.
    @ViewBuilder private func special(_ state: TonightState) -> some View {
        if let guest = state.night.guest, !(state.sideOff && state.mode != .both) {
            GuestCard(state: state, guest: guest)
        } else {
            SplitOffCard(state: state, compact: state.mode == .both)
        }
    }

    /// The middle of the screen: a running flash, the way to turn an idle side on, or the plan.
    @ViewBuilder private func now(_ state: TonightState) -> some View {
        if let flash = state.activeFlash {
            FlashCard(state: state, flash: flash,
                      onExtend: { bigTaps += 1; act(state, "flash/extend") },
                      onStop: { bigTaps += 1; act(state, "flash/stop") })
                .showWhole()
        } else if state.showTurnOn && state.night.state == "out_of_bed" {
            OnHoldCard(state: state) { bigTaps += 1; act(state, "tonight", ["action": "resume"]) }
                .showWhole()
        } else if state.showTurnOn {
            if !state.others { PracticeBedNote(driver: state.snap.system?.driver).showWhole() }
            if !state.others {
                TodayCard(state: state, quiet: bannerShows(state.snap) || TonightNotes.urgent(state, phones)).showWhole()
            }
            TurnOnCard(state: state, tempC: onC ?? state.firstPhaseC, minutes: $onMinutes) { turnOn(state) }
                .showWhole()
        } else if state.manualOn {
            ManualOnCard(state: state, onExtend: { end in
                let left = ((end - state.snap.now) / 60).rounded()
                act(state, "adjust", ["delta_c": 0, "minutes": .number(left + 30), "until": "next_phase"])
            }, onTurnOff: { bigTaps += 1; act(state, "adjust/clear") })
                .showWhole()
        } else {
            PlanList(state: state)
        }
    }

    private func dock(_ state: TonightState) -> some View {
        TonightDock(state: state, shownC: state.showTurnOn ? onC ?? state.firstPhaseC : state.night.targetC, until: $until,
                    onFlash: { kind in bigTaps += 1; act(state, "flash", ["kind": .string(kind)]) },
                    onNudge: { nudge(state, $0) },
                    onMenu: { menu = true })
    }

    // MARK: Doing things

    private func act(_ state: TonightState, _ path: String, _ body: JSONValue = [:]) {
        let full = "\(state.basePath)/\(path)"
        Task { await model.act(full, body) }
    }

    private func nudge(_ state: TonightState, _ sign: Double) {
        nudges += 1
        if state.showTurnOn && starting == nil {
            onC = BedCommand.hold((onC ?? state.firstPhaseC) + sign * state.stepC, to: state.snap.bedLimits)
        } else {
            let lasts = state.manualOn || starting != nil ? AdjustUntil.nextPhase : until
            act(state, "adjust", ["delta_c": .number(sign * state.stepC), "until": .string(lasts.rawValue)])
        }
    }

    private func turnOn(_ state: TonightState) {
        bigTaps += 1
        var body: [String: JSONValue] = ["temp_c": .number(onC ?? state.firstPhaseC), "until": "next_phase"]
        if let onMinutes { body["minutes"] = .number(Double(onMinutes)) }
        let side = state.target.id, full = "\(state.basePath)/adjust", asked = JSONValue.object(body)
        starting = side
        Task {
            let on = await model.act(full, asked)
            guard starting == side else { return }
            starting = nil
            if on { onC = nil }                                // not taken: what was picked is still there
        }
    }

    private func endNight(_ state: TonightState) {
        askingEnd = false
        menu = false
        let full = "\(state.basePath)/tonight"
        let done = state.others ? "Night ended. \(state.target.name)'s side is off." : "Night ended. Your side is off."
        Task {
            guard await model.act(full, ["action": "end"]) else { return }
            bigTaps += 1                                       // felt when it is said: once it is so
            model.say(done)
        }
    }

    // MARK: Watching

    /// One of the app's own banners is up (they matter more than any note here).
    private func bannerShows(_ snap: Snapshot) -> Bool {
        lost || model.unreadable != nil || snap.system?.online == false || snap.system?.hub?.ok == false
    }

    /// Lost for 5 s, as the banner counts it: a blip of a reconnect hides nothing.
    private func watchConnection() async {
        lost = false
        guard !model.connected else { return }
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        if !Task.isCancelled && !model.connected { lost = true }
    }

    private func watchPhones(_ person: String) async {
        phones = nil
        while !Task.isCancelled {
            await loadPhones(person)
            try? await Task.sleep(nanoseconds: 60_000_000_000)
        }
    }

    private func loadPhones(_ person: String) async {
        guard model.auth?.enabled != true || model.auth?.me?.person == person else { phones = nil; return }
        if let r = try? await model.api.get("/api/people/\(person)/phones", as: PhonesInfo.self) { phones = r }
    }
}
