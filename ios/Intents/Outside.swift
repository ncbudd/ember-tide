import Foundation
import ActivityKit
import WidgetKit
import EmberKit

// What the app and its widget extension both need to reach the bed from outside the app. Compiled into both.

enum Outside {
    /// The Keychain group the app shares with its own widget extension (Info.plist, filled in from the signing team
    /// when the app is built). nil only in a build that left it out.
    static var group: String? {
        let name = Bundle.main.object(forInfoDictionaryKey: "ETSharedKeychainGroup") as? String
        return (name ?? "").isEmpty ? nil : name
    }

    /// Where the widgets' key for one side is kept: that group, readable after the first unlock, this device only.
    /// The app writes it; the extension only reads it. The app's own sign-in is never put here.
    static var store: SharedAccessStore {
        SharedAccessStore(KeychainStore(service: "app.embertide.widgets", accessGroup: group))
    }

    static func access() -> SharedAccess? { store.read() }

    /// The last good reading, so a short gap does not blank a widget. Plain UserDefaults of whichever process asks:
    /// a name, a temperature and a line of words, never a key.
    static var cache: KeyValueStore { DefaultsStore(prefix: "et.widget.") }

    /// The person a widget is for, in a snapshot read with what the widgets may know.
    static func mine(in snapshot: Snapshot?, _ access: SharedAccess?) -> BedStatus? {
        guard let snapshot, let me = snapshot.person(access?.side) ?? (snapshot.people.count == 1 ? snapshot.people.first : nil) else { return nil }
        return BedStatus(snapshot: snapshot, person: me)
    }

    /// Something changed the bed: draw the widgets and the Control Center buttons again, and bring the Lock Screen
    /// card in line with `status` (this person's side as the server just reported it).
    static func changed(_ status: BedStatus?) async {
        redraw()
        await FlashActivityDesk.shared.sync(status)
    }

    static func redraw() {
        WidgetCenter.shared.reloadAllTimelines()
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
    }
}

/// What the Lock Screen card is about: whose flash. What it shows comes with every update (`FlashLive`).
struct FlashActivityAttributes: ActivityAttributes {
    typealias ContentState = FlashLive
    var name: String
}

/// Starts, updates and ends the Lock Screen card. One at a time: two readings of the bed that arrive together must
/// not put up two cards.
actor FlashActivityDesk {
    static let shared = FlashActivityDesk()

    func sync(_ status: BedStatus?) async {
        var showing = Activity<FlashActivityAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        // a card for somebody else (the phone is now for another person): it goes first
        if let status, showing.contains(where: { $0.attributes.name != status.name }) {
            for old in showing { await old.end(nil, dismissalPolicy: .immediate) }
            showing = []
        }
        switch FlashLive.step(showing: showing.first?.content.state, status: status) {
        case .nothing:
            break
        case .start(let card):
            guard let status, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            _ = try? Activity.request(attributes: FlashActivityAttributes(name: status.name),
                                      content: ActivityContent(state: card, staleDate: card.ends), pushType: nil)
        case .update(let card):
            await showing.first?.update(ActivityContent(state: card, staleDate: card.ends))
        case .end:
            for old in showing { await old.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// For the test bench: what is on the Lock Screen right now.
    func summary() -> String {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return "not allowed on this phone" }
        let showing = Activity<FlashActivityAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        guard let first = showing.first else { return "none" }
        return "\(showing.count) · \(first.attributes.name) · \(first.content.state.title) · \(first.content.state.more)"
    }
}
