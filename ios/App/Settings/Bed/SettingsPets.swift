import SwiftUI
import EmberKit

/// Settings → Pets on the bed (`PetsRow` in web/src/settings/SettingsPage.tsx): the household's pets, what the bed
/// has learned about each of them, and whether readings that look like a pet are left out. The owner's.
struct SettingsPets: View {
    @Environment(AppModel.self) private var model
    let me: PersonView

    var body: some View {
        Note("Their readings are recognised and set aside, so a pet won't start your night or sway Autopilot.")
        PetsEditorView(weightUnit: Fmt.weightUnit(me.settings), showIgnore: true, learned: true) { _ in }
            .settingRow("pets")
            .task {
                // "Left side" under a pet is as you lie in bed
                await BedOrientationStore.shared.refresh(model)
                await BedSideNaming.shared.refresh(model.api)
            }
    }
}
