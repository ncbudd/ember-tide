import SwiftUI
import EmberKit

/// Settings → Bed hub (`HubCard`, `LightControl`, `QuietFanControl` in `web/src/components/HubControls.tsx`,
/// `LightGuide` in `Care.tsx`, and Maintenance / Details from `web/src/studio/Hub.tsx`):
/// status line, owner faults with advice, light colour guide, brightness & colour presets, quiet fan,
/// restart, water fill, and collapsible hardware details.
struct SettingsHubView: View {
    private enum HubSheet: String, Identifiable {
        case restart, fill
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase

    @State private var detail: HubDetailAnswer?
    @State private var care: CareListAnswer?
    @State private var sheet: HubSheet?
    @State private var busyAction = false

    var body: some View {
        if let snap = model.snapshot {
            let hub = snap.system?.hub
            let caps = Set(snap.system?.capabilities ?? [])
            let hasLight = caps.contains("led_dim")
            let hasFan = caps.contains("fan_quiet")
            let hasControls = desk.owner && (hasLight || hasFan)
            let hasMaintenance = desk.owner && (caps.contains("reboot") || caps.contains("water_fill"))
            let faults = desk.owner && hub?.ok != true ? (detail?.faults ?? []) : []

            VStack(alignment: .leading, spacing: 14) {
                if hub != nil || hasControls {
                    SettingsCard {
                        if let hub {
                            Row(
                                title: "Status",
                                detail: hub.ok == true ? "The hub reports no problems." : "Reported by the hub."
                            ) {
                                Text(hub.line ?? "")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(hub.ok == true ? palette.good : palette.warn)
                                    .multilineTextAlignment(.trailing)
                                    .accessibilityIdentifier("hub-status")
                            }
                            .padding(.vertical, 4)
                        }

                        ForEach(Array(faults.enumerated()), id: \.offset) { _, fault in
                            RowLine()
                            VStack(alignment: .leading, spacing: 3) {
                                let side = fault.zone.map { " · \(BedSideNaming.shared.lower($0))" } ?? ""
                                Text((fault.name ?? "The hub reported a problem") + side)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(palette.text)
                                if let advice = fault.advice, !advice.isEmpty {
                                    Text(advice)
                                        .font(.footnote)
                                        .foregroundStyle(palette.mute)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("hub-fault-\(fault.code ?? "unknown")")
                        }

                        if desk.owner && hasLight {
                            if hub != nil || !faults.isEmpty { RowLine() }
                            HubLightControl(snap: snap)
                                .padding(.vertical, 10)
                        }

                        if desk.owner && hasFan {
                            if hub != nil || !faults.isEmpty || (desk.owner && hasLight) { RowLine() }
                            HubQuietFanControl(snap: snap)
                        }
                    }
                    .settingRow("hub")
                }

                if let guide = care?.hubGuide {
                    HubLightGuideView(guide: guide, id: "hub.lightguide.phone")
                }

                if hasMaintenance {
                    SectionHeader("Maintenance")
                    SettingsCard {
                        if caps.contains("reboot") {
                            SettingRow(
                                id: "hub-restart",
                                title: "Restart the hub",
                                detail: "Clears most small glitches. Temperatures resume afterwards."
                            ) {
                                SettingPill("Restart…", id: "hub-restart-btn") { sheet = .restart }
                            }
                        }
                        if caps.contains("water_fill") {
                            if caps.contains("reboot") { RowLine() }
                            let untried = detail?.untried?.contains("water_fill") == true
                            SettingRow(
                                id: "hub-fill",
                                title: "Add water",
                                detail: "Starts the hub's fill mode." + (untried ? " Not tried on this setup yet." : "")
                            ) {
                                SettingPill(untried ? "Add water (not tried yet)…" : "Add water…", id: "hub-fill-btn") {
                                    sheet = .fill
                                }
                            }
                        }
                    }
                }

                if desk.owner, let detail, detail.available == true {
                    HubDetailsFold(detail: detail, fallbackFirmware: snap.system?.firmware)
                }

                if desk.owner {
                    StudioLink(
                        label: "Restart, adding water and more detail are on the Bed hub page.",
                        path: "/studio/hub",
                        id: "studio-hub"
                    )
                }
            }
            .task(id: scenePhase == .active) {
                guard scenePhase == .active else { return }
                await BedSideNaming.shared.refresh(model.api)
                care = try? await model.api.get("/api/care", as: CareListAnswer.self)
                guard desk.owner else { return }
                while !Task.isCancelled {
                    detail = try? await model.api.get("/api/hub", as: HubDetailAnswer.self)
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                }
            }
            .sheet(item: $sheet) { which in
                let running = snap.people.contains { $0.night.state == "rhythm" || $0.night.state == "out_of_bed_hold" }
                switch which {
                case .restart:
                    HubRestartSheet(running: running, busy: $busyAction) {
                        await runHubAction("restart", running: running)
                    }
                    .environment(\.palette, palette)
                    .interactiveDismissDisabled(busyAction)
                case .fill:
                    let untried = detail?.untried?.contains("water_fill") == true
                    HubFillSheet(running: running, untried: untried, busy: $busyAction) {
                        await runHubAction("fill", running: running)
                    }
                    .environment(\.palette, palette)
                    .interactiveDismissDisabled(busyAction)
                }
            }
        }
    }

    private func runHubAction(_ what: String, running: Bool) async {
        busyAction = true
        defer { busyAction = false }
        do {
            _ = try await model.api.json("POST", "/api/hub/\(what)", body: ["confirm": true, "force": .bool(running)])
            await model.refresh()
            model.say(what == "restart"
                ? "Restarting the hub. It's back in about a minute."
                : "Fill mode started.")
            sheet = nil
        } catch {
            model.say(error.localizedDescription.isEmpty ? "That didn't work." : error.localizedDescription)
        }
    }
}

// MARK: Light brightness and colour presets (`LightControl` in `HubControls.tsx`)

private struct HubLightControl: View {
    private struct Preset: Hashable {
        let id: String
        let name: String
        let rgb: [Int]

        var isLight: Bool {
            0.299 * Double(rgb[0]) + 0.587 * Double(rgb[1]) + 0.114 * Double(rgb[2]) > 170
        }

        var color: Color {
            Color(.sRGB, red: Double(rgb[0]) / 255, green: Double(rgb[1]) / 255, blue: Double(rgb[2]) / 255)
        }
    }

    private static let presets: [Preset] = [
        Preset(id: "warm", name: "Warm", rgb: [255, 160, 80]),
        Preset(id: "amber", name: "Amber", rgb: [255, 120, 30]),
        Preset(id: "rose", name: "Rose", rgb: [235, 110, 140]),
        Preset(id: "moon-blue", name: "Moon blue", rgb: [110, 150, 255]),
        Preset(id: "sage", name: "Sage", rgb: [130, 200, 150]),
        Preset(id: "white", name: "White", rgb: [255, 255, 255]),
    ]

    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let snap: Snapshot

    @State private var level: Int?
    @State private var commitTask: Task<Void, Never>?

    private var live: Int? { snap.system?.brightness.map { Int($0.rounded()) } }
    private var shown: Int { level ?? live ?? 0 }
    private var hasRgb: Bool { snap.system?.capabilities?.contains("led_rgb") == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Brightness").font(.body).foregroundStyle(palette.text)
                    Spacer(minLength: 8)
                    Text(shown == 0 ? "Off" : "\(shown)%")
                        .font(.body).monospacedDigit().foregroundStyle(palette.mute)
                        .accessibilityIdentifier("hub-brightness-value")
                }
                Slider(
                    value: Binding(
                        get: { Double(shown) },
                        set: { value in
                            let stepped = max(0, min(100, Int((value / 5).rounded()) * 5))
                            level = stepped
                            scheduleCommit(stepped)
                        }
                    ),
                    in: 0...100,
                    step: 5
                )
                .tint(palette.acc)
                .frame(minHeight: 44)
                .accessibilityLabel("Hub light brightness")
                .accessibilityIdentifier("hub-brightness")
            }

            if hasRgb {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Colour").font(.body).foregroundStyle(palette.text)
                    FlowRow(spacing: 8, lineSpacing: 8) {
                        offSwatch
                        ForEach(Self.presets, id: \.id) { preset in
                            colorSwatch(preset)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Hub light colour")
                }
            }
        }
        .onDisappear { commitTask?.cancel() }
    }

    private var offSwatch: some View {
        let on = live == 0
        return Button {
            commitTask?.cancel()
            level = 0
            Task {
                await send(["brightness": 0])
                if level == 0 { level = nil }
            }
        } label: {
            Text("Off")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.text)
                .frame(width: 44, height: 44)
                .background(palette.raise, in: Circle())
                .overlay(Circle().strokeBorder(on ? palette.text : palette.line2, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Off")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("hub-color-off")
    }

    private func colorSwatch(_ preset: Preset) -> some View {
        let on = live != 0 && sameColor(snap.system?.rgb, preset.rgb)
        let darkInk = palette.isLight ? palette.text : palette.bg
        let lightInk = palette.isLight ? palette.bg : palette.text
        return Button {
            var body: [String: JSONValue] = ["rgb": .array(preset.rgb.map { .number(Double($0)) })]
            if shown < 5 { body["brightness"] = 30 }
            Task { await send(.object(body)) }
        } label: {
            Circle()
                .fill(preset.color)
                .frame(width: 44, height: 44)
                .overlay {
                    if on {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(preset.isLight ? darkInk : lightInk)
                    }
                }
                .overlay(Circle().strokeBorder(on ? palette.text : (preset.isLight ? palette.line2 : .clear), lineWidth: on ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("hub-color-\(preset.id)")
    }

    private func sameColor(_ a: [Int]?, _ b: [Int]) -> Bool {
        guard let a, a.count == 3, b.count == 3 else { return false }
        return zip(a, b).allSatisfy { abs($0 - $1) <= 2 }
    }

    private func scheduleCommit(_ value: Int) {
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            await send(["brightness": .number(Double(value))])
            if level == value { level = nil }
        }
    }

    private func send(_ body: JSONValue) async {
        do {
            _ = try await model.api.json("PUT", "/api/hub/light", body: body)
            await model.refresh()
        } catch {
            model.say(error.localizedDescription.isEmpty ? "That didn't work." : error.localizedDescription)
        }
    }
}

// MARK: Quiet fan (`QuietFanControl` in `HubControls.tsx`)

private struct HubQuietFanControl: View {
    @Environment(AppModel.self) private var model
    let snap: Snapshot
    @State private var pending: Bool?

    var body: some View {
        let on = pending ?? (snap.system?.quiet == true)
        ToggleRow(
            title: "Quiet fan",
            detail: "Slower and quieter. The topper may take a little longer to reach a temperature.",
            isOn: Binding(
                get: { on },
                set: { next in
                    pending = next
                    Task {
                        do {
                            _ = try await model.api.json("PUT", "/api/hub/fan", body: ["quiet": .bool(next)])
                            await model.refresh()
                        } catch {
                            model.say(error.localizedDescription.isEmpty ? "That didn't work." : error.localizedDescription)
                        }
                        if pending == next { pending = nil }
                    }
                }
            )
        )
        .padding(.vertical, 4)
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityIdentifier("hub-quiet-fan")
    }
}

// MARK: Light colour guide (`LightGuide` in `Care.tsx`)

private struct HubLightGuideView: View {
    @Environment(\.palette) private var palette
    let guide: HubLightGuide
    let id: String

    var body: some View {
        Fold(id: id, title: guide.title ?? "What the hub's light colours mean", summary: guide.source) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array((guide.items ?? []).enumerated()), id: \.offset) { _, pair in
                    if pair.count >= 2 {
                        let name = pair[0]
                        let what = pair[1]
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            HStack(spacing: 6) {
                                if let dot = dotColor(for: name) {
                                    Circle()
                                        .fill(dot)
                                        .frame(width: 10, height: 10)
                                        .overlay(Circle().strokeBorder(palette.line2, lineWidth: 1))
                                        .accessibilityHidden(true)
                                }
                                Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(palette.text)
                            }
                            .frame(minWidth: 110, alignment: .leading)
                            Text(what).font(.subheadline).foregroundStyle(palette.mute)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let source = guide.source, let note = guide.note {
                    Text("\(source). \(note)")
                        .font(.footnote)
                        .foregroundStyle(palette.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
        }
    }

    private func dotColor(for name: String) -> Color? {
        switch name.lowercased().split(separator: " ").last.map(String.init) {
        case "blue": return palette.cool
        case "orange": return palette.warm
        case "red": return palette.bad
        case "purple": return palette.warn
        case "green": return palette.good
        case "white": return palette.text
        default: return nil
        }
    }
}

// MARK: Owner hub details (`Hub.tsx`)

private struct HubDetailsFold: View {
    @Environment(\.palette) private var palette
    let detail: HubDetailAnswer
    let fallbackFirmware: String?

    var body: some View {
        let version = detail.firmware?.version ?? fallbackFirmware
        Fold(id: "settings.hub.details", title: "Details", summary: version) {
            VStack(alignment: .leading, spacing: 0) {
                let waterText = detail.waterOk == nil ? "—" : detail.waterOk == true ? "OK" : "Check the water"
                let raw = HubFormat.waterRawText(detail.waterRaw)
                infoRow(
                    "Water",
                    value: waterText,
                    note: detail.waterOk == false && !raw.isEmpty
                        ? "The hub reports: \(raw). What these numbers mean isn't confirmed, so it's worth a look."
                        : nil
                )
                RowLine()
                infoRow("Safety check", value: detail.safetyOk == nil ? "—" : detail.safetyOk == true ? "OK" : "Not passing")
                RowLine()
                let wifiValue = detail.wifi?.dbm.map { "\(detail.wifi?.words ?? "") · \(Fmt.fixed($0)) dBm" } ?? "—"
                let wifiNote = [detail.wifi?.name, detail.wifi?.address].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                infoRow("Wi-Fi", value: wifiValue, note: wifiNote.isEmpty ? nil : wifiNote)
                RowLine()
                infoRow("Last restart", value: detail.uptimeS.map(HubFormat.ago) ?? "—")
                RowLine()
                let cmdNote = detail.commandReceived.map {
                    $0 ? "The hub confirmed our last command arrived." : "Waiting for the hub to confirm our last command."
                }
                infoRow("Last command received", value: detail.lastCommand ?? "—", note: cmdNote)
                RowLine()
                let rpmText = (detail.fan?.rpm ?? [:]).keys.sorted().map { z in
                    "\(BedSideNaming.shared.lower(z).replacingOccurrences(of: " side", with: "")) \(Fmt.fixed(detail.fan?.rpm?[z] ?? 0)) rpm"
                }.joined(separator: " · ")
                let pwmNote = detail.fan?.pwm.map { "Power \(Fmt.fixed($0))%" }
                infoRow("Fan", value: rpmText.isEmpty ? "—" : rpmText, note: pwmNote)
                if let humidity = detail.humidity {
                    RowLine()
                    infoRow("Room humidity", value: "\(Fmt.fixed(humidity))%")
                }
                RowLine()
                infoRow("Firmware", value: version ?? "—")
                if let build = detail.firmware?.build, !build.isEmpty {
                    RowLine()
                    infoRow("Build", value: build)
                }
                if let panel = detail.firmware?.panel, !panel.isEmpty {
                    RowLine()
                    infoRow("Light panel", value: panel)
                }
                Note("Updates aren't installed automatically while the hub is kept on the home network, so it stays on the version it has. There's nothing to install from here.")
                    .padding(.top, 8)
            }
        }
    }

    private func infoRow(_ title: String, value: String, note: String? = nil) -> some View {
        Row(title: title, detail: note) {
            Text(value)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(palette.mute)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 4)
    }
}

// MARK: Maintenance confirmation sheets (`Hub.tsx`)

private struct HubRestartSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let running: Bool
    @Binding var busy: Bool
    let confirm: () async -> Void

    var body: some View {
        SheetFrame(title: "Restart the hub?") {
            Text("The hub restarts and is back in about a minute. Temperatures resume afterwards.")
                .font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
            if running {
                Note("A night is running, so both sides pause heating and cooling for that minute.")
                    .accessibilityIdentifier("hub-restart-running")
            }
            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("hub-restart-cancel")
                Button(running ? "Restart anyway" : "Restart") { Task { await confirm() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("hub-restart-confirm")
            }
            .padding(.top, 6)
        }
    }
}

private struct HubFillSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let running: Bool
    let untried: Bool
    @Binding var busy: Bool
    let confirm: () async -> Void

    private static let steps = [
        "Make sure nobody is on the topper.",
        "Start fill mode here, then add water as the maker describes.",
        "Stop when it's full, then check the status here.",
    ]

    var body: some View {
        SheetFrame(title: "Add water") {
            Text("This puts the hub into its fill mode. Follow the maker's instructions for adding water.")
                .font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1).").font(.subheadline.weight(.medium)).foregroundStyle(palette.mute)
                        Text(step).font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if untried {
                Text("Not tried on this setup yet. Go slowly, and stop if anything looks wrong.")
                    .font(.subheadline).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("hub-fill-untried")
            }
            if running {
                Note("A night is running. Filling now interrupts it.")
                    .accessibilityIdentifier("hub-fill-running")
            }
            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("hub-fill-cancel")
                Button(running ? "Start anyway" : "Start fill mode") { Task { await confirm() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("hub-fill-confirm")
            }
            .padding(.top, 6)
        }
    }
}
