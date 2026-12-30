import SwiftUI
import EmberKit

/// Settings → Side of the bed (`SideRows` in `web/src/settings/SettingsPage.tsx` and `BedSidePicker.tsx`):
/// pick your side on the bed drawing, check sides live with the bed, swap with your partner, and (owner only)
/// choose whether the bed names its sides as you lie or from the foot of the bed.
struct SettingsSideView: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette

    @State private var swapAsk = false
    @State private var checking = false
    @State private var busy = false

    private var orientation: BedOrientationStore { BedOrientationStore.shared }

    var body: some View {
        if let me = desk.me, let snap = model.snapshot {
            let partner = snap.people.first { $0.id != me.id }
            SettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    BedSidePickerView(
                        value: BedSide(rawValue: me.zone ?? ""),
                        halves: peopleHalves(snap.people),
                        label: "My side of the bed"
                    ) { side in
                        pick(side, me: me, partner: partner)
                    }
                    .settingRow("side")

                    Note("Tap the other half to change it.")

                    FlowRow(spacing: 8, lineSpacing: 8) {
                        Button("Check sides with the bed") { checking = true }
                            .buttonStyle(PillButtonStyle())
                            .accessibilityIdentifier("side-check")
                            .settingRow("side-check")
                        if partner != nil {
                            Button("Swap sides") { swapAsk = true }
                                .buttonStyle(PillButtonStyle())
                                .accessibilityIdentifier("side-swap")
                                .settingRow("side-swap")
                        }
                    }

                    if desk.owner {
                        RowLine()
                        BedOrientationRow()
                    }
                }
                .padding(.vertical, 4)
            }
            .task {
                await orientation.refresh(model)
                await BedSideNaming.shared.refresh(model.api)
            }
            .sheet(isPresented: $checking) {
                SideCheckSheet(personId: me.id)
                    .environment(model)
                    .environment(\.palette, palette)
            }
            .sheet(isPresented: $swapAsk) {
                if let partner {
                    SwapSidesSheet(me: me, partner: partner, busy: $busy) {
                        await swap()
                    }
                    .environment(\.palette, palette)
                    .interactiveDismissDisabled(busy)
                }
            }
        }
    }

    private func peopleHalves(_ people: [PersonView]) -> [BedSide: BedSidePickerView.Half] {
        var out: [BedSide: BedSidePickerView.Half] = [:]
        for p in people {
            guard let side = BedSide(rawValue: p.zone ?? "") else { continue }
            out[side] = BedSidePickerView.Half(name: p.name, color: palette.person(p))
        }
        return out
    }

    private func pick(_ side: BedSide, me: PersonView, partner: PersonView?) {
        guard !busy, side.rawValue != me.zone else { return }
        if let partner, partner.zone == side.rawValue {
            swapAsk = true
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let updated = try await model.api.put(
                    "/api/people/\(me.id)/profile",
                    ["zone": .string(side.rawValue)],
                    as: Snapshot.self
                )
                model.show(updated)
                model.say("Now on the \(orientation.sideLower(side))")
            } catch {
                model.say("Couldn't save: \(error.localizedDescription)")
            }
        }
    }

    private func swap() async {
        busy = true
        defer { busy = false }
        do {
            let updated = try await model.api.post("/api/household/swap-sides", [:], as: Snapshot.self)
            model.show(updated)
            model.say("Sides swapped")
        } catch {
            model.say("Couldn't swap: \(error.localizedDescription)")
        }
        swapAsk = false
    }
}

// MARK: Bed orientation (owner only)

private struct BedOrientationRow: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @State private var busy = false

    private var orientation: BedOrientationStore { BedOrientationStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TipLabel(
                text: "Your bed calls its sides:",
                about: "What this changes",
                tip: "Only the left/right labels. Nobody's side, plans or history move. If the bed's 'left' is your right as you lie, pick 'From the foot of the bed'."
            )
            SettingChoice(
                id: "orientation",
                about: "Your bed calls its sides",
                options: [("lie", "As you lie (most beds)"), ("foot", "From the foot of the bed")],
                selected: orientation.fromFoot ? "foot" : "lie"
            ) { choice in
                let foot = choice == "foot"
                guard !busy, foot != orientation.fromFoot else { return }
                Task { await save(foot) }
            }
            .disabled(busy)
        }
        .padding(.vertical, 6)
        .settingRow("orientation")
    }

    private func save(_ fromFoot: Bool) async {
        busy = true
        defer { busy = false }
        do {
            _ = try await model.api.json("PUT", "/api/bed-orientation", body: ["from_foot": .bool(fromFoot)])
            await orientation.refresh(model)
            await BedSideNaming.shared.refresh(model.api)
            await desk.look()
            model.say(fromFoot
                ? "Labels now follow a bed that names its sides from the foot"
                : "Labels now follow a bed that names its sides as you lie")
        } catch {
            model.say("Couldn't change it: \(error.localizedDescription)")
        }
    }
}

// MARK: Swap sides confirmation sheet

private struct SwapSidesSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let me: PersonView
    let partner: PersonView
    @Binding var busy: Bool
    let confirm: () async -> Void

    private var orientation: BedOrientationStore { BedOrientationStore.shared }

    var body: some View {
        SheetFrame(title: "Swap sides?") {
            Text("\(me.name) moves to the \(orientation.sideLower(partner.zone ?? "right")) and \(partner.name) to the \(orientation.sideLower(me.zone ?? "left")). Rhythms, settings and sleep history move with each of you, and the bed changes both sides right away.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("swap-desc")
            Text("Watches, phones and bedside dials go with their owner, and so does tonight's night if one of you is already in bed. Sensors in the bed (radar, scale) keep watching the same spot.")
                .font(.footnote)
                .foregroundStyle(palette.faint)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("swap-cancel")
                Button(busy ? "Swapping…" : "Swap sides") { Task { await confirm() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("swap-confirm")
            }
            .padding(.top, 6)
        }
    }
}

// MARK: Check sides with the bed (`SideCheck` in `BedSidePicker.tsx`)

private struct SideCheckSheet: View {
    private enum Verdict: Equatable { case wait, ok, wrong, both }
    private struct SideFlags {
        var left: Bool?
        var right: Bool?
        subscript(_ side: BedSide) -> Bool? {
            get { side == .left ? left : right }
            set { if side == .left { left = newValue } else { right = newValue } }
        }
    }
    private struct Reading: Equatable {
        let left: Bool?
        let right: Bool?
        let zone: String?
        let hasZones: Bool
    }

    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let personId: String

    @State private var start: SideFlags?
    @State private var emptied: [BedSide: Bool] = [.left: false, .right: false]
    @State private var verdict: Verdict = .wait
    @State private var fixing = false
    @State private var error: String?
    @State private var slow = false

    private var orientation: BedOrientationStore { BedOrientationStore.shared }

    var body: some View {
        SheetFrame(title: "Check sides with the bed") {
            if let snap = model.snapshot, let me = snap.person(personId) {
                let zones = snap.zones
                let l = presence(zones, .left)
                let r = presence(zones, .right)
                let mine = BedSide(rawValue: me.zone ?? "left") ?? .left
                let other = mine.other
                let partner = snap.people.first { $0.id != me.id }
                let reading = Reading(left: l, right: r, zone: me.zone, hasZones: zones != nil)

                VStack(alignment: .leading, spacing: 14) {
                    if zones == nil {
                        Note("This server is too old to check sides. Update it, then try again.")
                            .accessibilityIdentifier("sidecheck-old")
                    } else {
                        BedSidePickerView(
                            value: nil,
                            halves: liveHalves(snap: snap, zones: zones),
                            label: "What the bed sees on each side"
                        ) { _ in }
                        .allowsHitTesting(false)

                        verdictView(mine: mine, other: other, partner: partner)

                        if let error {
                            Text(error)
                                .font(.subheadline)
                                .foregroundStyle(palette.warn)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("sidecheck-error")
                        }
                    }

                    if verdict == .ok {
                        Button("Done") { dismiss() }
                            .buttonStyle(PrimaryButtonStyle())
                            .accessibilityIdentifier("sidecheck-done")
                    } else {
                        Button("Skip the check") { dismiss() }
                            .buttonStyle(LinkButtonStyle())
                            .accessibilityIdentifier("sidecheck-skip")
                    }
                }
                .onChange(of: reading, initial: true) { _, now in
                    evaluate(now)
                }
            }
        }
        .task {
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            if !Task.isCancelled { slow = true }
        }
    }

    @ViewBuilder
    private func verdictView(mine: BedSide, other: BedSide, partner: PersonView?) -> some View {
        switch verdict {
        case .wait:
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.top, 2)
                    Text("Lie on your side (\(orientation.sideLower(mine))) for a moment. The bed takes a few seconds to notice.")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("sidecheck-msg")
                }
                if slow {
                    Note("Nothing yet. Some beds need a minute; keep still, or skip and check later in Settings.")
                        .accessibilityIdentifier("sidecheck-slow")
                }
            }
        case .ok:
            Text("We see you on the \(orientation.sideLower(mine)) ✓")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.good)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sidecheck-msg")
        case .both:
            Text("Both sides look taken right now. Try it when the other side is empty for a moment.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sidecheck-msg")
        case .wrong:
            VStack(alignment: .leading, spacing: 10) {
                Text("The bed sees you on the \(orientation.sideLower(other)) (its \"\(other.rawValue)\" side). Swap?")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sidecheck-msg")
                Note(partner?.zone == other.rawValue
                    ? "You'd be on the \(orientation.sideLower(other)) and \(partner!.name) on the \(orientation.sideLower(mine)). Plans, history, your watch and dial move with each of you."
                    : "You'd be on the \(orientation.sideLower(other)).")
                Button(fixing ? "Changing…" : "Yes, I'm on the \(orientation.sideLower(other))") {
                    Task { await fix(other: other, partner: partner) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(fixing)
                .accessibilityIdentifier("sidecheck-fix")
            }
        }
    }

    private func presence(_ zones: [String: ZonePresence]?, _ side: BedSide) -> Bool? {
        guard let v = zones?[side.rawValue] else { return nil }
        return v.bedPresent ?? v.present
    }

    private func liveHalves(snap: Snapshot, zones: [String: ZonePresence]?) -> [BedSide: BedSidePickerView.Half] {
        var out: [BedSide: BedSidePickerView.Half] = [:]
        for side in BedSide.allCases {
            let who = snap.people.first { $0.zone == side.rawValue }
            let pres = presence(zones, side)
            let stateText = pres == nil ? "Not sure" : pres == true ? "Someone's here" : "Empty"
            out[side] = BedSidePickerView.Half(
                name: who?.name ?? stateText,
                color: who.map { palette.person($0) } ?? (pres == true ? palette.good : palette.mute),
                detail: who != nil ? stateText : nil,
                id: "sidecheck-\(side.rawValue)"
            )
        }
        return out
    }

    private func evaluate(_ r: Reading) {
        guard r.hasZones, let zone = r.zone, let mine = BedSide(rawValue: zone) else { return }
        if start == nil { start = SideFlags(left: r.left, right: r.right) }
        if r.left == false { emptied[.left] = true }
        if r.right == false { emptied[.right] = true }
        let other = mine.other
        let p = SideFlags(left: r.left, right: r.right)
        func arrived(_ z: BedSide) -> Bool {
            p[z] == true && (start?[z] != true || emptied[z] == true)
        }
        if p[mine] == true && p[other] != true && (arrived(mine) || start?[other] != true) {
            verdict = .ok
        } else if p[other] == true && p[mine] != true && arrived(other) {
            if verdict != .ok { verdict = .wrong }
        } else if p[mine] == true && p[other] == true && start?.left == true && start?.right == true
                    && emptied[.left] != true && emptied[.right] != true {
            if verdict == .wait { verdict = .both }
        }
    }

    private func fix(other: BedSide, partner: PersonView?) async {
        fixing = true
        error = nil
        let before = start
        start = SideFlags(left: false, right: false)
        verdict = .wait
        defer { fixing = false }
        do {
            let updated: Snapshot
            if partner?.zone == other.rawValue {
                updated = try await model.api.post("/api/household/swap-sides", [:], as: Snapshot.self)
            } else {
                updated = try await model.api.put(
                    "/api/people/\(personId)/profile",
                    ["zone": .string(other.rawValue)],
                    as: Snapshot.self
                )
            }
            model.show(updated)
        } catch {
            start = before
            verdict = .wrong
            self.error = "Couldn't change it: \(error.localizedDescription)"
        }
    }
}
