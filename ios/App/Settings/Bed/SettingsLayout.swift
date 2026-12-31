import SwiftUI
import EmberKit

/// Settings → Bed layouts (`BedLayoutEditor` in web/src/components/BedLayout.tsx): a side each, or the whole bed for
/// one person, and what the other side does on a night somebody stays over. The owner's.
struct SettingsLayout: View {
    @Environment(AppModel.self) private var model
    let me: PersonView

    var body: some View {
        if let snap = model.snapshot, let layout = snap.layout {
            let sleeper = snap.people.first { $0.id == layout.sleeper }
            SettingsLayoutEditor(me: me, layout: layout,
                                 sleeperName: sleeper.flatMap { $0.id == me.id ? nil : $0.name },
                                 sleeperZone: (sleeper?.zone ?? me.zone) == "right" ? "right" : "left",
                                 limits: snap.bedLimits)
        }
    }
}

private struct SettingsLayoutEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let me: PersonView
    let layout: BedLayout
    /// Whose the whole bed is, when that is somebody else.
    let sleeperName: String?
    let sleeperZone: String
    let limits: ClosedRange<Double>
    @State private var busy = false

    var body: some View {
        let whole = layout.usual == "whole"
        let naming = BedSideNaming.shared
        SettingsCard {
            VStack(spacing: 10) {
                usual("sides", on: !whole, art: .sides, title: "A side each",
                      text: "Two people, each with their own side. Tonight looks as it always has.") {
                    if whole { save(["usual": "sides"], done: "A side each") }
                }
                usual("whole", on: whole, art: .whole, title: "Just me, the whole bed",
                      text: "Both sides follow you, so you can roll over or switch sides. Tonight gets a Whole bed / Split switch.") {
                    if !whole { save(["usual": "whole", "sleeper": .string(me.id)], done: "Whole bed: both sides follow you") }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("How this bed is usually used")
            .settingRow("layout")
        }
        .disabled(busy)
        .sensoryFeedback(.selection, trigger: whole)
        .task { await naming.refresh(model.api) }
        if whole {
            SettingsCard {
                if let sleeperName {
                    Row(title: "Whole bed belongs to") { Text(sleeperName).font(.body).foregroundStyle(palette.mute) }
                    RowLine()
                }
                VStack(alignment: .leading, spacing: 8) {
                    TipLabel(text: "When someone stays over (Split)", about: "What Split does",
                             tip: "\(sleeperName.map { "\($0) keeps" } ?? "You keep") the \(naming.lower(sleeperZone)). Tap Split on Tonight to use these; tap Whole bed to go back.")
                    Text("Their side (\(naming.lower(sleeperZone == "left" ? "right" : "left")))")
                        .font(.subheadline).foregroundStyle(palette.mute)
                    SettingChoice(id: "layout-other", about: "Their side",
                                  options: [("off", "Off, keep tracking"), ("own_temp", "Own temperature")],
                                  selected: layout.other) { save(["other": .string($0)]) }
                    if layout.other == "off" {
                        Note("No heating or cooling on their side. Presence and sleep are still recorded.")
                            .accessibilityIdentifier("layout-other-note")
                    }
                }
                .padding(.vertical, 8)
                .settingRow("layout-split")
                if layout.other == "own_temp" {
                    RowLine()
                    SayAndDo {
                        Text("Their temperature").font(.body).fixedSize(horizontal: false, vertical: true)
                    } buttons: {
                        TempStepper(label: "Their temperature",
                                    valueC: Binding(get: { layout.splitTempC ?? 21 },
                                                    set: { save(["split_temp_c": .number(BedCommand.hold($0, to: limits))]) }),
                                    fahrenheit: me.settings.fahrenheit, range: limits)
                            .asGroup("layout-temp")
                    }
                    .padding(.vertical, 8)
                    .sensoryFeedback(.selection, trigger: layout.splitTempC)
                }
                RowLine()
                SettingToggle(id: "layout-back", title: "Back to Whole bed in the morning",
                              detail: "\(Fmt.fixed(layout.backAfterMin ?? 40)) min after their side is empty",
                              isOn: layout.backToWhole ?? true) { save(["back_to_whole": .bool($0)]) }
            }
            .disabled(busy)
        }
    }

    /// One of the two ways the bed is usually used: a small picture, its name, what it means.
    private func usual(_ id: String, on: Bool, art: OptionPreviewArt.Kind, title: String, text: String,
                       pick: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button(action: pick) {
            HStack(alignment: .center, spacing: 14) {
                if !textSize.isAccessibilitySize { OptionPreviewArt(kind: art) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(palette.text)
                    Text(text).font(.footnote).foregroundStyle(palette.mute)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(on ? palette.acc : palette.faint)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(palette.acc.opacity(on ? 0.08 : 0), in: shape)
            .background(palette.bg, in: shape)
            .overlay(shape.strokeBorder(on ? palette.acc : palette.line2, lineWidth: on ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("layout-\(id)")
    }

    private func save(_ body: JSONValue, done: String? = nil) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                model.show(try await model.api.put("/api/layout", body, as: Snapshot.self))
                if let done { model.say(done) }
            } catch {
                model.say("Couldn't change it: \(error.localizedDescription)")
            }
            busy = false
        }
    }
}
