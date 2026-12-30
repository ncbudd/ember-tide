import SwiftUI
import EmberKit

/// One kind of notification the server can send, by the server's name for its switch.
struct NotifyKind: Identifiable {
    let key: String
    let setting: String                          // the registry's id of its row
    let label: String
    let detail: String
    var owner = false                            // about the server and the household's devices: only owners can act on it
    var night = false                            // about your own nights; the rest are problems and reminders
    var id: String { key }

    static func shown(owner: Bool) -> [NotifyKind] { all.filter { owner || !$0.owner } }

    static let all: [NotifyKind] = [
        NotifyKind(key: "morning", setting: "notify-morning", label: "A short morning summary",
                   detail: "how the night went, anything from overnight, and a one-tap check-in", night: true),
        NotifyKind(key: "away_precool", setting: "notify-away", label: "Pre-conditioning is due and I'm not home",
                   detail: "with buttons: wait an hour, off tonight, start anyway", night: true),
        NotifyKind(key: "empty_side", setting: "notify-empty", label: "My side is pre-conditioned but empty",
                   detail: "in the evening; after midnight it waits for the morning", night: true),
        NotifyKind(key: "left_on", setting: "notify-left-on", label: "I turned my side on and left it empty",
                   detail: "after 20 min with nobody in it, with a Turn it off button", night: true),
        NotifyKind(key: "not_started", setting: "notify-not-started", label: "Ask to start my side if the bed isn't sure it's me",
                   detail: "after about 40 min lying down, with a Start now button", night: true),
        NotifyKind(key: "review", setting: "notify-review", label: "My night, reviewed",
                   detail: "after wake, when Autopilot's \"Every morning\" review is on: the first lines of it, also shown on Tonight", night: true),
        NotifyKind(key: "pet_question", setting: "notify-pet", label: "Was the pet on the bed?",
                   detail: "daytime only; a question from the night comes with the morning summary", night: true),
        NotifyKind(key: "problems", setting: "notify-problems", label: "Bed or sensor trouble",
                   detail: "the bed can't be reached or a sensor stops updating"),
        NotifyKind(key: "hub", setting: "notify-hub", label: "Bed hub needs a look",
                   detail: "a fault, or the water needs checking (owner only); once a day per problem", owner: true),
        NotifyKind(key: "account", setting: "notify-account", label: "A connected account needs signing in again",
                   detail: "Oura, Withings and similar; daytime only, at most once a day, with where to fix it"),
        NotifyKind(key: "reach", setting: "notify-reach", label: "A phone stopped getting notifications",
                   detail: "owner only; tells you when someone's notifications no longer arrive; daytime only", owner: true),
        NotifyKind(key: "bridge", setting: "notify-bridge", label: "The Home Assistant link is down",
                   detail: "owner only; after a few hours without a connection; daytime only", owner: true),
        NotifyKind(key: "storage", setting: "notify-storage", label: "The server is nearly out of space",
                   detail: "owner only; daytime only, at most once a day", owner: true),
        NotifyKind(key: "wearable", setting: "notify-wearable", label: "My watch or ring has gone quiet",
                   detail: "after two nights in bed with nothing from it; daytime only, at most once a day, with where to fix it"),
        NotifyKind(key: "bed_silent", setting: "notify-bed-silent", label: "The bed's sensors reported nothing all night",
                   detail: "told with the morning, once a night, when the bed had to run on your usual times", night: true),
        NotifyKind(key: "sensor", setting: "notify-sensor", label: "A presence sensor keeps flipping or looks stuck",
                   detail: "owner only; daytime only, once a day per sensor (a stuck one once a week); opens Studio, Devices", owner: true),
        NotifyKind(key: "target", setting: "notify-target", label: "My side isn't reaching its temperature",
                   detail: "told with the morning; if a side is far off for over an hour, owners hear at once", night: true),
        NotifyKind(key: "maintenance", setting: "notify-maintenance", label: "Care reminders", detail: careDetail),
    ]
    fileprivate static let careDetail =
        "a job like purification tablets is due; daytime only, at most one a day, with It's done and Remind me next week buttons"
}

/// Kinds that go on and off together.
private struct NotifyGroup: Identifiable {
    let id: String                               // the registry's id of its row
    let label: String
    let detail: String
    let keys: [String]

    static let all: [NotifyGroup] = [
        NotifyGroup(id: "notify-group-morning", label: "Morning summary", detail: "how the night went, with a one-tap check-in",
                    keys: ["morning", "review", "bed_silent", "target"]),
        NotifyGroup(id: "notify-reminders", label: "Reminders and questions",
                    detail: "not home at bedtime, a side left on or empty, Start now, was that the pet",
                    keys: ["away_precool", "empty_side", "left_on", "not_started", "pet_question"]),
        NotifyGroup(id: "notify-trouble", label: "Problems", detail: "the bed, a sensor, a watch or an account needs a look",
                    keys: ["problems", "hub", "account", "reach", "bridge", "storage", "wearable", "sensor"]),
        NotifyGroup(id: "notify-care", label: "Care reminders", detail: NotifyKind.careDetail, keys: ["maintenance"]),
    ]
}

/// Which notifications a person gets, and how they are worded. (Whether this phone may show them is a page of its own.)
struct SettingsNotify: View {
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    let me: PersonView

    private func on(_ key: String) -> Bool { me.settings.notify?[key] ?? true }

    var body: some View {
        let kinds = NotifyKind.shown(owner: desk.owner)
        let off = (kinds.map(\.key) + ["quiet_hours"]).filter { !on($0) }
        SettingsCard {
            SettingToggle(id: "quiet-hours", title: "Quiet while I sleep",
                          detail: "nothing between bedtime and wake; anything that comes up waits for the morning summary",
                          isOn: on("quiet_hours")) { v in desk.change { $0.setNotify(["quiet_hours"], v) } }
            ForEach(NotifyGroup.all) { group in
                let keys = group.keys.filter { key in kinds.contains { $0.key == key } }
                if !keys.isEmpty {
                    RowLine()
                    let count = keys.filter { on($0) }.count
                    SettingToggle(id: group.id, title: group.label,
                                  detail: count > 0 && count < keys.count ? "\(group.detail) · \(count) of \(keys.count) on" : group.detail,
                                  isOn: count > 0) { v in desk.change { $0.setNotify(keys, v) } }
                }
            }
        }
        Fold(id: "settings.notify.each", title: "Choose one by one", summary: "\(kinds.count) kinds") {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader("About your nights")
                each(kinds.filter(\.night))
                SectionHeader("Everything else").padding(.top, 10)
                each(kinds.filter { !$0.night })
            }
        }
        if !off.isEmpty {
            SettingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    Note("\(off.count) turned off. Recommended: all on.").accessibilityIdentifier("notify-off")
                    Button("Turn them all on") { desk.change { $0.setNotify(off, true) } }
                        .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("notify-all-on")
                }
            }
        }
        SettingsTone(tone: me.settings.tone ?? "calm", name: me.name)
    }

    private func each(_ kinds: [NotifyKind]) -> some View {
        ForEach(kinds) { kind in
            if kind.key != kinds.first?.key { RowLine() }
            SettingToggle(id: kind.setting, title: kind.label, detail: kind.detail, isOn: on(kind.key)) { v in
                desk.change { $0.setNotify([kind.key], v) }
            }
        }
    }
}

/// Calm, friendly or cheeky, with a few lines in the chosen tone.
private struct SettingsTone: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    let tone: String
    let name: String
    @State private var samples: [String: [String]]?

    private static let tones: [(value: String, label: String, how: String)] = [
        ("calm", "Calm", "Plain and quiet"), ("friendly", "Friendly", "Warmer, a little chattier"),
        ("cheeky", "Cheeky", "Playful teasing; alerts stay plain"),
    ]

    var body: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 10) {
                SettingWords(title: "How it talks to you",
                             detail: "Notifications, suggestions and the night story. Same meaning and numbers in every tone.")
                SettingChoice(id: "tone", about: "How it talks to you", options: Self.tones.map { (value: $0.value, label: $0.label) },
                              selected: tone) { v in desk.change { $0.tone = v } }
                Note("\(Self.tones.first { $0.value == tone }?.how ?? ""). For example:").accessibilityIdentifier("tone-how")
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(samples.map { Array(($0[tone] ?? []).prefix(3)) } ?? ["…"], id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").accessibilityHidden(true)
                            Text(line).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("tone-sample")
                        }
                    }
                }
                .font(.footnote).foregroundStyle(palette.mute)
            }
            .settingRow("tone")
        }
        .task(id: name) {
            samples = (try? await model.api.get("/api/voice/samples?name=\(SettingsWords.escaped(name))", as: [String: [String]].self)) ?? samples
        }
    }
}
