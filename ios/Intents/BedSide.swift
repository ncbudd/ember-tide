import AppIntents
import EmberKit
import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Which side of the bed a Siri command or Shortcut acts on. Defaults to the person's own side.
public enum BedSide: String, AppEnum, Sendable {
    case mySide
    case otherSide
    case both

    public static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Bed Side")
    }

    public static var caseDisplayRepresentations: [BedSide: DisplayRepresentation] {
        [
            .mySide: DisplayRepresentation(title: "My side"),
            .otherSide: DisplayRepresentation(title: "The other side"),
            .both: DisplayRepresentation(title: "Both sides"),
        ]
    }

    public var choice: BedSideChoice {
        switch self {
        case .mySide: return .mine
        case .otherSide: return .other
        case .both: return .both
        }
    }
}

/// AppEnum wrapper around `QuickAction` so interactive widget and Live Activity buttons pass the exact action
/// across the App Intents XPC boundary without relying on non-`@Parameter` properties.
public enum IntentQuickAction: String, AppEnum, Sendable {
    case hotFlash
    case coldFlash
    case extendFlash
    case stopFlash
    case warmer
    case cooler
    case offTonight
    case turnOff
    case turnOn
    case pause

    public static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Bed Action")
    }

    public static var caseDisplayRepresentations: [IntentQuickAction: DisplayRepresentation] {
        [
            .hotFlash: DisplayRepresentation(title: "Hot flash"),
            .coldFlash: DisplayRepresentation(title: "Cold flash"),
            .extendFlash: DisplayRepresentation(title: "More time"),
            .stopFlash: DisplayRepresentation(title: "Stop the flash"),
            .warmer: DisplayRepresentation(title: "Warmer"),
            .cooler: DisplayRepresentation(title: "Cooler"),
            .offTonight: DisplayRepresentation(title: "Off tonight"),
            .turnOff: DisplayRepresentation(title: "Turn off"),
            .turnOn: DisplayRepresentation(title: "Turn back on"),
            .pause: DisplayRepresentation(title: "Pause for an hour"),
        ]
    }

    public var bedAction: BedAction {
        switch self {
        case .hotFlash: return .hot
        case .coldFlash: return .cold
        case .extendFlash: return .extend
        case .stopFlash: return .stop
        case .warmer: return .warmer
        case .cooler: return .cooler
        case .offTonight: return .off
        case .turnOff: return .offNow
        case .turnOn: return .on
        case .pause: return .pause
        }
    }

    public init(quickAction: QuickAction) {
        switch quickAction {
        case .hotFlash: self = .hotFlash
        case .coldFlash: self = .coldFlash
        case .extendFlash: self = .extendFlash
        case .stopFlash: self = .stopFlash
        case .warmer: self = .warmer
        case .cooler: self = .cooler
        case .offTonight: self = .offTonight
        case .turnOff: self = .turnOff
        case .turnOn: self = .turnOn
        case .pause: self = .pause
        }
    }
}

/// Where an out-of-app command originated, matching the server's `source` field (`Fmt.sourceText`).
public enum IntentSource: String, AppEnum, Sendable {
    case voice
    case widget
    case tile
    case notification

    public static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Source")
    }

    public static var caseDisplayRepresentations: [IntentSource: DisplayRepresentation] {
        [
            .voice: DisplayRepresentation(title: "Voice"),
            .widget: DisplayRepresentation(title: "Widget"),
            .tile: DisplayRepresentation(title: "Control Center"),
            .notification: DisplayRepresentation(title: "Live Activity"),
        ]
    }
}

/// An honest failure spoken directly by Siri and displayed by Shortcuts (never swallowed or masked).
public struct BedIntentError: Error, CustomLocalizedStringResourceConvertible, LocalizedError, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var localizedStringResource: LocalizedStringResource {
        LocalizedStringResource("\(message)")
    }

    public var errorDescription: String? { message }
}

/// Notification posted when `OpenNightScreenIntent` runs inside the active app process.
public extension Notification.Name {
    static let emberOpenNightScreen = Notification.Name("app.embertide.openNightScreen")
}

/// Runs intents against `SharedSession` + `APIClient` (never `AppModel`), then refreshes widgets, Control Center,
/// and any running Live Activity.
public enum BedIntentExecutor {
    public static func perform(
        _ action: BedAction,
        side: BedSide = .mySide,
        source: String = "voice"
    ) async throws -> BedActionOutcome {
        let shared = SharedSession.shared()
        let runner = BedActionRunner(shared: shared)
        do {
            let outcome = try await runner.perform(action, side: side.choice, source: source)
            await syncSurfaces(with: outcome.myStatus)
            return outcome
        } catch let failure as BedActionFailure {
            if case .signedOut = failure {
                reloadWidgetsAndControls()
            }
            throw BedIntentError(failure.message)
        } catch {
            throw BedIntentError("Can't reach your server right now.")
        }
    }

    public static func status(side: BedSide = .mySide) async throws -> BedStatusOutcome {
        let shared = SharedSession.shared()
        let runner = BedActionRunner(shared: shared)
        do {
            let outcome = try await runner.status(side: side.choice)
            if side == .mySide || side == .both {
                await syncSurfaces(with: outcome.primary)
            }
            return outcome
        } catch let failure as BedActionFailure {
            if case .signedOut = failure {
                reloadWidgetsAndControls()
            }
            throw BedIntentError(failure.message)
        } catch {
            throw BedIntentError("Can't reach your server right now.")
        }
    }

    public static func syncSurfaces(with status: BedStatus?) async {
        reloadWidgetsAndControls()
        #if canImport(ActivityKit)
        await BedLiveActivityCoordinator.sync(with: status, allowStart: false)
        #endif
    }

    public static func reloadWidgetsAndControls() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #if compiler(>=6.0)
        if #available(iOS 18.0, *) {
            ControlCenter.shared.reloadAllControls()
        }
        #endif
        #endif
    }
}
