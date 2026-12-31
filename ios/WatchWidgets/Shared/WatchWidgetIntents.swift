import AppIntents
import Foundation
import EmberKit

// The buttons of the Smart Stack widget. Compiled into the watch app and its widget extension. Each does what the
// same button of the Wear OS tile does (`WatchActions.press` in EmberKit), with the watch key and nothing else.

/// One button: Hot flash, the power button, or (while a flash runs) more time and stop.
struct WatchPressIntent: AppIntent {
    static let title: LocalizedStringResource = "Bed button"
    static let description = IntentDescription("What a button on the Ember & Tide widget does.")
    static let isDiscoverable = false

    /// A `WatchPress`: "hot", "extend", "stop", "power".
    @Parameter(title: "Button") var button: String

    private static let line = WatchPressLine()

    init() {}
    init(_ press: WatchPress) { self.button = press.rawValue }

    func perform() async throws -> some IntentResult {
        guard let press = WatchPress(rawValue: button) else { return .result() }
        await WatchPressIntent.line.alone { () async -> Void in
            if let out = await WatchActions.press(press, api: WatchDesk.api, access: WatchDesk.access()) { WatchNote.say(out.note) }
        }
        // the complications follow; the widget itself is drawn again after every press
        WatchDesk.redraw()
        return .result()
    }
}

/// The few words after a press ("Hot flash started", "Couldn't reach it"), kept for the drawing that follows it.
enum WatchNote {
    static let said = Notification.Name("app.embertide.watch.note")
    private static let text = "et.watch.note"
    private static let at = "et.watch.note.at"

    static func say(_ note: String) {
        UserDefaults.standard.set(note, forKey: text)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: at)
        NotificationCenter.default.post(name: said, object: nil)
    }

    /// The words of a press in the last few seconds; nil when there was none.
    static func current(now: Date = Date()) -> String? {
        let age = now.timeIntervalSince1970 - UserDefaults.standard.double(forKey: at)
        guard age >= 0, age < 20 else { return nil }
        return UserDefaults.standard.string(forKey: text)
    }
}
