import Foundation

/// How a message shows as a notification. Decided here, away from iOS's own types, so that every case is tested.
public struct PushLook: Equatable, Sendable {
    public enum Level: Equatable, Sendable {
        /// In the list, without lighting the screen.
        case passive
        case active
        /// Also through a Focus, where the person lets this app's Time Sensitive notifications through.
        case timeSensitive
    }

    public var title: String
    public var body: String
    /// Which notifications stand together in a stack: the four groups of Settings, Notifications.
    public var thread: String
    public var level: Level
    public var sound: Bool
    /// 0 to 1: which one a summary shows first.
    public var relevance: Double
    public var buttons: PushButtons?

    /// `person`: whose notifications this phone is registered for. nil for a message that is not theirs: whoever holds
    /// this phone now must not read it.
    public static func of(_ m: PushMessage, for person: String, now: Date) -> PushLook? {
        guard m.person == nil || m.person == person else { return nil }
        // late, and its night is already over: its words can stand, but nothing rings and there is nothing to press
        let over = m.isOver(at: now)
        let calm = m.quiet || over
        return PushLook(title: m.title.isEmpty ? "Ember & Tide" : m.title, body: m.body, thread: thread(m.kind),
                        level: calm ? .passive : m.priority >= 4 ? .timeSensitive : .active, sound: !calm,
                        relevance: Double(m.priority) / 5, buttons: over ? nil : PushButtons(m.buttons))
    }

    /// The same four groups as the switches in Settings (SettingsNotify.swift).
    public static func thread(_ kind: String) -> String {
        switch kind {
        case "morning", "review", "bed_silent", "target", "digest": return "morning"
        case "away_precool", "empty_side", "left_on", "not_started", "pet_question", "pet_live", "away_check": return "reminders"
        case "maintenance": return "care"
        default: return "trouble"
        }
    }
}

/// Which notifications that are already on the phone have had their time. iOS has no timer for that: whoever is awake
/// (the extension when a push comes, the app when it is opened or woken) looks through them.
public enum PushTray {
    public struct Item: Sendable {
        public let id: String
        public let shown: Date
        /// What the server sent; nil for one that can't be read with this phone's keys.
        public let message: PushMessage?
        /// One of the app's own short answers to a button ("Done: Turn it off").
        public let answer: Bool

        public init(id: String, shown: Date, message: PushMessage?, answer: Bool = false) {
            self.id = id
            self.shown = shown
            self.message = message
            self.answer = answer
        }
    }

    /// How long the app's own answers stay when nobody takes them away sooner.
    static let answerStays: TimeInterval = 60

    /// Those to take away: whose night is over, and those a newer one has taken the place of (one of each kind, like
    /// on Android). `arriving`: the one about to be shown.
    public static func sweep(_ items: [Item], arriving: PushMessage? = nil, now: Date) -> [String] {
        var newest: [String: (sent: Date, id: String?)] = [:]
        if let arriving { newest[arriving.place] = (arriving.sent, nil) }
        for item in items {
            guard let m = item.message else { continue }
            // (one sent later than the message arriving now has overtaken it, and stays)
            if let other = newest[m.place], (other.sent, other.id ?? "~") >= (m.sent, item.id) { continue }
            newest[m.place] = (m.sent, item.id)
        }
        return items.compactMap { item in
            if item.answer { return now.timeIntervalSince(item.shown) > answerStays ? item.id : nil }
            guard let m = item.message else { return nil }
            if m.isOver(at: now) { return item.id }
            return newest[m.place]?.id == item.id ? nil : item.id
        }
    }

    /// Those about something that has been answered in the app meanwhile, by their kinds.
    public static func about(_ kinds: Set<String>, _ items: [Item]) -> [String] {
        items.filter { $0.message.map { kinds.contains($0.kind) } ?? false }.map(\.id)
    }
}
