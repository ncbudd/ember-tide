import SwiftUI
import EmberKit

/// The Home tab of the Simple app (`Home` in `web/src/screens/SimpleApp.tsx`): one big number or word, a friendly
/// status line, morning check-in when appropriate, big flash and temperature buttons, and calm power actions.
struct SimpleHomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var textSize

    @State private var lastNight: (date: String, temp: String?)?
    @State private var thanks = false
    @State private var nudges = 0
    @State private var bigTaps = 0

    var body: some View {
        if let me = model.me, let snap = model.snapshot {
            let tonightState = TonightState(snap: snap, me: me, partner: model.partner, mode: .me, target: me,
                                            isOwner: model.isOwner, connected: model.connected)
            let morning = isMorning(now: snap.now, tz: snap.tz)
            let bucket = Int(snap.now / 600)

            Group {
                if let guest = me.night.guest {
                    guestScreen(me: me, snap: snap, guest: guest, tonightState: tonightState)
                } else {
                    mainScreen(me: me, snap: snap, tonightState: tonightState, morning: morning)
                }
            }
            .background(palette.bg)
            .task(id: "\(me.id)|\(morning)|\(bucket)") {
                guard morning else { return }
                await loadLastNight(me.id)
            }
            .onChange(of: me.id) { _, _ in
                lastNight = nil
                thanks = false
            }
            .sensoryFeedback(.selection, trigger: nudges)
            .sensoryFeedback(.impact(weight: .medium), trigger: bigTaps)
        }
    }

    // MARK: Guest screen

    private func guestScreen(me: PersonView, snap: Snapshot, guest: GuestSide, tonightState: TonightState) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let hold = snap.leakHold { LeakNote(state: tonightState, hold: hold) }
                SimpleGuestCard(person: me, guest: guest, snap: snap)
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Main Simple Home layout

    @ViewBuilder
    private func mainScreen(me: PersonView, snap: Snapshot, tonightState: TonightState, morning: Bool) -> some View {
        GeometryReader { geo in
            let landscape = widthClass == .regular && geo.size.width > geo.size.height
            ScrollView {
                Group {
                    if landscape {
                        VStack(alignment: .leading, spacing: 16) {
                            topBar(me: me, snap: snap)
                            if let hold = snap.leakHold { LeakNote(state: tonightState, hold: hold) }
                            HStack(alignment: .center, spacing: 36) {
                                hero(me: me, snap: snap)
                                    .frame(maxWidth: .infinity, minHeight: max(260, geo.size.height - 120))
                                VStack(spacing: 16) {
                                    notesAndCheckIn(me: me, tonightState: tonightState, morning: morning)
                                    Spacer(minLength: 0)
                                    controls(me: me, snap: snap)
                                    powerButtons(me: me, snap: snap)
                                }
                                .frame(width: min(max(340, geo.size.width * 0.42), 440))
                            }
                        }
                        .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 24)
                    } else {
                        VStack(spacing: 16) {
                            topBar(me: me, snap: snap)
                            if let hold = snap.leakHold { LeakNote(state: tonightState, hold: hold) }
                            // TODO(solo): SoloNote
                            Spacer(minLength: 8)
                            hero(me: me, snap: snap)
                            Spacer(minLength: 8)
                            notesAndCheckIn(me: me, tonightState: tonightState, morning: morning)
                            controls(me: me, snap: snap)
                            powerButtons(me: me, snap: snap)
                        }
                        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 20)
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity, minHeight: geo.size.height)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 0).background(palette.bg, ignoresSafeAreaEdges: .top)
            }
        }
    }

    // MARK: Sections

    private func topBar(me: PersonView, snap: Snapshot) -> some View {
        let clockStyle = Fmt.Clock(setting: me.settings.clock)
        return HStack(spacing: 10) {
            Text(me.name)
                .font(.body.weight(.medium))
                .foregroundStyle(palette.person(me))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("simple-name")
            Spacer(minLength: 8)
            Text(Fmt.clock(snap.now, tz: snap.tz, style: clockStyle))
                .font(.body).monospacedDigit()
                .foregroundStyle(palette.mute)
                .accessibilityIdentifier("simple-clock")
        }
        .frame(minHeight: 34)
    }

    private func hero(me: PersonView, snap: Snapshot) -> some View {
        let d = SimpleDescription.describe(me, snap: snap)
        let tint: Color = {
            if let kind = d.flashKind { return kind == "hot" ? palette.cool : palette.warm }
            return d.on ? palette.text : palette.mute
        }()
        return VStack(spacing: 8) {
            if d.word == "Away" {
                SimpleWordHero(word: "Away", size: 112)
                    .accessibilityIdentifier("simple-temp")
            } else {
                BigTempView(tempC: d.tempC, fahrenheit: me.settings.fahrenheit, tint: tint, size: 112, stale: !model.connected)
                    .accessibilityIdentifier("simple-temp")
            }
            Text(d.line)
                .font(.title3)
                .foregroundStyle(palette.mute)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
                .accessibilityIdentifier("simple-line")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func notesAndCheckIn(me: PersonView, tonightState: TonightState, morning: Bool) -> some View {
        if let q = me.night.awayCheck {
            AwayQuestion(state: tonightState, question: q)
        }
        if let away = me.night.away {
            AwayNote(state: tonightState, away: away)
        }
        if morning, let ln = lastNight, ln.temp == nil, !thanks {
            VStack(alignment: .leading, spacing: 12) {
                Text("How did you sleep?")
                    .font(.body)
                    .foregroundStyle(palette.text)
                if textSize.isAccessibilitySize {
                    VStack(spacing: 8) {
                        rateButton("Too cold", key: "cold", date: ln.date, personId: me.id)
                        rateButton("Just right", key: "right", date: ln.date, personId: me.id)
                        rateButton("Too warm", key: "warm", date: ln.date, personId: me.id)
                    }
                } else {
                    HStack(spacing: 8) {
                        rateButton("Too cold", key: "cold", date: ln.date, personId: me.id)
                        rateButton("Just right", key: "right", date: ln.date, personId: me.id)
                        rateButton("Too warm", key: "warm", date: ln.date, personId: me.id)
                    }
                }
            }
            .card(palette)
            .asGroup("simple-checkin")
        }
        if thanks {
            Text("Thanks. That helps get your nights right.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("simple-thanks")
        }
    }

    private func rateButton(_ label: String, key: String, date: String, personId: String) -> some View {
        Button {
            bigTaps += 1
            Task { await rate(personId: personId, date: date, temp: key) }
        } label: {
            Text(label)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(palette.text)
                .padding(.horizontal, 6).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(palette.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("simple-rate-\(key)")
    }

    private func controls(me: PersonView, snap: Snapshot) -> some View {
        let n = me.night
        let base = "/api/people/\(me.id)"
        let leakHold = snap.leakHold != nil
        let activeFlash: FlashState? = (n.flash != nil && (n.flash?.end ?? 0) > snap.now) ? n.flash : nil
        let extendMin = (activeFlash?.kind == "hot" ? me.settings.hotFlash : me.settings.coldFlash)?.extendMin ?? 5

        return SimpleBigControls(
            activeFlash: activeFlash,
            extendLabel: "\(Fmt.fixed(extendMin)) more minutes",
            stopLabel: "That's enough",
            flashesDisabled: leakHold,
            stepsDisabled: activeFlash != nil || leakHold,
            showStepLabels: true,
            stepWidth: 104,
            idPrefix: "",
            onHotFlash: { bigTaps += 1; Task { await model.act("\(base)/flash", ["kind": "hot"]) } },
            onColdFlash: { bigTaps += 1; Task { await model.act("\(base)/flash", ["kind": "cold"]) } },
            onExtend: { bigTaps += 1; Task { await model.act("\(base)/flash/extend") } },
            onStop: { bigTaps += 1; Task { await model.act("\(base)/flash/stop") } },
            onWarmer: { adjust(1, me: me, snap: snap) },
            onCooler: { adjust(-1, me: me, snap: snap) }
        )
    }

    private func powerButtons(me: PersonView, snap: Snapshot) -> some View {
        let n = me.night
        let base = "/api/people/\(me.id)"
        let leakHold = snap.leakHold != nil
        let activeFlash: FlashState? = (n.flash != nil && (n.flash?.end ?? 0) > snap.now) ? n.flash : nil
        let resumable = n.state == "paused" || n.state == "skipped"
        let idle = n.targetC == nil && !resumable && activeFlash == nil
        let first = me.phases?.first?.tempC ?? Fmt.fToC(70)

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 10)], spacing: 10) {
            if n.override != nil && n.override?.manual != true && activeFlash == nil && n.targetC != nil {
                Button("Back to my usual") {
                    bigTaps += 1
                    Task { await model.act("\(base)/adjust/clear") }
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(leakHold)
                .accessibilityIdentifier("simple-back-usual")
            }

            if n.away == nil {
                Button("Away for a few days") {
                    bigTaps += 1
                    model.say("You're marked away. Your side stays off until you're back.")
                    Task { await model.act("\(base)/away", ["away": true]) }
                }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("simple-away")
            }

            if resumable {
                Button("Turn back on") {
                    bigTaps += 1
                    Task { await model.act("\(base)/tonight", ["action": "resume"]) }
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(leakHold)
                .accessibilityIdentifier("simple-power")
            } else if n.override?.manual == true {
                Button("Turn off") {
                    bigTaps += 1
                    Task { await model.act("\(base)/adjust/clear") }
                }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("simple-power")
            } else if idle {
                Button("Turn on now") {
                    bigTaps += 1
                    Task { await model.act("\(base)/adjust", ["temp_c": .number(first), "until": "next_phase"]) }
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(leakHold)
                .accessibilityIdentifier("simple-power")
            } else {
                Button("Off tonight") {
                    bigTaps += 1
                    Task { await model.act("\(base)/tonight", ["action": "skip"]) }
                }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("simple-power")
            }
        }
    }

    // MARK: Actions & loading

    private func adjust(_ sign: Double, me: PersonView, snap: Snapshot) {
        nudges += 1
        let n = me.night
        let base = "/api/people/\(me.id)"
        let step = Fmt.stepC(fahrenheit: me.settings.fahrenheit)
        let activeFlash = n.flash != nil && (n.flash?.end ?? 0) > snap.now
        let resumable = n.state == "paused" || n.state == "skipped"
        let idle = n.targetC == nil && !resumable && !activeFlash
        let first = me.phases?.first?.tempC ?? Fmt.fToC(70)
        if idle {
            let nextC = BedCommand.hold((me.bed?.setpointC ?? first) + sign * step, to: snap.bedLimits)
            Task { await model.act("\(base)/adjust", ["temp_c": .number(nextC), "until": "next_phase"]) }
        } else {
            Task { await model.act("\(base)/adjust", ["delta_c": .number(sign * step), "until": "next_phase"]) }
        }
    }

    private func isMorning(now: Double, tz: String?) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz.flatMap { TimeZone(identifier: $0) } ?? .current
        let hour = cal.component(.hour, from: Date(timeIntervalSince1970: now))
        return hour >= 5 && hour < 13
    }

    private func loadLastNight(_ personId: String) async {
        guard let ns = try? await model.api.get("/api/people/\(personId)/nights?count=2", as: [SimpleNightItem].self) else { return }
        if let n = ns.first, n.inProgress != true, n.hasData == true, let date = n.date {
            lastNight = (date: date, temp: n.feedback?.temp)
        } else {
            lastNight = nil
        }
    }

    private func rate(personId: String, date: String, temp: String) async {
        do {
            _ = try await model.api.json("POST", "/api/people/\(personId)/feedback",
                                         body: ["date": .string(date), "temp": .string(temp)])
            lastNight = (date: date, temp: temp)
            thanks = true
        } catch {
            model.say("Couldn't save that")
        }
    }
}

/// A word ("Away") styled in place of the hero number, matching `BigTempView`'s `"Off"`.
struct SimpleWordHero: View {
    @Environment(\.palette) private var palette
    let word: String
    var size: CGFloat = 112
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

// MARK: Guest card (`web/src/components/GuestCard.tsx`)

/// A side lent to a guest: one temperature, warmer / cooler, on / off. Nothing else, and nothing is recorded.
struct SimpleGuestCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let person: PersonView
    let guest: GuestSide
    let snap: Snapshot

    @State private var fromFoot = UserDefaults.standard.bool(forKey: "et.bedFromFoot")
    @State private var pending: (c: Double, at: Date)?
    @State private var taps = 0

    private var fahrenheit: Bool { model.me?.settings.fahrenheit ?? person.settings.fahrenheit }
    private var zone: String { person.zone == "right" ? "right" : "left" }
    private var isOn: Bool { guest.on == true }

    private var sideTitle: String {
        let lieLeft = (zone == "left") != fromFoot
        return lieLeft ? "Left side" : "Right side"
    }

    private var shownC: Double {
        if let p = pending, Date().timeIntervalSince(p.at) < 4 { return p.c }
        return guest.tempC ?? 21.0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("\(sideTitle) · guest")
                .font(.caption.weight(.medium))
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(palette.faint)
                .accessibilityIdentifier("guest-heading")

            VStack(alignment: .leading, spacing: 6) {
                BigTempView(tempC: isOn ? shownC : nil, fahrenheit: fahrenheit, tint: palette.text, size: 100)
                    .accessibilityIdentifier("guest-temp")
                Text(isOn
                     ? "Turns off \(Int(guest.morningOffMin ?? 40)) min after they get up in the morning"
                     : "Was \(Fmt.temp(guest.tempC, fahrenheit: fahrenheit)) · turn it on any time")
                    .font(.subheadline)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("guest-line")
            }

            HStack(spacing: 12) {
                Button {
                    taps += 1
                    Task { await model.act("/api/guest/\(zone)/set", ["on": .bool(!isOn)]) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "power").font(.title3).accessibilityHidden(true)
                        Text(isOn ? "Turn off" : "Turn on").font(.headline)
                    }
                }
                .buttonStyle(SimpleBigButtonStyle(tint: isOn ? palette.acc : nil, tintedFill: false))
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityIdentifier("guest-power")

                VStack(spacing: 12) {
                    guestStep("plus", "Warmer", 1)
                    guestStep("minus", "Cooler", -1)
                }
                .frame(width: 104)
            }
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text(model.isOwner
                     ? "Guest mode keeps no record of the night."
                     : "Guest mode keeps no record of the night. The person who set it up can end it.")
                    .font(.footnote)
                    .foregroundStyle(palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
                if model.isOwner {
                    Button("End guest mode") {
                        taps += 1
                        Task { await model.act("/api/guest/\(zone)/stop") }
                    }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("guest-end")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(sideTitle) guest controls")
        .accessibilityIdentifier("guest-card")
        .sensoryFeedback(.selection, trigger: taps)
        .task { await loadOrientation() }
    }

    private func guestStep(_ symbol: String, _ name: String, _ sign: Double) -> some View {
        Button { nudge(sign) } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title2.weight(.light)).frame(minHeight: 22)
                Text(name).font(.caption.weight(.medium)).foregroundStyle(palette.mute).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .buttonStyle(SimpleBigButtonStyle(tint: nil, tintedFill: false))
        .accessibilityLabel(name)
        .accessibilityIdentifier("guest-\(name.lowercased())")
    }

    private func nudge(_ sign: Double) {
        taps += 1
        let step = Fmt.stepC(fahrenheit: fahrenheit)
        let base: Double = {
            if let p = pending, Date().timeIntervalSince(p.at) < 4 { return p.c }
            return guest.tempC ?? 21.0
        }()
        let next = BedCommand.hold(base + sign * step, to: snap.bedLimits)
        pending = (c: next, at: Date())
        var body: [String: JSONValue] = ["temp_c": .number(next)]
        if !isOn { body["on"] = .bool(true) }
        Task { await model.act("/api/guest/\(zone)/set", .object(body)) }
    }

    private func loadOrientation() async {
        guard let answer = try? await model.api.get("/api/bed-orientation", as: BedOrientationAnswer.self),
              let ff = answer.fromFoot else { return }
        fromFoot = ff
        UserDefaults.standard.set(ff, forKey: "et.bedFromFoot")
    }
}
