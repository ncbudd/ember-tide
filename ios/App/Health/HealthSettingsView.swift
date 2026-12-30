import SwiftUI
import EmberKit

/// Dedicated Settings page for Apple Health ("Watch or ring"), matching `web/src/screens/HealthConnect.tsx`.
struct HealthSettingsView: View {
    @Environment(AppModel.self) private var model
    private var controller: HealthController { HealthController.shared }

    var body: some View {
        Page(title: "Watch or ring") {
            HealthSettingsContent(controller: controller)
        }
        .task(id: model.me?.id) {
            await controller.reload(model: model)
        }
    }
}

/// Embeddable collapsible Settings section ("Watch or ring"), matching `<HealthConnect />` in `SettingsPage.tsx`.
struct HealthSettingsSection: View {
    @Environment(AppModel.self) private var model
    private var controller: HealthController { HealthController.shared }

    private var trouble: Bool {
        (controller.state.connected && !controller.state.needsPermission.isEmpty)
            || !(controller.state.lastReport?.warnings.isEmpty ?? true)
    }

    private var foldSummary: String {
        HealthWords.foldSummary(
            available: controller.available,
            connected: controller.state.connected,
            lastSyncAt: controller.state.lastSyncAt,
            trouble: trouble
        )
    }

    var body: some View {
        Fold(id: "settings.health", title: "Watch or ring", summary: foldSummary, attention: trouble) {
            HealthSettingsContent(controller: controller)
        }
        .task(id: model.me?.id) {
            await controller.reload(model: model)
        }
    }
}

/// Shared body for `HealthSettingsView` and `HealthSettingsSection`: exact states, wording, and switches from `HealthConnect.tsx`.
private struct HealthSettingsContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let controller: HealthController
    @State private var showDetails = false

    private var state: HealthSyncState { controller.state }
    private var report: HealthSyncReport? { state.lastReport }
    private var tz: String? { model.snapshot?.tz }
    private var clockStyle: Fmt.Clock { Fmt.Clock(setting: model.me?.settings.clock) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            statusCard

            if controller.available {
                if state.connected && !controller.nights.isEmpty {
                    recentNightsFold
                }
                kindGroupFold(
                    id: "health.night",
                    title: "For the night",
                    kinds: HealthKind.nightKinds,
                    defaultOpen: !state.connected
                )
                kindGroupFold(
                    id: "health.day",
                    title: "Your day, for the tuning guide",
                    kinds: HealthKind.dayKinds,
                    defaultOpen: false
                )
                if state.connected {
                    connectedActionsCard
                }
            }

            if let message = controller.message, !message.isEmpty {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .card(palette)
                    .accessibilityIdentifier("health-message")
            }
        }
    }

    // MARK: - Status card (unavailable / disconnected / connected)

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !controller.available {
                Text("Apple Health isn't available on this phone.")
                    .font(.subheadline)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("health-unavailable")
            } else if !state.connected {
                Text("Connect Apple Health so Autopilot can use your watch or ring: skin temperature most of all, plus heart rate and sleep stages.")
                    .font(.subheadline)
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("health-intro")
                Note("Read only. It goes to your own server and nowhere else. Choose what to share below.")
                Button {
                    Task { await controller.connect(model: model) }
                } label: {
                    Text(controller.busy == "connect" ? "Connecting…" : "Connect Apple Health")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(controller.busy != nil || state.enabledKinds.isEmpty)
                .accessibilityIdentifier("health-connect")
            } else {
                connectedHeader
                if !state.needsPermission.isEmpty {
                    RowLine()
                    needsPermissionRow
                }
                if let report {
                    RowLine()
                    reportSummaryRow(report)
                    if showDetails {
                        reportDetails(report)
                    }
                }
            }
        }
        .card(palette)
    }

    private var connectedHeader: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))

        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text("Apple Health")
                    .font(.body)
                    .foregroundStyle(palette.text)
                    .accessibilityIdentifier("health-status-title")
                Text(HealthWords.syncStatusLine(lastSyncAt: state.lastSyncAt, backgroundEnabled: state.backgroundEnabled))
                    .font(.footnote)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("health-last-sync")
            }
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }
            Button {
                Task { await controller.syncNow(model: model, full: false) }
            } label: {
                Text(controller.busy == "sync" ? "Syncing…" : "Sync now")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .foregroundStyle(palette.text.opacity(controller.busy == nil ? 1 : 0.45))
                    .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(controller.busy != nil)
            .accessibilityIdentifier("health-sync-now")
        }
        .frame(minHeight: 52)
    }

    private var needsPermissionRow: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))

        return layout {
            Text(HealthWords.needsPermissionLine(state.needsPermission))
                .font(.footnote)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("health-needs-permission")
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }
            Button {
                Task { await controller.allowMissing(model: model) }
            } label: {
                Text("Allow")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .foregroundStyle(palette.text.opacity(controller.busy == nil ? 1 : 0.45))
                    .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(controller.busy != nil)
            .accessibilityIdentifier("health-allow")
        }
        .frame(minHeight: 48)
    }

    private func reportSummaryRow(_ r: HealthSyncReport) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.18)) { showDetails.toggle() }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(HealthWords.reportSummary(r))
                    .font(.footnote)
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .accessibilityIdentifier("health-summary")
                Spacer(minLength: 8)
                Text(showDetails ? "Hide" : "Details")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.mute)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("health-details-toggle")
        .accessibilityValue(showDetails ? "open" : "closed")
    }

    private func reportDetails(_ r: HealthSyncReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if r.nightsRechecked > 0 {
                Text("Autopilot re-checked \(r.nightsRechecked) night\(r.nightsRechecked > 1 ? "s" : "") with the new data.")
                    .font(.footnote)
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("health-rechecked")
            }
            ForEach(Array(r.warnings.enumerated()), id: \.offset) { idx, warning in
                Text(warning)
                    .font(.footnote)
                    .foregroundStyle(palette.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("health-warning-\(idx)")
            }
            ForEach(Array(r.notes.enumerated()), id: \.offset) { idx, note in
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("health-note-\(idx)")
            }
            Text(HealthWords.readSummary(r, tz: tz, clock: clockStyle))
                .font(.footnote)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("health-read-summary")
            if let byApp = HealthWords.detailSummary(r.detail) {
                Text(byApp)
                    .font(.footnote)
                    .foregroundStyle(palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("health-detail-summary")
            }
        }
        .padding(.bottom, 4)
        .accessibilityIdentifier("health-details")
    }

    // MARK: - Recent nights fold

    private var recentNightsFold: some View {
        let withStages = controller.nights.filter { !($0.stages ?? []).isEmpty }.count
        return Fold(
            id: "health.nights",
            title: "Your recent nights",
            summary: "\(withStages) of \(controller.nights.count) with sleep stages"
        ) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(controller.nights) { night in
                    let label = HealthWords.nightLabel(night.date)
                    let text = night.text ?? ""
                    Text("\(Text(label).fontWeight(.semibold)) · \(text)")
                        .font(.footnote)
                        .foregroundStyle(palette.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("health-night-\(night.date)")
                }
            }
        }
    }

    // MARK: - Night & Day kind switch folds

    private func kindGroupFold(id: String, title: String, kinds: [HealthKind], defaultOpen: Bool) -> some View {
        let sharedCount = kinds.filter { state.enabledKinds.contains($0) }.count
        return Fold(id: id, title: title, summary: "\(sharedCount) shared", defaultOpen: defaultOpen) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(kinds.enumerated()), id: \.element) { idx, kind in
                    if idx > 0 { RowLine() }
                    kindToggleRow(kind)
                }
            }
        }
    }

    private func kindToggleRow(_ kind: HealthKind) -> some View {
        let offered = controller.availableKinds.contains(kind)
        let on = state.enabledKinds.contains(kind)
        let waiting = on && state.connected && state.needsPermission.contains(kind)
        let detail: String
        if !offered {
            detail = "This phone's Apple Health doesn't offer it yet."
        } else if waiting {
            detail = "Waiting for permission: tap Allow below."
        } else {
            detail = kind.why
        }

        return ToggleRow(
            title: kind.label,
            detail: detail,
            isOn: Binding(
                get: { on && offered },
                set: { next in
                    Task { await controller.toggle(kind, on: next, model: model) }
                }
            )
        )
        .disabled(!offered || controller.busy != nil)
        .accessibilityIdentifier("health-toggle-\(kind.rawValue)")
    }

    // MARK: - Connected actions (Re-import, Open Apple Health, Disconnect)

    private var connectedActionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Task { await controller.syncNow(model: model, full: true) }
            } label: {
                Text("Re-import last 7 days")
            }
            .buttonStyle(SoftButtonStyle())
            .disabled(controller.busy != nil)
            .accessibilityIdentifier("health-reimport")

            Button {
                if let url = URL(string: "x-apple-health://") {
                    openURL(url)
                }
            } label: {
                Text("Open Apple Health")
            }
            .buttonStyle(SoftButtonStyle())
            .accessibilityIdentifier("health-open-app")

            Button {
                Task { await controller.disconnect(model: model) }
            } label: {
                Text("Disconnect")
            }
            .buttonStyle(SoftButtonStyle(tint: palette.bad))
            .disabled(controller.busy != nil)
            .accessibilityIdentifier("health-disconnect")
        }
        .card(palette)
    }
}
