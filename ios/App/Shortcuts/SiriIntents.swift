import AppIntents
import EmberKit

// What Siri and the Shortcuts app can ask of the bed. These run inside the app, with the app's own sign-in, so they
// can do for the other side and for both what the app itself may do (a partner's side only as far as it is shared;
// the server has the last word). Every one goes through `BedRunner` and `BedCommand`: the same request and the same
// sentence as the same button in the app, and none of them toggles.

/// Whose side an action is for.
enum SideChoice: String, AppEnum {
    case mine, other, both

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Side of the bed"
    static let caseDisplayRepresentations: [SideChoice: DisplayRepresentation] = [
        .mine: "my side",
        .other: "the other side",
        .both: "both sides",
    ]

    var side: BedRunner.Side { BedRunner.Side(rawValue: rawValue) ?? .mine }
}

/// Runs one action for Siri and gives back the sentence to say.
enum SiriBed {
    /// The app's own session, read fresh each time (the app may have signed out since), and whose phone this is.
    private static func desk() -> (runner: BedRunner, me: String?) {
        let session = Session(plain: DefaultsStore(), secret: KeychainStore())
        // whose phone this is: what the app last knew (an account tied to a person is not written anywhere else)
        let kept = Outside.access()
        let me = (kept?.server == session.server ? kept?.person : nil) ?? session.person
        return (BedRunner(session: session, person: me, source: "voice"), me)
    }

    static func run(_ action: BedAction, _ side: SideChoice) async throws -> String {
        let (runner, me) = desk()
        let out = await runner.run(action, side: side.side)
        await after(out, me)
        if out.failed { throw BedIntentError(out.line) }
        return out.line
    }

    static func status(_ side: SideChoice) async throws -> String {
        let out = await desk().runner.status(side: side.side)
        if out.failed { throw BedIntentError(out.line) }
        return out.line
    }

    /// The widgets and the Lock Screen card follow what was just done.
    private static func after(_ out: BedRunner.Outcome, _ me: String?) async {
        guard let snapshot = out.snapshot else { return }
        let mine = snapshot.person(me) ?? (snapshot.people.count == 1 ? snapshot.people.first : nil)
        await Outside.changed(mine.map { BedStatus(snapshot: snapshot, person: $0) })
    }
}

// MARK: Flashes

struct HotFlashIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Hot flash"
    static let description = IntentDescription("Cools the side fast for a few minutes, then eases back.")

    @Parameter(title: "Side", default: .mine) var side: SideChoice

    static var parameterSummary: some ParameterSummary { Summary("Start a hot flash on \(\.$side)") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = try await SiriBed.run(.hot, side)
        return .result(value: line, dialog: "\(line)")
    }
}

struct ColdFlashIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Cold flash"
    static let description = IntentDescription("Warms the side fast for a few minutes, then eases back.")

    @Parameter(title: "Side", default: .mine) var side: SideChoice

    static var parameterSummary: some ParameterSummary { Summary("Start a cold flash on \(\.$side)") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = try await SiriBed.run(.cold, side)
        return .result(value: line, dialog: "\(line)")
    }
}

struct MoreFlashTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "More time for the flash"
    static let description = IntentDescription("Adds a few minutes to the flash that is running.")

    @Parameter(title: "Side", default: .mine) var side: SideChoice

    static var parameterSummary: some ParameterSummary { Summary("Give the flash on \(\.$side) more time") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = try await SiriBed.run(.extend, side)
        return .result(value: line, dialog: "\(line)")
    }
}

struct StopFlashIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop the flash"
    static let description = IntentDescription("Stops the flash that is running. The side eases back to what it was doing.")

    @Parameter(title: "Side", default: .mine) var side: SideChoice

    static var parameterSummary: some ParameterSummary { Summary("Stop the flash on \(\.$side)") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = try await SiriBed.run(.stop, side)
        return .result(value: line, dialog: "\(line)")
    }
}

// MARK: Temperature

struct WarmerIntent: AppIntent {
    static let title: LocalizedStringResource = "Warmer"
    static let description = IntentDescription("One step warmer until the next phase, like the plus button in the app.")

    @Parameter(title: "Side", default: .mine) var side: SideChoice

    static var parameterSummary: some ParameterSummary { Summary("Make \(\.$side) a little warmer") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = try await SiriBed.run(.warmer, side)
        return .result(value: line, dialog: "\(line)")
    }
}

struct CoolerIntent: AppIntent {
    static let title: LocalizedStringResource = "Cooler"
    static let description = IntentDescription("One step cooler until the next phase, like the minus button in the app.")

    @Parameter(title: "Side", default: .mine) var side: SideChoice

    static var parameterSummary: some ParameterSummary { Summary("Make \(\.$side) a little cooler") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = try await SiriBed.run(.cooler, side)
        return .result(value: line, dialog: "\(line)")
    }
}

// MARK: Off, on, pause

struct OffTonightIntent: AppIntent {
    static let title: LocalizedStringResource = "Off tonight"
    static let description = IntentDescription("The side stays off until tomorrow evening. Run again, it changes nothing.")

    @Parameter(title: "Side", default: .mine) var side: SideChoice

    static var parameterSummary: some ParameterSummary { Summary("Keep \(\.$side) off tonight") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = try await SiriBed.run(.off, side)
        return .result(value: line, dialog: "\(line)")
    }
}

struct TurnOffIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn off"
    static let description = IntentDescription("Ends what is on right now. It never switches the coming night off, so it is safe in a morning routine.")

    @Parameter(title: "Side", default: .mine) var side: SideChoice

    static var parameterSummary: some ParameterSummary { Summary("Turn off \(\.$side)") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = try await SiriBed.run(.offNow, side)
        return .result(value: line, dialog: "\(line)")
    }
}

struct TurnOnIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn back on"
    static let description = IntentDescription("Puts tonight's plan back after Off tonight or a pause. When nothing is planned right now, the side turns on for an hour.")

    @Parameter(title: "Side", default: .mine) var side: SideChoice

    static var parameterSummary: some ParameterSummary { Summary("Turn \(\.$side) back on") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = try await SiriBed.run(.on, side)
        return .result(value: line, dialog: "\(line)")
    }
}

struct PauseIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause for an hour"
    static let description = IntentDescription("The side turns off, then back on by itself after an hour.")

    @Parameter(title: "Side", default: .mine) var side: SideChoice

    static var parameterSummary: some ParameterSummary { Summary("Pause \(\.$side) for an hour") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = try await SiriBed.run(.pause, side)
        return .result(value: line, dialog: "\(line)")
    }
}

// MARK: Asking, and opening the app

struct BedStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "How is my bed"
    static let description = IntentDescription("Says what the side is doing right now: its temperature, the phase, and what comes next.")

    @Parameter(title: "Side", default: .mine) var side: SideChoice

    static var parameterSummary: some ParameterSummary { Summary("Say what \(\.$side) is doing") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = try await SiriBed.status(side)
        return .result(value: line, dialog: "\(line)")
    }
}

struct OpenTonightIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Tonight"
    static let description = IntentDescription("Opens Ember & Tide on the Tonight screen.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OutsideDesk.shared.openTonight += 1
        return .result()
    }
}

// MARK: The phrases Siri knows without any setting up

/// Ten is the most iOS takes: Turn off and Open Tonight are actions in the Shortcuts app without a phrase of their own.
struct EmberTideShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .teal

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: HotFlashIntent(),
                    phrases: ["Hot flash in \(.applicationName)", "Start a hot flash in \(.applicationName)",
                              "I'm hot in \(.applicationName)", "Hot flash on \(\.$side) in \(.applicationName)"],
                    shortTitle: "Hot flash", systemImageName: "snowflake")
        AppShortcut(intent: ColdFlashIntent(),
                    phrases: ["Cold flash in \(.applicationName)", "Start a cold flash in \(.applicationName)",
                              "I'm cold in \(.applicationName)", "Cold flash on \(\.$side) in \(.applicationName)"],
                    shortTitle: "Cold flash", systemImageName: "sun.max")
        AppShortcut(intent: StopFlashIntent(),
                    phrases: ["Stop the flash in \(.applicationName)", "That's enough in \(.applicationName)"],
                    shortTitle: "Stop the flash", systemImageName: "stop.circle")
        AppShortcut(intent: MoreFlashTimeIntent(),
                    phrases: ["More time in \(.applicationName)", "Five more minutes in \(.applicationName)"],
                    shortTitle: "More time", systemImageName: "plus.circle")
        AppShortcut(intent: WarmerIntent(),
                    phrases: ["Warmer in \(.applicationName)", "Make my bed warmer in \(.applicationName)",
                              "Make \(\.$side) warmer in \(.applicationName)"],
                    shortTitle: "Warmer", systemImageName: "plus")
        AppShortcut(intent: CoolerIntent(),
                    phrases: ["Cooler in \(.applicationName)", "Make my bed cooler in \(.applicationName)",
                              "Make \(\.$side) cooler in \(.applicationName)"],
                    shortTitle: "Cooler", systemImageName: "minus")
        AppShortcut(intent: OffTonightIntent(),
                    phrases: ["Off tonight in \(.applicationName)", "Turn my bed off tonight in \(.applicationName)",
                              "Keep \(\.$side) off tonight in \(.applicationName)"],
                    shortTitle: "Off tonight", systemImageName: "moon.zzz")
        AppShortcut(intent: TurnOnIntent(),
                    phrases: ["Back on in \(.applicationName)", "Turn my bed back on in \(.applicationName)"],
                    shortTitle: "Back on", systemImageName: "power")
        AppShortcut(intent: PauseIntent(),
                    phrases: ["Pause for an hour in \(.applicationName)", "Pause my bed in \(.applicationName)"],
                    shortTitle: "Pause for an hour", systemImageName: "pause.circle")
        AppShortcut(intent: BedStatusIntent(),
                    phrases: ["How is my bed in \(.applicationName)", "What is my bed doing in \(.applicationName)",
                              "How is \(\.$side) in \(.applicationName)"],
                    shortTitle: "How is my bed", systemImageName: "bed.double")
    }
}
