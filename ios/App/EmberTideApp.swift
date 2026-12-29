import SwiftUI
import EmberKit

@main
struct EmberTideApp: App {
    @State private var model = AppModel.live()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { model.becameActive() } else if phase == .background { model.becameInactive() }
                }
        }
    }
}
