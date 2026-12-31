import SwiftUI
import EmberKit

/// Settings → Guest mode (the guest section of web/src/settings/SettingsPage.tsx): the sides a guest has now, each
/// with a way to end it, and starting guest mode on a side or on the whole bed. The owner's.
struct SettingsGuest: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    let me: PersonView

    var body: some View {
        if let snap = model.snapshot, let person = snap.person(me.id) {
            let naming = BedSideNaming.shared
            let active = ["left", "right"].filter { snap.guest?[$0] != nil }
            if !active.isEmpty {
                SettingsCard {
                    ForEach(active, id: \.self) { zone in
                        if zone != active.first { RowLine() }
                        HStack(spacing: 12) {
                            Text("\(naming.title(zone)) · guest\(snap.guest?[zone]?.on == true ? "" : " (off)")")
                                .font(.body).foregroundStyle(palette.text)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("guest-on-\(zone)")
                            Spacer(minLength: 8)
                            GuestEnd(zone: zone, side: naming.lower(zone))
                        }
                        .frame(minHeight: 52)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                GuestStart(state: TonightState(snap: snap, me: person, partner: snap.people.first { $0.id != person.id },
                                               mode: .me, target: person, isOwner: desk.owner, connected: model.connected)) {}
            }
            .settingRow("guest")
            .sensoryFeedback(.success, trigger: active.count) { was, now in now < was }       // a guest's side has ended
            .task { await naming.refresh(model.api) }
        }
    }
}

/// "End", for one side's guest.
private struct GuestEnd: View {
    @Environment(AppModel.self) private var model
    let zone: String
    let side: String
    @State private var busy = false

    var body: some View {
        SettingPill("End", id: "guest-end-\(zone)") {
            guard !busy else { return }
            busy = true
            Task {
                await model.act("/api/guest/\(zone)/stop")
                busy = false
            }
        }
        .disabled(busy)
        .accessibilityLabel("End guest mode on the \(side)")
    }
}
