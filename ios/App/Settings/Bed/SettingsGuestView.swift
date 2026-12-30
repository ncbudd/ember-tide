import SwiftUI
import EmberKit

/// Settings → Guest mode (`web/src/settings/SettingsPage.tsx` and `web/src/components/GuestCard.tsx`):
/// lists any side currently lent to a guest with an End button, and wraps the existing `GuestStart` form.
struct SettingsGuestView: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk

    var body: some View {
        if let snap = model.snapshot, let me = model.me {
            let active: [(zone: String, guest: GuestSide)] = ["left", "right"].compactMap { zone in
                snap.guest?[zone].map { (zone, $0) }
            }
            let state = TonightState(
                snap: snap,
                me: me,
                partner: model.partner,
                mode: .me,
                target: me,
                isOwner: desk.owner,
                connected: model.connected
            )

            VStack(alignment: .leading, spacing: 14) {
                if !active.isEmpty {
                    SettingsCard {
                        ForEach(active, id: \.zone) { item in
                            if item.zone != active.first?.zone { RowLine() }
                            Row(title: "\(BedSideNaming.shared.title(item.zone)) · guest\(item.guest.on == true ? "" : " (off)")") {
                                SettingPill("End", id: "guest-end-\(item.zone)") {
                                    Task { await model.act("/api/guest/\(item.zone)/stop", [:]) }
                                }
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("guest-active-\(item.zone)")
                        }
                    }
                }

                GuestStart(state: state, onDone: {})
            }
            .settingRow("guest")
            .task { await BedSideNaming.shared.refresh(model.api) }
        }
    }
}
