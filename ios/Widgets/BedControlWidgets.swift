import AppIntents
import EmberKit
import SwiftUI
import WidgetKit

#if compiler(>=6.0)
/// iOS 18 Control Center button: one tap starts a hot flash (Apple's equivalent of Android's `FlashTileService`).
@available(iOS 18.0, *)
struct HotFlashControl: ControlWidget {
    static let kind = "app.embertide.control.hot-flash"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ControlHotFlashIntent()) {
                Label("Hot flash", systemImage: QuickAction.hotFlash.symbolName)
            }
        }
        .displayName("Hot Flash")
        .description("Cool your side of the bed right away.")
    }
}

/// iOS 18 Control Center button: one tap starts a cold flash.
@available(iOS 18.0, *)
struct ColdFlashControl: ControlWidget {
    static let kind = "app.embertide.control.cold-flash"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ControlColdFlashIntent()) {
                Label("Cold flash", systemImage: QuickAction.coldFlash.symbolName)
            }
        }
        .displayName("Cold Flash")
        .description("Warm your side of the bed right away.")
    }
}

/// Supplies the current on/off state of the user's side for `BedPowerControl`.
@available(iOS 18.0, *)
struct BedPowerControlProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        let runner = BedActionRunner(shared: SharedSession.shared())
        switch await runner.fetchWidgetStatus() {
        case .loaded(let status, _):
            return status.isOn
        case .offline(let cached):
            return cached?.isOn ?? false
        case .needsServer, .signedOut, .needsPersonChoice:
            return false
        }
    }
}

/// iOS 18 Control Center toggle: turns the user's side on (`BedAction.on`) or off right now (`BedAction.offNow`).
@available(iOS 18.0, *)
struct BedPowerControl: ControlWidget {
    static let kind = "app.embertide.control.power"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: BedPowerControlProvider()) { isOn in
            ControlWidgetToggle("My Side", isOn: isOn, action: SetBedPowerControlIntent()) { isOn in
                Label(isOn ? "On" : "Off", systemImage: isOn ? "bed.double.fill" : "moon.zzz")
            }
            .tint(WidgetPalette.dark.acc)
        }
        .displayName("Bed Side On/Off")
        .description("Turn your side of the bed on or off from Control Center.")
    }
}
#endif
