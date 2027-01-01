import Foundation

/// What a button on a notification does. The same buttons, and the same requests, as on Android (EmberPush.act).
public enum PushDeed: Equatable, Sendable {
    /// Opens a page in the app; nothing is sent.
    case open(String)
    /// Goes straight to the server. `said` names the field of the answer with the words to show for it, if it has any,
    /// and `done` is what to say otherwise (nil: "Done", with the button's own words).
    case send(path: String, body: JSONValue, said: String?, done: String?)

    /// nil when this app does not know the button, or when what it is about is not as it should be: a path is only
    /// ever made from an id that looks like one.
    public init?(_ button: PushMessage.Button, person: String) {
        func matches(_ pattern: String, _ text: String?) -> String? {
            guard let text, text.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil, !text.contains("\n") else { return nil }
            return text
        }
        guard let pid = matches("[A-Za-z0-9_-]{1,40}", person) else { return nil }
        let side = "/api/people/\(pid)"
        switch button.act {
        case "open":
            guard let page = PushPage.clean(button.ref) else { return nil }
            self = .open(page)
        case "pause", "skip", "start_now", "resume":
            var body: [String: JSONValue] = ["action": .string(button.act), "source": "notification"]
            if button.minutes > 0 { body["minutes"] = .number(Double(button.minutes)) }
            self = .send(path: side + "/tonight", body: .object(body), said: nil, done: nil)
        case "manual_off":
            self = .send(path: side + "/adjust/clear?source=notification", body: [:], said: nil, done: nil)
        case "feel_cold", "feel_right", "feel_warm":
            self = .send(path: side + "/feedback", body: ["temp": .string(String(button.act.dropFirst(5)))], said: nil, done: nil)
        case "pet_yes", "pet_me", "pet_unsure":
            guard let question = matches("[A-Za-z0-9]{1,40}", button.ref) else { return nil }
            self = .send(path: side + "/pet-question/\(question)", body: ["answer": .string(String(button.act.dropFirst(4)))], said: nil, done: nil)
        case "away_away", "away_night", "away_home", "away_back", "away_still":
            guard let night = matches("[0-9]{4}-[0-9]{2}-[0-9]{2}", button.ref) else { return nil }
            self = .send(path: side + "/away-check", body: ["night": .string(night), "answer": .string(String(button.act.dropFirst(5)))], said: nil, done: nil)
        case "care_done", "care_later":
            guard let job = matches("[A-Za-z0-9_-]{1,40}", button.ref) else { return nil }
            self = button.act == "care_done"
                ? .send(path: "/api/care/\(job)/done", body: [:], said: "after_done", done: "Marked done.")
                : .send(path: "/api/care/\(job)/snooze", body: [:], said: "after_snooze", done: "I'll remind you next week.")
        case "card_later":
            guard let card = matches("(?:night|review|sugg)-[0-9]{4}-[0-9]{2}-[0-9]{2}", button.ref) else { return nil }
            self = .send(path: side + "/morning/dismiss", body: ["id": .string(card)], said: nil, done: "Okay. It's kept under Sleep, Review")
        default:
            return nil
        }
    }
}

/// A set of buttons, as iOS wants it: a category with a name of its own, known to iOS before the notification shows.
///
/// The name is made from the buttons themselves, so the same buttons always have the same name, and a pet's name in
/// one of them simply makes another set.
public struct PushButtons: Equatable, Hashable, Sendable {
    public struct One: Equatable, Hashable, Sendable {
        /// Its place and what it does ("1.skip"): how the app recognises it when it is pressed.
        public let id: String
        public let label: String
        /// Pressing it brings the app up (it opens a page).
        public let opens: Bool
    }

    public static let prefix = "et.b."
    public let id: String
    public let all: [One]

    /// nil for a message without buttons.
    public init?(_ buttons: [PushMessage.Button]) {
        guard !buttons.isEmpty else { return nil }
        all = buttons.enumerated().map { One(id: "\($0.offset).\($0.element.act)", label: $0.element.label, opens: $0.element.act == "open") }
        id = Self.prefix + PushMessage.short(all.map { "\($0.id)\u{1f}\($0.label)" }.joined(separator: "\u{1e}"))
    }

    /// The button that was pressed, looked up again in the message itself.
    public static func pressed(_ id: String, in message: PushMessage) -> PushMessage.Button? {
        let parts = id.split(separator: ".", maxSplits: 1)
        guard parts.count == 2, let at = Int(parts[0]), message.buttons.indices.contains(at), message.buttons[at].act == parts[1] else { return nil }
        return message.buttons[at]
    }

    /// Every set the server sends with words of its own (the pet questions have the pet's name in them). The app tells
    /// iOS about these when it starts; the extension adds any other set when it comes.
    public static let known: [PushButtons] = usual.compactMap { PushButtons($0) }

    private static let usual: [[PushMessage.Button]] = [
        [.init("Turn it off", "manual_off")],
        [.init("Wait an hour", "pause"), .init("Off tonight", "skip"), .init("Start anyway", "start_now")],
        [.init("Off tonight", "skip")],
        [.init("Start now", "start_now")],
        [.init("It's done", "care_done"), .init("Remind me next week", "care_later")],
        [.init("Away a few days", "away_away"), .init("Just that night", "away_night"), .init("I was home", "away_home")],
        [.init("Yes, I'm back", "away_back"), .init("Still away", "away_still")],
        [.init("See suggestions", "open"), .init("Not now", "card_later")],
        [.init("Read review", "open"), .init("Not now", "card_later")],
        [.init("Too cold", "feel_cold"), .init("Just right", "feel_right"), .init("Too warm", "feel_warm")],
    ]
}
