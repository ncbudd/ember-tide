import SwiftUI
import WidgetKit

/// Entry point for the `EmberTideWidgets` WidgetKit extension: Home Screen & Lock Screen widgets, StandBy,
/// Live Activities (flash countdown and night in progress), and iOS 18 Control Center controls.
@main
struct EmberTideWidgetsBundle: WidgetBundle {
    var body: some Widget {
        BedStatusWidget()
        #if canImport(ActivityKit)
        BedLiveActivityWidget()
        #endif
        #if compiler(>=6.0)
        if #available(iOS 18.0, *) {
            HotFlashControl()
            ColdFlashControl()
            BedPowerControl()
        }
        #endif
    }
}
