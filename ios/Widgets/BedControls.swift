import SwiftUI
import WidgetKit
import AppIntents
import EmberKit

// Control Center, the Lock Screen's two corner buttons and the Action button (iOS 18 and later): a hot flash, a cold
// flash, and a switch for your side. Each one sends the same request as the same button in the app.

@available(iOS 18.0, *)
struct HotFlashControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.embertide.control.hot") {
            ControlWidgetButton(action: BedButtonIntent(.hot, from: "tile")) {
                Label("Hot flash", systemImage: "snowflake")
            }
        }
        .displayName("Hot flash")
        .description("Cools your side fast for a few minutes, then eases back.")
    }
}

@available(iOS 18.0, *)
struct ColdFlashControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.embertide.control.cold") {
            ControlWidgetButton(action: BedButtonIntent(.cold, from: "tile")) {
                Label("Cold flash", systemImage: "sun.max")
            }
        }
        .displayName("Cold flash")
        .description("Warms your side fast for a few minutes, then eases back.")
    }
}

/// On or off, read from the server each time Control Center shows it. Turning it off means Off tonight; turning it on
/// puts tonight's plan back, or turns the side on for an hour when nothing is planned right now.
@available(iOS 18.0, *)
struct SidePowerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.embertide.control.power", provider: Reading()) { isOn in
            ControlWidgetToggle("My side of the bed", isOn: isOn, action: SetSidePowerIntent(), valueLabel: { on in
                Label(on ? "On" : "Off", systemImage: on ? "bed.double.fill" : "bed.double")
            })
        }
        .displayName("My side of the bed")
        .description("Turns your side back on, or off for tonight.")
    }

    struct Reading: ControlValueProvider {
        var previewValue: Bool { false }

        func currentValue() async throws -> Bool {
            let board = await WidgetFeed(access: Outside.access(), cache: Outside.cache).load()
            guard let status = board.status, !status.stale else { throw BedIntentError(board.trouble?.note ?? "Can't reach your server") }
            return status.on
        }
    }
}
