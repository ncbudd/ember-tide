import Foundation
import SwiftUI
import WidgetKit
import EmberKit

// What the watch app and its widget extension both need: where the watch keeps what the phone handed it, the one
// client that asks the server, and the colours. Compiled into both.

enum WatchDesk {
    /// The Keychain group the watch app shares with its own widget extension (Info.plist, filled in from the signing
    /// team when the app is built). nil only in a build that left it out.
    static var group: String? {
        let name = Bundle.main.object(forInfoDictionaryKey: "ETSharedKeychainGroup") as? String
        return (name ?? "").isEmpty ? nil : name
    }

    /// The server's address, the watch key and whose watch this is: one Keychain item in that group, readable after
    /// the first unlock, this watch only. The app writes it when the phone hands something over; the widgets read it.
    static let store: WatchAccessStore = {
        #if DEBUG
        if let bench = WatchBench.store { return bench }
        #endif
        return WatchAccessStore(KeychainStore(service: "app.embertide.watch", accessGroup: group))
    }()

    /// What a Keychain that refused the write could not keep: still used until the app is closed.
    private static let held = Held()

    static func access() -> WatchAccess { held.value ?? store.read() }

    /// Keeps what the phone handed over (`.none`: forgets it).
    static func keep(_ access: WatchAccess) {
        held.value = store.save(access) ? nil : access
    }

    static let api: WatchApi = {
        #if DEBUG
        if let bench = WatchBench.transport { return WatchApi(access: { WatchDesk.access() }, transport: bench) }
        #endif
        return WatchApi(access: { WatchDesk.access() })
    }()

    /// Something changed the bed: the complications and the Smart Stack widget ask again.
    static func redraw() { WidgetCenter.shared.reloadAllTimelines() }

    private final class Held: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: WatchAccess?
        var value: WatchAccess? {
            get { lock.withLock { kept } }
            set { lock.withLock { kept = newValue } }
        }
    }
}

/// The watch's colours: the Wear OS app's, which are the dark palette of the phone and web app. A watch screen is
/// always dark, so there is no light form.
enum WatchInk {
    static let night = Color(argb: 0xFF10_0E12)
    static let card = Color(argb: 0xFF25_2029)
    static let text = Color(argb: 0xFFF2_EADF)
    static let mute = Color(argb: 0xFFA3_9AA4)
    static let problem = Color(argb: 0xFFF2_B8B5)
    static let tide = Color(argb: 0xFF5F_B8B0)
    static let ember = Color(argb: 0xFFEE_8A55)
    // page 1 while in bed: softer text, dark buttons, and a dim red for "Red text on the night screen"
    static let bedText = Color(argb: 0xFFE9_DFCF)
    static let bedRed = Color(argb: 0xFFC0_443C)
    static let bedButton = Color(argb: 0xFF1B_171D)
    static let bedDim = Color(argb: 0xFF85_7D86)

    /// A person's own colour (the server's palette).
    static func person(_ key: String) -> Color { Color(argb: WatchLogic.colorArgb(key)) }
}

extension Color {
    /// 0xAARRGGBB
    init(argb: UInt32) {
        self.init(.sRGB, red: Double((argb >> 16) & 0xff) / 255, green: Double((argb >> 8) & 0xff) / 255,
                  blue: Double(argb & 0xff) / 255, opacity: Double((argb >> 24) & 0xff) / 255)
    }
}
