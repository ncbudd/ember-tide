import SwiftUI
import EmberKit

/// Light or dark, and the ways to choose it.
enum SettingsLook {
    static let all: [(value: String, label: String)] = [("system", "Automatic"), ("dark", "Dark"), ("light", "Light"), ("schedule", "By time")]
}

/// The time a turning wheel stands at. Not observed on purpose: a page that is drawn again while the wheel turns hands
/// the wheel an older time, and the one it comes to rest at is then lost.
private final class WheelTime {
    var hm: String?
}

struct SettingsAppearance: View {
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    let me: PersonView
    @State private var picking: TimePick?
    @State private var opened = ""                               // which of the two times that is
    @State private var wheel = WheelTime()                       // saved when the wheel closes

    var body: some View {
        let s = me.settings
        SettingsCard {
            VStack(alignment: .leading, spacing: 10) {
                SettingWords(title: "Light or dark")
                SettingChoice(id: "theme", about: "Light or dark", options: SettingsLook.all, selected: s.appearance ?? "system") { v in
                    desk.change { $0.appearance = v }
                }
                Note(means(s.appearance ?? "system")).accessibilityIdentifier("theme-means")
            }
            .settingRow("theme")
            if s.appearance == "schedule" {
                RowLine().padding(.top, 12)
                time("light-from", "Light from", s.lightFrom ?? "07:00")
                RowLine()
                time("dark-from", "Dark from", s.darkFrom ?? "20:00")
            }
        }
        .sheet(item: $picking, onDismiss: savePicked) { TimePickSheet(pick: $0, clock: Fmt.Clock(setting: s.clock)) }
    }

    private func means(_ look: String) -> String {
        switch look {
        case "system": return "Follows the phone or computer's own light or dark setting."
        case "schedule": return "Light during the day, dark in the evening, on your times."
        default: return "Always \(look)."
        }
    }

    private func time(_ id: String, _ title: String, _ hm: String) -> some View {
        let shown = Fmt.hm12(hm, style: Fmt.Clock(setting: me.settings.clock))
        return Button {
            wheel.hm = nil
            opened = id
            picking = TimePick(id: id, title: title, start: hm) { [wheel] in wheel.hm = $0 }
        } label: {
            OpenRow(title: title, value: shown).padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(shown)")
        .accessibilityIdentifier("set-\(id)")
    }

    private func savePicked() {
        guard let hm = wheel.hm else { return }
        wheel.hm = nil
        let light = opened == "light-from"
        desk.change { if light { $0.lightFrom = hm } else { $0.darkFrom = hm } }
    }
}

/// The Tonight tab: what it opens on, and the night screen.
struct SettingsTonight: View {
    @Environment(SettingsDesk.self) private var desk
    let me: PersonView
    let partner: String?
    /// "Night screen by default" is on its way out: its switch only shows for someone who has it on, and stays until
    /// the page is left after turning it off.
    @State private var justOff = false

    var body: some View {
        let s = me.settings
        let simple = s.appMode == "simple"
        SettingsCard {
            SettingRow(id: "simple-app", title: "Simple app",
                       tip: SettingTip(about: "Simple or Full",
                                       text: "Just the temperature, hot and cold flashes and an easy schedule. Everything else stays in Studio.")) {
                Toggle("Simple app", isOn: Binding(get: { simple }, set: { v in desk.change { $0.appMode = v ? "simple" : "full" } }))
                    .labelsHidden().accessibilityIdentifier("set-simple-app")
                    .sensoryFeedback(.selection, trigger: simple)
            }
            if !simple {
                RowLine()
                VStack(alignment: .leading, spacing: 8) {
                    SettingWords(title: "Open on")
                    SettingChoice(id: "open-on", about: "Tonight opens on",
                                  options: [("me", "Me"), ("both", "Both"), ("partner", partner ?? "Partner")],
                                  selected: s.defaultView ?? "me") { v in desk.change { $0.defaultView = v } }
                }
                .padding(.vertical, 10)
                .settingRow("open-on")
                if s.simpleDefault == true || justOff {
                    RowLine()
                    SettingToggle(id: "night-screen-default", title: "Night screen by default",
                                  detail: "No chart, just the temperature and flashes. Turn this off and it leaves Settings: the Night screen button on Tonight opens it any time",
                                  isOn: s.simpleDefault == true) { v in
                        justOff = !v
                        desk.change { $0.simpleDefault = v }
                    }
                }
                RowLine()
                SettingToggle(id: "night-screen-auto", title: "Switch to the night screen once I'm in bed",
                              detail: "It stays until you tap Exit night screen", isOn: s.simpleAtNight == true) { v in desk.change { $0.simpleAtNight = v } }
                RowLine()
                SettingToggle(id: "night-red", title: "Red text on the night screen",
                              detail: "The night screen is always black. This makes its text dim red too, easier on sleepy eyes",
                              isOn: s.simpleRed == true) { v in desk.change { $0.simpleRed = v } }
            }
        }
    }
}

struct SettingsVersion: View {
    @Environment(\.palette) private var palette
    var body: some View {
        SettingsCard {
            SettingRow(id: "app-version", title: "App version") {
                Text(SettingsWords.appVersion).foregroundStyle(palette.mute).accessibilityIdentifier("version-number")
            }
        }
    }
}

/// First-time setup again, or bringing over what an app without a server has.
struct SettingsSetup: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    @State private var moving = false

    var body: some View {
        SettingsCard {
            Button { moving = true } label: {
                OpenRow(title: "I'm moving from my phone",
                        detail: "You used Ember & Tide without a server until now. Brings your bed, plan and nights here.")
                    .multilineTextAlignment(.leading).padding(.vertical, 4)
            }
            .buttonStyle(.plain).accessibilityIdentifier("setup-move-in")
            .settingRow("move-in")
            RowLine()
            Button {
                desk.change {
                    $0.welcomed = false
                    $0.setupSteps = []
                }
            } label: {
                OpenRow(title: "Run first-time setup again",
                        detail: "The same short questions. Your answers so far are kept as the starting point.")
                    .multilineTextAlignment(.leading).padding(.vertical, 4)
            }
            .buttonStyle(.plain).accessibilityIdentifier("setup-again")
            .settingRow("setup-again")
        }
        .sheet(isPresented: $moving) { MoveInSheet().environment(model).environment(\.palette, palette) }
    }
}
