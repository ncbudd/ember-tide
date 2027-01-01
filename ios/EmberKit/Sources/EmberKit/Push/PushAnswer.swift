import Foundation

/// A button that was pressed: sends it to the server once, and words the answer.
public struct PushAnswer: Sendable {
    /// What to tell the person afterwards.
    public struct Said: Equatable, Sendable {
        public let title: String
        public let body: String
        /// It did not happen: this must be heard, and stays until it is seen.
        public let failed: Bool

        public init(_ title: String, _ body: String = "", failed: Bool = false) {
            self.title = title
            self.body = body
            self.failed = failed
        }
    }

    public enum Outcome: Sendable {
        /// Nothing was sent, the app opens this page.
        case open(String)
        /// It went to the server (or didn't get there). `snapshot`: the bed afterwards, when the server told.
        case told(Said, snapshot: Snapshot?)
        /// This very button press was already dealt with.
        case nothing
    }

    private let api: APIClient
    private let done: PushDone

    public init(api: APIClient, done: PushDone) {
        self.api = api
        self.done = done
    }

    /// `name`: of the delivered message (`PushMessage.name`); `pressed`: the button's id.
    public func press(_ pressed: String, in message: PushMessage, name: String, person: String, now: Date = Date()) async -> Outcome {
        guard message.person == nil || message.person == person, let button = PushButtons.pressed(pressed, in: message),
              let deed = PushDeed(button, person: person) else {
            return .told(Said("That button didn't work", "Open the app to do it there.", failed: true), snapshot: nil)
        }
        guard case .send(let path, let body, let field, let words) = deed else {
            if case .open(let page) = deed { return .open(page) }
            return .nothing
        }
        // checked when it is pressed, not when it was shown: iOS can't be relied on to have taken it away in time
        if message.isOver(at: now) { return .told(Said("That night is over", "Nothing was changed.", failed: true), snapshot: nil) }
        guard done.claim(name) else { return .nothing }
        do {
            let data = try await api.data("POST", path, body: body)
            let own = field.flatMap { (try? JSONValue(data: data))?[$0].string }.map { String($0.prefix(120)) }.flatMap { $0.isEmpty ? nil : $0 }
            let said = (own ?? words).map { Said($0) } ?? Said("Done: \(button.label)", "Open the app to change it")
            return .told(said, snapshot: try? EmberJSON.decode(Snapshot.self, from: data))
        } catch {
            return .told(Self.failure(error), snapshot: nil)
        }
    }

    /// Out of reach, signed out, or refused: three different things to do about it.
    static func failure(_ error: Error) -> Said {
        guard let e = error as? APIError, let status = e.status else { return Said("Couldn't reach Ember & Tide", "Try again from the app", failed: true) }
        if status == 401 { return Said("You're signed out", "Open the app to sign in, then try again there.", failed: true) }
        // a bare number is not the server's own sentence
        let words = e.message == "\(status)" ? "Try again from the app" : e.message
        return Said("Couldn't do that", words.prefix(1).uppercased() + words.dropFirst(), failed: true)
    }
}

/// Which messages already had a button pressed, so that none is ever sent twice, also when iOS hands the press over
/// again to an app it had to start anew. Written down before the request goes out.
public final class PushDone: @unchecked Sendable {
    static let item = "push-answered"
    private let store: KeyValueStore
    private let lock = NSLock()

    public init(_ store: KeyValueStore) { self.store = store }

    /// True the first time.
    public func claim(_ name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let had = (store.string(Self.item) ?? "").split(separator: " ").map(String.init)
        guard !had.contains(name) else { return false }
        store.set((had.suffix(49) + [name]).joined(separator: " "), for: Self.item)
        return true
    }
}
