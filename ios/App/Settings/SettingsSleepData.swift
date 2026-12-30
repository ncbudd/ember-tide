import SwiftUI
import EmberKit

/// What counts more when the bed and a watch or ring disagree.
enum SettingsTrust {
    static let all: [(value: String, label: String, why: String)] = [
        ("wearable", "Watch or ring", "Recommended. Most watches and rings measure sleep better than a strip in the bed."),
        ("balanced", "Balanced", "Both count the same."),
        ("bed", "The bed", "If your watch is often loose or off at night."),
    ]
}

/// How in-bed, asleep and wake times are worked out.
struct SettingsSleepData: View {
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    let me: PersonView
    let driver: String?                          // what the bed is connected through

    var body: some View {
        let s = me.settings
        SettingsCard {
            trust(s)
            RowLine()
            SettingToggle(id: "alarm", title: "Wake with my phone's alarm",
                          detail: "The warm wake moves to match your next alarm, earlier or later. Once it rings, snoozes and backup alarms don't move it later. Needs your phone to share its next alarm.",
                          isOn: s.wakeWithAlarm ?? true) { v in desk.change { $0.wakeWithAlarm = v } }
            RowLine()
            SettingToggle(id: "calendar-wake", title: "Wake earlier for early events",
                          detail: "When your calendar has an event early tomorrow morning, the warm wake moves to 45 minutes before it. Only ever earlier; an earlier alarm wins. Needs your phone (or Home Assistant) to share your calendar.",
                          isOn: s.wakeWithCalendar ?? true) { v in desk.change { $0.wakeWithCalendar = v } }
            RowLine()
            SettingToggle(id: "bed-stage-estimate", title: "Show the bed's own sleep stage estimate",
                          detail: "A rough guide worked out from the bed's heart rate, breathing and movement. It only shows on nights with nothing better: stages from your watch, your ring or the bed's maker come first, unless you trust the bed more.",
                          isOn: s.bedStageEstimate ?? true) { v in desk.change { $0.bedStageEstimate = v } }
            RowLine()
            if driver == "orion-cloud" {
                SettingToggle(id: "end-maker-session", title: "End Orion's sleep tracking with my night",
                              detail: "When your night ends here and your side is empty, Orion's recording of it ends too, so its sleep stages arrive within minutes. For the Orion account this bed is connected with. It uses the call the Orion app makes itself, which Orion doesn't publish and may change.",
                              isOn: s.endMakerSession ?? false) { v in desk.change { $0.endMakerSession = v } }
                RowLine()
            }
            pets(s)
        }
        timings(s)
    }

    private func trust(_ s: PersonSettings) -> some View {
        let now = SettingsTrust.all.first { $0.value == s.autopilot?.trustMore ?? "wearable" } ?? SettingsTrust.all[0]
        return VStack(alignment: .leading, spacing: 10) {
            SettingWords(title: "When the bed and your watch or ring disagree, trust")
            SettingChoice(id: "trust", about: "Which to trust more", options: SettingsTrust.all.map { (value: $0.value, label: $0.label) },
                          selected: now.value) { v in desk.change { $0.autopilot?.trustMore = v } }
            Note(now.why).accessibilityIdentifier("trust-why")
            Note("Used for your in-bed and asleep times, sleep stages, heart rate, your normal range and whether it's you in bed.")
        }
        .padding(.bottom, 12)
        .settingRow("trust")
    }

    @ViewBuilder private func pets(_ s: PersonSettings) -> some View {
        SettingToggle(id: "pet-questions", title: "Ask me about the pet",
                      detail: "If something on your side for half an hour or more didn't seem like you, you're asked \"Was it the dog?\". One question a night at most.",
                      isOn: s.petQuestions ?? true) { v in desk.change { $0.petQuestions = v } }
        if s.petQuestions ?? true {
            RowLine()
            SettingToggle(id: "pet-questions-notify", title: "Also as a notification",
                          detail: "Only between 8 AM and 9 PM. You can answer right from it.",
                          isOn: s.notify?["pet_question"] ?? true) { v in desk.change { $0.setNotify(["pet_question"], v) } }
        }
    }

    // MARK: Timings

    private func timings(_ s: PersonSettings) -> some View {
        let own = s.inBedAfterMin != nil || s.upAfterMin != nil || s.lieInUpMin != nil
        return Fold(id: "settings.sleepdata.timings", title: "Timings", summary: own ? "Your own times" : "Recommended: 3 min each") {
            VStack(alignment: .leading, spacing: 0) {
                SettingRow(id: "in-bed-after", title: "Lying down before the night starts",
                           detail: "Recommended: 3 min. Applies to all your rhythms.") {
                    menu("in-bed-after", "Minutes lying down before the night starts", [0, 1, 3, 5, 10, 15], s.inBedAfterMin) { v in
                        desk.change { $0.inBedAfterMin = v }
                    }
                }
                RowLine()
                SettingRow(id: "up-after", title: "Out of bed before it counts as up",
                           detail: "Recommended: 3 min. Shorter trips, like to the bathroom, aren't counted.") {
                    menu("up-after", "Minutes out of bed before it counts as getting up", [1, 3, 5, 10, 15], s.upAfterMin) { v in
                        desk.change { $0.upAfterMin = v }
                    }
                }
                RowLine()
                SettingRow(id: "lie-in-up", title: "Lying in: out of bed before your side turns off",
                           detail: "Recommended: 3 min. Back in bed within 15 minutes after that and it carries on. Longer, and your night ends; in bed again within the hour, your side still comes back on.") {
                    menu("lie-in-up", "Minutes out of bed before your side turns off while lying in", [1, 3, 5, 10, 15, 20, 30], s.lieInUpMin) { v in
                        desk.change { $0.lieInUpMin = v }
                    }
                }
                if own {
                    RowLine()
                    Note("You changed these from the recommended times").padding(.vertical, 10)
                    Button("Back to recommended") {
                        desk.change {
                            $0.inBedAfterMin = nil
                            $0.upAfterMin = nil
                            $0.lieInUpMin = nil
                        }
                    }
                    .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("timings-recommended")
                }
            }
        }
    }

    private func menu(_ id: String, _ about: String, _ minutes: [Double], _ now: Double?, _ set: @escaping (Double) -> Void) -> some View {
        let value = now ?? 3
        let all = minutes.contains(value) ? minutes : (minutes + [value]).sorted()
        return SettingMenu(id: id, about: about, options: all.map { (value: $0, label: $0 == 0 ? "At once" : SettingsWords.minutes($0)) },
                           selected: value, set: set)
    }
}
