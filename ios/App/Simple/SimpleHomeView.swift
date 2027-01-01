import SwiftUI
import EmberKit

/// Home of the Simple app (`Home` in `web/src/screens/SimpleApp.tsx`): one big number or word, a friendly line about
/// what the side is doing, the morning's one question, the big flash and temperature buttons, and a few calm ones.
struct SimpleHomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var textSize
    /// What starts or changes something waits for the connection, as on Tonight; what turns something off can always be
    /// tried.
    @Environment(\.connectionLost) private var lost

    /// The newest night once it is over, and what was said about its temperature.
    @State private var lastNight: (date: String, temp: String?)?
    @State private var thanks = false
    /// Quick taps on a side that is off add up.
    @State private var asked = AskedTemp()
    @State private var nudges = 0
    @State private var bigTaps = 0

    var body: some View {
        if let me = model.me, let snap = model.snapshot {
            let state = TonightState(snap: snap, me: me, partner: model.partner, mode: .me, target: me,
                                     isOwner: model.isOwner, connected: model.connected)
            let morning = Self.isMorning(snap)
            Group {
                if let guest = me.night.guest {
                    lent(state, guest)
                } else {
                    home(state, morning: morning)
                }
            }
            .background(palette.bg)
            // what scrolls up must not show through under the clock
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 0).background(palette.bg, ignoresSafeAreaEdges: .top)
            }
            .task(id: "\(me.id) \(morning) \(Int(snap.now / 600))") {
                if morning { await loadLastNight(me.id) }
            }
            .task { await BedSideNaming.shared.refresh(model.api) }
            .onChange(of: me.id) {
                lastNight = nil
                thanks = false
                asked = AskedTemp()
            }
            .sensoryFeedback(.selection, trigger: nudges)
            .sensoryFeedback(.impact(weight: .medium), trigger: bigTaps)
        }
    }

    // MARK: Layout

    /// Your side is lent to a guest: only their card.
    private func lent(_ state: TonightState, _ guest: GuestSide) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let hold = state.snap.leakHold { LeakNote(state: state, hold: hold) }
                GuestCard(state: state, guest: guest)
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func home(_ state: TonightState, morning: Bool) -> some View {
        GeometryReader { geo in
            let wide = widthClass == .regular && geo.size.width > geo.size.height
            ScrollView {
                if wide {
                    // a tablet on its side: the temperature on the left, everything to tap on the right
                    VStack(spacing: 16) {
                        top(state)
                        if let hold = state.snap.leakHold { LeakNote(state: state, hold: hold) }
                        HStack(alignment: .center, spacing: 36) {
                            hero(state).frame(maxWidth: .infinity)
                            VStack(spacing: 16) {
                                notes(state, morning: morning)
                                Spacer(minLength: 0)
                                controls(state)
                                power(state)
                            }
                            .frame(width: min(max(340, geo.size.width * 0.4), 440))
                        }
                        .frame(minHeight: max(260, geo.size.height - 110))
                    }
                    .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 20)
                } else {
                    VStack(spacing: 16) {
                        top(state)
                        if let hold = state.snap.leakHold { LeakNote(state: state, hold: hold) }
                        // TODO(solo): SoloNote
                        Spacer(minLength: 0)
                        hero(state)                              // in the middle of the room that is left
                        Spacer(minLength: 0)
                        notes(state, morning: morning)
                        controls(state)
                        power(state)
                    }
                    .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
                    .frame(maxWidth: 620)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    // MARK: The pieces

    private func top(_ state: TonightState) -> some View {
        HStack(spacing: 10) {
            Text(state.me.name).font(.callout.weight(.medium)).foregroundStyle(palette.person(state.me))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("simple-name")
            Spacer(minLength: 8)
            Text(state.clock(state.snap.now)).font(.callout).monospacedDigit().foregroundStyle(palette.mute)
                .accessibilityIdentifier("simple-clock")
        }
        .frame(minHeight: 34)
    }

    private func hero(_ state: TonightState) -> some View {
        let d = SimpleDescription.describe(state.me, snap: state.snap)
        let tint = d.flashKind.map { $0 == "hot" ? palette.cool : palette.warm } ?? palette.text
        return VStack(spacing: 8) {
            Group {
                if d.on || d.word == "Off" {
                    BigTempView(tempC: d.on ? d.tempC : nil, fahrenheit: state.fahrenheit, tint: tint, size: 116,
                                stale: !state.connected)
                } else {
                    SimpleWord(word: d.word, size: 116).opacity(state.connected ? 1 : 0.45)
                }
            }
            .accessibilityIdentifier("simple-temp")
            Text(lost ? "Last updated \(state.clock(state.snap.now))" : d.line).font(.title3).foregroundStyle(palette.mute)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
                .accessibilityIdentifier("simple-line")
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18).padding(.bottom, 6)
    }

    /// Away (the morning's question and the note with its way back) and how last night was.
    @ViewBuilder
    private func notes(_ state: TonightState, morning: Bool) -> some View {
        if let question = state.night.awayCheck { AwayQuestion(state: state, question: question) }
        if let away = state.night.away { AwayNote(state: state, away: away) }
        if morning, let last = lastNight, last.temp == nil, !thanks {
            VStack(alignment: .leading, spacing: 12) {
                Text("How did you sleep?").font(.body)
                let three = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                three {
                    answer("Too cold", "cold", state, last.date)
                    answer("Just right", "right", state, last.date)
                    answer("Too warm", "warm", state, last.date)
                }
            }
            .card(palette)
            .asGroup("simple-checkin")
        }
        if thanks {
            Text("Thanks. That helps get your nights right.").font(.subheadline).foregroundStyle(palette.mute)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("simple-thanks")
        }
    }

    private func answer(_ label: String, _ key: String, _ state: TonightState, _ date: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            bigTaps += 1
            Task { await rate(state.basePath, date, key) }
        } label: {
            Text(label).font(.subheadline).foregroundStyle(palette.text)
                .multilineTextAlignment(.center)
                .padding(6)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(palette.bg, in: shape)
                .overlay(shape.strokeBorder(palette.line2, lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("simple-rate-\(key)")
    }

    private func controls(_ state: TonightState) -> some View {
        let me = state.me, base = state.basePath
        let leak = state.snap.leakHold != nil                 // the leak shut-off: nothing may turn the side back on
        let flash = state.activeFlash
        let more = (flash?.kind == "hot" ? me.settings.hotFlash : me.settings.coldFlash)?.extendMin ?? 5
        return SimpleBigControls(
            flash: flash, moreLabel: "\(Fmt.fixed(more)) more minutes", stopLabel: "That's enough",
            flashesOff: leak || lost, stepsOff: flash != nil || leak || lost, prefix: "simple-",
            onFlash: { kind in
                bigTaps += 1
                Task { await model.act("\(base)/flash", ["kind": .string(kind)]) }
            },
            onMore: {
                bigTaps += 1
                Task { await model.act("\(base)/flash/extend") }
            },
            onStop: {
                bigTaps += 1
                Task { await model.act("\(base)/flash/stop") }
            },
            onStep: { sign in adjust(sign, state) })
    }

    /// Nothing running and nothing to resume: the plus and the minus turn the side on by hand.
    private func idle(_ state: TonightState) -> Bool {
        let n = state.night
        return n.targetC == nil && n.state != "paused" && n.state != "skipped" && state.activeFlash == nil
    }

    private func first(_ state: TonightState) -> Double { state.me.phases?.first?.tempC ?? Fmt.fToC(70) }

    private func adjust(_ sign: Double, _ state: TonightState) {
        nudges += 1
        let base = state.basePath, step = state.stepC
        if idle(state) {
            turnOn(at: BedCommand.hold((asked.c ?? state.me.bed?.setpointC ?? first(state)) + sign * step, to: state.snap.bedLimits), state)
        } else {
            Task { await model.act("\(base)/adjust", ["delta_c": .number(sign * step), "until": "next_phase"]) }
        }
    }

    private func turnOn(at c: Double, _ state: TonightState) {
        let path = "\(state.basePath)/adjust", tap = asked.ask(c)
        Task {
            await model.act(path, ["temp_c": .number(c), "until": "next_phase"])
            asked.ended(tap)
        }
    }

    private func power(_ state: TonightState) -> some View {
        let n = state.night, base = state.basePath
        let leak = state.snap.leakHold != nil
        let flash = state.activeFlash
        let resumable = n.state == "paused" || n.state == "skipped"
        let start = first(state)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
            if let change = n.override, change.manual != true, flash == nil, n.targetC != nil {
                calm("Back to my usual", "simple-usual", off: leak) { await model.act("\(base)/adjust/clear") }
            }
            if n.away == nil {
                calm("Away for a few days", "simple-away", click: false) {
                    guard await model.act("\(base)/away", ["away": true]) else { return }
                    bigTaps += 1                                  // felt when it is said: once it is so
                    model.say("You're marked away. Your side stays off until you're back.")
                }
            }
            if resumable {
                calm("Turn back on", "simple-power", off: leak || lost) { await model.act("\(base)/tonight", ["action": "resume"]) }
            } else if n.override?.manual == true {
                calm("Turn off", "simple-power") { await model.act("\(base)/adjust/clear") }
            } else if idle(state) {
                calm("Turn on now", "simple-power", off: leak || lost) { turnOn(at: start, state) }
            } else {
                calm("Off tonight", "simple-power") { await model.act("\(base)/tonight", ["action": "skip"]) }
            }
        }
    }

    private func calm(_ title: String, _ id: String, off: Bool = false, click: Bool = true,
                      _ action: @escaping @MainActor () async -> Void) -> some View {
        Button {
            if click { bigTaps += 1 }
            Task { await action() }
        } label: {
            Text(title).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .buttonStyle(SoftButtonStyle())
        .disabled(off)
        .accessibilityIdentifier(id)
    }

    // MARK: The morning's question

    /// 5 in the morning to 1 in the afternoon, by the bed's clock.
    private static func isMorning(_ snap: Snapshot) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = snap.tz.flatMap { TimeZone(identifier: $0) } ?? .current
        let hour = calendar.component(.hour, from: Date(timeIntervalSince1970: snap.now))
        return hour >= 5 && hour < 13
    }

    private func loadLastNight(_ person: String) async {
        guard let nights = try? await model.api.get("/api/people/\(person)/nights?count=2", as: [SimpleNightItem].self) else { return }
        // only the newest night, once it is over: never ask about the night before by mistake
        if let n = nights.first, n.inProgress != true, n.hasData == true, let date = n.date {
            lastNight = (date, n.feedback?.temp)
        } else {
            lastNight = nil
        }
    }

    private func rate(_ base: String, _ date: String, _ temp: String) async {
        do {
            _ = try await model.api.json("POST", "\(base)/feedback", body: ["date": .string(date), "temp": .string(temp)])
            lastNight = (date, temp)
            thanks = true
        } catch {
            model.say("Couldn't save that")
        }
    }
}

/// A word ("Away") where the big number would be, as `BigTempView` writes "Off".
private struct SimpleWord: View {
    @Environment(\.palette) private var palette
    let word: String
    let size: CGFloat
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        let points = size * min(scale, 1.5)
        Text(word)
            .font(.system(size: points * 0.6, weight: palette.isLight ? .regular : .light))
            .foregroundStyle(palette.mute)
            .frame(minHeight: points * 1.1)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}
