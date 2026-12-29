// swift-tools-version:5.9
// The part of the iPhone app that has no screens: what the server says (models), how to ask it (API client, live
// connection), where the sign-in is kept, and the wording rules. The app, its widgets, the notification extension and
// the watch app all use it, and its tests run on a Mac without a simulator (`swift test`).
import PackageDescription

let package = Package(
    name: "EmberKit",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [.library(name: "EmberKit", targets: ["EmberKit"])],
    targets: [
        .target(name: "EmberKit"),
        .testTarget(name: "EmberKitTests", dependencies: ["EmberKit"], resources: [.copy("Fixtures")]),
    ]
)
