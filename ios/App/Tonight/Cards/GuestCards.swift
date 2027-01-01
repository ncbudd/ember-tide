import SwiftUI
import EmberKit

// Guest mode: a side, or the whole bed, lent to someone for the night. Like `web/src/components/GuestCard.tsx`.

/// A side lent to a guest: one temperature, warmer and cooler, on and off. Nothing else, and nothing is recorded.
struct GuestCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let state: TonightState
    let guest: GuestSide

    /// Quick taps add up: each one steps from the last temperature asked for, not from the one that lags behind.
    @State private var asked: (c: Double, tap: Int)?
    @State private var nudges = 0
    @State private var taps = 0
    @ScaledMetric(relativeTo: .caption) private var stepWidth: CGFloat = 96

    private var on: Bool { guest.on == true }
    private var path: String { "/api/guest/\(state.target.zone ?? "left")" }

    var body: some View {
        let side = BedSideNaming.shared.title(state.target.zone)
        // at the very large text sizes Warmer and Cooler come below, side by side: next to "Turn off" they are too narrow
        let large = textSize.isAccessibilitySize
        let controls = large ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        let steps = large ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        VStack(alignment: .leading, spacing: 14) {
            CardKicker("\(side) · guest").accessibilityIdentifier("guest-title")
            VStack(alignment: .leading, spacing: 6) {
                BigTempView(tempC: on ? asked?.c ?? guest.tempC : nil, fahrenheit: state.fahrenheit,
                            tint: palette.text, stale: !state.connected)
                    .accessibilityIdentifier("guest-temp")
                Text(on ? "Turns off \(Fmt.fixed(guest.morningOffMin ?? 40)) min after they get up in the morning"
                     : "Was \(state.temp(guest.tempC)) · turn it on any time")
                    .font(.subheadline).foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("guest-line")
            }
            controls {
                Button {
                    taps += 1
                    Task { await model.act("\(path)/set", ["on": .bool(!on)]) }
                } label: {
                    PowerLabel(text: on ? "Turn off" : "Turn on")
                }
                .buttonStyle(SideButtonStyle(on: on))
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("guest-power")
                steps {
                    step("plus", "Warmer", 1)
                    step("minus", "Cooler", -1)
                }
                .frame(width: large ? nil : stepWidth)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Guest mode keeps no record of the night." + (state.isOwner ? "" : " The person who set it up can end it."))
                    .font(.footnote).foregroundStyle(palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("guest-note")
                if state.isOwner {
                    Button("End guest mode") {
                        taps += 1
                        Task { await model.act("\(path)/stop") }
                    }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("guest-end")
                }
            }
        }
        .padding(.vertical, 8)
        .asGroup("guest-card")
        .accessibilityLabel("\(side) guest controls")
        .sensoryFeedback(.selection, trigger: nudges)
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
        .task(id: asked?.tap) {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { asked = nil }
        }
    }

    private func step(_ symbol: String, _ name: String, _ sign: Double) -> some View {
        Button {
            nudges += 1
            let next = BedCommand.hold(Fmt.stepTemp(asked?.c ?? guest.tempC ?? 21, warmer: sign > 0, fahrenheit: state.fahrenheit), to: state.snap.bedLimits)
            asked = (next, nudges)
            var body: [String: JSONValue] = ["temp_c": .number(next)]
            if !on { body["on"] = .bool(true) }
            Task { await model.act("\(path)/set", .object(body)) }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3)
                Text(name).font(.caption).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .buttonStyle(SideButtonStyle())
        .accessibilityLabel(name)
        .accessibilityIdentifier("guest-\(name.lowercased())")
    }
}

/// "Guest mode" in the Tonight sheet; the form opens in the same sheet.
struct GuestStartRow: View {
    @Environment(\.palette) private var palette
    let state: TonightState
    let onDone: () -> Void

    var body: some View {
        NavigationLink {
            Page(title: "Guest mode") { GuestStart(state: state, onDone: onDone) }
        } label: {
            OpenRow(title: "Guest mode", detail: "lend a side, or the whole bed").padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sheet-guest")
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(palette.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
    }
}

/// Start guest mode: which side, a temperature, and how soon it turns off after they get up. Owner only.
struct GuestStart: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let state: TonightState
    let onDone: () -> Void

    @State private var zone: String
    @State private var tempC = 21.0
    @State private var minutes = 40
    @State private var problem: String?

    init(state: TonightState, onDone: @escaping () -> Void) {
        self.state = state
        self.onDone = onDone
        _zone = State(initialValue: state.me.zone == "left" ? "right" : "left")
    }

    var body: some View {
        let naming = BedSideNaming.shared
        // whoever has guest mode now, not when the sheet opened
        let active = ["left", "right"].filter { model.snapshot?.guest?[$0] != nil }
        HStack(alignment: .top, spacing: 4) {
            Text("A guest gets a plain on / off and temperature, on the app and the bedside dial.")
                .font(.subheadline).foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            Tip(text: "No schedule, no Autopilot, and nothing about their night is kept. It turns itself off in the morning once they're up.",
                label: "What is guest mode?")
        }
        LayoutSidePicker(value: $zone, halves: halves, whole: "Whole bed",
                         caption: "As you lie in bed, which side is the guest's? Tap it, or pick the whole bed.",
                         label: "Which side is the guest's")
        VStack(alignment: .leading, spacing: 10) {
            SayAndDo {
                Text("Temperature").font(.body)
            } buttons: {
                TempStepper(label: "Temperature", valueC: $tempC, fahrenheit: state.fahrenheit, range: state.snap.bedLimits)
                    .asGroup("guest-start-temp")
            }
            RowLine()
            Text("Turn off after they get up").font(.body)
            Choice(options: [30, 40, 45].map { (value: $0, label: "\($0) min") }, selection: $minutes)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Turn off after they get up")
        }
        .card(palette)
        if !active.isEmpty {
            Note("Already a guest on: \(active.map { naming.title($0) }.joined(separator: ", ")).")
                .accessibilityIdentifier("guest-already")
        }
        if let problem { ErrorLine(text: problem) }
        BusyButton { await start() } label: { busy in Text(busy ? "Starting…" : "Start guest mode") }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityIdentifier("guest-start")
            .sensoryFeedback(.selection, trigger: minutes)
    }

    /// Whoever sleeps there now, and the guest where they were put.
    private var halves: [String: LayoutSidePicker.Half] {
        var halves: [String: LayoutSidePicker.Half] = [:]
        for side in ["left", "right"] {
            let sleeper = state.snap.people.first { $0.zone == side }
            halves[side] = zone == side || zone == "both" ? LayoutSidePicker.Half(name: "Guest", color: palette.acc)
                : LayoutSidePicker.Half(name: sleeper?.name, color: sleeper.map { palette.person($0) })
        }
        return halves
    }

    private func start() async {
        problem = nil
        do {
            _ = try await model.api.json("POST", "/api/guest/\(zone)/start",
                                         body: ["temp_c": .number(tempC), "morning_off_min": .number(Double(minutes))])
            await model.refresh()
            onDone()
            model.say(zone == "both" ? "Whole bed in guest mode" : "\(BedSideNaming.shared.title(zone)) in guest mode")
        } catch {
            problem = "Couldn't start: \(error.localizedDescription)"          // here: a toast would be behind this sheet
        }
    }
}
