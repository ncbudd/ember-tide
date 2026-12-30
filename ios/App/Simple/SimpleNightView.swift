import SwiftUI
import EmberKit

/// The "Night screen" button in the top bar of Tonight (`Tonight.tsx`).
struct SimpleNightButton: View {
    let action: () -> Void
    var body: some View {
        Button("Night screen", action: action)
            .buttonStyle(PillButtonStyle())
            .accessibilityLabel("Night screen: just the temperature and flashes")
            .accessibilityIdentifier("night-screen-button")
    }
}

/// In bed / middle of the night (`web/src/screens/Simple.tsx`): pure black for OLED (with an optional deep-red tint),
/// one temperature in a 270° dial, + and − under the right thumb, two flashes on the left.
struct SimpleNightView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var textSize

    let person: PersonView
    let partner: PersonView?
    let night: Bool
    let onExit: () -> Void

    @State private var nudges = 0
    @State private var bigTaps = 0

    private static let loC = Fmt.fToC(55)
    private static let hiC = Fmt.fToC(90)

    var body: some View {
        if let snap = model.snapshot {
            let red = person.settings.simpleRed == true
            let nightPalette = red ? Palette.amoledRed : Palette.amoled
            let tonightState = TonightState(snap: snap, me: person, partner: partner, mode: .me, target: person,
                                            isOwner: model.isOwner, connected: model.connected)

            GeometryReader { geo in
                let landscape = widthClass == .regular && geo.size.width > geo.size.height
                Group {
                    if landscape {
                        landscapeLayout(snap: snap, nightPalette: nightPalette, red: red, tonightState: tonightState)
                    } else {
                        portraitLayout(snap: snap, nightPalette: nightPalette, red: red, tonightState: tonightState, size: geo.size)
                    }
                }
                .padding(.horizontal, landscape ? 32 : 20)
                .padding(.top, 16)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(nightPalette.bg.ignoresSafeArea())
            .environment(\.palette, nightPalette)
            .foregroundStyle(nightPalette.text)
            .tint(nightPalette.acc)
            .preferredColorScheme(.dark)
            .asGroup("night-screen")
            .sensoryFeedback(.selection, trigger: nudges)
            .sensoryFeedback(.impact(weight: .medium), trigger: bigTaps)
        }
    }

    // MARK: Layouts

    private func portraitLayout(snap: Snapshot, nightPalette: Palette, red: Bool,
                                tonightState: TonightState, size: CGSize) -> some View {
        let short = size.height < 700
        let content = VStack(spacing: short ? 10 : 18) {
            if let hold = snap.leakHold { LeakNote(state: tonightState, hold: hold) }
            topBar(snap: snap, nightPalette: nightPalette)

            if textSize.isAccessibilitySize {
                let side = min(size.width - 40, 260)
                dial(snap: snap, nightPalette: nightPalette, red: red, side: side)
                    .frame(width: side, height: side)
                    .frame(maxWidth: .infinity)
            } else {
                GeometryReader { mid in
                    let maxDial: CGFloat = widthClass == .regular ? 400 : (size.height >= 780 ? 340 : 270)
                    let side = max(160, min(mid.size.width * 0.82, mid.size.height, maxDial))
                    dial(snap: snap, nightPalette: nightPalette, red: red, side: side)
                        .frame(width: side, height: side)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxHeight: .infinity)
            }

            controls(snap: snap)
                .frame(maxWidth: 620)
            footer(snap: snap)
                .frame(maxWidth: 620)
        }

        return Group {
            if textSize.isAccessibilitySize {
                ScrollView { content }
                    .scrollBounceBehavior(.basedOnSize)
            } else {
                content
            }
        }
    }

    private func landscapeLayout(snap: Snapshot, nightPalette: Palette, red: Bool, tonightState: TonightState) -> some View {
        VStack(spacing: 18) {
            if let hold = snap.leakHold { LeakNote(state: tonightState, hold: hold) }
            topBar(snap: snap, nightPalette: nightPalette)
            HStack(alignment: .center, spacing: 48) {
                GeometryReader { mid in
                    let side = max(200, min(mid.size.width, mid.size.height, 400))
                    dial(snap: snap, nightPalette: nightPalette, red: red, side: side)
                        .frame(width: side, height: side)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 18) {
                    Spacer(minLength: 0)
                    controls(snap: snap)
                    footer(snap: snap)
                }
                .frame(width: 400)
            }
        }
    }

    // MARK: Top bar

    private func topBar(snap: Snapshot, nightPalette: Palette) -> some View {
        let fahrenheit = person.settings.fahrenheit
        let clockStyle = Fmt.Clock(setting: person.settings.clock)
        return HStack(spacing: 10) {
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel("Night screen")
                .accessibilityValue(person.settings.simpleRed == true ? "red" : "black")
                .accessibilityIdentifier("night-tint")
            Text(Fmt.clock(snap.now, tz: snap.tz, style: clockStyle))
                .font(.subheadline).monospacedDigit()
                .foregroundStyle(nightPalette.mute)
                .accessibilityIdentifier("night-clock")
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                if person.name != "Me" {
                    Text(person.name).foregroundStyle(nightPalette.mute)
                }
                if let partner, let pt = partner.night.targetC {
                    Text(" · \(partner.name) \(Fmt.temp(pt, fahrenheit: fahrenheit))")
                        .foregroundStyle(nightPalette.faint)
                        .monospacedDigit()
                }
            }
            .font(.subheadline)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("night-top-who")
        }
        .frame(minHeight: 34)
    }

    // MARK: Circular dial

    private func dial(snap: Snapshot, nightPalette: Palette, red: Bool, side: CGFloat) -> some View {
        let n = person.night
        let fahrenheit = person.settings.fahrenheit
        let activeFlash: FlashState? = (n.flash != nil && (n.flash?.end ?? 0) > snap.now) ? n.flash : nil
        let off = n.targetC == nil
        let shown = activeFlash?.targetC ?? n.targetC
        let mine = red ? nightPalette.text : nightPalette.person(person)
        let ring = activeFlash.map { $0.kind == "hot" ? nightPalette.cool : nightPalette.warm } ?? mine

        let frac: Double = {
            guard let shown else { return 0 }
            return min(1, max(0, (shown - Self.loC) / (Self.hiC - Self.loC)))
        }()
        let flashFrac: Double = {
            guard let f = activeFlash, let start = f.start, let end = f.end else { return 0 }
            return max(0, min(1, (end - snap.now) / max(1, end - start)))
        }()

        let status = statusText(snap: snap, activeFlash: activeFlash, off: off)
        let hint = hintText(activeFlash: activeFlash, off: off)

        return ZStack {
            Canvas { ctx, size in
                let scale = min(size.width, size.height) / 100
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = 46 * scale

                var track = Path()
                track.addArc(center: center, radius: radius, startAngle: .degrees(135), endAngle: .degrees(405), clockwise: false)
                ctx.stroke(track, with: .color(nightPalette.line2),
                           style: StrokeStyle(lineWidth: 1.8 * scale, lineCap: .round))

                if activeFlash != nil {
                    let endDeg = 135 + 270 * max(0.001, flashFrac)
                    var arc = Path()
                    arc.addArc(center: center, radius: radius, startAngle: .degrees(135), endAngle: .degrees(endDeg), clockwise: false)
                    ctx.stroke(arc, with: .color(ring),
                               style: StrokeStyle(lineWidth: 2.4 * scale, lineCap: .round))
                } else if !off {
                    let endDeg = 135 + 270 * max(0.001, frac)
                    var arc = Path()
                    arc.addArc(center: center, radius: radius, startAngle: .degrees(135), endAngle: .degrees(endDeg), clockwise: false)
                    ctx.stroke(arc, with: .color(ring.opacity(0.85)),
                               style: StrokeStyle(lineWidth: 2.4 * scale, lineCap: .round))

                    let rad = (135 + 270 * frac) * .pi / 180
                    let kx = center.x + radius * cos(rad)
                    let ky = center.y + radius * sin(rad)
                    let r = 2.8 * scale
                    ctx.fill(Path(ellipseIn: CGRect(x: kx - r, y: ky - r, width: r * 2, height: r * 2)),
                             with: .color(nightPalette.text))
                }
            }
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                BigTempView(
                    tempC: (off && activeFlash == nil) ? nil : shown,
                    fahrenheit: fahrenheit,
                    tint: activeFlash != nil ? ring : nightPalette.text,
                    size: min(side * 0.36, 108)
                )
                .accessibilityIdentifier("night-temp")

                if !status.isEmpty {
                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(nightPalette.mute)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("night-status")
                }
                if let hint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(nightPalette.mute.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("night-hint")
                }
            }
            .frame(maxWidth: side * 0.72)
        }
    }

    // MARK: Controls & footer

    private func controls(snap: Snapshot) -> some View {
        let n = person.night
        let base = "/api/people/\(person.id)"
        let activeFlash: FlashState? = (n.flash != nil && (n.flash?.end ?? 0) > snap.now) ? n.flash : nil
        let extra = (activeFlash?.kind == "cold" ? person.settings.coldFlash : person.settings.hotFlash)?.extendMin ?? 5

        return SimpleBigControls(
            activeFlash: activeFlash,
            extendLabel: "+\(Fmt.fixed(extra)) min",
            stopLabel: "Stop",
            flashesDisabled: false,
            stepsDisabled: activeFlash != nil,
            showStepLabels: false,
            stepWidth: 88,
            idPrefix: "night-",
            onHotFlash: { bigTaps += 1; Task { await model.act("\(base)/flash", ["kind": "hot"]) } },
            onColdFlash: { bigTaps += 1; Task { await model.act("\(base)/flash", ["kind": "cold"]) } },
            onExtend: { bigTaps += 1; Task { await model.act("\(base)/flash/extend") } },
            onStop: { bigTaps += 1; Task { await model.act("\(base)/flash/stop") } },
            onWarmer: { adjust(1, snap: snap) },
            onCooler: { adjust(-1, snap: snap) }
        )
    }

    private func footer(snap: Snapshot) -> some View {
        let n = person.night
        let base = "/api/people/\(person.id)"
        return FlowRow(spacing: 20, lineSpacing: 4) {
            if n.state == "paused" {
                Button("Resume now") {
                    bigTaps += 1
                    Task { await model.act("\(base)/tonight", ["action": "resume"]) }
                }
                .accessibilityIdentifier("night-power")
            } else if n.skip == true {
                Button("Turn my side back on") {
                    bigTaps += 1
                    Task { await model.act("\(base)/tonight", ["action": "resume"]) }
                }
                .accessibilityIdentifier("night-power")
            } else {
                Button("Off tonight") {
                    bigTaps += 1
                    Task { await model.act("\(base)/tonight", ["action": "skip"]) }
                }
                .accessibilityIdentifier("night-power")
            }

            if n.override != nil && n.targetC != nil {
                Button("Undo change") {
                    bigTaps += 1
                    Task { await model.act("\(base)/adjust/clear") }
                }
                .accessibilityIdentifier("night-undo")
            }

            Button(night ? "Exit night screen" : "Show chart") {
                onExit()
            }
            .accessibilityIdentifier("night-exit")
        }
        .buttonStyle(LinkButtonStyle())
        .frame(maxWidth: .infinity)
    }

    // MARK: Wording & actions

    private func statusText(snap: Snapshot, activeFlash: FlashState?, off: Bool) -> String {
        let n = person.night
        let fahrenheit = person.settings.fahrenheit
        let clockStyle = Fmt.Clock(setting: person.settings.clock)

        if let f = activeFlash, let end = f.end {
            return "\(f.kind == "hot" ? "Hot" : "Cold") flash · \(Fmt.mmss(end - snap.now)) left"
        }
        if activeFlash == nil && n.flash != nil, let baseC = n.baseC {
            return "Easing back to \(Fmt.temp(baseC + (n.override?.deltaC ?? 0), fahrenheit: fahrenheit))"
        }
        if n.state == "paused", let pauseUntil = n.pauseUntil {
            return "Paused until \(Fmt.clock(pauseUntil, tz: snap.tz, style: clockStyle))"
        }
        if off {
            return n.skip == true ? "Off for tonight" : "Your side is off"
        }
        if let ov = n.override {
            if ov.tempC != nil && (n.phaseName ?? "").isEmpty {
                return ov.back == true ? "On again: you're back in bed" : "Turned on by hand"
            }
            return "\(ov.deltaC.map { Fmt.delta($0, fahrenheit: fahrenheit) } ?? "Changed") until the next phase"
        }
        return n.phaseName ?? ""
    }

    private func hintText(activeFlash: FlashState?, off: Bool) -> String? {
        let n = person.night
        if activeFlash == nil && (n.state == "paused" || (off && n.skip == true)) {
            return "+ or − turns it back on"
        }
        if activeFlash == nil && off {
            return "+ or − turns it on"
        }
        return nil
    }

    private func adjust(_ sign: Double, snap: Snapshot) {
        nudges += 1
        let n = person.night
        let base = "/api/people/\(person.id)"
        let step = Fmt.stepC(fahrenheit: person.settings.fahrenheit)
        let off = n.targetC == nil
        let resumable = n.state == "paused" || n.state == "skipped"
        if off && !resumable {
            let nextC = BedCommand.hold((person.bed?.setpointC ?? Fmt.fToC(70)) + sign * step, to: snap.bedLimits)
            Task { await model.act("\(base)/adjust", ["temp_c": .number(nextC), "until": "next_phase"]) }
        } else {
            Task { await model.act("\(base)/adjust", ["delta_c": .number(sign * step), "until": "next_phase"]) }
        }
    }
}
