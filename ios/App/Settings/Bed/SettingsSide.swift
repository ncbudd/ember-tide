import SwiftUI
import EmberKit

// Settings → Side of the bed (`SideRows` in web/src/settings/SettingsPage.tsx, `SideCheck` and `BedOrientation` in
// web/src/components/BedSidePicker.tsx): which side is mine, swapping, checking the sides with the bed itself, and,
// for the owner, which way the bed names its sides.

struct SettingsSide: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    let me: PersonView
    let partner: PersonView?
    @State private var asking = false
    @State private var checking = false
    @State private var moving = false

    private var sides: BedOrientationStore { BedOrientationStore.shared }

    var body: some View {
        SettingsCard {
            BedSidePickerView(value: BedSide(rawValue: me.zone ?? ""), halves: halves, label: "My side of the bed",
                              caption: "As you lie in bed. Tap the other half to change it.") { pick($0) }
                .disabled(moving)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .settingRow("side")
            FlowRow(spacing: 8, lineSpacing: 8) {
                SettingPill("Check sides with the bed", id: "side-check") { checking = true }
                    .settingRow("side-check")
                if partner != nil {
                    SettingPill("Swap sides", id: "side-swap") { asking = true }
                        .settingRow("side-swap")
                }
            }
            .padding(.top, 12)
        }
        .sensoryFeedback(.success, trigger: me.zone)
        .sheet(isPresented: $asking) {
            if let partner {
                SwapSidesSheet(me: me, partner: partner)
                    .environment(model).environment(\.palette, palette)
            }
        }
        .sheet(isPresented: $checking) {
            SideCheckSheet(personId: me.id)
                .environment(model).environment(\.palette, palette)
        }
        if desk.owner {
            SettingsCard { BedOrientationRow() }
        }
    }

    /// Each half shows whoever sleeps there now.
    private var halves: [BedSide: BedSidePickerView.Half] {
        var out: [BedSide: BedSidePickerView.Half] = [:]
        for person in [me, partner].compactMap({ $0 }) {
            guard let side = BedSide(rawValue: person.zone ?? "") else { continue }
            out[side] = .init(name: person.name, color: palette.person(person), detail: nil, id: "side-half-\(side.rawValue)")
        }
        return out
    }

    private func pick(_ side: BedSide) {
        guard side.rawValue != me.zone, !moving else { return }
        if partner?.zone == side.rawValue {
            asking = true
            return
        }
        moving = true
        Task {
            defer { moving = false }
            do {
                model.show(try await model.api.put("/api/people/\(me.id)/profile", ["zone": .string(side.rawValue)], as: Snapshot.self))
                model.say("Now on the \(sides.sideLower(side))")
            } catch {
                model.say("Couldn't save: \(error.localizedDescription)")
            }
        }
    }
}

// MARK: Swap sides

private struct SwapSidesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let me: PersonView
    let partner: PersonView
    @State private var busy = false

    var body: some View {
        let sides = BedOrientationStore.shared
        BedAsk(id: "swap", title: "Swap sides?") {
            BedAskText("\(me.name) moves to the \(sides.sideLower(partner.zone ?? "")) and \(partner.name) to the \(sides.sideLower(me.zone ?? "")). Rhythms, settings and sleep history move with each of you, and the bed changes both sides right away.")
                .accessibilityIdentifier("swap-text")
            BedAskText("Watches, phones and bedside dials go with their owner, and so does tonight's night if one of you is already in bed. Sensors in the bed (radar, scale) keep watching the same spot.", quiet: true)
        } buttons: {
            Button("Cancel") { dismiss() }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("swap-cancel")
            Button(busy ? "Swapping…" : "Swap sides") { Task { await swap() } }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("swap-yes")
        }
        .disabled(busy)
        .interactiveDismissDisabled(busy)
    }

    private func swap() async {
        busy = true
        var said = "Sides swapped"
        do {
            model.show(try await model.api.post("/api/household/swap-sides", as: Snapshot.self))
        } catch {
            said = "Couldn't swap: \(error.localizedDescription)"
        }
        busy = false
        dismiss()
        model.say(said)
    }
}

// MARK: Which way the bed names its sides

/// Household, owner only. Only the left and right labels change.
private struct BedOrientationRow: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @State private var busy = false

    var body: some View {
        let sides = BedOrientationStore.shared
        VStack(alignment: .leading, spacing: 6) {
            TipLabel(text: "Your bed calls its sides:", muted: true, about: "What this changes",
                     tip: "Only the left/right labels. Nobody's side, plans or history move. If the bed's 'left' is your right as you lie, pick 'From the foot of the bed'.")
            SettingChoice(id: "orientation", about: "Your bed calls its sides",
                          options: [("lie", "As you lie (most beds)"), ("foot", "From the foot of the bed")],
                          selected: sides.known ? (sides.fromFoot ? "foot" : "lie") : nil) { pick in
                Task { await set(pick == "foot") }
            }
            .disabled(busy || !sides.known)
        }
        .padding(.vertical, 8)
        .settingRow("orientation")
    }

    private func set(_ fromFoot: Bool) async {
        guard fromFoot != BedOrientationStore.shared.fromFoot, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await model.api.json("PUT", "/api/bed-orientation", body: ["from_foot": .bool(fromFoot)])
            // everything that writes "left side" on this phone hears of it
            await BedOrientationStore.shared.refresh(model)
            await BedSideNaming.shared.refresh(model.api)
            await desk.look()
            model.say(fromFoot ? "Labels now follow a bed that names its sides from the foot"
                      : "Labels now follow a bed that names its sides as you lie")
        } catch {
            model.say("Couldn't change it: \(error.localizedDescription)")
        }
    }
}

// MARK: Check sides with the bed

/// "Lie on your side for a moment": watches what the bed itself sees on each side and says whether it sees you where
/// you said you sleep. When it sees you on the other side, one tap puts that right: the two of you swap, or you move
/// there. Only a side that fills up after the check began counts, so a partner already asleep does not look like a
/// mistake.
private struct SideCheckSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let personId: String

    private enum Verdict { case wait, ok, wrong, both }
    /// What the bed sees, and where this person sleeps.
    private struct Seen: Equatable {
        var left: Bool?
        var right: Bool?
        var zone: String?
        var known: Bool
        func at(_ side: BedSide) -> Bool? { side == .left ? left : right }
    }

    @State private var start: Seen?
    @State private var emptied: Set<BedSide> = []
    @State private var verdict = Verdict.wait
    @State private var fixing = false
    @State private var problem: String?
    @State private var slow = false

    var body: some View {
        let snap = model.snapshot
        let me = snap?.person(personId)
        let seen = Seen(left: present("left"), right: present("right"), zone: me?.zone, known: snap?.zones != nil)
        BedAsk(id: "sidecheck", title: "Check sides with the bed", tall: true) {
            if let snap, let me, let mine = BedSide(rawValue: me.zone ?? "") {
                if seen.known {
                    BedSeen(halves: halves(snap, seen))
                        .frame(maxWidth: .infinity)
                    message(mine, partner: snap.people.first { $0.id != me.id })
                    if let problem {
                        Text(problem).font(.subheadline).foregroundStyle(palette.bad)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("sidecheck-problem")
                    }
                } else {
                    BedAskText("This server is too old to check sides. Update it, then try again.")
                        .accessibilityIdentifier("sidecheck-msg")
                }
            }
        } buttons: {
            if verdict == .ok {
                Button("Done") { dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("sidecheck-done")
            } else {
                Button("Skip the check") { dismiss() }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityIdentifier("sidecheck-skip")
            }
        }
        .onChange(of: seen, initial: true) { _, now in judge(now) }
        .task {
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            if !Task.isCancelled { slow = true }
        }
        .sensoryFeedback(.success, trigger: verdict == .ok)
    }

    /// The bed's own word on a side where it has one, else everything that watches that side.
    private func present(_ zone: String) -> Bool? {
        guard let z = model.snapshot?.zones?[zone] else { return nil }
        return z.bedPresent ?? z.present
    }

    private func halves(_ snap: Snapshot, _ seen: Seen) -> [BedSide: BedSeen.Half] {
        var out: [BedSide: BedSeen.Half] = [:]
        for side in BedSide.allCases {
            let who = snap.people.first { $0.zone == side.rawValue }
            out[side] = BedSeen.Half(name: who?.name, color: who.map { palette.person($0) }, here: seen.at(side))
        }
        return out
    }

    @ViewBuilder private func message(_ mine: BedSide, partner: PersonView?) -> some View {
        let sides = BedOrientationStore.shared
        let other = mine.other
        switch verdict {
        case .wait:
            HStack(alignment: .top, spacing: 10) {
                ProgressView().accessibilityHidden(true)
                Text("Lie on your side (\(sides.sideLower(mine))) for a moment. The bed takes a few seconds to notice.")
                    .font(.body).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sidecheck-msg")
            }
            if slow {
                Note("Nothing yet. Some beds need a minute; keep still, or skip and check later in Settings.")
                    .accessibilityIdentifier("sidecheck-slow")
            }
        case .ok:
            Text("We see you on the \(sides.sideLower(mine)) ✓")
                .font(.body.weight(.medium)).foregroundStyle(palette.good)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("We see you on the \(sides.sideLower(mine))")
                .accessibilityIdentifier("sidecheck-msg")
        case .both:
            Text("Both sides look taken right now. Try it when the other side is empty for a moment.")
                .font(.body).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sidecheck-msg")
        case .wrong:
            Text("The bed sees you on the \(sides.sideLower(other)) (its \"\(other.rawValue)\" side). Swap?")
                .font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sidecheck-msg")
            if let partner, partner.zone == other.rawValue {
                Note("You'd be on the \(sides.sideLower(other)) and \(partner.name) on the \(sides.sideLower(mine)). Plans, history, your watch and dial move with each of you.")
                    .accessibilityIdentifier("sidecheck-then")
            } else {
                Note("You'd be on the \(sides.sideLower(other)).").accessibilityIdentifier("sidecheck-then")
            }
            Button(fixing ? "Changing…" : "Yes, I'm on the \(sides.sideLower(other))") {
                Task { await fix(to: other, swapping: partner?.zone == other.rawValue) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(fixing)
            .accessibilityIdentifier("sidecheck-fix")
        }
    }

    private func judge(_ p: Seen) {
        guard p.known, let mine = BedSide(rawValue: p.zone ?? "") else { return }
        let began = start ?? p
        if start == nil { start = p }
        var gone = emptied
        if p.left == false { gone.insert(.left) }
        if p.right == false { gone.insert(.right) }
        if gone != emptied { emptied = gone }
        let other = mine.other
        func arrived(_ side: BedSide) -> Bool { p.at(side) == true && (began.at(side) != true || gone.contains(side)) }
        if p.at(mine) == true && p.at(other) != true && (arrived(mine) || began.at(other) != true) {
            verdict = .ok
        } else if p.at(other) == true && p.at(mine) != true && arrived(other) {
            if verdict != .ok { verdict = .wrong }
        } else if p.at(mine) == true && p.at(other) == true && began.left == true && began.right == true && gone.isEmpty {
            if verdict == .wait { verdict = .both }
        }
    }

    private func fix(to other: BedSide, swapping: Bool) async {
        fixing = true
        problem = nil
        // after the change the person is where the bed sees them: whoever lies there counts (set before the call, as
        // the snapshot with the new sides can be here before the answer is)
        let before = start
        start = Seen(left: false, right: false, zone: other.rawValue, known: true)
        verdict = .wait
        do {
            if swapping {
                model.show(try await model.api.post("/api/household/swap-sides", as: Snapshot.self))
            } else {
                model.show(try await model.api.put("/api/people/\(personId)/profile", ["zone": .string(other.rawValue)], as: Snapshot.self))
            }
        } catch {
            start = before
            verdict = .wrong
            problem = "Couldn't change it: \(error.localizedDescription)"
        }
        fixing = false
    }
}

/// The bed from above with what it sees on each half right now. Nothing here can be tapped.
private struct BedSeen: View {
    struct Half {
        var name: String?
        var color: Color?
        var here: Bool?
    }

    @Environment(\.palette) private var palette
    let halves: [BedSide: Half]

    var body: some View {
        let sides = BedOrientationStore.shared
        let bed = UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 12, style: .continuous)
        let headboard = UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 4, bottomTrailingRadius: 4, topTrailingRadius: 12, style: .continuous)
        VStack(spacing: 8) {
            VStack(spacing: 6) {
                Text("Headboard")
                    .font(.caption2).foregroundStyle(palette.mute)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, minHeight: 26)
                    .background(palette.raise, in: headboard)
                    .overlay(headboard.strokeBorder(palette.line2, lineWidth: 1))
                    .accessibilityHidden(true)
                HStack(alignment: .top, spacing: 6) {
                    if sides.known {
                        ForEach(sides.screenZones, id: \.self) { half($0, sides) }
                    } else {
                        Color.clear.frame(maxWidth: .infinity, minHeight: 132)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
            }
            .padding(.bottom, 10)
            .background(palette.surf, in: bed)
            .overlay(bed.strokeBorder(palette.line2, lineWidth: 2))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("What the bed sees on each side")
            Text("Seen from the foot of the bed")
                .font(.caption2).foregroundStyle(palette.faint)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: 440)
    }

    private func half(_ side: BedSide, _ sides: BedOrientationStore) -> some View {
        let who = halves[side]
        let color = who?.color ?? palette.acc
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let sees = who?.here == nil ? "Not sure" : who?.here == true ? "Someone's here" : "Empty"
        return VStack(alignment: .leading, spacing: 3) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(palette.raise)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
                .frame(height: 22)
                .padding(.bottom, 6)
            Text(sides.sideTitle(side)).font(.subheadline.weight(.semibold))
            Text("as you lie").font(.caption).foregroundStyle(palette.mute)
            if let name = who?.name {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle().fill(color).frame(width: 10, height: 10)
                    Text(name).font(.subheadline.weight(.medium))
                }
                .padding(.top, 6)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if who?.here == true { Circle().fill(palette.good).frame(width: 8, height: 8) }
                Text(sees).font(who?.here == true ? .footnote.weight(.medium) : .footnote)
                    .foregroundStyle(who?.here == true ? palette.text : palette.mute)
            }
            .padding(.top, 4)
            Spacer(minLength: 0)
        }
        .foregroundStyle(palette.text)
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 132, maxHeight: .infinity, alignment: .topLeading)
        .background(color.opacity(who?.name == nil ? 0 : 0.09), in: shape)
        .background(palette.bg, in: shape)
        .overlay(shape.strokeBorder(who?.name == nil ? palette.line2 : color.opacity(0.55),
                                    style: StrokeStyle(lineWidth: 1.5, dash: who?.name == nil ? [5, 4] : [])))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([sides.sideAria(side), who?.name, sees] as [String?]).compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("sidecheck-\(side.rawValue)")
    }
}
