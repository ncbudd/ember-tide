import SwiftUI
import EmberKit

/// Settings → Pets on the bed (`PetsSect` / `PetsRow` in `web/src/settings/SettingsPage.tsx`,
/// `PetsEditor.tsx`, `PetLearned.tsx`): wraps the existing `PetsEditorView`, adds the
/// "Ignore readings that look like a pet" switch, and shows what was learned about each pet
/// with `PetLearnedView`.
struct SettingsPetsView: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette

    @State private var pets: [PetItem] = []
    @State private var ignore = true
    @State private var busyIgnore = false
    /// Incremented after toggling `ignore` so `PetsEditorView` reloads the updated flag before its next PUT.
    @State private var editorGeneration = 0
    @State private var learned: [PetLearned] = []

    var body: some View {
        if let me = desk.me {
            VStack(alignment: .leading, spacing: 14) {
                Note("Their readings are recognised and set aside, so a pet won't start your night or sway Autopilot.")

                PetsEditorView(weightUnit: Fmt.weightUnit(me.settings)) { updated in
                    pets = updated
                    Task { await loadExtras() }
                }
                .id(editorGeneration)

                if !pets.isEmpty {
                    SettingsCard {
                        ToggleRow(
                            title: "Ignore readings that look like a pet",
                            detail: "A light weight on the bed scale, or a cat's fast heart on the bed sensor, isn't counted as someone in bed and isn't used by Autopilot.",
                            isOn: Binding(get: { ignore }, set: { v in Task { await setIgnore(v) } })
                        )
                        .disabled(busyIgnore)
                        .accessibilityIdentifier("pets-ignore")
                    }
                }

                if !learned.isEmpty {
                    SectionHeader("What the bed has learned")
                    ForEach(learned, id: \.id) { report in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(report.name)
                                .font(.body.weight(.medium))
                                .accessibilityIdentifier("pet-learned-name-\(report.id)")
                            PetLearnedView(pet: report, canForget: desk.owner) { updated in
                                learned = updated
                                model.say("Forgotten")
                            }
                        }
                        .card(palette)
                    }
                }
            }
            .settingRow("pets")
            .task {
                await BedOrientationStore.shared.refresh(model)
                await BedSideNaming.shared.refresh(model.api)
                await loadExtras()
            }
        }
    }

    private func loadExtras() async {
        async let petsResp = try? model.api.get("/api/pets", as: PetsAnswer.self)
        async let learnedResp = try? PetLearnedView.load(model.api)
        if let ans = await petsResp {
            if let ign = ans.ignore { ignore = ign }
            if let list = ans.pets { pets = list }
        }
        if let reports = await learnedResp {
            learned = reports
        }
    }

    private func setIgnore(_ next: Bool) async {
        let previous = ignore
        ignore = next
        busyIgnore = true
        defer { busyIgnore = false }
        do {
            let answer = try await model.api.put(
                "/api/pets",
                ["ignore": .bool(next), "pets": .array(pets.map(\.json))],
                as: PetsAnswer.self
            )
            ignore = answer.ignore ?? next
            if let list = answer.pets { pets = list }
            editorGeneration += 1
            model.say("Saved")
        } catch {
            ignore = previous
            model.say("Couldn't save: \(error.localizedDescription)")
        }
    }
}
