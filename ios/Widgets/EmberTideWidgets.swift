import SwiftUI
import WidgetKit

// The widget extension: the widget for the Home Screen and the Lock Screen, the card while a flash runs, and (from
// iOS 18) the Control Center buttons. Everything it shows and does is decided in EmberKit (Shortcuts/), drawn by
// Widgets/Views, and reaches the bed only with the key for this person's own side (Intents/Outside.swift).

@main
enum EmberTideWidgetsMain {
    @MainActor static func main() {
        if #available(iOS 18.0, *) { WidgetsWithControls.main() } else { WidgetsBeforeControls.main() }
    }
}

struct WidgetsBeforeControls: WidgetBundle {
    var body: some Widget {
        BedWidget()
        FlashLiveActivity()
    }
}

@available(iOS 18.0, *)
struct WidgetsWithControls: WidgetBundle {
    var body: some Widget {
        BedWidget()
        FlashLiveActivity()
        HotFlashControl()
        ColdFlashControl()
        SidePowerControl()
    }
}
