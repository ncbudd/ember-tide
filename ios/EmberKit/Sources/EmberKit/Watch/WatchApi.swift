import Foundation

/// What the phone hands the watch: where the server is, a watch key (a limited `et_d_` key that can only show the bed
/// and change this person's own side, never the phone's sign-in), and whose watch this is.
public struct WatchAccess: Codable, Equatable, Sendable {
    public var server: String
    public var token: String
    public var person: String

    public init(server: String = "", token: String = "", person: String = "") {
        self.server = server
        self.token = token
        self.person = person
    }

    public static let none = WatchAccess()

    /// All three are there: the watch can ask the server.
    public var ready: Bool { !server.isEmpty && !token.isEmpty && !person.isEmpty }

    /// The server's name without the scheme and port, for the settings page.
    public var host: String { URL(string: server)?.host ?? "" }
}

/// Where the watch keeps `WatchAccess`: one item in a store the watch app and its widget extension both read (the
/// Keychain group they share: readable after the first unlock, this watch only).
public final class WatchAccessStore: @unchecked Sendable {
    public static let item = "watch-access"
    private let store: KeyValueStore

    public init(_ store: KeyValueStore) { self.store = store }

    public func read() -> WatchAccess {
        guard let text = store.string(Self.item), let kept = try? JSONDecoder().decode(WatchAccess.self, from: Data(text.utf8)) else { return .none }
        return kept
    }

    /// Keeps it; empty forgets it. False when it could not be read back: the Keychain refused.
    @discardableResult
    public func save(_ access: WatchAccess) -> Bool {
        if access == .none {
            store.set(nil, for: Self.item)
            return store.string(Self.item) == nil
        }
        guard let data = try? JSONEncoder().encode(access), let text = String(data: data, encoding: .utf8) else { return false }
        store.set(text, for: Self.item)
        return read() == access
    }
}

/// The watch's tiny HTTP client: the requests the Wear OS app's `WearApi` makes, with the same method, path, body and
/// headers, and one snapshot shared for a few seconds between whoever asks in this process.
public actor WatchApi {
    public enum Failure: Error, Equatable, Sendable {
        /// The server answered with this status (401: the watch key was revoked or the phone signed out).
        case http(Int)
        /// No answer, or one that could not be read.
        case unreachable
    }

    /// Long enough to share one fetch between a page and what is drawn next to it.
    public static let snapshotTtlMs: Int64 = 15_000
    /// The Wear OS app gives a request 8 s to connect and 10 s to answer.
    public static let timeout: TimeInterval = 10

    private let access: @Sendable () -> WatchAccess
    private let transport: HTTPTransport
    private let clock: @Sendable () -> Int64

    private var cached: Snapshot?
    private var cachedAt: Int64 = 0
    private var cachedKey = ""

    /// `access` is asked before every request (the phone may have handed over something new); `clock` counts
    /// milliseconds that only go forward.
    public init(access: @escaping @Sendable () -> WatchAccess, transport: HTTPTransport = URLSessionTransport(),
                clock: @escaping @Sendable () -> Int64 = { WatchClock.ms() }) {
        self.access = access
        self.transport = transport
        self.clock = clock
    }

    public func invalidateSnapshot() {
        cached = nil
        cachedAt = 0
        cachedKey = ""
    }

    /// One request. Any change (anything but GET) drops the kept snapshot before the fetch that follows it.
    @discardableResult
    public func call(_ method: String, _ path: String, body: String? = nil) async throws -> Data {
        if method != "GET" { invalidateSnapshot() }
        let a = access()
        guard let url = URL(string: a.server + path) else { throw Failure.unreachable }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = WatchApi.timeout
        r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        r.setValue("Bearer \(a.token)", forHTTPHeaderField: "Authorization")
        r.setValue("1", forHTTPHeaderField: "X-Embertide")
        r.setValue("app", forHTTPHeaderField: "X-Embertide-Client")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(body.utf8)
        }
        let transport = self.transport
        let request = r
        let answer: (Data, HTTPURLResponse)
        do {
            answer = try await withTimeout(WatchApi.timeout) { try await transport.send(request) }
        } catch {
            throw Failure.unreachable
        }
        // a redirect is never followed (the key is never carried to wherever it points): it counts as no answer
        if (300..<400).contains(answer.1.statusCode) { throw Failure.unreachable }
        if answer.1.statusCode >= 400 { throw Failure.http(answer.1.statusCode) }
        return answer.0
    }

    /// GET /api/snapshot, with how old it is in milliseconds (0 when it was just fetched).
    public func snapshotWithAge() async throws -> (snapshot: Snapshot, ageMs: Int64) {
        let a = access()
        let key = "\(a.server)|\(a.person)"
        let now = clock()
        if let cached, cachedKey == key {
            let age = now - cachedAt
            if age >= 0 && age < WatchApi.snapshotTtlMs { return (cached, age) }
        }
        let raw = try await call("GET", "/api/snapshot")
        let snap: Snapshot
        do { snap = try EmberJSON.decode(Snapshot.self, from: raw) } catch { throw Failure.unreachable }
        cached = snap
        cachedAt = clock()
        cachedKey = key
        return (snap, 0)
    }

    public func snapshot() async throws -> Snapshot { try await snapshotWithAge().snapshot }

    /// "/api/people/p1/flash"
    public nonisolated func path(_ rest: String) -> String { "/api/people/\(access().person)/\(rest)" }
}

/// Milliseconds that only go forward, also while the watch sleeps: for "how long ago was that fetched".
public enum WatchClock {
    private static let start = ContinuousClock.now

    public static func ms() -> Int64 {
        let gone = start.duration(to: ContinuousClock.now).components
        return gone.seconds * 1000 + gone.attoseconds / 1_000_000_000_000_000
    }
}

/// What the Smart Stack widget and the complications show: the Wear OS tile's and complication's own words.
/// `flashLeftMs` is time left on a flash (0 if none), measured on the server's clock so a phone, watch and server that
/// disagree about the time still count down correctly.
public struct WatchFace: Codable, Equatable, Sendable {
    public var name: String
    public var temp: String
    public var state: String
    public var short: String
    public var on: Bool
    public var flashKind: String?
    public var flashLeftMs: Int64
    public var ok: Bool
    public var extendMin: Int?

    public init(name: String, temp: String, state: String, short: String, on: Bool, flashKind: String? = nil,
                flashLeftMs: Int64 = 0, ok: Bool = true, extendMin: Int? = nil) {
        self.name = name
        self.temp = temp
        self.state = state
        self.short = short
        self.on = on
        self.flashKind = flashKind
        self.flashLeftMs = flashLeftMs
        self.ok = ok
        self.extendMin = extendMin
    }

    public static let appName = "Ember & Tide"
    public static let signIn = WatchFace(name: appName, temp: "–", state: "Open the app on your phone to sign in", short: "Sign in", on: false, ok: false)
    public static let signInAgain = WatchFace(name: appName, temp: "–", state: "Open the app on your phone to sign in again", short: "Sign in", on: false, ok: false)
    public static let noSide = WatchFace(name: appName, temp: "–", state: "This account has no side", short: "–", on: false, ok: false)
    public static let unreachable = WatchFace(name: appName, temp: "–", state: SharedAccess.Trouble.offline.note, short: "–", on: false, ok: false)
    /// For the widget gallery and a locked watch: nobody's name or temperature.
    public static let preview = WatchFace(name: "Left", temp: "64°", state: "Cooling", short: "Cooling", on: true)

    /// What the complication shows in a small slot: the temperature, or "Hot 12m" during a flash.
    public var main: String { flashLeftMs > 0 ? short : temp }
    /// "64° · Cooling", for a wide slot.
    public var long: String { "\(temp) · \(state)" }
    /// What VoiceOver says for it.
    public var described: String { "\(name): \(temp), \(state)" }

    /// One person's side out of a snapshot that is `ageMs` old.
    public static func of(_ snap: Snapshot, person: String, ageMs: Int64 = 0) -> WatchFace {
        guard let me = snap.people.first(where: { $0.id == person }) else { return .noSide }
        let f = me.settings.units != "C"
        let n = me.night
        let on = n.targetC != nil
        var left: Int64 = 0
        if let flash = n.flash, let end = flash.end, snap.now < end {
            left = max(0, WatchLogic.wholeMs((end - snap.now) * 1000) - ageMs)
        }
        let kind = left > 0 ? (n.flash?.kind ?? "") : nil
        let state: String
        let short: String
        if left > 0 {
            let minutes = Int((Double(left) / 60000.0).rounded(.up))
            let word = kind == "hot" ? "Hot" : "Cold"
            state = "\(word) flash · \(minutes) min"
            short = "\(word) \(minutes)m"
        } else if let t = n.targetC {
            let word: String
            if let m = me.bed?.measuredC {
                word = t < m - 0.4 ? "Cooling" : t > m + 0.4 ? "Warming" : "Holding"
            } else {
                word = "On"
            }
            state = word
            short = word
        } else {
            switch n.state {
            case "skipped": state = Fmt.stateText["skipped"] ?? "Off tonight"; short = "Off"
            case "paused": state = Fmt.stateText["paused"] ?? "Paused"; short = "Paused"
            default: state = "Tap power to turn on"; short = "Off"
            }
        }
        return WatchFace(name: me.name, temp: n.targetC.map { WatchLogic.degrees($0, fahrenheit: f) } ?? "Off", state: state, short: short,
                         on: on, flashKind: kind, flashLeftMs: left, extendMin: kind.flatMap { WatchLogic.extendMin(me.settings, kind: $0) })
    }

    /// Asks the server (or says why it can't).
    public static func load(_ api: WatchApi, access: WatchAccess) async -> WatchFace {
        guard access.ready else { return .signIn }
        do {
            let hit = try await api.snapshotWithAge()
            return of(hit.snapshot, person: access.person, ageMs: hit.ageMs)
        } catch WatchApi.Failure.http(401) {
            // the watch key was revoked or the phone signed out; opening the app on the phone hands over a new one
            return .signInAgain
        } catch {
            return .unreachable
        }
    }

    /// When the widget should ask again, in seconds: just after a flash ends (between 30 s and 10 min), every
    /// 10 minutes while a night is running, every 30 minutes when idle.
    public var freshForS: Double {
        if flashLeftMs > 0 { return Double(min(max(flashLeftMs + 5_000, 30_000), 600_000)) / 1000 }
        return on ? 600 : 1800
    }

    /// The same reading some whole minutes later, while its flash is still running: only the countdown moves.
    public func later(byMs gone: Int64) -> WatchFace? {
        guard flashLeftMs > 0, let kind = flashKind, flashLeftMs - gone > 0 else { return nil }
        var copy = self
        copy.flashLeftMs = flashLeftMs - gone
        let minutes = Int((Double(copy.flashLeftMs) / 60000.0).rounded(.up))
        let word = kind == "hot" ? "Hot" : "Cold"
        copy.state = "\(word) flash · \(minutes) min"
        copy.short = "\(word) \(minutes)m"
        return copy
    }
}

/// What the buttons of the watch do: the same requests, in the same order, as the Wear OS app and its tile.
public enum WatchActions {
    static func body(_ pairs: String) -> String { "{\(pairs),\"source\":\"watch\"}" }

    public static func flash(_ api: WatchApi, kind: String) async throws {
        try await api.call("POST", api.path("flash"), body: body("\"kind\":\"\(kind == "hot" ? "hot" : "cold")\""))
    }

    public static func extendFlash(_ api: WatchApi) async throws {
        try await api.call("POST", api.path("flash/extend?source=watch"))
    }

    public static func stopFlash(_ api: WatchApi) async throws {
        try await api.call("POST", api.path("flash/stop?source=watch"))
    }

    public static func adjust(_ api: WatchApi, _ plan: WatchLogic.Adjust) async throws {
        try await api.call("POST", api.path("adjust"), body: WatchLogic.adjustBody(plan))
    }

    /// On by hand at `tempC` until the rhythm takes over.
    public static func turnOn(_ api: WatchApi, tempC: Double) async throws {
        try await adjust(api, .setTo(WatchLogic.round2(tempC)))
    }

    /// The power button of the app. `snap` is what the screen shows, `preset` the -/+ steps chosen while the side is
    /// off. Resuming a night that leaves the side off (it is daytime) turns it on by hand after it.
    public static func power(_ api: WatchApi, _ plan: WatchLogic.Power, snap: WatchLogic.Snap, preset: Int, person: String) async throws {
        switch plan {
        case .turnOffManual:
            try await api.call("POST", api.path("adjust/clear?source=watch"))
        case .offTonight:
            try await api.call("POST", api.path("tonight"), body: body("\"action\":\"skip\""))
        case .resume:
            try await api.call("POST", api.path("tonight"), body: body("\"action\":\"resume\""))
            if let now = WatchLogic.snap(try await api.snapshot(), personId: person)?.me, now.targetC == nil {
                try await turnOn(api, tempC: WatchLogic.startTemp(now, snap, steps: 0))
            }
        case .turnOnNow:
            try await turnOn(api, tempC: WatchLogic.startTemp(snap.me, snap, steps: preset))
        }
    }

    /// The power button of the widget, which decides from what the server says right now. Returns the words for it.
    /// On by hand → off; off tonight / paused → back on; running → off for tonight; otherwise (daytime, out of bed,
    /// done) → on by hand at the first phase's temperature, until the rhythm takes over.
    public static func togglePower(_ api: WatchApi, person: String) async throws -> String {
        guard var me = try await api.snapshot().person(person) else { throw WatchApi.Failure.unreachable }
        let state = me.night.state ?? ""
        if me.night.override?.manual == true {
            // a by-hand session (a nap, or turned on in the morning) isn't part of tonight: "off tonight" wouldn't stop it
            try await api.call("POST", api.path("adjust/clear?source=watch"))
            return WatchLogic.powerDoneText(.turnOffManual)
        }
        if me.night.targetC != nil && state != "skipped" && state != "paused" {
            try await api.call("POST", api.path("tonight"), body: body("\"action\":\"skip\""))
            return WatchLogic.powerDoneText(.offTonight)
        }
        if state == "skipped" || state == "paused" {
            try await api.call("POST", api.path("tonight"), body: body("\"action\":\"resume\""))
            guard let again = try await api.snapshot().person(person) else { throw WatchApi.Failure.unreachable }
            me = again
            if me.night.targetC != nil { return WatchLogic.powerDoneText(.resume) }
        }
        let temp = me.phases?.first?.tempC ?? WatchLogic.fallbackStartC
        try await api.call("POST", api.path("adjust"), body: body("\"temp_c\":\(temp),\"until\":\"next_phase\""))
        return WatchLogic.powerDoneText(.turnOnNow)
    }
}

/// A button on the Smart Stack widget: the Wear OS tile's four.
public enum WatchPress: String, Sendable, CaseIterable {
    case hot, extend, stop, power
}

public extension WatchActions {
    /// One press on the widget: what the Wear OS tile does for the same button, and the few words it shows after
    /// (`ok` false: it didn't get through). nil while the watch is not signed in: nothing is sent.
    static func press(_ button: WatchPress, api: WatchApi, access: WatchAccess) async -> (note: String, ok: Bool)? {
        guard access.ready else { return nil }
        do {
            switch button {
            case .hot:
                try await flash(api, kind: "hot")
                return ("Hot flash started", true)
            case .extend:
                try await extendFlash(api)
                // what it added, from the reading the widget is drawn from next
                let face = await WatchFace.load(api, access: access)
                return (WatchLogic.moreTime(face.extendMin), true)
            case .stop:
                try await stopFlash(api)
                return ("Flash stopped", true)
            case .power:
                return (try await togglePower(api, person: access.person), true)
            }
        } catch {
            return ("Couldn't reach it", false)
        }
    }
}

public extension WatchFace {
    /// What a widget shows from some seconds after a reading on: the countdown moves by itself between two readings.
    struct Frame: Equatable, Sendable {
        public let afterS: Double
        public let face: WatchFace
        public let note: String?
    }

    /// How long the words after a press stay ("Hot flash started").
    static let noteForMs: Int64 = 8_000

    /// This reading as the frames of a timeline: now (with the words after a press, if any), the moment those words
    /// go, and each moment a running flash has one minute less.
    func frames(note: String? = nil) -> [Frame] {
        var marks: Set<Int64> = []                               // milliseconds from now
        if note != nil { marks.insert(WatchFace.noteForMs) }
        if flashLeftMs > 0 {
            let minutes = Int64((Double(flashLeftMs) / 60000.0).rounded(.up))
            var t = flashLeftMs - (minutes - 1) * 60_000
            while t < flashLeftMs && marks.count < 240 {
                marks.insert(t)
                t += 60_000
            }
        }
        var out = [Frame(afterS: 0, face: self, note: note)]
        for ms in marks.sorted() {
            out.append(Frame(afterS: Double(ms) / 1000, face: later(byMs: ms) ?? self, note: ms < WatchFace.noteForMs ? note : nil))
        }
        return out
    }
}
