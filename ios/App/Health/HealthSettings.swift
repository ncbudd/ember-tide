import SwiftUI
import UIKit
import EmberKit

/// Apple Health on the "Watch or ring" page (web/src/screens/HealthConnect.tsx). Apple never tells an app what the
/// person allowed it to read, so nothing here says that a kind is allowed or connected, only what has arrived.
/// Where these would not be the person's own readings (the other side of the bed, the demo) a sentence stands in for all
/// of it. Under it, the other direction: the person's nights written into Apple Health (HealthWriteSettings.swift).
struct HealthSettings: View {
    @Environment(HealthSync.self) private var health
    @Environment(AppModel.self) private var model
    let me: PersonView
    @State private var tz: String?

    var body: some View {
        let clock = Fmt.Clock(setting: me.settings.clock)
        HealthStatusCard()
            .settingRow("health-connect")
            .task(id: me.id) {
                tz = model.snapshot?.tz                  // once: this page doesn't have to be drawn again with every snapshot
                await health.look()
            }
        if health.available {
            if health.blocked == nil {
                if health.choices.connected && !health.nights.isEmpty { HealthNights(nights: health.nights) }
                HealthKinds(id: "health.night", title: "For the night", kinds: HealthKind.night, defaultOpen: !health.choices.connected, tz: tz, clock: clock)
                HealthKinds(id: "health.day", title: "Your day, for the tuning guide", kinds: HealthKind.day, defaultOpen: false, tz: tz, clock: clock)
                if health.choices.connected { HealthActions() }
            }
            HealthWritePart(me: me)
            #if DEBUG && targetEnvironment(simulator)
            if HealthAudit.address != nil { HealthAuditButton() }
            #endif
        }
    }
}

/// Where it stands, and the one thing to do next.
private struct HealthStatusCard: View {
    @Environment(HealthSync.self) private var health
    @Environment(\.palette) private var palette
    @State private var details = false

    private var kept: HealthProgress { health.progress }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !health.available {
                line("Apple Health isn't available on this device.", palette.mute, "health-unavailable")
            } else if let blocked = health.blocked {
                line(blocked, palette.text, "health-blocked")
            } else if health.choices.connected {
                connected
            } else {
                line("Connect Apple Health so your nights and Autopilot can use your watch or ring: sleep stages and heart rate most of all.",
                     palette.text, "health-intro")
                Note("What the app reads goes to your own server, and no further unless the server's owner connects an outside service, such as an AI model. Choose what to share below. It writes to Apple Health only if you turn that on further down.")
                Button(health.doing == .connecting ? "Connecting…" : "Connect Apple Health") { Task { await health.connect() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(health.doing != nil || health.choices.shared.isEmpty)
                    .accessibilityIdentifier("health-connect")
            }
            if let message = health.message, health.blocked == nil { line(message, palette.text, "health-message") }
        }
        .card(palette)
        .sensoryFeedback(.success, trigger: health.choices.connected) { _, now in now }
        .sensoryFeedback(.impact, trigger: health.progress.synced) { _, _ in health.doing != nil }
        // VoiceOver hears what came of a tap, wherever on the page it was made
        .onChange(of: health.message) { _, text in if let text { UIAccessibility.post(notification: .announcement, argument: text) } }
    }

    @ViewBuilder private var connected: some View {
        // the words follow the clock while the page is open
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            SettingRow(id: "health-status", title: "Apple Health",
                       detail: HealthWords.status(synced: kept.synced, background: health.background, now: HealthClock.now)) {
                SettingPill(health.doing == .syncing ? "Syncing…" : "Sync now", id: "health-sync") { Task { await health.syncNow() } }
                    .disabled(health.doing != nil)
            }
        }
        if !health.choices.notAsked.isEmpty {
            RowLine()
            SettingRow(id: "health-not-asked", title: "Not asked for yet",
                       detail: health.choices.notAsked.map { $0.label.lowercased() }.joined(separator: ", ")) {
                SettingPill("Allow", id: "health-allow") { Task { await health.connect() } }.disabled(health.doing != nil)
            }
        }
        if let trouble = kept.trouble { line(trouble, palette.warn, "health-trouble") }
        if kept.synced != nil, kept.newest.isEmpty { HealthHint() }
        if let report = kept.report {
            RowLine()
            Button { withAnimation(.easeOut(duration: 0.18)) { details.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(HealthWords.summary(report)).font(.subheadline).foregroundStyle(palette.text)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Text(details ? "Hide" : "Details").font(.subheadline).foregroundStyle(palette.mute)
                }
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(HealthWords.summary(report))
            .accessibilityValue(details ? "open" : "closed")
            .accessibilityHint(details ? "Hides the details" : "Shows the details")
            .accessibilityIdentifier("health-summary")
            if details {
                if let text = HealthWords.rechecked(report) { line(text, palette.text, "health-rechecked") }
                ForEach(Array(report.warnings.enumerated()), id: \.offset) { i, text in line(text, palette.warn, "health-warning-\(i)") }
                ForEach(Array(report.notes.enumerated()), id: \.offset) { i, text in line(text, palette.mute, "health-note-\(i)") }
                line(HealthWords.sources(report), palette.mute, "health-sources")
            }
        }
    }

    private func line(_ text: String, _ color: Color, _ id: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }
}

/// All the app can say when a kind stays empty: where the person can look.
private struct HealthHint: View {
    var body: some View {
        Note("Apple doesn't tell apps what you allowed. If something you use stays at \"Nothing yet\", open the Health app, tap your picture, then Apps, and look at Ember & Tide.")
            .accessibilityIdentifier("health-hint")
    }
}

/// What the server has for the last nights, and what is still missing and why.
private struct HealthNights: View {
    @Environment(\.palette) private var palette
    let nights: [WearableNight]
    var body: some View {
        Fold(id: "health.nights", title: "Your recent nights",
             summary: "\(nights.filter { $0.stages?.isEmpty == false }.count) of \(nights.count) with sleep stages") {
            ForEach(nights) { night in
                Text("\(Text(HealthWords.night(night.date)).fontWeight(.semibold).foregroundStyle(palette.text)) · \(HealthWords.here(night.text ?? ""))")
                    .font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("health-night-\(night.date)")
            }
        }
    }
}

/// The switches: what each kind is for and, once it is shared, the newest reading that arrived.
private struct HealthKinds: View {
    @Environment(HealthSync.self) private var health
    let id: String
    let title: String
    let kinds: [HealthKind]
    let defaultOpen: Bool
    let tz: String?
    let clock: Fmt.Clock

    var body: some View {
        let shared = kinds.filter { health.choices.shared.contains($0) }
        Fold(id: id, title: title, summary: "\(shared.count) shared", defaultOpen: defaultOpen) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(kinds, id: \.self) { kind in
                    if kind != kinds.first { RowLine() }
                    let on = shared.contains(kind)
                    ToggleRow(title: kind.label, detail: detail(kind, on), isOn: Binding(get: { on }, set: { now in Task { await health.share(kind, now) } }))
                        .padding(.vertical, 6)
                        .disabled(!kind.canShare || health.doing != nil)
                        .sensoryFeedback(.selection, trigger: on)
                        .accessibilityIdentifier("health-\(kind.rawValue)")
                }
            }
            if health.progress.synced != nil, !health.progress.newest.isEmpty, shared.contains(where: { health.progress.newest[$0] == nil }) { HealthHint() }
        }
    }

    private func detail(_ kind: HealthKind, _ on: Bool) -> String {
        guard on, health.choices.connected else { return kind.why }
        if !health.choices.asked.contains(kind) { return "\(kind.why)\nNot asked for yet: tap Allow above." }
        return "\(kind.why)\n\(HealthWords.newest(health.progress.newest[kind], now: HealthClock.now, tz: tz, style: clock))"
    }
}

private struct HealthActions: View {
    @Environment(HealthSync.self) private var health
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    var body: some View {
        VStack(spacing: 10) {
            Button(health.doing == .importing ? "Importing…" : "Re-import last 7 days") { Task { await health.importAgain() } }
                .buttonStyle(SoftButtonStyle()).disabled(health.doing != nil)
                .accessibilityIdentifier("health-again")
            Button("Open the Health app") { if let url = URL(string: "x-apple-health://") { openURL(url) } }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("health-open")
            Button(health.doing == .stopping ? "Disconnecting…" : "Disconnect") { Task { await health.disconnect() } }
                .buttonStyle(SoftButtonStyle(tint: palette.bad)).disabled(health.doing != nil)
                .accessibilityIdentifier("health-disconnect")
        }
    }
}
