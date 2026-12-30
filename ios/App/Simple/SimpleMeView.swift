import SwiftUI
import EmberKit

/// The Me tab of the Simple app (`Me` in `web/src/screens/SimpleApp.tsx`): name, colour, look, units, switching back
/// to the full app, and signing out.
struct SimpleMeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize

    @State private var name = ""
    @State private var savingName: String?
    @FocusState private var nameFocused: Bool
    @State private var taps = 0

    var body: some View {
        if let me = model.me, model.snapshot != nil {
            Screen(title: "Me") {
                settingsCard(me)

                // TODO(push): PhoneNotifications
                // TODO(health): PhoneSources (compact)

                moreOptionsCard(me)
            }
            .onAppear { name = me.name }
            .onChange(of: me.id) { _, _ in name = me.name }
            .onChange(of: me.name) { _, now in if !nameFocused { name = now } }
            .onChange(of: nameFocused) { was, now in
                if was && !now { Task { await saveName(me) } }
            }
            .sensoryFeedback(.selection, trigger: taps)
        }
    }

    // MARK: Settings card

    private func settingsCard(_ me: PersonView) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Row(title: "Name") {
                TextField("", text: $name)
                    .font(.body)
                    .foregroundStyle(palette.text)
                    .tint(palette.acc)
                    .multilineTextAlignment(.trailing)
                    .submitLabel(.done)
                    .focused($nameFocused)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: 190, minHeight: 44)
                    .background(palette.bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                    .onChange(of: name) { _, now in
                        if now.count > 40 { name = String(now.prefix(40)) }
                    }
                    .onSubmit {
                        nameFocused = false
                        Task { await saveName(me) }
                    }
                    .accessibilityLabel("Name")
                    .accessibilityIdentifier("simple-me-name")
            }
            .padding(.vertical, 6)

            RowLine()

            VStack(alignment: .leading, spacing: 10) {
                Text("Your colour").font(.body).foregroundStyle(palette.text)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 46), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(Fmt.colors, id: \.key) { color in
                        let on = Fmt.colorKey(me) == color.key
                        Button {
                            taps += 1
                            Task { await model.saveSettings(["color": .string(color.key)], for: me.id) }
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(palette.swatch(color.key))
                                    .padding(on ? 4 : 0)
                                if on {
                                    Circle().strokeBorder(palette.text, lineWidth: 2)
                                    Text("✓")
                                        .font(.headline.weight(.bold))
                                        .foregroundStyle(palette.bg)
                                }
                            }
                            .frame(minWidth: 44, maxWidth: 46, minHeight: 44, maxHeight: 46)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(color.name)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityIdentifier("simple-color-\(color.key)")
                    }
                }
                .frame(maxWidth: 360)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Your colour")
            }
            .padding(.vertical, 12)

            RowLine()

            VStack(alignment: .leading, spacing: 8) {
                Text("Look").font(.body).foregroundStyle(palette.text)
                Choice(
                    options: [("system", "Like my phone"), ("light", "Light"), ("dark", "Dark")],
                    selection: lookBinding(me)
                )
                .asGroup("simple-look")
            }
            .padding(.vertical, 12)

            RowLine()

            if textSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Temperatures in").font(.body).foregroundStyle(palette.text)
                    Choice(options: [("F", "°F"), ("C", "°C")], selection: unitsBinding(me))
                        .asGroup("simple-units")
                }
                .padding(.vertical, 12)
            } else {
                Row(title: "Temperatures in") {
                    Choice(
                        options: [("F", "°F"), ("C", "°C")],
                        selection: unitsBinding(me)
                    )
                    .frame(width: 140)
                    .asGroup("simple-units")
                }
                .padding(.vertical, 6)
            }
        }
        .card(palette)
    }

    // MARK: More options card

    private func moreOptionsCard(_ me: PersonView) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("More options").font(.body.weight(.medium)).foregroundStyle(palette.text)
            // TODO(solo): "Charts, sleep details, fine-tuning and how your bed is connected are in the full app."
            Text("Charts, sleep details and fine-tuning are in Studio, set up by the person who installed Ember & Tide. Ask them if something needs changing.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)

            Button("Switch to the full app") {
                taps += 1
                Task { await model.saveSettings(["app_mode": "full"], for: me.id) }
            }
            .buttonStyle(SoftButtonStyle())
            .accessibilityIdentifier("simple-switch-full")

            if model.auth?.enabled == true {
                Button("Sign out") {
                    Task { await model.signOut() }
                }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("simple-sign-out")
            }
        }
        .card(palette)
    }

    // MARK: Bindings & actions

    private func lookBinding(_ me: PersonView) -> Binding<String> {
        let current = (me.settings.appearance == "schedule" ? "system" : me.settings.appearance) ?? "system"
        return Binding(
            get: { current },
            set: { next in
                guard next != current else { return }
                taps += 1
                Task { await model.saveSettings(["appearance": .string(next)], for: me.id) }
            }
        )
    }

    private func unitsBinding(_ me: PersonView) -> Binding<String> {
        let current = me.settings.units ?? "F"
        return Binding(
            get: { current },
            set: { next in
                guard next != current else { return }
                taps += 1
                Task { await model.saveSettings(["units": .string(next)], for: me.id) }
            }
        )
    }

    private func saveName(_ me: PersonView) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != me.name, trimmed != savingName else { return }
        savingName = trimmed
        defer { savingName = nil }
        do {
            _ = try await model.api.json("PUT", "/api/people/\(me.id)/profile", body: ["name": .string(trimmed)])
            model.say("Saved")
            if !model.connected { await model.refresh() }
        } catch {
            model.say("Couldn't save: \(error.localizedDescription)")
        }
    }
}
