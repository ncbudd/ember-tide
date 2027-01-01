// What to add to the AppDelegate that `npx cap add ios` generates (ios/App/App/AppDelegate.swift): one call, see
// README.md, step 6. (Notifications are built: ios/App/Notifications and ios/Notifications.)

import UIKit

enum EmberAppSetup {
    /// Call at the top of application(_:didFinishLaunchingWithOptions:).
    static func launch() {
        WatchHandoff.shared.activate()
        if HealthSync.shared.connected { HealthSync.shared.enableBackground() }
    }
}
