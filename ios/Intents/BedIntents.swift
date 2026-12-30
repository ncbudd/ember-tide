import AppIntents
import EmberKit
import Foundation

// MARK: - Flash intents

/// Starts a hot flash (cooling relief) via `BedCommand.make(.hot, ...)`.
public struct HotFlashIntent: AppIntent {
    public static var title: LocalizedStringResource = "Hot Flash"
    public static var description = IntentDescription("Cool your side of the bed right away, then ease back to your rhythm.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Side", default: .mySide)
    public var side: BedSide

    public init() {}
    public init(side: BedSide = .mySide) { self.side = side }

    public static var parameterSummary: some ParameterSummary {
        Summary("Start a hot flash on \(\.$side)")
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = try await BedIntentExecutor.perform(.hot, side: side, source: "voice")
        return .result(dialog: "\(outcome.spoken)")
    }
}

/// Starts a cold flash (warming relief) via `BedCommand.make(.cold, ...)`.
public struct ColdFlashIntent: AppIntent {
    public static var title: LocalizedStringResource = "Cold Flash"
    public static var description = IntentDescription("Warm your side of the bed right away, then ease back to your rhythm.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Side", default: .mySide)
    public var side: BedSide

    public init() {}
    public init(side: BedSide = .mySide) { self.side = side }

    public static var parameterSummary: some ParameterSummary {
        Summary("Start a cold flash on \(\.$side)")
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = try await BedIntentExecutor.perform(.cold, side: side, source: "voice")
        return .result(dialog: "\(outcome.spoken)")
    }
}

/// Stops a running flash early so the side eases back to the rhythm.
public struct StopFlashIntent: AppIntent {
    public static var title: LocalizedStringResource = "Stop the Flash"
    public static var description = IntentDescription("Stop a running hot or cold flash and ease back to your rhythm.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Side", default: .mySide)
    public var side: BedSide

    public init() {}
    public init(side: BedSide = .mySide) { self.side = side }

    public static var parameterSummary: some ParameterSummary {
        Summary("Stop the flash on \(\.$side)")
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = try await BedIntentExecutor.perform(.stop, side: side, source: "voice")
        return .result(dialog: "\(outcome.spoken)")
    }
}

/// Extends a running flash by the person's configured `extend_min` (e.g. 5 more minutes).
public struct ExtendFlashIntent: AppIntent {
    public static var title: LocalizedStringResource = "Extend the Flash"
    public static var description = IntentDescription("Keep a running hot or cold flash going a few minutes longer.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Side", default: .mySide)
    public var side: BedSide

    public init() {}
    public init(side: BedSide = .mySide) { self.side = side }

    public static var parameterSummary: some ParameterSummary {
        Summary("Extend the flash on \(\.$side)")
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = try await BedIntentExecutor.perform(.extend, side: side, source: "voice")
        return .result(dialog: "\(outcome.spoken)")
    }
}

// MARK: - Temperature intents

/// Nudges the side warmer by one step (1 °F or 0.5 °C) until the next phase.
public struct WarmerIntent: AppIntent {
    public static var title: LocalizedStringResource = "Make Bed Warmer"
    public static var description = IntentDescription("Make your side of the bed a little warmer until the next phase.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Side", default: .mySide)
    public var side: BedSide

    public init() {}
    public init(side: BedSide = .mySide) { self.side = side }

    public static var parameterSummary: some ParameterSummary {
        Summary("Make \(\.$side) warmer")
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = try await BedIntentExecutor.perform(.warmer, side: side, source: "voice")
        return .result(dialog: "\(outcome.spoken)")
    }
}

/// Nudges the side cooler by one step (1 °F or 0.5 °C) until the next phase.
public struct CoolerIntent: AppIntent {
    public static var title: LocalizedStringResource = "Make Bed Cooler"
    public static var description = IntentDescription("Make your side of the bed a little cooler until the next phase.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Side", default: .mySide)
    public var side: BedSide

    public init() {}
    public init(side: BedSide = .mySide) { self.side = side }

    public static var parameterSummary: some ParameterSummary {
        Summary("Make \(\.$side) cooler")
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = try await BedIntentExecutor.perform(.cooler, side: side, source: "voice")
        return .result(dialog: "\(outcome.spoken)")
    }
}

// MARK: - Power & pause intents

/// Turns a side off: either off for tonight (`BedAction.off`, default) or off right now without skipping a coming
/// night (`BedAction.offNow`). Idempotent — never turns a side back on.
public struct TurnSideOffIntent: AppIntent {
    public static var title: LocalizedStringResource = "Turn Bed Side Off"
    public static var description = IntentDescription("Turn your side of the bed off for tonight, or end what is running right now.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Side", default: .mySide)
    public var side: BedSide

    @Parameter(title: "Off for the whole night", default: true)
    public var forTonight: Bool

    public init() {}
    public init(side: BedSide = .mySide, forTonight: Bool = true) {
        self.side = side
        self.forTonight = forTonight
    }

    public static var parameterSummary: some ParameterSummary {
        Summary("Turn \(\.$side) off") {
            \.$forTonight
        }
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let action: BedAction = forTonight ? .off : .offNow
        let outcome = try await BedIntentExecutor.perform(action, side: side, source: "voice")
        return .result(dialog: "\(outcome.spoken)")
    }
}

/// Resumes tonight's rhythm (if skipped or paused) or turns an idle side on for an hour (`BedAction.on`).
/// Idempotent — never turns a side off.
public struct TurnSideOnIntent: AppIntent {
    public static var title: LocalizedStringResource = "Turn Bed Side Back On"
    public static var description = IntentDescription("Resume tonight's rhythm, or turn your side on for an hour.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Side", default: .mySide)
    public var side: BedSide

    public init() {}
    public init(side: BedSide = .mySide) { self.side = side }

    public static var parameterSummary: some ParameterSummary {
        Summary("Turn \(\.$side) back on")
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = try await BedIntentExecutor.perform(.on, side: side, source: "voice")
        return .result(dialog: "\(outcome.spoken)")
    }
}

/// Pauses a side for an hour, then returns to the rhythm automatically (`BedAction.pause`).
public struct PauseBedIntent: AppIntent {
    public static var title: LocalizedStringResource = "Pause Bed for an Hour"
    public static var description = IntentDescription("Turn your side off for an hour, then back on by itself.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Side", default: .mySide)
    public var side: BedSide

    public init() {}
    public init(side: BedSide = .mySide) { self.side = side }

    public static var parameterSummary: some ParameterSummary {
        Summary("Pause \(\.$side) for an hour")
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = try await BedIntentExecutor.perform(.pause, side: side, source: "voice")
        return .result(dialog: "\(outcome.spoken)")
    }
}

// MARK: - Status & navigation intents

/// Answers "How is my bed?" with a spoken summary in the person's preferred temperature units.
public struct BedStatusIntent: AppIntent {
    public static var title: LocalizedStringResource = "How Is My Bed"
    public static var description = IntentDescription("Hear what your side of the bed is doing right now and what comes next.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Side", default: .mySide)
    public var side: BedSide

    public init() {}
    public init(side: BedSide = .mySide) { self.side = side }

    public static var parameterSummary: some ParameterSummary {
        Summary("Check how \(\.$side) is doing")
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let outcome = try await BedIntentExecutor.status(side: side)
        return .result(value: outcome.spoken, dialog: "\(outcome.spoken)")
    }
}

/// Opens the dim 3 AM night screen (the only intent that launches the app UI).
public struct OpenNightScreenIntent: AppIntent {
    public static var title: LocalizedStringResource = "Open Night Screen"
    public static var description = IntentDescription("Open the dim night screen with large temperature and flash buttons.")
    public static var openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        SharedSession.shared().setPendingScreen("simple")
        NotificationCenter.default.post(name: .emberOpenNightScreen, object: nil)
        return .result(dialog: "Opening the night screen.")
    }
}

// MARK: - Widget & Live Activity interactive button intent

/// Runs a `QuickAction` from an interactive home-screen widget or Live Activity button in the background,
/// recording `"widget"` or `"notification"` as the source in the night's story.
///
/// Conforming to `LiveActivityIntent` lets buttons inside a Lock Screen / Dynamic Island Live Activity execute
/// without opening the app. Hidden from the Shortcuts gallery so the 11 user-facing intents stay clean.
public struct WidgetBedActionIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "Control Bed from Widget"
    public static var openAppWhenRun: Bool = false
    public static var isDiscoverable: Bool = false

    @Parameter(title: "Action")
    public var action: IntentQuickAction

    @Parameter(title: "Source", default: .widget)
    public var source: IntentSource

    public init() {}

    public init(action: QuickAction, source: IntentSource = .widget) {
        self.action = IntentQuickAction(quickAction: action)
        self.source = source
    }

    public func perform() async throws -> some IntentResult {
        _ = try await BedIntentExecutor.perform(action.bedAction, side: .mySide, source: source.rawValue)
        return .result()
    }
}

// MARK: - iOS 18 Control Center intents

/// Starts a hot flash from Control Center (`source = "tile"`), matching Android's `FlashTileService`.
public struct ControlHotFlashIntent: AppIntent {
    public static var title: LocalizedStringResource = "Hot Flash Control"
    public static var openAppWhenRun: Bool = false
    public static var isDiscoverable: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        _ = try await BedIntentExecutor.perform(.hot, side: .mySide, source: "tile")
        return .result()
    }
}

/// Starts a cold flash from Control Center (`source = "tile"`).
public struct ControlColdFlashIntent: AppIntent {
    public static var title: LocalizedStringResource = "Cold Flash Control"
    public static var openAppWhenRun: Bool = false
    public static var isDiscoverable: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        _ = try await BedIntentExecutor.perform(.cold, side: .mySide, source: "tile")
        return .result()
    }
}

#if compiler(>=6.0)
/// Sets the user's side on or off from an iOS 18 Control Center toggle (`source = "tile"`).
/// Maps `true` to `BedAction.on` and `false` to `BedAction.offNow` so repeated taps never toggle blindly.
@available(iOS 18.0, *)
public struct SetBedPowerControlIntent: SetValueIntent {
    public static var title: LocalizedStringResource = "Set Bed Side Power"
    public static var openAppWhenRun: Bool = false
    public static var isDiscoverable: Bool = false

    @Parameter(title: "On")
    public var value: Bool

    public init() {}
    public init(value: Bool) { self.value = value }

    public func perform() async throws -> some IntentResult {
        let action: BedAction = value ? .on : .offNow
        _ = try await BedIntentExecutor.perform(action, side: .mySide, source: "tile")
        return .result()
    }
}
#endif
