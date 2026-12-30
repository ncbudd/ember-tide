import Foundation

/// Carries out what Siri, a shortcut, a widget or a Control Center button asked of the bed, and gives back the one
/// line to say or show for it.
///
/// It asks the server what the side is doing, lets `BedCommand` decide what that means for the action (the one place
/// that does), sends that request, and words the answer from what the server reports afterwards. Nothing is decided
/// from a reading kept on the phone.
public struct BedRunner: Sendable {
    /// Whose side: this phone's person, the other person, or both.
    public enum Side: String, Sendable, CaseIterable { case mine, other, both }

    public struct Outcome: Sendable, Equatable {
        /// What to say or show.
        public let line: String
        /// It could not be done: no server, signed out, out of reach, or the server said no.
        public let failed: Bool
        /// The bed as the server last reported it here.
        public let snapshot: Snapshot?

        public init(line: String, failed: Bool, snapshot: Snapshot?) {
            self.line = line
            self.failed = failed
            self.snapshot = snapshot
        }
    }

    public static let connectFirst = "Open Ember & Tide and connect to your server first"
    public static let signInFirst = "Open Ember & Tide and sign in first"
    public static let chooseFirst = "Open Ember & Tide and choose whose phone this is first"

    private let api: APIClient?
    private let trouble: String
    private let person: String?
    private let source: String

    /// With the app's own sign-in, inside the app: Siri and Shortcuts. `person` is whose phone this is.
    public init(session: Session, person: String?, source: String = "voice", transport: HTTPTransport = URLSessionTransport()) {
        self.person = person
        self.source = source
        trouble = BedRunner.connectFirst
        api = session.server.isEmpty ? nil : APIClient(session: session, transport: transport)
    }

    /// With what the widgets may know: their own side only, with the device key.
    public init(access: SharedAccess?, source: String = "widget", transport: HTTPTransport = URLSessionTransport()) {
        self.source = source
        person = access?.side
        let inTheWay = SharedAccess.trouble(access)
        if let access, inTheWay == nil {
            trouble = BedRunner.connectFirst
            api = APIClient(session: access.session(), transport: transport)
        } else {
            api = nil
            if inTheWay == .signIn {
                trouble = BedRunner.signInFirst
            } else if let inTheWay, inTheWay != .connect {
                trouble = inTheWay.note                                          // why there is no key, in the server's words
            } else {
                trouble = BedRunner.connectFirst
            }
        }
    }

    // MARK: Doing

    public func run(_ action: BedAction, side: Side = .mine) async -> Outcome {
        guard let api else { return Outcome(line: trouble, failed: true, snapshot: nil) }
        let snap: Snapshot
        do { snap = try await api.get("/api/snapshot", as: Snapshot.self) } catch {
            return Outcome(line: BedRunner.words(for: error), failed: true, snapshot: nil)
        }
        let me = mine(in: snap)
        let people: [PersonView]
        switch targets(side, me: me, in: snap) {
        case .failure(let no): return Outcome(line: no.line, failed: true, snapshot: snap)
        case .success(let list): people = list
        }

        var latest = snap
        var lines: [String] = []
        var failed = false
        for p in people {
            let own = p.id == me?.id
            var line: String
            if !own, let no = BedRunner.notShared(action, p) {
                line = no
                failed = true
            } else if let command = BedCommand.make(action, for: p, now: snap.now, source: source, limits: snap.bedLimits) {
                line = command.say
                if let path = command.path {
                    do {
                        latest = try await api.post(path, command.body, as: Snapshot.self)
                        line = command.said(after: latest.person(p.id))
                    } catch {
                        line = BedRunner.words(for: error)
                        failed = true
                        if (error as? APIError)?.status == nil {                 // out of reach: the next one would not get there either
                            lines.append(BedRunner.label(line, p, own: own, several: people.count > 1))
                            break
                        }
                    }
                }
            } else {
                line = BedRunner.nothingToDo(action, p)
            }
            lines.append(BedRunner.label(line, p, own: own, several: people.count > 1))
        }
        return Outcome(line: BedRunner.joined(lines), failed: failed, snapshot: latest)
    }

    /// "How is my bed?"
    public func status(side: Side = .mine) async -> Outcome {
        guard let api else { return Outcome(line: trouble, failed: true, snapshot: nil) }
        let snap: Snapshot
        do { snap = try await api.get("/api/snapshot", as: Snapshot.self) } catch {
            return Outcome(line: BedRunner.words(for: error), failed: true, snapshot: nil)
        }
        let me = mine(in: snap)
        switch targets(side, me: me, in: snap) {
        case .failure(let no):
            return Outcome(line: no.line, failed: true, snapshot: snap)
        case .success(let people):
            // a leak turns the whole bed off: said once
            let said = (snap.leakHold == nil ? people : Array(people.prefix(1))).map {
                BedStatus(snapshot: snap, person: $0, viewer: me).spoken(mine: $0.id == me?.id)
            }
            return Outcome(line: said.joined(separator: " "), failed: false, snapshot: snap)
        }
    }

    // MARK: Who

    private struct No: Error { let line: String }

    /// This phone's person: the one chosen in the app (or tied to the account), or the only one there is.
    private func mine(in snap: Snapshot) -> PersonView? {
        snap.person(person) ?? (snap.people.count == 1 ? snap.people.first : nil)
    }

    private func targets(_ side: Side, me: PersonView?, in snap: Snapshot) -> Result<[PersonView], No> {
        guard !snap.people.isEmpty else { return .failure(No(line: "No side of the bed is set up yet")) }
        guard let me else { return .failure(No(line: BedRunner.chooseFirst)) }
        let others = snap.people.filter { $0.id != me.id }
        switch side {
        case .mine: return .success([me])
        case .other: return others.isEmpty ? .failure(No(line: "There is no other side set up")) : .success(Array(others.prefix(1)))
        case .both: return .success([me] + others)
        }
    }

    // MARK: Words

    /// What a partner has not shared may not be done to their side from here either: the Tonight screen does not
    /// offer it, and the server says the same to an account of one's own.
    static func notShared(_ action: BedAction, _ p: PersonView) -> String? {
        guard p.night.guest == nil else { return nil }
        switch action {
        case .hot, .cold, .extend, .stop:
            return p.settings.partnerCanFlash == true ? nil : "They haven't shared flashes on their side."
        default:
            return p.settings.partnerCanAdjust == true ? nil : "They haven't shared control of their side."
        }
    }

    /// The line for an action that does not apply right now (`BedCommand.make` gave nothing to send).
    static func nothingToDo(_ action: BedAction, _ p: PersonView) -> String {
        let guest = p.night.guest != nil
        switch action {
        case .extend, .stop: return "No flash is running"
        case .on:
            if guest { return "Guest side is already on" }
            return p.night.targetC != nil ? "Your side is already on" : (Fmt.stateText["no_rhythm"] ?? "No rhythm set")
        default: return guest ? "Guest side off" : "Nothing to change right now"
        }
    }

    /// Why it did not work: the server's own sentence when it has one, else the app's words for it.
    static func words(for error: Error) -> String {
        guard let e = error as? APIError else { return "Couldn't do that" }
        if e.status == 401 { return BedRunner.signInFirst }
        if e.status != nil, e.message.first?.isUppercase == true { return e.message }
        return "Couldn't do that: \(e.message)"
    }

    /// Whose side a line is about: nothing added for one's own side alone, else the person's name.
    static func label(_ line: String, _ p: PersonView, own: Bool, several: Bool) -> String {
        if line.hasPrefix("Your side") { return own ? line : "\(p.name)'s side" + line.dropFirst("Your side".count) }
        if own && !several { return line }
        return "\(p.name): \(line)"
    }

    static func joined(_ lines: [String]) -> String {
        lines.enumerated().map { i, line in
            i < lines.count - 1 && !line.hasSuffix(".") ? line + "." : line
        }.joined(separator: " ")
    }
}
