import CryptoKit
import Foundation

/// One message from the server, as it reads once it is decrypted (`push()` in core/embertide/notify.py writes it).
public struct PushMessage: Equatable, Sendable {
    /// A button under it. What it does is `act` (and `minutes`, and `ref`: the question, the job or the page it is about).
    public struct Button: Equatable, Sendable {
        public let label: String
        public let act: String
        public let minutes: Int
        public let ref: String?

        public init(_ label: String, _ act: String, minutes: Int = 0, ref: String? = nil) {
            self.label = label
            self.act = act
            self.minutes = minutes
            self.ref = ref
        }
    }

    public var kind: String
    public var title: String
    public var body: String
    /// Whom it is for; nil for something the whole household is told.
    public var person: String?
    /// 1 to 5; 4 and up is urgent (water on the floor, the pet question of this moment).
    public var priority: Int
    /// When the server sent it.
    public var sent: Date
    /// The page a tap opens, as the web app calls it ("/settings#care").
    public var link: String?
    /// When the night it is about is over, on messages with buttons that change that night.
    public var expires: Date?
    /// An update of one that was already shown: it replaces that one without a sound.
    public var quiet: Bool
    /// Only buttons this app knows how to carry out, three at most.
    public var buttons: [Button]

    public init(kind: String, title: String = "", body: String = "", person: String? = nil, priority: Int = 3, sent: Date,
                link: String? = nil, expires: Date? = nil, quiet: Bool = false, buttons: [Button] = []) {
        self.kind = kind
        self.title = title
        self.body = body
        self.person = person
        self.priority = priority
        self.sent = sent
        self.link = link
        self.expires = expires
        self.quiet = quiet
        self.buttons = buttons
    }

    /// nil when it is not a message of this app. Anything in it that reads oddly is left out rather than losing the
    /// message: a newer server may say more than this app knows. `now` stands in for a missing time.
    public init?(_ plain: Data, now: Date = Date()) {
        guard let j = try? JSONValue(data: plain), j["t"].string == "et" else { return nil }
        func time(_ v: JSONValue) -> Date? { v.double.flatMap { $0 > 0 && $0.isFinite ? Date(timeIntervalSince1970: $0) : nil } }
        func words(_ v: JSONValue, _ most: Int) -> String {
            String((v.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(most))
        }
        kind = words(j["kind"], 40)
        title = words(j["title"], 120)
        body = words(j["body"], 600)
        person = j["person"].string.flatMap { $0.isEmpty ? nil : $0 }
        priority = min(5, max(1, j["priority"].double.flatMap { $0.isFinite && abs($0) < 100 ? Int($0) : nil } ?? 3))
        sent = time(j["ts"]) ?? now
        link = j["link"].string
        expires = time(j["expires"])
        quiet = j["quiet"].bool == true
        buttons = Array((j["actions"].array ?? []).prefix(3).compactMap { a -> Button? in
            let minutes = a["minutes"].double.flatMap { $0 > 0 && $0 <= 1440 ? Int($0) : nil } ?? 0
            let button = Button(words(a["label"], 40), a["act"].string ?? "", minutes: minutes, ref: a["ref"].string)
            return button.label.isEmpty || PushDeed(button, person: "p") == nil ? nil : button
        })
    }

    /// The encrypted field "e" of a push, opened with this phone's keys.
    public static func open(_ e: String, with keys: PushKeys, now: Date = Date()) throws -> PushMessage {
        guard e.utf8.count <= 6000, let sealed = Base64URL.data(e) else { throw PushSeal.Problem.malformed }
        guard let message = PushMessage(try PushSeal.open(sealed, with: keys), now: now) else { throw PushSeal.Problem.malformed }
        return message
    }

    /// The same short name for the same delivered message, wherever it is asked.
    public static func name(_ e: String) -> String { Self.short(e) }

    static func short(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: How long it stands

    /// It has a button that changes tonight: no use, and no good, once that night is over.
    var aboutTonight: Bool { buttons.contains { ["pause", "skip", "start_now"].contains($0.act) } }

    /// From then on it is of no use: the end of the night the server names, or 12 hours. nil: it stands until it is read.
    public var ends: Date? { aboutTonight ? expires ?? sent.addingTimeInterval(12 * 3600) : nil }

    public func isOver(at now: Date) -> Bool { ends.map { $0 <= now } ?? false }

    /// A newer one of these takes the place of an older one.
    var place: String { "\(kind)|\(person ?? "")" }
}
