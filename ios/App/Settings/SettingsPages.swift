import SwiftUI
import EmberKit

/// The page behind one row of the Settings tab. It follows the live snapshot and hands the parts of the page only what
/// they show, so they are drawn again when that changes and not with every snapshot (see `SettingsDesk.me`).
struct SettingsSectionPage: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    let place: SettingsPlace

    var body: some View {
        SettingsPageFrame(place: place) {
            if let me = desk.me { page(me) }
        }
    }

    @ViewBuilder private func page(_ me: PersonView) -> some View {
        switch place.section {
        case "you":
            SettingsAboutYou(me: me, partner: desk.partner,
                             people: (model.snapshot?.people ?? []).map { SettingsPerson(id: $0.id, name: $0.name) })
        case "week": SettingsWorkDays(me: me)
        case "units": SettingsUnits(me: me)
        case "flash": SettingsFlash(me: me)
        case "autopilot":
            if let ap = me.settings.autopilot {
                SettingsAutopilot(me: me, ap: ap, saved: model.me?.settings.autopilot, partner: desk.partner?.name)
            }
        case "sleepdata": SettingsSleepData(me: me, driver: model.snapshot?.system?.driver)
        case "notify": SettingsNotify(me: me)
        case "sharing": SettingsSharing(me: me, partner: desk.partner?.name)
        case "appearance": SettingsAppearance(me: me)
        case "tonight": SettingsTonight(me: me, partner: desk.partner?.name)
        case "account": SettingsAccount()
        case "updates": SettingsVersion()
        case "setup": SettingsSetup()
        case "phone": SettingsPhone(me: me)
        case "watch": SettingsWatch(me: me)
        case "shortcuts": SettingsShortcuts()
        default: elsewhere
        }
    }

    /// Set up in Studio, or a part of the app that is still being made.
    @ViewBuilder private var elsewhere: some View {
        switch place.section {
        case "notify-where":
            SettingsCard {
                StudioRow(path: "/studio/settings#notify-where", title: "Set up where notifications go",
                          detail: "In Studio, on a computer: ntfy, the Home Assistant app, webhooks, and a test button")
            }
        case "sensors":
            SettingsCard {
                StudioRow(path: "/studio/devices", title: "Devices and calibration",
                          detail: "Add a sensor, check what each one reports, zero the bed scale")
            }
        case "people":
            SettingsCard {
                StudioRow(path: "/studio/settings#people", title: "Accounts, invites and keys",
                          detail: "In Studio: who can sign in, each phone's app, keys for Home Assistant")
            }
        case "connections": SettingsConnections()
        case "side":
            // TODO(settings-bed): BedSidePicker
            SettingsComingSoon()
        case "notify-device":
            // TODO(settings-bed): PhoneNotifications
            SettingsComingSoon()
        case "pets":
            // TODO(settings-bed): PetsEditor
            SettingsComingSoon()
        case "layout":
            // TODO(settings-bed): BedLayout
            SettingsComingSoon()
        case "guest":
            // TODO(settings-bed): GuestCard
            SettingsComingSoon()
        case "hub":
            // TODO(settings-bed): HubControls
            SettingsComingSoon()
        case "care":
            // TODO(settings-bed): Care
            SettingsComingSoon()
        default:
            EmptyView()
        }
    }
}

private struct SettingsConnections: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        SettingsCard {
            StudioRow(path: "/studio/integrations", title: "Integrations", detail: "Home Assistant, the bedside dials, cloud accounts, MQTT")
            RowLine()
            if model.isOwner {
                StudioRow(path: "/studio/ai", title: "AI model", detail: "The model behind Ask and night reviews")
                RowLine()
            }
            StudioRow(path: "/studio/mcp", title: "Connect an AI app", detail: "Let Claude, ChatGPT or another app read your nights")
            RowLine()
            StudioRow(path: "/studio/data", title: "Data export", detail: "Download your data")
        }
    }
}

// MARK: About you

private struct SettingsPerson: Hashable {
    let id: String
    let name: String
}

private struct SettingsAboutYou: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    let me: PersonView
    let partner: PersonView?
    let people: [SettingsPerson]
    @State private var persona: String?          // just tapped, until the server has it

    var body: some View {
        SettingsCard {
            SettingsName(saved: me.name).id(me.id)
            RowLine()
            VStack(alignment: .leading, spacing: 6) {
                TipLabel(text: "How I sleep", about: "Ember and Tide",
                         tip: "Tide sleepers run hot and like it cooler; Ember sleepers run cold and like it warmer. It sets a starting point; your rhythm and Autopilot tune from there.")
                SettingChoice(id: "persona", about: "How you sleep",
                              options: [("tide", "Run hot · Tide"), ("ember", "Run cold · Ember"), ("neutral", "In between")],
                              selected: persona ?? me.persona) { pick in
                    persona = pick
                    Task {
                        await desk.profile(["persona": .string(pick)])
                        if persona == pick { persona = nil }
                    }
                }
            }
            .padding(.vertical, 8)
            .settingRow("persona")
            RowLine()
            VStack(alignment: .leading, spacing: 8) {
                SettingWords(title: "Your colour", detail: "For your name, chart and side everywhere, including the bedside dials")
                swatches
                if let partner, Fmt.colorKey(partner) == Fmt.colorKey(me) {
                    Note("Same as \(partner.name)'s. Fine, but a different one makes the chart easier to read.")
                        .accessibilityIdentifier("color-same")
                }
            }
            .padding(.vertical, 12)
            .settingRow("color")
            if desk.owner {
                RowLine()
                let title = model.auth?.enabled == true ? "Showing the app as" : "This phone belongs to"
                SettingRow(id: "phone-owner", title: title) {
                    SettingMenu(id: "phone-owner", about: title, options: people.map { (value: $0.id, label: $0.name) },
                                selected: me.id) { model.setMe($0) }
                }
            }
        }
    }

    private var swatches: some View {
        HStack(spacing: 0) {
            ForEach(Fmt.colors, id: \.key) { color in
                let on = color.key == Fmt.colorKey(me)
                Button { desk.change { $0.color = color.key } } label: {
                    Circle().fill(shade(color.key)).frame(width: 36, height: 36)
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
                .accessibilityIdentifier("color-\(color.key)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your colour")
        .sensoryFeedback(.selection, trigger: me.settings.color)
    }

    private func shade(_ key: String) -> Color {
        var other = me
        other.settings.color = key
        return palette.person(other)
    }
}

/// The name saves by itself: a moment after the last letter, and when the field is left.
private struct SettingsName: View {
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    let saved: String
    @State private var text: String
    @State private var sent: String?
    @FocusState private var typing: Bool

    init(saved: String) {
        self.saved = saved
        _text = State(initialValue: saved)
    }

    var body: some View {
        SettingRow(id: "name", title: "Name", width: 190) {
            TextField("Name", text: $text)
                .font(.body).foregroundStyle(palette.text)
                .focused($typing)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onSubmit { save() }
                .accessibilityIdentifier("set-name")
        }
        .onChange(of: text) { _, now in if now.count > 40 { text = String(now.prefix(40)) } }
        .onChange(of: typing) { _, now in if !now { save() } }
        .onChange(of: saved) { _, now in if !typing { text = now } }
        .onDisappear { save() }
        .task(id: text) {
            try? await Task.sleep(nanoseconds: 900_000_000)
            if !Task.isCancelled { save() }
        }
    }

    private func save() {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != saved, name != sent else { return }
        sent = name
        Task {
            await desk.profile(["name": .string(name)])
            sent = nil
        }
    }
}

// MARK: Work days

private struct SettingsWorkDays: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    let me: PersonView
    var body: some View {
        SettingsCard {
            WorkDaysPicker(value: Binding(get: { me.settings.workDays ?? [0, 1, 2, 3, 4] },
                                          set: { days in desk.change { $0.workDays = days } }))
                .settingRow("workdays")
                .sensoryFeedback(.selection, trigger: me.settings.workDays)
            Button("Set the times for each in Rhythm.") { model.tab = .rhythm }
                .buttonStyle(LinkButtonStyle()).padding(.top, 6)
                .accessibilityIdentifier("week-rhythm")
        }
    }
}

// MARK: Units and language

private struct SettingsUnits: View {
    @Environment(SettingsDesk.self) private var desk
    let me: PersonView

    /// The languages the assistant and reviews answer in. The screens themselves are English for now.
    private static let languages: [(value: String, label: String)] = [
        ("auto", "Automatic"), ("en", "English"), ("de", "Deutsch"), ("fr", "Français"), ("es", "Español"), ("it", "Italiano"),
        ("pt", "Português"), ("pt-BR", "Português (Brasil)"), ("nl", "Nederlands"), ("sv", "Svenska"), ("da", "Dansk"),
        ("nb", "Norsk"), ("fi", "Suomi"), ("pl", "Polski"), ("cs", "Čeština"), ("tr", "Türkçe"), ("ja", "日本語"), ("ko", "한국어"),
        ("zh", "中文 (简体)"), ("zh-TW", "中文 (繁體)"), ("hi", "हिन्दी"), ("ar", "العربية"), ("he", "עברית"),
    ]
    /// With the one that is set, also when this app doesn't know it.
    private func choices(_ now: String) -> [(value: String, label: String)] {
        if Self.languages.contains(where: { $0.value == now }) { return Self.languages }
        return [(value: now, label: now)] + Self.languages
    }

    var body: some View {
        let s = me.settings
        let language = s.language ?? "auto"
        SettingsCard {
            SettingRow(id: "units", title: "Units", width: 130) {
                SettingChoice(id: "units", about: "Temperature units", options: [("F", "°F"), ("C", "°C")],
                              selected: s.fahrenheit ? "F" : "C") { v in desk.change { $0.units = v } }
            }
            RowLine()
            SettingRow(id: "weight-units", title: "Weights", detail: "Pets, bed scales and body weight", width: 130) {
                SettingChoice(id: "weights", about: "Weight units", options: [("lb", "lb"), ("kg", "kg")],
                              selected: Fmt.weightUnit(s).rawValue) { v in desk.change { $0.weightUnits = v } }
            }
            RowLine()
            SettingRow(id: "clock", title: "Clock", detail: "Auto follows this device", width: 190) {
                SettingChoice(id: "clock", about: "Clock", options: [("auto", "Auto"), ("12", "12 h"), ("24", "24 h")],
                              selected: s.clock ?? "auto") { v in desk.change { $0.clock = v } }
            }
            RowLine()
            SettingRow(id: "language", title: "Assistant language", detail: "For Ask and night reviews") {
                SettingMenu(id: "language", about: "Assistant language", options: choices(language), selected: language) { v in desk.change { $0.language = v } }
            }
        }
    }
}

// MARK: Sharing

private struct SettingsSharing: View {
    @Environment(SettingsDesk.self) private var desk
    let me: PersonView
    let partner: String?
    var body: some View {
        let who = partner ?? "Your partner"
        SettingsCard {
            SettingToggle(id: "partner-flash", title: "\(who) can start a hot or cold flash on your side",
                          isOn: me.settings.partnerCanFlash == true) { v in desk.change { $0.partnerCanFlash = v } }
            RowLine()
            SettingToggle(id: "partner-adjust", title: "\(who) can change your temperature",
                          isOn: me.settings.partnerCanAdjust == true) { v in desk.change { $0.partnerCanAdjust = v } }
        }
    }
}
