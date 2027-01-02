import Foundation

/// What the phone hands the watch: where the server is, a watch key (a limited `et_d_` key that can only show the bed
/// and change this person's own side, never the phone's sign-in), and whose watch this is.
public struct WatchAccess: Codable, Equatable, Sendable {
    public var server: String
    public var token: String
    public var person: String
    /// The server's own id: what answers at a plain home address has to have it (`HomeDoor`).
    public var serverId: String?

    public init(server: String = "", token: String = "", person: String = "", serverId: String? = nil) {
        self.server = server
        self.token = token
        self.person = person
        self.serverId = serverId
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

/// How the watch's requests leave it. Readings share one session. A change goes out once, on a connection of its own.
///
/// `URLSessionTransport` sends a request a second time when it went into a connection the server had just closed. For
/// a phone's taps that is right nearly always; a watch hops between the phone's connection and its own Wi-Fi all the
/// time, and a request the server did get looks just the same when the way back is cut. The server adds changes up
/// ("5 more minutes", one degree warmer), so sent twice they are not what was tapped. A new connection never goes into
/// a closed one, so nothing has to be repeated: a change that got no answer says so, and the person decides.
public final class WatchTransport: HTTPTransport {
    private let readings = URLSessionTransport()

    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if (request.httpMethod ?? "GET") == "GET" { return try await readings.send(request) }
        let once = URLSessionTransport()
        defer { once.finish() }
        return try await once.send(request)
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
    /// Counts the changes: a reading that was asked for before one of them is not kept after it.
    private var changes = 0
    private let door = HomeDoor()

    /// `access` is asked before every request (the phone may have handed over something new); `clock` counts
    /// milliseconds that only go forward.
    public init(access: @escaping @Sendable () -> WatchAccess, transport: HTTPTransport = WatchTransport(),
                clock: @escaping @Sendable () -> Int64 = { WatchClock.ms() }) {
        self.access = access
        self.transport = transport
        self.clock = clock
    }

    public func invalidateSnapshot() {
        cached = nil
        cachedAt = 0
        cachedKey = ""
        changes += 1
    }

    /// One request. Any change (anything but GET) drops the kept snapshot before the fetch that follows it, and so that
    /// a reading that was on its way at the same time is not kept.
    @discardableResult
    public func call(_ method: String, _ path: String, body: String? = nil) async throws -> Data {
        if method != "GET" { invalidateSnapshot() }
        defer { if method != "GET" { invalidateSnapshot() } }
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
            if a.server.hasPrefix("http://"), let id = a.serverId, !id.isEmpty {
                guard try await isOurs(a.server, id: id) else { throw Failure.unreachable }
            }
            answer = try await withTimeout(WatchApi.timeout) { try await transport.send(request) }
        } catch {
            await door.forget()                                      // perhaps another network: look again who answers there
            throw Failure.unreachable
        }
        // a redirect is never followed (the key is never carried to wherever it points): it counts as no answer
        if (300..<400).contains(answer.1.statusCode) { throw Failure.unreachable }
        if answer.1.statusCode >= 400 { throw Failure.http(answer.1.statusCode) }
        return answer.0
    }

    private func isOurs(_ base: String, id: String) async throws -> Bool {
        guard let url = URL(string: base + "/healthz") else { return false }
        var r = URLRequest(url: url)
        r.timeoutInterval = HomeDoor.patience
        r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let transport = self.transport
        let request = r
        return try await door.who(at: base, id: id) {
            let (data, http) = try await withTimeout(HomeDoor.patience) { try await transport.send(request) }
            guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
            return try EmberJSON.decode(Health.self, from: data)
        } == .ours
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
        let asked = changes
        let raw = try await call("GET", "/api/snapshot")
        let snap: Snapshot
        do { snap = try EmberJSON.decode(Snapshot.self, from: raw) } catch { throw Failure.unreachable }
        if asked == changes {
            cached = snap
            cachedAt = clock()
            cachedKey = key
        }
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
    /// Seconds until this side changes by itself (the next phase, the end of a by-hand session or a pause,
    /// pre-conditioning): from then on this reading is surely not how it is. nil when nothing is coming up.
    public var changesInS: Double?
    /// Seconds a flash takes to ease back once it has ended.
    public var easeS: Double
    /// Nothing newer could be read for a while: `state` says how old this is, and no small slot shows a temperature.
    public var old = false

    public init(name: String, temp: String, state: String, short: String, on: Bool, flashKind: String? = nil,
                flashLeftMs: Int64 = 0, ok: Bool = true, extendMin: Int? = nil, changesInS: Double? = nil, easeS: Double = 0) {
        self.name = name
        self.temp = temp
        self.state = state
        self.short = short
        self.on = on
        self.flashKind = flashKind
        self.flashLeftMs = flashLeftMs
        self.ok = ok
        self.extendMin = extendMin
        self.changesInS = changesInS
        self.easeS = easeS
    }

    public static let appName = "Ember & Tide"
    public static let signIn = WatchFace(name: appName, temp: "–", state: "Open the app on your phone to sign in", short: "Sign in", on: false, ok: false)
    public static let signInAgain = WatchFace(name: appName, temp: "–", state: "Open the app on your phone to sign in again", short: "Sign in", on: false, ok: false)
    public static let noSide = WatchFace(name: appName, temp: "–", state: "This account has no side", short: "–", on: false, ok: false)
    public static let unreachable = WatchFace(name: appName, temp: "–", state: SharedAccess.Trouble.offline.note, short: "–", on: false, ok: false)
    /// For the widget gallery and a locked watch: nobody's name or temperature.
    public static let preview = WatchFace(name: "Left", temp: "64°", state: "Cooling", short: "Cooling", on: true)

    /// What the complication shows in a small slot: the temperature, or "Hot 12m" during a flash. There is no room there
    /// to say how old a reading is, so an old one is not shown.
    public var main: String { old ? "–" : flashLeftMs > 0 ? short : temp }
    /// "64° · Cooling", for a wide slot; only the words when there is no temperature to go with them.
    public var long: String { temp == "–" ? state : "\(temp) · \(state)" }
    /// What VoiceOver says for it.
    public var described: String { "\(name): \(temp), \(state)" }

    /// The same as `long` in as few words as there are, for a line that is too short for it: "55° · Hot 12m", "Off",
    /// "Sign in", "35 min ago".
    public var brief: String {
        !ok || old || temp == short || temp == "–" ? short : "\(temp) · \(short)"
    }

    /// One person's side out of a snapshot that is `ageMs` old.
    public static func of(_ snap: Snapshot, person: String, ageMs: Int64 = 0) -> WatchFace {
        guard let me = snap.people.first(where: { $0.id == person }) else { return .noSide }
        let f = me.settings.units != "C"
        let n = me.night
        let on = n.targetC != nil
        var left: Int64 = 0
        var ease = 0.0
        if let flash = n.flash, let end = flash.end, snap.now < end {
            left = max(0, WatchLogic.wholeMs((end - snap.now) * 1000) - ageMs)
            ease = max(0, (flash.easeEnd ?? end) - end)
        }
        // the moments the iPhone's widget knows about too (`BedStatus.changesIn`)
        let coming = [me.next?.at, n.pauseUntil, n.override?.endTs, on ? nil : me.schedule?.precool]
            .compactMap { $0 }.map { $0 - snap.now - Double(ageMs) / 1000 }.filter { $0 > 0 }.min()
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
                         on: on, flashKind: kind, flashLeftMs: left, extendMin: kind.flatMap { WatchLogic.extendMin(me.settings, kind: $0) },
                         changesInS: coming, easeS: left > 0 ? ease : 0)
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
    /// 10 minutes while a night is running, every 30 minutes when idle, and just after the side changes by itself. A
    /// key the server refused is not tried over and over (every 6 hours): the phone hands over a new one, and the
    /// widget is drawn again when it does.
    public var freshForS: Double {
        if self == .signIn || self == .signInAgain { return 21_600 }
        if flashLeftMs > 0 { return Double(min(max(flashLeftMs + 5_000, 30_000), 600_000)) / 1000 }
        let usual: Double = on ? 600 : 1800
        return changesInS.map { min(usual, max(30, $0 + 10)) } ?? usual
    }

    /// From this age on, in seconds, a reading is not shown as how the bed is now. The watch decides how often a widget
    /// may really ask, and can leave one alone for hours: half an hour while the side is on, an hour while it is off,
    /// ten minutes after the side was to change by itself, and as soon as a flash that has ended has eased back.
    public var oldAfterS: Double {
        if flashLeftMs > 0 { return min(1800, Double(flashLeftMs) / 1000 + max(5, easeS)) }
        return min(on ? 1800 : 3600, (changesInS ?? .infinity) + 600)
    }

    /// This reading once it is old and nothing newer came: how old it is stands where the side's doing stood. The
    /// temperature stays for two hours at most, and not past a moment it was to change.
    public func aged(_ ageS: Double) -> WatchFace {
        guard ok else { return self }
        var copy = self
        copy.old = true
        copy.on = false
        copy.state = "Updated \(Fmt.ago(ageS))"
        copy.short = Fmt.ago(ageS)
        if flashLeftMs > 0 || ageS >= 7200 || ageS >= (changesInS ?? .infinity) { copy.temp = "–" }
        copy.flashKind = nil
        copy.flashLeftMs = 0
        copy.extendMin = nil
        return copy
    }

    /// The flash has run out by the watch's own count and nothing newer was read yet: which temperature it is easing
    /// back to is not known.
    public func flashOver() -> WatchFace {
        var copy = self
        copy.temp = "–"
        copy.state = easeS > 0 ? "Easing back" : "On"
        copy.short = copy.state
        copy.flashKind = nil
        copy.flashLeftMs = 0
        copy.extendMin = nil
        return copy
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

/// One press on the widget at a time: a second one before the first is answered is not sent (the watch app's `busy`).
public final class WatchPressLine: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false

    public init() {}

    /// Runs `work` unless a press is still on its way; nil when it was not run.
    @discardableResult
    public func alone<T: Sendable>(_ work: @Sendable () async -> T) async -> T? {
        let mine = lock.withLock { () -> Bool in
            if taken { return false }
            taken = true
            return true
        }
        guard mine else { return nil }
        defer { lock.withLock { taken = false } }
        return await work()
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
            return (WatchLogic.failed(error), false)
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
    /// go, each moment a running flash has one minute less, the moment it is over, and then, in case nothing newer
    /// comes, how old the reading has become: every 5 minutes at first, every hour later, for a day.
    func frames(note: String? = nil) -> [Frame] {
        let oldAt = ok ? WatchLogic.wholeMs(oldAfterS * 1000) : Int64.max
        var marks: Set<Int64> = []                               // milliseconds from now
        if note != nil { marks.insert(WatchFace.noteForMs) }
        if flashLeftMs > 0 {
            let minutes = Int64((Double(flashLeftMs) / 60000.0).rounded(.up))
            var t = flashLeftMs - (minutes - 1) * 60_000
            while t < min(flashLeftMs, oldAt) {
                marks.insert(t)
                t += 60_000
            }
            if flashLeftMs < oldAt { marks.insert(flashLeftMs) }
        }
        if ok {
            marks.insert(oldAt)
            for t in stride(from: Int64(300_000), to: 5_400_000, by: 300_000) where t > oldAt { marks.insert(t) }
            marks.insert(5_400_000)
            for hour in 2...24 { marks.insert(Int64(hour) * 3_600_000) }
            if let changesInS, changesInS < 7200 {               // the temperature goes at that moment (`aged`)
                let t = Int64((changesInS * 1000).rounded(.up))
                if t > oldAt { marks.insert(t) }
            }
        }
        func face(_ ms: Int64) -> WatchFace {
            if ms >= oldAt { return aged(Double(ms) / 1000) }
            if flashLeftMs > 0 { return later(byMs: ms) ?? flashOver() }
            return self
        }
        var out = [Frame(afterS: 0, face: self, note: note)]
        for ms in marks.sorted() where ms > 0 {
            out.append(Frame(afterS: Double(ms) / 1000, face: face(ms), note: ms < WatchFace.noteForMs ? note : nil))
        }
        return out
    }
}
