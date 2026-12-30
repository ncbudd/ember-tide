import Foundation

/// The set of bed actions offered outside the app (Siri, Shortcuts, widgets, Control Center, Live Activities),
/// each with plain wording and an SF Symbol name, mapped 1-to-1 onto `BedAction`.
///
/// Just like `BedAction`, there is no toggle here: every action means exactly what it says, however often it runs.
public enum QuickAction: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case hotFlash = "hot_flash"
    case coldFlash = "cold_flash"
    case extendFlash = "extend_flash"
    case stopFlash = "stop_flash"
    case warmer
    case cooler
    case offTonight = "off_tonight"
    case turnOff = "turn_off"
    case turnOn = "turn_on"
    case pause

    public var id: String { rawValue }

    /// The underlying `BedAction` passed to `BedCommand.make`.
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

    public init(bedAction: BedAction) {
        switch bedAction {
        case .hot: self = .hotFlash
        case .cold: self = .coldFlash
        case .extend: self = .extendFlash
        case .stop: self = .stopFlash
        case .warmer: self = .warmer
        case .cooler: self = .cooler
        case .off: self = .offTonight
        case .offNow: self = .turnOff
        case .on: self = .turnOn
        case .pause: self = .pause
        }
    }

    /// Plain title shown in Shortcuts, menus, and buttons.
    public var title: String {
        switch self {
        case .hotFlash: return "Hot flash"
        case .coldFlash: return "Cold flash"
        case .extendFlash: return "More time"
        case .stopFlash: return "Stop the flash"
        case .warmer: return "Warmer"
        case .cooler: return "Cooler"
        case .offTonight: return "Off tonight"
        case .turnOff: return "Turn off"
        case .turnOn: return "Turn back on"
        case .pause: return "Pause for an hour"
        }
    }

    /// Compact label for tight widget and lock-screen buttons.
    public var shortTitle: String {
        switch self {
        case .hotFlash: return "Hot"
        case .coldFlash: return "Cold"
        case .extendFlash: return "More"
        case .stopFlash: return "Stop"
        case .warmer: return "Warmer"
        case .cooler: return "Cooler"
        case .offTonight: return "Off"
        case .turnOff: return "Off"
        case .turnOn: return "On"
        case .pause: return "Pause"
        }
    }

    /// Quiet one-line explanation matching Tonight and the Android shortcuts.
    public var subtitle: String {
        switch self {
        case .hotFlash: return "Cool down fast"
        case .coldFlash: return "Warm up fast"
        case .extendFlash: return "A few more minutes"
        case .stopFlash: return "Ease back to your rhythm"
        case .warmer: return "A little warmer"
        case .cooler: return "A little cooler"
        case .offTonight: return "Stay off until tomorrow evening"
        case .turnOff: return "End what is on right now"
        case .turnOn: return "Resume tonight or turn on for an hour"
        case .pause: return "Off for an hour, then back on"
        }
    }

    /// SF Symbol representing this action across Siri, Shortcuts, widgets, Control Center, and Live Activities.
    public var symbolName: String {
        switch self {
        case .hotFlash: return "snowflake"
        case .coldFlash: return "sun.max"
        case .extendFlash: return "plus.circle"
        case .stopFlash: return "stop.circle"
        case .warmer: return "plus"
        case .cooler: return "minus"
        case .offTonight: return "moon.zzz"
        case .turnOff: return "power"
        case .turnOn: return "power"
        case .pause: return "pause.circle"
        }
    }

    /// Whether this action works on a side currently lent to a guest.
    public var supportsGuestSide: Bool {
        switch self {
        case .warmer, .cooler, .offTonight, .turnOff, .turnOn: return true
        case .hotFlash, .coldFlash, .extendFlash, .stopFlash, .pause: return false
        }
    }

    /// Actions offered on the medium home-screen widget when no flash is running.
    public static let widgetBarActions: [QuickAction] = [
        .cooler, .warmer, .hotFlash, .coldFlash, .offTonight,
    ]
}
