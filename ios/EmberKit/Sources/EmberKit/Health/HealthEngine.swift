import Foundation

/// One page of readings: those saved into Apple Health since a mark, in the order they were saved, and the new mark.
public struct HealthPage: Sendable {
    public var samples: [HealthSample]
    public var next: Data?
    public init(_ samples: [HealthSample], next: Data?) {
        self.samples = samples
        self.next = next
    }
}

/// Where the samples come from: Apple Health on a phone, made-up ones in tests.
public protocol HealthReader: Sendable {
    /// Up to `limit` readings saved since `mark` (nil: from the beginning) that ended at `from` or later. No samples
    /// means there are none left.
    func page(_ kind: HealthKind, since mark: Data?, from: Double, limit: Int) async throws -> HealthPage
    /// Everything that lies in or runs into a stretch of time.
    func all(_ kind: HealthKind, from: Double, to: Double) async throws -> [HealthSample]
    /// The total of each hour from `from` (a whole hour) until `to`.
    func hours(_ kind: HealthKind, from: Double, to: Double) async throws -> [HealthHour]
}

public enum HealthReadProblem: Error, Equatable, Sendable {
    /// Apple Health is sealed while the phone is locked.
    case locked
    case failed(String)
}

/// Reads what is new in Apple Health and sends it to the person's own server. A mark only moves once the server has
/// taken what lies before it, and how far things are is saved after every request: whatever interrupts a sync (the
/// server is away, the app is put to sleep), the next one goes on from there and sends nothing twice.
public struct HealthEngine: Sendable {
    public enum End: Equatable, Sendable {
        case done
        /// The server could not be reached, or was in trouble itself.
        case away
        case signedOut
        /// This account may not do that.
        case refused(String)
        case locked
        case stopped
    }

    public typealias Send = @Sendable (_ path: String, _ body: JSONValue) async throws -> JSONValue

    let reader: any HealthReader
    let send: Send

    public init(reader: any HealthReader, send: @escaping Send) {
        self.reader = reader
        self.send = send
    }

    /// One sync of these kinds. `again` sends the last seven days once more. `asked`: the person is waiting for it, so
    /// the report says what happened also when that was nothing.
    public func sync(_ kinds: [HealthKind], for person: String, from start: HealthProgress, now: Double, again: Bool = false, asked: Bool = true,
                     save: @escaping @Sendable (HealthProgress) async -> Void) async -> (HealthProgress, End) {
        var pass = Pass(reader: reader, send: send, base: "/api/people/\(person)", now: now, again: again, save: save, progress: start)
        var end = End.done
        kinds: for kind in kinds {
            do {
                try Task.checkCancellation()
                switch kind.way {
                case .readings: try await pass.readings(kind)
                case .hours: try await pass.hours(kind)
                case .nights: try await pass.nights(kind)
                case .nightly: try await pass.nightly(kind)
                case .never: continue
                }
                await pass.keep()
            } catch let e as APIError {
                switch e.status {
                case 401: end = .signedOut
                case 403, 404: end = .refused(e.message)
                case let s? where (400..<500).contains(s) && s != 408 && s != 429:
                    pass.report.warn("\(kind.label): your server couldn't take it (\(e.message)).")
                    continue
                default: end = Task.isCancelled ? .stopped : .away
                }
                break kinds
            } catch HealthReadProblem.locked {
                end = .locked
                break kinds
            } catch HealthReadProblem.failed(let why) {
                pass.report.warn("\(kind.label): couldn't be read from Apple Health (\(why)).")
            } catch {
                end = .stopped
                break kinds
            }
        }
        switch end {
        case .done:
            pass.progress.synced = now
            pass.progress.trouble = nil
        case .away: pass.progress.trouble = "Couldn't reach your server. The rest goes with the next sync."
        case .signedOut: pass.progress.trouble = "Sign in again to go on sharing."
        case .refused(let why): pass.progress.trouble = "Your server didn't take it: \(why)."
        case .locked, .stopped: break
        }
        if pass.sent || (asked && end == .done) || (end == .done && pass.progress.report == nil) || !pass.report.warnings.isEmpty {
            pass.progress.report = pass.report
        }
        await pass.keep()
        return (pass.progress, end)
    }
}

extension HealthEngine {
    /// Sends to the person's own server. Working through a week of nights can take it minutes, so it gets the time; but
    /// whether it is there at all is asked first, with the usual patience.
    ///
    /// The same answer says whether anybody is signed in there, and whether it is the demo: then no reading leaves the
    /// phone. Nor does one once the phone has been signed out, signed in as somebody else or moved to another server
    /// since the sync began: the rest was not meant for whoever is there now.
    ///
    /// When the connection breaks under a request nobody knows whether it arrived. These may simply go once more (the
    /// server keeps a reading or a night it already has only once), so one lost connection doesn't end the sync.
    public static func sender(_ api: APIClient) -> Send {
        let door = Door(), session = api.session, token = session.token
        @Sendable func place() -> HealthOwner { HealthOwner(address: session.server, server: session.serverId, person: "") }
        let start = place()
        return { path, body in
            var repeated = false
            while true {
                if await !door.open {
                    let state = try await api.json("GET", "/api/auth/state")
                    if state["demo"].bool == true { throw APIError("this is the demo", write: true, status: 403) }
                    if state["enabled"].bool == true, state["me"].isNull { throw APIError("nobody is signed in", write: true, status: 401) }
                    await door.set(true)
                }
                guard session.token == token, start.sameServer(as: place()) else { throw CancellationError() }
                let began = Date()
                do {
                    return try await api.json("POST", path, body: body, limit: APIClient.slow)
                } catch let e as APIError where e.status == nil && !repeated && !Task.isCancelled && Date().timeIntervalSince(began) < 60 {
                    repeated = true
                    await door.set(false)
                }
            }
        }
    }

    private actor Door {
        private(set) var open = false
        func set(_ now: Bool) { open = now }
    }
}

/// One sync while it runs.
private struct Pass {
    let reader: any HealthReader
    let send: HealthEngine.Send
    let base: String
    let now: Double
    let again: Bool
    let save: @Sendable (HealthProgress) async -> Void
    var progress: HealthProgress
    var report: HealthReport
    var sent = false

    init(reader: any HealthReader, send: @escaping HealthEngine.Send, base: String, now: Double, again: Bool,
         save: @escaping @Sendable (HealthProgress) async -> Void, progress: HealthProgress) {
        self.reader = reader
        self.send = send
        self.base = base
        self.now = now
        self.again = again
        self.save = save
        self.progress = progress
        report = HealthReport(at: now)
    }

    func keep() async { await save(progress) }

    // MARK: Reading by reading

    mutating func readings(_ kind: HealthKind) async throws {
        let new = progress.cursors[kind] == nil
        var cursor = progress.cursors[kind] ?? HealthCursor(from: now - HealthPlan.first)
        progress.cursors[kind] = cursor
        await keep()
        while true {
            try Task.checkCancellation()
            let page = try await reader.page(kind, since: cursor.anchor, from: max(cursor.from, now - HealthPlan.furthest), limit: HealthPlan.page)
            for (device, list) in devices(page.samples) {
                let left = list.filter { !cursor.taken.contains($0.id) }
                try await post(kind, device, HealthBodies.points(kind, left))
                arrived(kind, device, left)
                cursor.taken.formUnion(left.map(\.id))
                progress.cursors[kind] = cursor
                await keep()
            }
            if let next = page.next { cursor.anchor = next }
            cursor.taken = []
            progress.cursors[kind] = cursor
            await keep()
            if page.samples.isEmpty || page.next == nil { break }
        }
        // the last seven days once more: beside the mark, which stays where it is
        guard again, !new else { return }
        var mark: Data?
        while true {
            try Task.checkCancellation()
            let page = try await reader.page(kind, since: mark, from: now - HealthPlan.first, limit: HealthPlan.page)
            for (device, list) in devices(page.samples) {
                try await post(kind, device, HealthBodies.points(kind, list))
                arrived(kind, device, list)
            }
            mark = page.next
            if page.samples.isEmpty || mark == nil { break }
        }
    }

    private func devices(_ samples: [HealthSample]) -> [(String, [HealthSample])] {
        Dictionary(grouping: samples, by: \.source.device).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    private mutating func arrived(_ kind: HealthKind, _ device: String, _ samples: [HealthSample]) {
        report.count(kind, device, samples.count)
        if let last = samples.map(\.end).max() { newest(kind, last) }
    }

    private mutating func newest(_ kind: HealthKind, _ at: Double) {
        progress.newest[kind] = max(progress.newest[kind] ?? 0, min(at, now))
    }

    private mutating func post(_ kind: HealthKind, _ device: String, _ points: [(t: Double, v: Double)]) async throws {
        for body in HealthBodies.readings(kind, device: device, points) {
            let answer = try await send(base + "/wearable", body)
            sent = true
            if let metric = kind.metric { report.stored[metric, default: 0] += answer["stored"].int ?? 0 }
            report.already += answer["rejected"]["duplicate"].int ?? 0
            for w in answer["warnings"].array ?? [] { if let w = w.string { report.warn("\(device): \(w)") } }
            for n in answer["notes"].array ?? [] { if let n = n.string { report.note("\(device): \(n)") } }
            for r in answer["rechecked"].array ?? [] { if let d = r["date"].string { report.rechecked.insert(d) } }
        }
    }

    // MARK: Hour by hour

    /// Whole hours that are over, each stamped at its end like the Android app does. An hour that grew since (the
    /// watch handed its steps over later) goes again: the server replaces what it had for that moment.
    mutating func hours(_ kind: HealthKind) async throws {
        let hour = 3600.0
        let from = (HealthPlan.from(now: now, last: progress.complete[kind], again: again) / hour).rounded(.down) * hour
        let to = (now / hour).rounded(.down) * hour
        guard to > from else { return }
        var told = progress.hours[kind] ?? [:]
        var points: [(t: Double, v: Double)] = [], last: Double?
        for h in try await reader.hours(kind, from: from, to: to) where h.total.isFinite && h.start >= from && h.start + hour <= to {
            let end = h.start + hour
            let total = kind == .steps ? h.total.rounded() : HealthBodies.tenth(h.total)
            let before = told[Int(end)]
            if total > 0 { last = max(last ?? 0, end) }
            if total > 0 ? (again || before != total) : (before ?? 0) > 0 { points.append((t: end, v: total)) }
        }
        try await post(kind, "Apple Health", points)
        report.count(kind, "Apple Health", points.count)
        if let last { newest(kind, last) }
        for p in points { told[Int(p.t)] = p.v }
        progress.hours[kind] = told.filter { Double($0.key) > now - HealthPlan.trail - 86400 }
        progress.complete[kind] = now
    }

    // MARK: Night by night

    mutating func nights(_ kind: HealthKind) async throws {
        let from = HealthPlan.from(now: now, last: progress.complete[kind], again: again)
        // a night that began before the window may run into it
        let (staged, plain) = HealthSleep.nights(try await reader.all(kind, from: from - 86400, to: now))
        for n in staged where n.end > from { report.count(kind, n.device, 1) }
        let kept = HealthSleep.chosen(staged)
        for night in HealthSleep.replacing(progress.nights, with: kept, from: staged) where night.end > from {
            let print = HealthSleep.print(night)
            guard again || !progress.nights.contains(where: { $0.print == print }) else { continue }
            try Task.checkCancellation()
            do {
                let answer = try await send(base + "/stages", HealthBodies.stages(night))
                report.stored["sleep_sessions", default: 0] += 1
                for w in answer["warnings"].array ?? [] { if let w = w.string { report.warn("Sleep \(night.device): \(w)") } }
            } catch let e as APIError where [400, 413, 422].contains(e.status ?? 0) {
                // the server can't use this one: say so once, and don't send it again with every sync
                report.note("A night of sleep from \(night.device) couldn't be used, so the bed's estimate is shown for it.")
            }
            sent = true
            let old = now - 2 * HealthPlan.furthest
            progress.nights.removeAll { ($0.start < night.end && $0.end > night.start) || $0.end < old }
            progress.nights.append(HealthSleep.Sent(start: night.start, end: night.end, print: print))
            await keep()
        }
        if let last = (staged.map(\.end) + plain.map(\.end)).max(), last > from { newest(kind, last) }
        let bare = HealthSleep.bare(plain.filter { $0.end > from }, kept).count
        if bare > 0 {
            report.note("\(bare) night\(bare > 1 ? "s" : "") of sleep came without sleep stages, so the bed's estimate is used for \(bare > 1 ? "those nights" : "that night").")
        }
        progress.complete[kind] = now
    }

    mutating func nightly(_ kind: HealthKind) async throws {
        let from = HealthPlan.from(now: now, last: progress.complete[kind], again: again)
        let samples = try await reader.all(kind, from: from - HealthTemps.usualOver, to: now)
        let compared = HealthTemps.compared(samples).filter { $0.t > from }
        for (device, list) in Dictionary(grouping: compared, by: \.device).sorted(by: { $0.key < $1.key }) {
            let points = list.filter { again || progress.temps[Int($0.t)] != $0.v }.map { (t: $0.t, v: $0.v) }
            guard !points.isEmpty else { continue }
            try await post(kind, device, points)
            report.count(kind, device, points.count)
            for p in points { progress.temps[Int(p.t)] = p.v }
            await keep()
        }
        if let last = samples.map(\.end).max() { newest(kind, last) }
        let most = HealthTemps.nights(samples).map(\.count).max() ?? 0
        if compared.isEmpty, (1...HealthTemps.needed).contains(most) {
            report.note("Skin temperature: \(most) of \(HealthTemps.needed) nights so far. After that each new night is compared with them.")
        }
        progress.temps = progress.temps.filter { Double($0.key) > now - 2 * HealthPlan.furthest }
        progress.complete[kind] = now
    }
}
