import SwiftUI
import EmberKit

/// What the hot and the cold flash do: where they go, how long, easing back, extra presses and the longest they run.
struct SettingsFlash: View {
    @Environment(SettingsDesk.self) private var desk
    let me: PersonView
    var body: some View {
        if let hot = me.settings.hotFlash {
            FlashBlock(hot: true, flash: hot, fahrenheit: me.settings.fahrenheit) { edit in
                desk.change { if $0.hotFlash != nil { edit(&$0.hotFlash!) } }
            }
        }
        if let cold = me.settings.coldFlash {
            FlashBlock(hot: false, flash: cold, fahrenheit: me.settings.fahrenheit) { edit in
                desk.change { if $0.coldFlash != nil { edit(&$0.coldFlash!) } }
            }
        }
    }
}

private struct FlashBlock: View {
    @Environment(\.palette) private var palette
    let hot: Bool
    let flash: FlashSettings
    let fahrenheit: Bool
    let change: (@escaping (inout FlashSettings) -> Void) -> Void

    var body: some View {
        let id = hot ? "hot" : "cold"
        let name = hot ? "Hot flash" : "Cold flash"
        let relative = flash.relative == true
        let lasts = flash.durationMin ?? 15
        SettingsCard {
            VStack(alignment: .leading, spacing: 10) {
                Label(name, systemImage: hot ? "snowflake" : "sun.max")
                    .font(.body.weight(.semibold)).foregroundStyle(hot ? palette.cool : palette.warm)
                    .accessibilityAddTraits(.isHeader)
                SettingChoice(id: "\(id)-goes", about: "\(name): goes to",
                              options: [("set", "Set temperature"), ("by", hot ? "Cooler by" : "Warmer by")],
                              selected: relative ? "by" : "set") { v in change { $0.relative = v == "by" } }
            }
            .padding(.bottom, 8)
            .settingRow("\(id)-flash")
            RowLine()
            if relative {
                SettingRow(id: "\(id)-by", title: hot ? "Cooler than right now by" : "Warmer than right now by") {
                    DifferenceSteps(id: "\(id)-by", label: "difference", c: flash.deltaC ?? 0, fahrenheit: fahrenheit) { v in change { $0.deltaC = v } }
                }
            } else {
                SettingRow(id: "\(id)-to", title: "Goes to") {
                    TemperatureSteps(id: "\(id)-to", label: "target", c: flash.targetC ?? 0, fahrenheit: fahrenheit,
                                     lowF: hot ? nil : 70, highF: hot ? 70 : nil) { v in change { $0.targetC = v } }
                }
            }
            RowLine()
            SettingRow(id: "\(id)-lasts", title: "Lasts") {
                SettingSteps(id: "\(id)-lasts", label: "minutes", value: lasts, low: 5, high: 60, step: 5, text: SettingsWords.minutes) { v in
                    change {
                        $0.durationMin = v
                        $0.maxTotalMin = max($0.maxTotalMin ?? 60, v)
                    }
                }
            }
            RowLine()
            SettingRow(id: "\(id)-ease", title: "Ease back over") {
                SettingSteps(id: "\(id)-ease", label: "ease", value: flash.easeMin ?? 5, low: 0, high: 15, step: 1,
                             text: { $0 == 0 ? "at once" : SettingsWords.minutes($0) }) { v in change { $0.easeMin = v } }
            }
            RowLine()
            SettingRow(id: "\(id)-extra", title: "Each extra press adds") {
                SettingSteps(id: "\(id)-extra", label: "extra minutes", value: flash.extendMin ?? 5, low: 1, high: 15, step: 1,
                             text: SettingsWords.minutes) { v in change { $0.extendMin = v } }
            }
            RowLine()
            SettingRow(id: "\(id)-longest", title: "Never longer than", detail: "Even with extra presses") {
                SettingSteps(id: "\(id)-longest", label: "longest", value: flash.maxTotalMin ?? 60, low: max(15, lasts), high: 180, step: 15,
                             text: SettingsWords.minutes) { v in change { $0.maxTotalMin = v } }
            }
        }
    }
}

/// A temperature, never past what the connected bed can do (nor past the limits given, in °F).
struct TemperatureSteps: View {
    @Environment(AppModel.self) private var model
    let id: String
    let label: String
    let c: Double
    let fahrenheit: Bool
    var lowF: Double?
    var highF: Double?
    let set: (Double) -> Void

    var body: some View {
        let bed = model.snapshot?.bedLimits ?? 10...45
        let bedLow = (Fmt.cToF(bed.lowerBound) - 1e-6).rounded(.up), bedHigh = (Fmt.cToF(bed.upperBound) + 1e-6).rounded(.down)
        let low = max(lowF ?? bedLow, bedLow), high = min(highF ?? bedHigh, bedHigh)
        if fahrenheit {
            SettingSteps(id: id, label: label, value: SettingsDegrees.whole(Fmt.cToF(c)), low: low, high: high, step: 1,
                         text: { "\(Fmt.fixed($0))°" }) { set(Fmt.fToC($0)) }
        } else {
            SettingSteps(id: id, label: label, value: c, low: (Fmt.fToC(low) * 2).rounded(.up) / 2,
                         high: (Fmt.fToC(high) * 2).rounded(.down) / 2, step: 0.5, halves: true,
                         text: { Fmt.temp($0, fahrenheit: false) }) { set($0) }
        }
    }
}

/// How much warmer or cooler: 1 to 15 whole °F, or half °C.
private struct DifferenceSteps: View {
    let id: String
    let label: String
    let c: Double
    let fahrenheit: Bool
    let set: (Double) -> Void

    var body: some View {
        if fahrenheit {
            SettingSteps(id: id, label: label, value: SettingsDegrees.whole(c * 9 / 5), low: 1, high: 15, step: 1,
                         text: { "\(Fmt.fixed($0))°" }) { set($0 * 5 / 9) }
        } else {
            SettingSteps(id: id, label: label, value: c, low: 0.5, high: 8, step: 0.5, halves: true,
                         text: { SettingsDegrees.difference($0, fahrenheit: false) }) { set($0) }
        }
    }
}
