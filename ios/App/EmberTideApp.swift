import SwiftUI
import EmberKit

@main
struct EmberTideApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @State private var health: HealthSync
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let model = AppModel.live()
        _model = State(initialValue: model)
        _health = State(initialValue: HealthSync(model: model))
        PushDesk.shared.start(model)                 // before iOS hands over the button that started the app
        WatchLink.shared.start()                     // the Apple Watch may have something to say while no screen is up
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .background { HealthFollows() }
                .environment(model)
                .environment(health)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { model.becameActive() } else if phase == .background { model.becameInactive() }
                }
        }
        .backgroundTask(.appRefresh(HealthSync.refresh)) {
            await PushDesk.shared.sweep()
            await health.refreshed()
        }
    }
}
