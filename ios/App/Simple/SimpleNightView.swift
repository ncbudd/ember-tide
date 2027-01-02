import SwiftUI
import EmberKit

// The night screen, and how Tonight shows it in its own place (`simple` in `web/src/screens/Tonight.tsx`).

// MARK: In place of Tonight

/// Put on Tonight: while the night screen is up it stands in for everything there, without the tabs. It opens with
/// "Night screen by default", once you are in bed for the night ("Night screen once I'm in bed"), or from the "Night
/// screen" button, and then stays until you leave it. Leaving the Tonight tab starts this over, as on the web.
struct NightScreen: ViewModifier {
    @Environment(AppModel.self) private var model
    let me: PersonView
    let partner: PersonView?
    let snap: Snapshot
    @State private var gate = NightScreenGate()

    func body(content: Content) -> some View {
        let byDefault = me.settings.simpleDefault == true
        let night = me.settings.simpleAtNight == true && Fmt.isNight(me, snap)
        let onTab = model.tab == .tonight
        let up = onTab && gate.shows(byDefault: byDefault, night: night)
        // one view of its own (not a Group, which would hand what follows to whichever of the two is there): appearing
        // and disappearing below mean Tonight as a whole, not the change from one to the other
        ZStack {
            if up {
                SimpleNightView(person: me, partner: partner, snap: snap, night: night) { gate.leave() }
            } else {
                content.environment(\.openNightScreen, OpenNightScreen { gate.enter() })
            }
        }
        .toolbar(up ? .hidden : .automatic, for: .tabBar)
        .onAppear {
            gate.follow(byDefault: byDefault, night: night)
            model.nightScreen = onTab && gate.shows(byDefault: byDefault, night: night)
        }
        .onChange(of: [byDefault, night]) { gate.follow(byDefault: byDefault, night: night) }
        .onChange(of: onTab) { _, now in
            if now { gate.follow(byDefault: byDefault, night: night) } else { gate = NightScreenGate() }
        }
        .onChange(of: up) { _, now in model.nightScreen = now }
        // Tonight left (another tab, a page on top of it, the Simple app): opened anew it starts over
        .onDisappear {
            gate = NightScreenGate()
            model.nightScreen = false
        }
    }
}

/// Opens the night screen from inside Tonight.
struct OpenNightScreen {
    var open: () -> Void = {}
    init(_ open: @escaping () -> Void = {}) { self.open = open }
}

private struct OpenNightScreenKey: EnvironmentKey { static let defaultValue = OpenNightScreen() }
extension EnvironmentValues {
    var openNightScreen: OpenNightScreen {
        get { self[OpenNightScreenKey.self] }
        set { self[OpenNightScreenKey.self] = newValue }
    }
}

/// "Night screen" at the top of Tonight: small and quiet next to the clock, with a finger-sized place to tap.
struct NightScreenButton: View {
    @Environment(\.palette) private var palette
    @Environment(\.openNightScreen) private var night

    var body: some View {
        Button { night.open() } label: {
            Text("Night screen")
                .font(.footnote).foregroundStyle(palette.mute)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 11)
                .frame(minHeight: 26)
                .overlay(Capsule().strokeBorder(palette.line2, lineWidth: 1))
                .padding(.vertical, 9).padding(.leading, 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Night screen: just the temperature and flashes")
        .accessibilityIdentifier("night-screen-button")
        .padding(.vertical, -9)                                // the row stays as low as the clock
    }
}

// MARK: The night screen

/// In bed, in the middle of the night (`web/src/screens/Simple.tsx`): pure black, one temperature in a dial, + and −
/// under the right thumb, the two flashes on the left. The colours are the black look's, or its red one.
struct SimpleNightView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var textSize
    /// What starts or changes something waits for the connection, as on Tonight; what turns something off can always be
    /// tried.
    @Environment(\.connectionLost) private var lost

    let person: PersonView
    let partner: PersonView?
    let snap: Snapshot
    /// Up because it is night: leaving it is "Exit night screen", otherwise "Show chart".
    let night: Bool
    let onExit: () -> Void

    /// Quick taps on a side that is off add up.
    @State private var asked = AskedTemp()
    @State private var nudges = 0
    @State private var bigTaps = 0

    /// The dial goes from 55 °F to 90 °F.
    private static let low = Fmt.fToC(55), high = Fmt.fToC(90)

    private var palette: Palette { .night(person.settings) }
    private var n: NightView { person.night }
    private var base: String { "/api/people/\(person.id)" }
    private var fahrenheit: Bool { person.settings.fahrenheit }
    /// A flash that is running; easing back after one counts as normal.
    private var flash: FlashState? {
        guard let f = n.flash, let end = f.end, snap.now < end else { return nil }
        return f
    }
    private var off: Bool { n.targetC == nil }

    var body: some View {
        GeometryReader { geo in
            let wide = widthClass == .regular && geo.size.width > geo.size.height
            let edges = EdgeInsets(top: 14, leading: widthClass == .regular ? 32 : 20, bottom: 12, trailing: widthClass == .regular ? 32 : 20)
            Group {
                if wide {
                    beside(geo.size).padding(edges)
                } else if textSize.isAccessibilitySize {
                    // very large text: everything under each other, scrolling to the edge of the screen
                    ScrollView { stacked(geo.size, fitted: false).padding(edges) }.scrollBounceBehavior(.basedOnSize)
                } else {
                    stacked(geo.size, fitted: true).padding(edges)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.bg.ignoresSafeArea())
        .environment(\.palette, palette)
        .foregroundStyle(palette.text)
        .tint(palette.acc)
        .asGroup("night-screen")
        .onChange(of: person.id) { asked = AskedTemp() }
        .sensoryFeedback(.selection, trigger: nudges)
        .sensoryFeedback(.impact(weight: .medium), trigger: bigTaps)
    }

    // MARK: Layout

    /// A phone, or a tablet held upright: everything under each other, the dial in the room that is left.
    private func stacked(_ size: CGSize, fitted: Bool) -> some View {
        let most: CGFloat = widthClass == .regular ? min(size.height * 0.52, 400) : 270
        return VStack(spacing: 18) {
            top
            if let hold = snap.leakHold { LeakNote(state: state, hold: hold) }
            if fitted {
                GeometryReader { room in
                    let side = max(150, min(size.width * 0.7, room.size.height, most))
                    dial(side).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                dial(min(size.width - 40, most))
            }
            controls.frame(maxWidth: 620)
            foot.frame(maxWidth: 620)
        }
    }

    /// A tablet on its side: the dial on the left, the controls on the right.
    private func beside(_ size: CGSize) -> some View {
        VStack(spacing: 18) {
            top
            if let hold = snap.leakHold { LeakNote(state: state, hold: hold) }
            HStack(alignment: .bottom, spacing: 48) {
                GeometryReader { room in
                    let side = max(200, min(room.size.width, room.size.height, size.height * 0.52, 400))
                    dial(side).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                VStack(spacing: 18) {
                    controls
                    foot
                }
                .frame(width: min(max(340, size.width * 0.4), 440))
            }
        }
    }

    private var state: TonightState {
        TonightState(snap: snap, me: person, partner: partner, mode: .me, target: person,
                     isOwner: model.isOwner, connected: model.connected)
    }

    // MARK: The top line

    private var top: some View {
        HStack(spacing: 10) {
            // the screen's name is only read out; with it, whether the red tint is on
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel("Night screen")
                .accessibilityValue(person.settings.simpleRed == true ? "Red tint" : "")
                .accessibilityAddTraits([.isHeader, .isStaticText])
                .accessibilityIdentifier("night-screen-title")
            Text(Fmt.clock(snap.now, tz: snap.tz, style: Fmt.Clock(setting: person.settings.clock)))
                .monospacedDigit()
                .accessibilityIdentifier("night-clock")
            Spacer(minLength: 8)
            who.lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityIdentifier("night-who")
        }
        .font(.subheadline)
        .foregroundStyle(palette.mute)
        .frame(minHeight: 26)
    }

    /// Whose side this is and, while the other side is on, what it is set to.
    private var who: Text {
        let name = Text(person.name == "Me" ? "" : person.name)
        guard let partner, let t = partner.night.targetC else { return name }
        return name + Text(" · \(partner.name) \(Fmt.temp(t, fahrenheit: fahrenheit))").foregroundStyle(palette.faint)
    }

    // MARK: The dial

    private func dial(_ side: CGFloat) -> some View {
        let shown = flash?.targetC ?? n.targetC
        let ring = flash.map { $0.kind == "hot" ? palette.cool : palette.warm } ?? palette.nightPerson(person)
        let part = shown.map { min(1, max(0, ($0 - Self.low) / (Self.high - Self.low))) } ?? 0
        let left: Double = {
            guard let f = flash, let start = f.start, let end = f.end else { return 0 }
            return max(0, min(1, (end - snap.now) / max(1, end - start)))
        }()
        let track = palette.line2, knob = palette.text
        let flashing = flash != nil, dark = off

        return ZStack {
            Canvas { context, size in
                let unit = min(size.width, size.height) / 100
                let middle = CGPoint(x: size.width / 2, y: size.height / 2), radius = 46 * unit
                func arc(to share: Double) -> Path {
                    Path { $0.addArc(center: middle, radius: radius, startAngle: .degrees(135),
                                     endAngle: .degrees(135 + 270 * share), clockwise: false) }
                }
                context.stroke(arc(to: 1), with: .color(track), style: StrokeStyle(lineWidth: 1.8 * unit, lineCap: .round))
                let wide = StrokeStyle(lineWidth: 2.4 * unit, lineCap: .round)
                if flashing {
                    // how much of the flash is left
                    context.stroke(arc(to: max(0.001, left)), with: .color(ring), style: wide)
                } else if !dark {
                    context.stroke(arc(to: max(0.001, part)), with: .color(ring.opacity(0.85)), style: wide)
                    let angle = (135 + 270 * part) * Double.pi / 180
                    let at = CGPoint(x: middle.x + radius * CGFloat(cos(angle)), y: middle.y + radius * CGFloat(sin(angle)))
                    let r = 2.8 * unit
                    context.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)), with: .color(knob))
                }
            }
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                BigTempView(tempC: off && flash == nil ? nil : shown, fahrenheit: fahrenheit,
                            tint: flash == nil ? palette.text : ring, size: min(side * 0.36, 100), stale: !model.connected)
                    .accessibilityIdentifier("night-temp")
                if !status.isEmpty {
                    Text(status).font(.subheadline).foregroundStyle(palette.mute)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("night-status")
                }
                if let hint {
                    Text(hint).font(.caption).foregroundStyle(palette.mute)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("night-hint")
                }
            }
            .frame(maxWidth: side * 0.76)
        }
        .frame(width: side, height: side)
    }

    /// One short line about what the side is doing.
    private var status: String {
        if lost { return "Last updated \(Fmt.clock(snap.now, tz: snap.tz, style: Fmt.Clock(setting: person.settings.clock)))" }
        if let f = flash, let end = f.end {
            return "\(f.kind == "hot" ? "Hot" : "Cold") flash · \(Fmt.mmss(end - snap.now)) left"
        }
        if n.flash != nil, let back = n.baseC {
            return "Easing back to \(Fmt.temp(back + (n.override?.deltaC ?? 0), fahrenheit: fahrenheit))"
        }
        if n.state == "paused", let until = n.pauseUntil {
            return "Paused until \(Fmt.clock(until, tz: snap.tz, style: Fmt.Clock(setting: person.settings.clock)))"
        }
        if off { return n.skip == true ? "Off for tonight" : "Your side is off" }
        if let change = n.override {
            if change.tempC != nil && (n.phaseName ?? "").isEmpty {
                return change.back == true ? "On again: you're back in bed" : "Turned on by hand"
            }
            return "\(change.deltaC.map { Fmt.delta($0, fahrenheit: fahrenheit) } ?? "Changed") until the next phase"
        }
        return n.phaseName ?? ""
    }

    /// A quieter line under it, when + or − would do something one might not expect.
    private var hint: String? {
        guard flash == nil, !lost else { return nil }
        if n.state == "paused" || (off && n.skip == true) { return "+ or − turns it back on" }
        return off ? "+ or − turns it on" : nil
    }

    // MARK: The controls

    private var controls: some View {
        let extra = (flash?.kind == "cold" ? person.settings.coldFlash : person.settings.hotFlash)?.extendMin ?? 5
        return SimpleBigControls(
            flash: flash, moreLabel: "+\(Fmt.fixed(extra)) min", stopLabel: "Stop",
            flashesOff: lost, stepsOff: flash != nil || lost, stepNames: false, stepWidth: 88, prefix: "night-",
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
            onStep: { sign in adjust(sign) })
    }

    private func adjust(_ sign: Double) {
        nudges += 1
        let step = Fmt.stepC(fahrenheit: fahrenheit)
        let resumable = n.state == "paused" || n.state == "skipped"
        if off && !resumable {
            // nothing is running: on by hand, from where the bed was left
            let next = BedCommand.hold((asked.c ?? person.bed?.setpointC ?? Fmt.fToC(70)) + sign * step, to: snap.bedLimits)
            let tap = asked.ask(next)
            Task {
                await model.act("\(base)/adjust", ["temp_c": .number(next), "until": "next_phase"])
                asked.ended(tap)
            }
        } else {
            Task { await model.act("\(base)/adjust", ["delta_c": .number(sign * step), "until": "next_phase"]) }
        }
    }

    private var foot: some View {
        FlowRow(spacing: 20, lineSpacing: 0) {
            if n.state == "paused" {
                link("Resume now", "night-power", off: lost) { await model.act("\(base)/tonight", ["action": "resume"]) }
            } else if n.skip == true {
                link("Turn my side back on", "night-power", off: lost) { await model.act("\(base)/tonight", ["action": "resume"]) }
            } else {
                link("Off tonight", "night-power") { await model.act("\(base)/tonight", ["action": "skip"]) }
            }
            if n.override != nil && n.targetC != nil {
                link("Undo change", "night-undo") { await model.act("\(base)/adjust/clear") }
            }
            Button(night ? "Exit night screen" : "Show chart") { onExit() }
                .buttonStyle(NightLinkStyle())
                .accessibilityIdentifier("night-exit")
        }
        .frame(maxWidth: .infinity)
    }

    private func link(_ title: String, _ id: String, off: Bool = false, _ action: @escaping @MainActor () async -> Void) -> some View {
        Button(title) {
            bigTaps += 1
            Task { await action() }
        }
        .buttonStyle(NightLinkStyle())
        .disabled(off)
        .accessibilityIdentifier(id)
    }
}

/// The quiet underlined choices at the foot of the night screen.
private struct NightLinkStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline)
            .underline()
            .foregroundStyle(palette.mute.opacity(configuration.isPressed ? 0.6 : 1))
            .padding(.horizontal, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.35)
    }
}
