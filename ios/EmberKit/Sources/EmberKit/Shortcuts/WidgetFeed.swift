import Foundation

/// What a widget draws: this person's side, or one line in its place when the bed cannot be shown.
public struct WidgetBoard: Codable, Equatable, Sendable {
    public var status: BedStatus?
    /// In place of the bed: "Open the app to sign in", "Can't reach your server".
    public var trouble: SharedAccess.Trouble?
    /// When the running flash ends, by this phone's clock (from the time that was left when the server answered).
    public var flashEnds: Date?
    /// When it is worth asking again.
    public var refresh: Date

    public init(status: BedStatus?, trouble: SharedAccess.Trouble?, flashEnds: Date?, refresh: Date) {
        self.status = status
        self.trouble = trouble
        self.flashEnds = flashEnds
        self.refresh = refresh
    }

    /// For the widget gallery and a locked phone: nobody's name, temperature or times.
    public static func placeholder(now: Date = Date()) -> WidgetBoard {
        WidgetBoard(status: .placeholder, trouble: nil, flashEnds: nil, refresh: now.addingTimeInterval(1800))
    }
}

/// Fetches what a widget shows, with the device key and nothing else. A short gap in the connection keeps the last
/// good reading (marked "not updated") twice; after that the widget says it cannot reach the server, as the Android
/// widget does.
public struct WidgetFeed: Sendable {
    private let access: SharedAccess?
    private let transport: HTTPTransport
    /// The widget extension's own small store, for the last good reading: no sign-in or key is ever put in it.
    private let cache: KeyValueStore

    public init(access: SharedAccess?, cache: KeyValueStore, transport: HTTPTransport = URLSessionTransport()) {
        self.access = access
        self.cache = cache
        self.transport = transport
    }

    private struct Kept: Codable {
        var whose: String
        var status: BedStatus
    }

    public func load(now: Date = Date()) async -> WidgetBoard {
        if let trouble = SharedAccess.trouble(access) {
            forget()
            return WidgetBoard(status: nil, trouble: trouble, flashEnds: nil, refresh: now.addingTimeInterval(1800))
        }
        guard let access else { return WidgetBoard(status: nil, trouble: .connect, flashEnds: nil, refresh: now.addingTimeInterval(1800)) }
        let whose = "\(access.server)|\(access.side ?? "")"
        let api = APIClient(session: access.session(), transport: transport)
        do {
            let snap = try await api.get("/api/snapshot", as: Snapshot.self, limit: 8)
            guard let me = snap.person(access.side) ?? (snap.people.count == 1 ? snap.people.first : nil) else {
                forget()
                return WidgetBoard(status: nil, trouble: .chooseSide, flashEnds: nil, refresh: now.addingTimeInterval(1800))
            }
            let status = BedStatus(snapshot: snap, person: me)
            if let data = try? JSONEncoder().encode(Kept(whose: whose, status: status)) {
                cache.set(String(data: data, encoding: .utf8), for: "widget-last")
            }
            cache.set(nil, for: "widget-misses")
            return WidgetFeed.board(status, now: now)
        } catch {
            if (error as? APIError)?.status == 401 {                            // the key is gone: signed out, or revoked
                forget()
                return WidgetBoard(status: nil, trouble: .signIn, flashEnds: nil, refresh: now.addingTimeInterval(1800))
            }
            let misses = (Int(cache.string("widget-misses") ?? "") ?? 0) + 1
            cache.set(String(misses), for: "widget-misses")
            if misses < 3, let text = cache.string("widget-last"),
               let kept = try? JSONDecoder().decode(Kept.self, from: Data(text.utf8)), kept.whose == whose {
                var old = kept.status.notUpdated()
                old.flash = nil                                                  // how long it has left is no longer known
                return WidgetBoard(status: old, trouble: nil, flashEnds: nil, refresh: now.addingTimeInterval(300))
            }
            return WidgetBoard(status: nil, trouble: .offline, flashEnds: nil, refresh: now.addingTimeInterval(900))
        }
    }

    private func forget() {
        cache.set(nil, for: "widget-last")
        cache.set(nil, for: "widget-misses")
    }

    /// A fresh reading as a widget shows it, and when to ask again: just after the side next changes by itself (a
    /// flash ends, the next phase starts), else every 15 minutes while it is on and every 30 while it is off.
    public static func board(_ status: BedStatus, now: Date = Date()) -> WidgetBoard {
        var wait: Double = status.on ? 900 : 1800
        if let soon = status.changesIn, soon < wait { wait = soon }
        if status.flash != nil { wait = min(wait, 300) }                         // an extension made elsewhere shows within 5 minutes
        return WidgetBoard(status: status, trouble: nil, flashEnds: status.flash.map { now.addingTimeInterval($0.left) },
                           refresh: now.addingTimeInterval(max(30, wait)))
    }
}

/// The card on the Lock Screen while a flash runs: what it shows, and what a new reading of the bed means for it.
public struct FlashLive: Codable, Hashable, Sendable {
    public var hot: Bool
    /// When the flash ends, by this phone's clock.
    public var ends: Date
    /// "+5 min"
    public var more: String
    /// "Then back to Fall asleep"
    public var then: String
    /// "55°"
    public var temp: String

    public init(hot: Bool, ends: Date, more: String, then: String, temp: String) {
        self.hot = hot
        self.ends = ends
        self.more = more
        self.then = then
        self.temp = temp
    }

    public var title: String { hot ? "Hot flash" : "Cold flash" }
    public var symbol: String { hot ? "snowflake" : "sun.max" }

    public enum Step: Equatable, Sendable {
        case nothing
        case start(FlashLive)
        case update(FlashLive)
        case end
    }

    /// What to do with the card, given the one on show (if any) and this person's side as the server now reports
    /// it. A card is only drawn again when something on it changed: the same flash read a second time, a second or
    /// two apart, changes nothing.
    public static func step(showing: FlashLive?, status: BedStatus?, now: Date = Date()) -> Step {
        guard let status, !status.stale, let flash = status.flash else { return showing == nil ? .nothing : .end }
        let card = FlashLive(hot: flash.hot, ends: now.addingTimeInterval(flash.left), more: flash.more, then: flash.then, temp: status.temp)
        guard let showing else { return .start(card) }
        var same = showing
        same.ends = card.ends
        if same == card && abs(showing.ends.timeIntervalSince(card.ends)) < 3 { return .nothing }
        return .update(card)
    }
}
