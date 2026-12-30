import SwiftUI
import EmberKit

// Guest mode on Tonight: controlling a guest side (`GuestCardView`) and starting guest mode from the Tonight sheet
// (`GuestStartRow`, `GuestStartView`). Matches `web/src/components/GuestCard.tsx`.

/// A side lent to a guest: one temperature, warmer / cooler, on / off. Nothing else, and nothing is recorded.
struct GuestCardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var scenePhase
    let person: PersonView

    /// Quick taps add up: each one steps from the last value asked for, not the lagging live one.
    @State private var pending: (c: Double, at: Date)?
    @State private var clearPending: Task<Void, Never>?
    @State private var nudges = 0
    @State private var taps = 0

    private let naming = BedSideNaming.shared

    private var fahrenheit: Bool { model.me?.settings.fahrenheit ?? true }
    private var step: Double { Fmt.stepC(fahrenheit: fahrenheit) }
    private var limits: ClosedRange<Double> { model.snapshot?.bedLimits ?? 10...45 }

    var body: some View {
        if let guest = person.night.guest {
            let zone = person.zone ?? "left"
            let side = naming.sideTitle(zone)
            let isOn = guest.on == true
            let shownC = shownTemp(guest)

            VStack(alignment: .leading, spacing: 14) {
                Text("\(side) · guest")
                    .font(.caption.weight(.medium))
                    .textCase(.uppercase)
                    .tracking(0.8)
                    .foregroundStyle(palette.faint)
                    .accessibilityIdentifier("guest-kicker")

                VStack(alignment: .leading, spacing: 6) {
                    BigTempView(tempC: isOn ? shownC : nil, fahrenheit: fahrenheit,
                                tint: isOn ? palette.text : palette.mute, size: 88, stale: !model.connected)
                        .accessibilityIdentifier("guest-temp")
                    Text(isOn
                         ? "Turns off \(Fmt.fixed(guest.morningOffMin ?? 40, 0)) min after they get up in the morning"
                         : "Was \(Fmt.temp(guest.tempC, fahrenheit: fahrenheit)) · turn it on any time")
                        .font(.subheadline)
                        .foregroundStyle(palette.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("guest-line")
                }

                controls(zone: zone, guest: guest, isOn: isOn)

                footer(zone: zone)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .asGroup("guest-card")
            .accessibilityLabel("\(side) guest controls")
            .sensoryFeedback(.selection, trigger: nudges)
            .sensoryFeedback(.impact(weight: .medium), trigger: taps)
            .task { await naming.refresh(using: model.api) }
            .onChange(of: scenePhase) { _, now in
                if now == .active { Task { await naming.refresh(using: model.api) } }
            }
        }
    }

    @ViewBuilder private func controls(zone: String, guest: GuestSide, isOn: Bool) -> some View {
        if textSize.isAccessibilitySize {
            VStack(spacing: 12) {
                powerButton(zone: zone, isOn: isOn)
                HStack(spacing: 12) {
                    stepButton(symbol: "+", label: "Warmer", id: "guest-warmer") { nudge(1, zone: zone, guest: guest) }
                    stepButton(symbol: "−", label: "Cooler", id: "guest-cooler") { nudge(-1, zone: zone, guest: guest) }
                }
            }
        } else {
            HStack(alignment: .center, spacing: 12) {
                powerButton(zone: zone, isOn: isOn)
                    .frame(maxHeight: .infinity)
                VStack(spacing: 12) {
                    stepButton(symbol: "+", label: "Warmer", id: "guest-warmer") { nudge(1, zone: zone, guest: guest) }
                    stepButton(symbol: "−", label: "Cooler", id: "guest-cooler") { nudge(-1, zone: zone, guest: guest) }
                }
                .frame(width: 96)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func powerButton(zone: String, isOn: Bool) -> some View {
        Button {
            taps += 1
            Task { await model.act("/api/guest/\(zone)/set", ["on": .bool(!isOn)]) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "power").font(.title3).accessibilityHidden(true)
                Text(isOn ? "Turn off" : "Turn on")
                    .font(.headline.weight(.regular))
            }
            .foregroundStyle(isOn ? palette.acc : palette.text)
            .frame(maxWidth: .infinity, minHeight: 76, maxHeight: .infinity)
            .padding(.horizontal, 16)
            .background(palette.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(isOn ? palette.acc.opacity(0.5) : palette.line2, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("guest-power")
    }

    private func stepButton(symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(symbol).font(.title.weight(.light))
                Text(label).font(.caption2.weight(.medium)).foregroundStyle(palette.mute)
            }
            .foregroundStyle(palette.text)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(palette.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func footer(zone: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if model.isOwner {
                Text("Guest mode keeps no record of the night.")
                    .font(.footnote)
                    .foregroundStyle(palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
                Button("End guest mode") {
                    taps += 1
                    Task { await model.act("/api/guest/\(zone)/stop") }
                }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("guest-stop")
            } else {
                Text("Guest mode keeps no record of the night. The person who set it up can end it.")
                    .font(.footnote)
                    .foregroundStyle(palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("guest-owner-note")
            }
        }
    }

    private func shownTemp(_ guest: GuestSide) -> Double {
        if let p = pending, Date().timeIntervalSince(p.at) < 4 { return p.c }
        return guest.tempC ?? 21.0
    }

    private func nudge(_ sign: Double, zone: String, guest: GuestSide) {
        nudges += 1
        let base = shownTemp(guest)
        let next = BedCommand.hold(base + sign * step, to: limits)
        pending = (next, Date())
        clearPending?.cancel()
        clearPending = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { pending = nil }
        }
        var body: [String: JSONValue] = ["temp_c": .number(next)]
        if guest.on != true { body["on"] = .bool(true) }
        Task { await model.act("/api/guest/\(zone)/set", .object(body)) }
    }
}

/// The "Guest mode" row inside the Tonight sheet (owner only): pushes the Guest mode form onto the sheet's stack.
struct GuestStartRow: View {
    @Environment(\.palette) private var palette
    let onDone: () -> Void

    var body: some View {
        NavigationLink {
            Page(title: "Guest mode") {
                GuestStartView(onDone: onDone)
            }
        } label: {
            OpenRow(title: "Guest mode", detail: "lend a side, or the whole bed")
                .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(palette.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
        .accessibilityIdentifier("sheet-guest")
    }
}

/// Start guest mode: which side, a temperature, and how soon it turns off after they get up. Owner only.
struct GuestStartView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    var onDone: (() -> Void)?

    @State private var zone = "right"
    @State private var pickedInitialZone = false
    @State private var tempC = 21.0
    @State private var mins = 40
    @State private var busy = false

    private let naming = BedSideNaming.shared
    private var fahrenheit: Bool { model.me?.settings.fahrenheit ?? true }

    var body: some View {
        let snap = model.snapshot
        let active = (snap?.guest ?? [:]).keys.sorted()

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 4) {
                Text("A guest gets a plain on / off and temperature, on the app and the bedside dial.")
                    .font(.subheadline)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Tip(
                    text: "No schedule, no Autopilot, and nothing about their night is kept. It turns itself off in the morning once they're up.",
                    label: "What is guest mode?"
                )
            }

            BedSidePickerView(
                value: $zone,
                halves: pickerHalves(snap),
                whole: "Whole bed",
                caption: "As you lie in bed, which side is the guest's? Tap it, or pick the whole bed.",
                label: "Which side is the guest's"
            )

            VStack(alignment: .leading, spacing: 0) {
                Row(title: "Temperature") {
                    TempStepper(label: "Temperature", valueC: $tempC, fahrenheit: fahrenheit,
                                range: snap?.bedLimits ?? 10...45)
                        .asGroup("guest-start-temp")
                }
                RowLine()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Turn off after they get up")
                        .font(.body)
                        .foregroundStyle(palette.text)
                    FlowRow(spacing: 8, lineSpacing: 8) {
                        ForEach([30, 40, 45], id: \.self) { m in
                            let selected = mins == m
                            Button("\(m) min") { mins = m }
                                .buttonStyle(PillButtonStyle(filled: selected))
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .accessibilityIdentifier("guest-mins-\(m)")
                        }
                    }
                }
                .padding(.vertical, 10)
            }
            .card(palette)

            if !active.isEmpty {
                Text("Already a guest on: \(active.map { naming.sideTitle($0) }.joined(separator: ", ")).")
                    .font(.footnote)
                    .foregroundStyle(palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("guest-active-note")
            }

            Button {
                Task { await start() }
            } label: {
                Text(busy ? "Starting…" : "Start guest mode")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(busy)
            .accessibilityIdentifier("guest-start-submit")
        }
        .onAppear {
            if !pickedInitialZone {
                zone = model.me?.zone == "left" ? "right" : "left"
                pickedInitialZone = true
            }
        }
    }

    private func pickerHalves(_ snap: Snapshot?) -> [String: BedSidePickerView.Half] {
        var out: [String: BedSidePickerView.Half] = [:]
        for z in ["left", "right"] {
            let p = snap?.people.first { $0.zone == z }
            let picked = zone == z || zone == "both"
            out[z] = BedSidePickerView.Half(
                name: picked ? "Guest" : p?.name,
                color: picked ? palette.acc : p.map { palette.person($0) }
            )
        }
        return out
    }

    private func start() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await model.api.json(
                "POST",
                "/api/guest/\(zone)/start",
                body: ["temp_c": .number(tempC), "morning_off_min": .number(Double(mins))]
            )
            model.say(zone == "both" ? "Whole bed in guest mode" : "\(naming.sideTitle(zone)) in guest mode")
            await model.refresh()
            onDone?()
        } catch {
            model.say("Couldn't start: \(error.localizedDescription)")
        }
    }
}
