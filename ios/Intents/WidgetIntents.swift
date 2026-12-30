import AppIntents
import EmberKit

// The buttons on a widget, in Control Center and on the Lock Screen card. Compiled into the app and the widget
// extension (iOS asks for both). They reach the bed with what the widgets may know: the key for this person's own
// side, never the app's sign-in. Each goes through `BedRunner`, so it does exactly what the same action does from
// Siri or in the app, however often it is pressed.

/// What an intent could not do, in the words to say or show.
struct BedIntentError: Error, CustomLocalizedStringResourceConvertible {
    let line: String
    init(_ line: String) { self.line = line }
    var localizedStringResource: LocalizedStringResource { "\(line)" }
}

/// One button: a `BedAction` on this person's own side. A Live Activity intent, so iOS runs it in the app's process
/// (in the background, without opening the app), where the Lock Screen card can be started and kept right.
struct BedButtonIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Bed button"
    static let description = IntentDescription("What a button on an Ember & Tide widget does.")
    static let isDiscoverable = false

    /// A `BedAction`: "hot", "extend", "off_now", …
    @Parameter(title: "Action") var action: String
    /// Where it was pressed, for the night's story: "widget", "tile" (Control Center), "notification" (the card).
    @Parameter(title: "From") var source: String

    init() {}
    init(_ action: BedAction, from source: String) {
        self.action = action.rawValue
        self.source = source
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let asked = BedAction(rawValue: action) else { throw BedIntentError("That button is from another version of the app") }
        let access = Outside.access()
        let out = await BedRunner(access: access, source: source).run(asked)
        if out.snapshot != nil { await Outside.changed(Outside.mine(in: out.snapshot, access)) } else { Outside.redraw() }
        if out.failed { throw BedIntentError(out.line) }
        return .result(value: out.line)
    }
}

/// The switch in Control Center: on means back on (tonight's plan again, or on for an hour), off means Off tonight.
/// It is told which of the two, so pressing it twice never undoes the first press. Run in the app's process like the
/// other buttons, so a card on the Lock Screen is taken away when the side is turned off.
struct SetSidePowerIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Turn my side on or off"
    static let description = IntentDescription("On turns your side back on. Off keeps it off for tonight.")
    static let isDiscoverable = false

    @Parameter(title: "On") var value: Bool

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let access = Outside.access()
        let out = await BedRunner(access: access, source: "tile").run(value ? .on : .off)
        if out.snapshot != nil { await Outside.changed(Outside.mine(in: out.snapshot, access)) } else { Outside.redraw() }
        if out.failed { throw BedIntentError(out.line) }
        return .result(value: out.line)
    }
}
