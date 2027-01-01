import SwiftUI
import EmberKit

/// Me of the Simple app (`Me` in `web/src/screens/SimpleApp.tsx`): your name and colour, the look, the units, and the
/// way back to the full app.
struct SimpleMeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var taps = 0
    /// "Delete account" is open.
    @State private var leaving = false

    var body: some View {
        if let me = model.me {
            Screen(title: "Me") {
                VStack(alignment: .leading, spacing: 0) {
                    SimpleName(person: me.id, saved: me.name).id(me.id)
                    RowLine()
                    colour(me)
                    RowLine()
                    look(me)
                    RowLine()
                    units(me)
                }
                .card(palette)

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Notifications on this phone")
                    PushCard()
                }
                // (Android's "From this phone" has no counterpart here: an iPhone tells the bed nothing by itself yet)

                more(me)
            }
            .scrollDismissesKeyboard(.interactively)
            .sensoryFeedback(.selection, trigger: taps)
        }
    }

    private func save(_ changes: JSONValue, _ me: PersonView) {
        taps += 1
        Task { await model.saveSettings(changes, for: me.id) }
    }

    private func colour(_ me: PersonView) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your colour").font(.body)
            HStack(spacing: 0) {
                ForEach(Fmt.colors, id: \.key) { color in
                    let on = color.key == Fmt.colorKey(me)
                    Button { save(["color": .string(color.key)], me) } label: {
                        Circle().fill(shade(color.key, me)).frame(width: 36, height: 36)
                            .overlay {
                                if on { Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(palette.bg) }
                            }
                            .padding(4)
                            .overlay { if on { Circle().strokeBorder(palette.text, lineWidth: 2) } }
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(color.name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("simple-color-\(color.key)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Your colour")
        }
        .padding(.vertical, 12)
    }

    /// One of the colours to choose from, as it looks in this look.
    private func shade(_ key: String, _ me: PersonView) -> Color {
        var other = me
        other.settings.color = key
        return palette.person(other)
    }

    private func look(_ me: PersonView) -> some View {
        // "By time" (the full app's fourth choice) follows the phone here
        let now = ["light", "dark"].contains(me.settings.appearance ?? "") ? me.settings.appearance ?? "system" : "system"
        let options = [(value: "system", label: "Like my phone"), (value: "light", label: "Light"), (value: "dark", label: "Dark")]
        return VStack(alignment: .leading, spacing: 8) {
            Text("Look").font(.body)
            SimpleChoice(options: options, selected: now) { save(["appearance": .string($0)], me) }
        }
        .padding(.vertical, 12)
        .asGroup("simple-look")
    }

    private func units(_ me: PersonView) -> some View {
        let now = me.settings.fahrenheit ? "F" : "C"
        return BesideOrBelow {
            Text("Temperatures in").font(.body)
        } control: {
            Choice(options: [(value: "F", label: "°F"), (value: "C", label: "°C")],
                   selection: Binding(get: { now }, set: { save(["units": .string($0)], me) }))
                .frame(width: 140)
        }
        .asGroup("simple-units")
    }

    private func more(_ me: PersonView) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("More options").font(.body)
            // TODO(solo): "Charts, sleep details, fine-tuning and how your bed is connected are in the full app."
            Text("Charts, sleep details and fine-tuning are in Studio, set up by the person who installed Ember & Tide. Ask them if something needs changing.")
                .font(.footnote).foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("simple-more-about")
            Button("Switch to the full app") { save(["app_mode": "full"], me) }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("simple-full-app")
            if model.auth?.enabled == true {
                Button("Sign out") { Task { await model.signOut() } }
                    .buttonStyle(SimpleLinkStyle())
                    .accessibilityIdentifier("simple-sign-out")
                Button("Delete account") { leaving.toggle() }
                    .buttonStyle(SimpleLinkStyle())
                    .accessibilityValue(leaving ? "open" : "closed")
                    .accessibilityIdentifier("simple-delete-account")
                if leaving { DeleteAccountForm() }
            }
        }
        .card(palette)
    }
}

/// A few choices, one of them chosen, as `Choice`: but each as wide as its words need ("Like my phone" is long), and
/// under each other when they do not fit beside each other.
private struct SimpleChoice: View {
    @Environment(\.palette) private var palette
    let options: [(value: String, label: String)]
    let selected: String
    let choose: (String) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { ForEach(options, id: \.value) { one($0, beside: true) } }
            VStack(spacing: 6) { ForEach(options, id: \.value) { one($0, beside: false) } }
        }
    }

    private func one(_ option: (value: String, label: String), beside: Bool) -> some View {
        let on = option.value == selected
        return Button { choose(option.value) } label: {
            Text(option.label)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .lineLimit(beside ? 1 : nil)
                .fixedSize(horizontal: beside, vertical: !beside)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(on ? palette.bg : palette.text)
                .background(on ? palette.acc : palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The name, saved when the field is left (or Done is pressed).
private struct SimpleName: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let person: String
    let saved: String
    @State private var text: String
    @State private var sent: String?
    @FocusState private var typing: Bool

    init(person: String, saved: String) {
        self.person = person
        self.saved = saved
        _text = State(initialValue: saved)
    }

    var body: some View {
        BesideOrBelow {
            Text("Name").font(.body)
        } control: {
            TextField("Name", text: $text)
                .font(.body).foregroundStyle(palette.text)
                .focused($typing)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .frame(width: 190)
                .frame(minHeight: 44)
                .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onSubmit { save() }
                .accessibilityIdentifier("simple-name-field")
        }
        .onChange(of: text) { _, now in if now.count > 40 { text = String(now.prefix(40)) } }
        .onChange(of: typing) { _, now in if !now { save() } }
        .onChange(of: saved) { _, now in if !typing { text = now } }
        .onDisappear { save() }
    }

    private func save() {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != saved, name != sent else { return }
        sent = name
        Task { @MainActor in
            do {
                model.show(try await model.api.put("/api/people/\(person)/profile", ["name": .string(name)], as: Snapshot.self))
                model.say("Saved")
            } catch {
                model.say("Couldn't save: \(error.localizedDescription)")
            }
            sent = nil
        }
    }
}

/// A quiet underlined choice ("Sign out"), as the web's links.
private struct SimpleLinkStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline)
            .underline()
            .foregroundStyle(palette.mute.opacity(configuration.isPressed ? 0.6 : 1))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}
