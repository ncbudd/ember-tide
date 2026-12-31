import SwiftUI
import UIKit
import EmberKit

/// "Write to Apple Health" on the "Watch or ring" page: the person's nights (sleep, heart rate, breathing rate)
/// written into Apple Health, each from the source they pick. Off until a switch is turned on. The words and the
/// decisions are EmberKit's HealthWriteWords (the Android app's page: web/src/screens/HealthConnect.tsx).
struct HealthWritePart: View {
    @Environment(HealthSync.self) private var health
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    let me: PersonView
    @State private var asking = false

    private var writing: HealthWriting { health.writing }
    private var busy: Bool { writing.doing != nil }

    var body: some View {
        let standing = writing.standing
        let blocked = HealthWriteWords.blocked(standing)
        if blocked != nil || standing == .mine(me.id) {
            let st = writing.status
            Fold(id: "health.write", title: "Write to Apple Health",
                 summary: blocked != nil ? "Not on this phone" : HealthWriteWords.summary(st, writing.offers),
                 attention: blocked == nil && HealthWriteWords.needsALook(st, writing.offers)) {
                Note(HealthWriteWords.intro)
                if let blocked {
                    line(blocked, palette.text, "health-write-blocked")
                } else if !st.others.isEmpty {
                    // what this phone wrote for someone else is still in Apple Health: no switches until it is removed
                    line(HealthWriteWords.othersLine(st), palette.warn, "health-write-others")
                    if let note = writing.note { line(note, palette.text, "health-write-note") }
                    VStack(spacing: 10) {
                        if !HealthWriteWords.othersLocked(st).isEmpty { openHealth }
                        removeButton
                    }
                } else {
                    if writing.old {
                        line(HealthWriteWords.serverOld, palette.warn, "health-write-old")
                    } else {
                        if writing.unreached { line(HealthWriteWords.offersUnreached, palette.warn, "health-write-unreached") }
                        kinds(st)
                        if !st.waiting.isEmpty { waiting(st) }
                    }
                    said(st)
                    if HealthWriteWords.mayHaveWritten(st) { actions(st) }
                }
            }
            .settingRow("health-write")
            .task(id: me.id) { await writing.look() }
            .sheet(isPresented: $asking) {
                HealthWriteRemoveSheet { Task { await writing.remove() } }
                    .environment(\.palette, palette)
            }
            // VoiceOver hears what came of a tap, wherever on the page it was made
            .onChange(of: writing.note) { _, text in if let text { UIAccessibility.post(notification: .announcement, argument: text) } }
            .sensoryFeedback(.success, trigger: writing.ledger.report?.ts) { _, _ in writing.doing != nil }
        }
    }

    /// The switches, and under a switch that is on the choice of source where the server offers more than one.
    @ViewBuilder private func kinds(_ st: HealthWriteWords.Status) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(HealthWrite.kinds, id: \.self) { kind in
                if kind != HealthWrite.kinds.first { RowLine() }
                let all = writing.offers?[kind] ?? []
                let on = st.choices[kind] != nil
                let name = HealthWriteWords.label(kind)
                let detail = HealthWriteWords.kindLine(st, writing.offers, kind)
                ToggleRow(title: name, detail: detail, isOn: Binding(get: { on }, set: { now in Task { await writing.turn(kind, now) } }))
                    .padding(.vertical, 6)
                    .disabled(busy || !HealthWriteWords.canSwitch(writing.offers, kind, on: on, unreached: writing.unreached))
                    .sensoryFeedback(.selection, trigger: on)
                    .accessibilityLabel("Write to Apple Health: \(name). \(detail)")
                    .accessibilityIdentifier("health-write-\(kind.rawValue)")
                if on, !all.isEmpty, all.count > 1 || HealthWriteWords.sourceGone(st, writing.offers, kind) {
                    source(kind, all, HealthWriteWords.chosen(st, writing.offers, kind))
                }
            }
        }
    }

    /// Which source a kind is written from: a menu as wide as the card, the server's own words for each choice.
    private func source(_ kind: HealthKind, _ all: [HealthWrite.Offer], _ now: HealthWrite.Offer?) -> some View {
        Menu {
            Picker("From", selection: Binding(get: { now?.id ?? "" }, set: { id in Task { await writing.pick(kind, id) } })) {
                ForEach(all, id: \.id) { Text($0.label).tag($0.id) }
            }
        } label: {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("From").font(.footnote).foregroundStyle(palette.mute)
                    Text(now?.label ?? "Choose a source").font(.subheadline).foregroundStyle(palette.text)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(palette.acc)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minHeight: 52)
            .background(palette.raise, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .disabled(busy || writing.unreached)
        .padding(.bottom, 10)
        .accessibilityLabel("\(HealthWriteWords.label(kind)): from which source")
        .accessibilityValue(now?.label ?? "Choose a source")
        .accessibilityIdentifier("health-write-from-\(kind.rawValue)")
    }

    /// On, but Apple Health does not allow it: what was never asked for can be asked now; what the person refused
    /// can only be allowed by them, in the Health app.
    @ViewBuilder private func waiting(_ st: HealthWriteWords.Status) -> some View {
        line(HealthWriteWords.notAllowed(st.waiting), palette.warn, "health-write-waiting")
        VStack(spacing: 10) {
            if !st.toAsk.isEmpty {
                Button(writing.doing == .allowing ? "Asking…" : "Allow") { Task { await writing.allow() } }
                    .buttonStyle(PrimaryButtonStyle()).disabled(busy)
                    .accessibilityIdentifier("health-write-allow")
            }
            openHealth
        }
    }

    private var openHealth: some View {
        Button("Open the Health app") { if let url = URL(string: "x-apple-health://") { openURL(url) } }
            .buttonStyle(SoftButtonStyle())
            .accessibilityIdentifier("health-write-open")
    }

    private var removeButton: some View {
        Button(writing.doing == .removing ? "Removing…" : "Remove what Ember & Tide wrote") { asking = true }
            .buttonStyle(SoftButtonStyle(tint: palette.bad)).disabled(busy)
            .accessibilityIdentifier("health-write-remove")
    }

    /// What happened last, what the list says was written, and what came of the last tap.
    @ViewBuilder private func said(_ st: HealthWriteWords.Status) -> some View {
        // the words follow the clock while the page is open
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            // (with an older server the note above already is the sentence the last run left)
            let text = going ?? HealthWriteWords.statusUnderNote(HealthWriteWords.statusLine(st, now: HealthClock.now, offers: writing.offers), old: writing.old)
            if !text.isEmpty { line(text, palette.text, "health-write-status") }
        }
        let written = HealthWriteWords.writtenLine(st)
        if !written.isEmpty { line(written, palette.mute, "health-write-written") }
        if let note = writing.note { line(note, palette.text, "health-write-note") }
    }

    /// While something is going on, that is what the page says.
    private var going: String? {
        switch writing.doing {
        case .removing: return "Removing…"
        case .writing: return "Writing the last 30 nights again…"
        case .changing, .allowing: return "One moment…"
        case nil: return writing.quiet ? "Writing your nights…" : nil
        }
    }

    @ViewBuilder private func actions(_ st: HealthWriteWords.Status) -> some View {
        VStack(spacing: 10) {
            if !st.on.isEmpty, !writing.old {
                Button(writing.doing == .writing ? "Writing…" : "Write again") { Task { await writing.again() } }
                    .buttonStyle(SoftButtonStyle()).disabled(busy || !st.ready)
                    .accessibilityHint("Writes the last 30 nights once more")
                    .accessibilityIdentifier("health-write-again")
            }
            removeButton
        }
    }

    private func line(_ text: String, _ color: Color, _ id: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }
}

/// Asked before anything is deleted.
private struct HealthWriteRemoveSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let remove: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(HealthWriteWords.removeTitle).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                Text(HealthWriteWords.removeText).font(.subheadline).foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("health-write-remove-text")
                HStack(spacing: 10) {
                    Button("Cancel") { dismiss() }
                        .buttonStyle(SoftButtonStyle())
                        .accessibilityIdentifier("health-write-remove-no")
                    Button("Remove") {
                        dismiss()
                        remove()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("health-write-remove-yes")
                }
                .padding(.top, 6)
            }
            .padding(22)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(palette.text)
        .background(palette.bg)
        .presentationDetents([.medium, .large])
    }
}
