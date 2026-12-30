import SwiftUI
import EmberKit

/// Settings → Bed layouts (`BedLayoutEditor` in `web/src/components/BedLayout.tsx`):
/// how this bed is usually used ("A side each" vs "Just me, the whole bed") and what Split does when someone stays over.
struct SettingsLayoutView: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize

    @State private var busy = false

    var body: some View {
        if let snap = model.snapshot, let me = desk.me, let layout = snap.layout {
            let whole = layout.usual == "whole"
            let sleeper = snap.people.first { $0.id == layout.sleeper } ?? me
            let otherZone = sleeper.zone == "left" ? "right" : "left"
            let fahrenheit = me.settings.fahrenheit

            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 10) {
                    usualCard(
                        title: "A side each",
                        detail: "Two people, each with their own side. Tonight looks as it always has.",
                        art: .sides,
                        selected: !whole,
                        id: "layout-usual-sides"
                    ) {
                        if whole { Task { await save(["usual": "sides"], done: "A side each") } }
                    }
                    usualCard(
                        title: "Just me, the whole bed",
                        detail: "Both sides follow you, so you can roll over or switch sides. Tonight gets a Whole bed / Split switch.",
                        art: .whole,
                        selected: whole,
                        id: "layout-usual-whole"
                    ) {
                        if !whole {
                            Task { await save(["usual": "whole", "sleeper": .string(me.id)], done: "Whole bed: both sides follow you") }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("How this bed is usually used")
                .settingRow("layout")

                if whole {
                    SettingsCard {
                        if sleeper.id != me.id {
                            Row(title: "Whole bed belongs to") {
                                Text(sleeper.name)
                                    .font(.body)
                                    .foregroundStyle(palette.mute)
                                    .accessibilityIdentifier("layout-sleeper")
                            }
                            RowLine()
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            TipLabel(
                                text: "When someone stays over (Split)",
                                about: "What Split does",
                                tip: "\(sleeper.id == me.id ? "You keep" : "\(sleeper.name) keeps") the \(BedSideNaming.shared.lower(sleeper.zone)). Tap Split on Tonight to use these; tap Whole bed to go back."
                            )
                            .settingRow("layout-split")

                            Text("Their side (\(BedSideNaming.shared.lower(otherZone)))")
                                .font(.subheadline)
                                .foregroundStyle(palette.text)
                                .accessibilityIdentifier("layout-other-label")

                            SettingChoice(
                                id: "layout-other",
                                about: "Their side",
                                options: [("off", "Off, keep tracking"), ("own_temp", "Own temperature")],
                                selected: layout.other
                            ) { choice in
                                guard choice != layout.other else { return }
                                Task { await save(["other": .string(choice)]) }
                            }
                            .disabled(busy)

                            if layout.other == "off" {
                                Note("No heating or cooling on their side. Presence and sleep are still recorded.")
                                    .accessibilityIdentifier("layout-off-help")
                            }
                        }
                        .padding(.vertical, 8)

                        if layout.other != "off" {
                            RowLine()
                            SettingRow(id: "layout-temp", title: "Their temperature") {
                                TemperatureSteps(
                                    id: "layout-temp",
                                    label: "their temperature",
                                    c: layout.splitTempC ?? 21.1,
                                    fahrenheit: fahrenheit
                                ) { c in
                                    let clamped = min(snap.bedLimits.upperBound, max(snap.bedLimits.lowerBound, (c * 100).rounded() / 100))
                                    Task { await save(["split_temp_c": .number(clamped)]) }
                                }
                                .disabled(busy)
                            }
                        }

                        RowLine()
                        ToggleRow(
                            title: "Back to Whole bed in the morning",
                            detail: "\(Fmt.fixed(layout.backAfterMin ?? 45)) min after their side is empty",
                            isOn: Binding(
                                get: { layout.backToWhole == true },
                                set: { v in Task { await save(["back_to_whole": .bool(v)]) } }
                            )
                        )
                        .disabled(busy)
                        .padding(.vertical, 4)
                        .accessibilityIdentifier("layout-back")
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: layout.usual)
            .task { await BedSideNaming.shared.refresh(model.api) }
        }
    }

    private func usualCard(
        title: String,
        detail: String,
        art: OptionPreviewArt.Kind,
        selected: Bool,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        let stack = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 14))
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button(action: action) {
            stack {
                OptionPreviewArt(kind: art)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(palette.text)
                    Text(detail).font(.footnote).foregroundStyle(palette.mute)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .frame(minHeight: 76)
            .background(selected ? palette.acc.opacity(0.08) : palette.surf, in: shape)
            .overlay(shape.strokeBorder(selected ? palette.acc : palette.line2, lineWidth: selected ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel("\(title). \(detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func save(_ body: JSONValue, done: String? = nil) async {
        busy = true
        defer { busy = false }
        do {
            let updated = try await model.api.put("/api/layout", body, as: Snapshot.self)
            model.show(updated)
            if let done { model.say(done) }
        } catch {
            model.say("Couldn't change it: \(error.localizedDescription)")
        }
    }
}
