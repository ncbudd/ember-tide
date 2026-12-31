import Foundation

/// Writing a person's nights into Apple Health: every decision, with no HealthKit in it (the app's HealthWriter makes
/// the calls, HealthWriteEngine runs them in order). The Android app decides the same way (HealthWrite.kt).
///
/// The server hands out each finished night per kind (sleep, heart rate, breathing rate) and per source, with a short
/// fingerprint ("rev") that changes exactly when the data does. The person picks one source per kind. This file reads
/// the server's answers, decides which nights need writing or taking back, turns a night into the samples to save,
/// and keeps the list of what was written.
///
/// The rules that keep Apple Health clean:
/// - Nights never share a second: the server gives each night a span, and every sample of a night begins inside it.
///   Before a night is written, what this app wrote of that kind inside the span is deleted, and so is whatever it
///   wrote for that same night before, wherever that lies (every sample carries its night). So a night is never
///   there twice, whatever was written before (another source, an older version, the same night cut at other times,
///   an install that forgot its list).
/// - Every sample carries an id of its own (person, night, kind, moment) and a version that only rises, so Apple
///   Health itself replaces a sample that is saved again instead of keeping two.
/// - A night counts as written only once every sample of it went in. It is marked "started" before anything is
///   deleted, so a run that stops half way is done again the next time.
/// - The list of what was written, and the choices, belong to one person on one server. The server is known by its
///   own id, not by the address it is reached at.
/// - A night Apple Health refuses as it is, is left out and remembered as refused, so it is neither tried again on
///   every run nor counted as written; it is tried again when its data changes.
public enum HealthWrite {
    /// What can be written, in the order the page shows it.
    public static let kinds: [HealthKind] = [.sleep, .hr, .respRate]

    /// Every run looks at the last week ...
    public static let backDays = 7
    /// ... and at the last 30 nights after a choice changed, or for "Write again".
    public static let fullDays = 30
    /// How long a written night stays on the list.
    public static let keepDays = 60
    /// Samples saved in one request.
    public static let chunk = 400
    static let maxSpan: Int64 = 3 * 86400

    public static func lookBack(full: Bool) -> Int { full ? fullDays : backDays }

    // MARK: Whose it is

    /// What becomes of the choices and the list when the app learns who it works for.
    public struct Handover: Equatable, Sendable {
        /// Who it is now, with the server's id as it is to be remembered.
        public let owner: HealthOwner
        /// Still the same person on the same server.
        public let keep: Bool
    }

    /// The same person on the same server? The person must be the same. The server is the same when both ids are
    /// known and equal, whatever the address (the https address instead of the home one). When an id is not known,
    /// the address decides: the same address is the same server, another address may be another server. A new id
    /// that is not given keeps the old one as long as the address is the same.
    public static func handover(from old: HealthOwner?, to new: HealthOwner) -> Handover {
        let oldId = old?.server ?? "", newId = new.server ?? ""
        let oldAddress = old?.address ?? ""
        let id = !newId.isEmpty ? newId : (new.address == oldAddress ? oldId : "")
        let sameServer = !oldId.isEmpty && !newId.isEmpty ? oldId == newId : oldAddress == new.address
        let keep = old != nil && sameServer && old?.person == new.person && !new.person.isEmpty
        return Handover(owner: HealthOwner(address: new.address, server: id.isEmpty ? nil : id, person: new.person), keep: keep)
    }

    // MARK: What went wrong

    /// Why a run stopped, as the page explains it.
    public enum Trouble: String, Codable, Equatable, Sendable {
        case signin
        case serverOld = "server_old"
        case person
        case server
        /// Apple Health does not let the app write this (any more).
        case permission
        /// Apple Health did not take something; the rest goes with the next run.
        case health
        /// Apple Health is sealed while the phone is locked.
        case locked

        public init(from decoder: Decoder) throws {
            let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
            self = Trouble(rawValue: raw) ?? .health                       // a reason this version doesn't know yet
        }
    }

    public enum Refusal: Equatable, Sendable {
        case trouble(Trouble)
        /// That night has no rhythm: it is passed over, it is not trouble.
        case noNight
    }

    /// What a refused request means. `list`: it was the list of nights (the first thing a run asks). Only the list
    /// route missing altogether means a server from before it could do this; a server that knows the route answers
    /// 404 for a person it does not have, and for a night that has no rhythm.
    public static func refusal(status: Int?, message: String, list: Bool) -> Refusal {
        guard let status else { return .trouble(.server) }
        if status == 401 || status == 403 { return .trouble(.signin) }
        if status == 404 && message.lowercased().contains("unknown person") { return .trouble(.person) }
        if list && (status == 404 || status == 405) { return .trouble(.serverOld) }
        if !list && status == 404 { return .noNight }
        return .trouble(.server)
    }

    // MARK: The server's answers

    /// One source the server offers for a kind. `name`: the source in a word or two ("Orion"); "" from older servers.
    public struct Offer: Equatable, Sendable {
        public let id: String
        public let label: String
        public let name: String
        public init(id: String, label: String, name: String = "") {
            self.id = id
            self.label = label
            self.name = name
        }
    }

    public struct NightRevs: Equatable, Sendable {
        public let date: String
        public let over: Bool
        public let revs: [HealthKind: [String: String]]
        public init(date: String, over: Bool, revs: [HealthKind: [String: String]]) {
            self.date = date
            self.over = over
            self.revs = revs
        }
    }

    public struct Listing: Equatable, Sendable {
        public let kinds: [HealthKind: [Offer]]
        public let nights: [NightRevs]
        public init(kinds: [HealthKind: [Offer]], nights: [NightRevs]) {
            self.kinds = kinds
            self.nights = nights
        }
    }

    /// A stretch of time, in whole seconds since 1970.
    public struct Stretch: Equatable, Sendable {
        public let start: Int64
        public let end: Int64
        public init(_ start: Int64, _ end: Int64) {
            self.start = start
            self.end = end
        }
    }

    public struct Piece: Equatable, Sendable {
        public let start: Int64
        public let end: Int64
        public let stage: HealthSleep.Stage
        public init(_ start: Int64, _ end: Int64, _ stage: HealthSleep.Stage) {
            self.start = start
            self.end = end
            self.stage = stage
        }
    }

    public struct Point: Equatable, Sendable {
        public let t: Int64
        public let v: Double
        public init(_ t: Int64, _ v: Double) {
            self.t = t
            self.v = v
        }
    }

    /// One kind of one night from one source: a sleep (with or without stages) or a series of readings.
    public struct Entry: Equatable, Sendable {
        public let kind: HealthKind
        public let source: String
        public let label: String
        public let name: String
        public let rev: String
        public let start: Int64
        public let end: Int64
        /// A sleep: when the person was in bed, where the bed knows.
        public let inBed: Stretch?
        public let stages: [Piece]
        public let points: [Point]

        /// The few words Apple Health shows as the device behind a sample: the source's short name ("Orion",
        /// "Orion bed"), never its sentence. A server from before it sent one: the app's own name.
        public var device: String { name.isEmpty ? "Ember & Tide" : name }
    }

    public struct Night: Equatable, Sendable {
        public let date: String
        public let over: Bool
        public let spanStart: Int64
        public let spanEnd: Int64
        public let tz: String
        public let offsetS: Int
        public let entries: [HealthKind: [String: Entry]]
    }

    public struct BadAnswer: Error, Equatable, Sendable {
        public let what: String
        init(_ what: String) { self.what = what }
    }

    private static func whole(_ v: JSONValue) -> Int64? {
        guard let d = v.double, d.isFinite, d == d.rounded(.down), abs(d) < 9e15 else { return nil }
        return Int64(d)
    }

    private static func short(_ v: JSONValue) -> String {
        String((v.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    }

    private static func words(_ v: JSONValue, or other: String) -> String {
        guard let s = v.string, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return other }
        return s
    }

    private static func json(_ data: Data) throws -> JSONValue {
        guard let top = try? JSONValue(data: data) else { throw BadAnswer("not JSON") }
        return top
    }

    public static func parseListing(_ data: Data) throws -> Listing { try parseListing(try json(data)) }
    public static func parseNight(_ data: Data) throws -> Night { try parseNight(try json(data)) }

    /// `GET /api/people/{pid}/health-export?days=N`.
    public static func parseListing(_ top: JSONValue) throws -> Listing {
        guard top.object != nil else { throw BadAnswer("the answer is missing") }
        guard let offered = top["kinds"].object else { throw BadAnswer("kinds is missing") }
        var kinds: [HealthKind: [Offer]] = [:]
        for kind in HealthWrite.kinds {
            guard let list = offered[kind.rawValue] else { continue }
            kinds[kind] = (list.array ?? []).compactMap { o in
                guard let id = o["id"].string, !id.isEmpty else { return nil }
                return Offer(id: id, label: words(o["label"], or: id), name: short(o["name"]))
            }
        }
        guard let listed = top["nights"].array else { throw BadAnswer("nights are missing") }
        var nights: [NightRevs] = []
        for n in listed {
            guard let date = n["date"].string, isDate(date) else { continue }
            var revs: [HealthKind: [String: String]] = [:]
            for kind in HealthWrite.kinds {
                guard let per = n["revs"][kind.rawValue].object else { continue }
                var out: [String: String] = [:]
                for (src, rev) in per { if let rev = rev.string, !rev.isEmpty, !src.isEmpty { out[src] = rev } }
                revs[kind] = out
            }
            nights.append(NightRevs(date: date, over: n["over"].bool == true, revs: revs))
        }
        return Listing(kinds: kinds, nights: nights)
    }

    /// `GET /api/people/{pid}/health-export/night?date=D`. Whatever does not hold up is left out here rather than
    /// written: a time outside the night's span, a stage outside its sleep or on top of another, a reading that is no
    /// heart or breathing rate. An entry with nothing left is not there at all.
    public static func parseNight(_ top: JSONValue) throws -> Night {
        guard top.object != nil else { throw BadAnswer("the answer is missing") }
        guard let date = top["date"].string, isDate(date) else { throw BadAnswer("the night's date is missing") }
        guard top["span"].object != nil else { throw BadAnswer("the night's span is missing") }
        guard let lo = whole(top["span"]["start"]), let hi = whole(top["span"]["end"]) else { throw BadAnswer("the night's span is missing") }
        guard lo > 0, hi > lo, hi - lo <= maxSpan else { throw BadAnswer("the night's span is not a night") }
        var entries: [HealthKind: [String: Entry]] = [:]
        for kind in kinds {
            var per: [String: Entry] = [:]
            for (src, m) in top[kind.rawValue].object ?? [:] {
                guard m.object != nil, !src.isEmpty, let rev = m["rev"].string, !rev.isEmpty else { continue }
                let label = words(m["label"], or: src), name = short(m["name"])
                let entry = kind == .sleep ? sleep(src, label, name, rev, m, lo, hi) : series(kind, src, label, name, rev, m, lo, hi)
                if let entry { per[src] = entry }
            }
            entries[kind] = per
        }
        return Night(date: date, over: top["over"].bool == true, spanStart: lo, spanEnd: hi, tz: top["tz"].string ?? "",
                     offsetS: Int(whole(top["utc_offset_s"]).flatMap { abs($0) <= 86400 ? $0 : nil } ?? 0), entries: entries)
    }

    private static func sleep(_ src: String, _ label: String, _ name: String, _ rev: String, _ m: JSONValue, _ lo: Int64, _ hi: Int64) -> Entry? {
        guard let start = whole(m["start"]), let end = whole(m["end"]), start >= lo, end <= hi, end > start else { return nil }
        var raw: [(at: Int, piece: Piece)] = []
        for (i, g) in (m["segments"].array ?? []).enumerated() {
            guard let stage = g["stage"].string.flatMap({ HealthSleep.Stage(rawValue: $0) }),
                  let a = whole(g["start"]), let b = whole(g["end"]) else { continue }
            raw.append((i, Piece(a, b, stage)))
        }
        raw.sort { ($0.piece.start, $0.at) < ($1.piece.start, $1.at) }
        var stages: [Piece] = []
        var last = start
        for (_, g) in raw {
            let a = max(g.start, last), b = min(g.end, end)
            if b <= a { continue }
            stages.append(Piece(a, b, g.stage))
            last = b
        }
        var inBed: Stretch?
        if let a = whole(m["in_bed"]["start"]), let b = whole(m["in_bed"]["end"]), a >= lo, b <= hi, b > a { inBed = Stretch(a, b) }
        return Entry(kind: .sleep, source: src, label: label, name: name, rev: rev, start: start, end: end, inBed: inBed, stages: stages, points: [])
    }

    private static func series(_ kind: HealthKind, _ src: String, _ label: String, _ name: String, _ rev: String, _ m: JSONValue,
                               _ lo: Int64, _ hi: Int64) -> Entry? {
        // a heart rate of 1 to 300, a breathing rate above 0 and up to 1000: the same limits as on Android
        var seen: Set<Int64> = []
        var points: [Point] = []
        for p in m["points"].array ?? [] {
            guard let pair = p.array, pair.count >= 2, let t = whole(pair[0]), let read = pair[1].double,
                  t >= lo, t < hi, read.isFinite else { continue }
            let value = kind == .hr ? read.rounded(.toNearestOrEven) : read
            let fits = kind == .hr ? (value >= 1 && value <= 300) : (value > 0 && value <= 1000)
            if !fits || !seen.insert(t).inserted { continue }
            points.append(Point(t, value))
        }
        points.sort { $0.t < $1.t }
        guard let first = points.first, let last = points.last else { return nil }
        return Entry(kind: kind, source: src, label: label, name: name, rev: rev, start: first.t, end: last.t, inBed: nil, stages: [], points: points)
    }

    // MARK: The samples of one entry

    /// One sample to save. `id` is its own (person, night, kind, moment): saved again with a higher version, Apple
    /// Health replaces the sample with that id instead of keeping two.
    public struct Sample: Equatable, Sendable {
        public let id: String
        public let start: Int64
        public let end: Int64
        /// A reading, or for sleep HealthKit's own number for the stage (`HealthSleep.Value`).
        public let value: Double
        public init(id: String, start: Int64, end: Int64, value: Double) {
            self.id = id
            self.start = start
            self.end = end
            self.value = value
        }
    }

    /// The server's stage names as Apple Health's.
    public static func value(_ stage: HealthSleep.Stage) -> HealthSleep.Value {
        switch stage {
        case .awake: return .awake
        case .light: return .core
        case .deep: return .deep
        case .rem: return .rem
        }
    }

    /// What to save for one entry. Every sample begins inside the night's span and ends there at the latest.
    /// A sleep: the time in bed, then one sample for each stage, or one "asleep" from start to end for a source
    /// without stages. Readings: each stands for its minute, and never reaches into the next one.
    public static func samples(person: String, night: Night, entry: Entry) -> [Sample] {
        let base = "et:\(person):\(night.date)"
        switch entry.kind {
        case .sleep:
            var out: [Sample] = []
            if let bed = entry.inBed {
                out.append(Sample(id: "\(base):sleep:inbed", start: bed.start, end: bed.end, value: Double(HealthSleep.Value.inBed.rawValue)))
            }
            if entry.stages.isEmpty {
                out.append(Sample(id: "\(base):sleep:\(entry.start)", start: entry.start, end: entry.end, value: Double(HealthSleep.Value.asleep.rawValue)))
            }
            for p in entry.stages {
                out.append(Sample(id: "\(base):sleep:\(p.start)", start: p.start, end: p.end, value: Double(value(p.stage).rawValue)))
            }
            return out
        case .hr, .respRate:
            let part = entry.kind == .hr ? "hr" : "rr"
            return entry.points.enumerated().map { i, p in
                let next = i + 1 < entry.points.count ? entry.points[i + 1].t : Int64.max
                return Sample(id: "\(base):\(part):\(p.t)", start: p.t, end: max(p.t, min(p.t + 60, next, night.spanEnd)), value: p.v)
            }
        default:
            return []
        }
    }

    /// The first and the last second a sample of an entry begins at. Nil when there are none.
    public static func range(_ samples: [Sample]) -> Stretch? {
        guard let from = samples.map(\.start).min(), let to = samples.map(\.start).max() else { return nil }
        return Stretch(from, to)
    }

    public static func chunks<T>(_ all: [T], size: Int = chunk) -> [[T]] {
        let n = max(1, size)
        return stride(from: 0, to: all.count, by: n).map { Array(all[$0..<min(all.count, $0 + n)]) }
    }

    /// The time zone the person lived the night in, as Apple Health keeps it with a sample: the home's zone, or one
    /// made of the offset the server sent with the night. Nil rather than a wrong one.
    public static func zone(_ tz: String, fallbackS: Int) -> String? {
        if !tz.isEmpty, TimeZone(identifier: tz) != nil { return tz }
        guard abs(fallbackS) <= 18 * 3600 else { return nil }
        return TimeZone(secondsFromGMT: fallbackS)?.identifier
    }

    // MARK: What was written

    /// One kind of one night in Apple Health. `rev` empty: started, not finished (written again on the next run).
    /// `from`..`to`: the first and the last second one of its samples begins at. `version`: what the samples were stamped with; the next write of
    /// the same night uses a higher one. `refused`: Apple Health did not accept this night as it is (`rev`, from
    /// `source`); nothing of it is in there, and it is left alone until its data or its source changes, or the
    /// person asks to write again.
    public struct Written: Codable, Equatable, Sendable {
        public var source: String
        public var rev: String
        public var from: Int64
        public var to: Int64
        public var version: Int64
        public var records: Int
        public var refused: Bool

        public init(source: String, rev: String, from: Int64, to: Int64, version: Int64, records: Int, refused: Bool = false) {
            self.source = source
            self.rev = rev
            self.from = from
            self.to = to
            self.version = version
            self.records = records
            self.refused = refused
        }

        public var done: Bool { !rev.isEmpty && !refused }
        public var started: Bool { rev.isEmpty }

        enum CodingKeys: String, CodingKey {
            case source = "src", rev, from, to, version = "v", records = "n", refused = "x"
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            source = try c.decode(String.self, forKey: .source)
            rev = (try? c.decode(String.self, forKey: .rev)) ?? ""
            from = try c.decode(Int64.self, forKey: .from)
            to = try c.decode(Int64.self, forKey: .to)
            version = (try? c.decode(Int64.self, forKey: .version)) ?? 0
            records = (try? c.decode(Int.self, forKey: .records)) ?? 0
            refused = (try? c.decode(Bool.self, forKey: .refused)) ?? false
        }
    }

    public static func key(_ date: String, _ kind: HealthKind) -> String { "\(date)|\(kind.rawValue)" }

    static func night(of key: String) -> String {
        String(key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
    }

    static func kind(of key: String) -> HealthKind? {
        let parts = key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let kind = HealthKind(rawValue: String(parts[1])), kinds.contains(kind) else { return nil }
        return kind
    }

    /// A list as it was kept, without what cannot be one of its entries.
    public static func sound(_ written: [String: Written]) -> [String: Written] {
        written.filter { isDate(night(of: $0.key)) && kind(of: $0.key) != nil && $0.value.to >= $0.value.from }
    }

    /// Nights older than `keep` days leave the list (they are never looked at again; their samples stay where they are).
    public static func prune(_ written: [String: Written], today: String, keep: Int = keepDays) -> [String: Written] {
        guard let oldest = day(today, minus: keep) else { return written }
        return written.filter { night(of: $0.key) >= oldest }
    }

    /// A version higher than the last one used for this night, and than any used before now.
    public static func nextVersion(before: Int64?, now: Int64) -> Int64 { max((before ?? 0) + 1, now) }

    // MARK: Which nights to write

    public enum Step: Equatable, Sendable {
        case write(date: String, kind: HealthKind, source: String, rev: String)
        /// The chosen source has nothing for this night any more (marked away, corrected): take back what was written.
        case remove(date: String, kind: HealthKind)

        public var date: String {
            switch self {
            case .write(let date, _, _, _), .remove(let date, _): return date
            }
        }
    }

    /// The kinds whose chosen source the server no longer offers at all (a ring taken off for good, the estimate switched off).
    public static func gone(_ listing: Listing, _ choices: [HealthKind: String]) -> Set<HealthKind> {
        Set(choices.filter { kind, src in !(listing.kinds[kind] ?? []).contains { $0.id == src } }.keys)
    }

    /// What a run has to do, newest night first. `choices`: kind → source, only the kinds that are on and that Apple
    /// Health allows writing. Only finished nights are touched. A night is written when nothing is written of it yet,
    /// when it was written from another source, or when its data changed (another rev); `again` writes every night
    /// that has something, whatever the list says (the person may have deleted it in the Health app). A kind whose
    /// source is not offered any more is left exactly as it is. A night Apple Health refused is not asked for again
    /// while its data and source are the same (only `again` does). `skip`: nights that already failed in this run;
    /// they wait for the next one.
    public static func plan(_ listing: Listing, choices: [HealthKind: String], written: [String: Written], again: Bool = false,
                            skip: Set<String> = []) -> [Step] {
        let stale = gone(listing, choices)
        var out: [Step] = []
        for n in listing.nights.sorted(by: { $0.date > $1.date }) where n.over && !skip.contains(n.date) {
            for kind in kinds {
                guard let src = choices[kind], !stale.contains(kind) else { continue }
                let w = written[key(n.date, kind)]
                if let rev = n.revs[kind]?[src] {
                    if again || w == nil || w?.source != src || w?.rev != rev { out.append(.write(date: n.date, kind: kind, source: src, rev: rev)) }
                } else if w != nil {
                    out.append(.remove(date: n.date, kind: kind))
                }
            }
        }
        return out
    }

    // MARK: Keeping the list

    /// Before anything of a night is deleted or saved: on the list as started, not finished.
    public static func started(_ written: [String: Written], _ k: String, source: String, range: Stretch, version: Int64, records: Int) -> [String: Written] {
        var out = written
        out[k] = Written(source: source, rev: "", from: range.start, to: range.end, version: version, records: records)
        return out
    }

    /// After the last sample of a night went in.
    public static func finished(_ written: [String: Written], _ k: String, rev: String) -> [String: Written] {
        guard var w = written[k] else { return written }
        var out = written
        w.rev = rev
        w.refused = false
        out[k] = w
        return out
    }

    /// Apple Health did not accept this night: on the list as refused, with the rev that was refused, so the same
    /// data is not tried again on every run. Nothing of it is in Apple Health.
    public static func refused(_ written: [String: Written], _ k: String, source: String, rev: String, version: Int64) -> [String: Written] {
        var out = written
        out[k] = Written(source: source, rev: rev, from: 0, to: 0, version: version, records: 0, refused: true)
        return out
    }

    /// How many nights of the kinds that are on Apple Health did not accept.
    public static func refusedNights(_ written: [String: Written], kinds on: Set<HealthKind>) -> Int {
        Set(written.filter { $0.value.refused && kind(of: $0.key).map(on.contains) == true }.keys.map(night(of:))).count
    }

    /// "Write again" writes every night whatever the list says. A run can stop before it got to all of them (the
    /// server gone, Apple Health saying "not now"), and the next run has no "again": so before the first night is
    /// touched, every listed night the plan is going to write goes back to "started". What the run does not reach is
    /// then done by the next one, as the page says ("It is tried again the next time you open the app").
    public static func askedAgain(_ written: [String: Written], _ steps: [Step]) -> [String: Written] {
        var out = written
        for step in steps {
            guard case .write(let date, let kind, _, _) = step else { continue }
            let k = key(date, kind)
            if let w = written[k], !w.started {
                out[k] = Written(source: w.source, rev: "", from: w.from, to: w.to, version: w.version, records: w.records)
            }
        }
        return out
    }

    /// Two runs can follow each other closely: the page writes as soon as a switch is on, and the app coming back to
    /// the front starts its quiet run. The second finds nothing to do, and its "Your nights were already written"
    /// would take the place of "Wrote sleep for 29 nights" a moment after that was said. So a run with nothing to do
    /// and no trouble (`idle`) leaves the last report standing when that one wrote or took back something (`did`)
    /// without trouble, less than `reportStandsFor` seconds ago.
    public static func reportStands(lastTs: Double, did: Bool, trouble: Bool, now: Double, idle: Bool) -> Bool {
        idle && did && !trouble && now >= lastTs && now - lastTs < reportStandsFor
    }

    public static let reportStandsFor: Double = 60

    // MARK: What was written for someone else

    /// Apple Health keeps one set of samples for this app, whoever they were written for. So when the phone becomes
    /// another person's, or works with another server (a handover that is not `keep`), and it wrote before
    /// (`everWritten`), those samples are someone else's: remembered here per kind, on top of what was remembered
    /// already (`others`). While any is left nothing is written and nothing can be chosen (mayChoose), so two
    /// people's nights never mix; nothing is deleted on its own either. The person removes them ("Remove",
    /// othersLeft). The first person coming back gets the same: their list is gone, so the phone cannot know the
    /// samples for theirs.
    public static func othersAfter(keep: Bool, others: Set<HealthKind>, everWritten: Set<HealthKind>) -> Set<HealthKind> {
        Set(kinds.filter { others.contains($0) || (!keep && everWritten.contains($0)) })
    }

    /// After "Remove" deleted the `removed` kinds: what is still someone else's (kinds it may no longer delete).
    public static func othersLeft(_ others: Set<HealthKind>, removed: Set<HealthKind>) -> Set<HealthKind> {
        Set(kinds.filter { others.contains($0) && !removed.contains($0) })
    }

    /// May these choices be kept? Not while samples of someone else are left; switching everything off always works.
    public static func mayChoose(others: Set<HealthKind>, _ choices: [HealthKind: String]) -> Bool { others.isEmpty || choices.isEmpty }

    /// Did `after` set a written night back to "started" that `before` had as written?
    public static func unsettledAny(_ before: [String: Written], _ after: [String: Written]) -> Bool {
        before.contains { k, w in w.done && after[k]?.done == false }
    }

    /// Nights written in a run, per kind: each night once, however often the run came back to it. `keys`: key(date, kind).
    public static func counted(_ keys: Set<String>) -> [HealthKind: Int] {
        var out: [HealthKind: Int] = [:]
        for kind in kinds {
            let n = keys.filter { self.kind(of: $0) == kind }.count
            if n > 0 { out[kind] = n }
        }
        return out
    }

    /// Should the next run look at the last 30 nights instead of the last week? `flag`: what is kept now (a choice
    /// changed since, or an earlier run left it). Yes while a night within those 30 is "started": a run stopped half
    /// way or a delete took its samples, and it may be older than a week. No once a run that looked at all 30 came
    /// through without trouble for the choices it began with; choices changed on the way keep it. A night Apple
    /// Health refused is not "started" and holds nothing up.
    public static func fullNext(flag: Bool, ranFull: Bool, error: Trouble?, sameChoices: Bool, written: [String: Written], today: String) -> Bool {
        if let oldest = day(today, minus: fullDays), written.contains(where: { $0.value.started && night(of: $0.key) >= oldest }) { return true }
        return ranFull && error == nil && sameChoices ? false : flag
    }

    /// What the chosen sources have, for the page: per kind how many of the finished nights in the list the chosen
    /// source has (`have`), and the kinds whose source has nothing for the newest finished night although that
    /// night has data from elsewhere (`late`: the bed maker has not scored it yet, a ring's account has not synced).
    public struct Outlook: Equatable, Sendable {
        public let have: [HealthKind: Int]
        public let late: Set<HealthKind>
    }

    public static func outlook(_ listing: Listing, _ choices: [HealthKind: String]) -> Outlook {
        let over = listing.nights.filter(\.over).sorted { $0.date > $1.date }
        let stale = gone(listing, choices)
        var have: [HealthKind: Int] = [:]
        var late: Set<HealthKind> = []
        for (kind, src) in choices {
            have[kind] = over.filter { $0.revs[kind]?[src] != nil }.count
            guard let newest = over.first else { continue }
            if !stale.contains(kind), newest.revs[kind]?[src] == nil, newest.revs.values.contains(where: { !$0.isEmpty }) { late.insert(kind) }
        }
        return Outlook(have: have, late: late)
    }

    /// After "Remove": the kinds this app may not write, which it therefore could not delete. `left`: kinds it knows
    /// it wrote (on the list, or ever written on this phone): those samples are still there. `unchecked`: the others:
    /// it could not look.
    public struct Leftover: Equatable, Sendable {
        public let left: [HealthKind]
        public let unchecked: [HealthKind]
        public init(left: [HealthKind], unchecked: [HealthKind]) {
            self.left = left
            self.unchecked = unchecked
        }
    }

    public static func leftover(allowed: Set<HealthKind>, listed: Set<HealthKind>, everWritten: Set<HealthKind>) -> Leftover {
        let no = kinds.filter { !allowed.contains($0) }
        return Leftover(left: no.filter { listed.contains($0) || everWritten.contains($0) },
                        unchecked: no.filter { !listed.contains($0) && !everWritten.contains($0) })
    }

    /// Deleting this app's samples of `kind` that begin inside a span can take samples of another listed night with
    /// it (only when the nights were cut differently when that one was written: the evening start was moved since).
    /// Those nights go back to "started", so they are written again.
    public static func unsettled(_ written: [String: Written], kind: HealthKind, spanStart: Int64, spanEnd: Int64, except: String) -> [String: Written] {
        var out = written
        for (k, w) in written where k != except && self.kind(of: k) == kind && w.done && w.from < spanEnd && w.to >= spanStart {
            var back = w
            back.rev = ""
            out[k] = back
        }
        return out
    }

    /// For the page: per kind, how many nights were written, the newest of them, and from which source.
    public struct Sum: Equatable, Sendable {
        public let nights: Int
        public let newest: String
        public let source: String
        public init(nights: Int, newest: String, source: String) {
            self.nights = nights
            self.newest = newest
            self.source = source
        }
    }

    public static func summary(_ written: [String: Written]) -> [HealthKind: Sum] {
        var out: [HealthKind: Sum] = [:]
        for kind in kinds {
            let mine = written.filter { self.kind(of: $0.key) == kind && $0.value.done }
            guard let newest = mine.keys.max(), let last = mine[newest] else { continue }
            out[kind] = Sum(nights: mine.count, newest: night(of: newest), source: last.source)
        }
        return out
    }

    // MARK: Days

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return c
    }()

    private static func date(_ s: String) -> Date? {
        let p = s.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[0].count == 4, p[1].count == 2, p[2].count == 2,
              p.allSatisfy({ $0.allSatisfy { $0 >= "0" && $0 <= "9" } }),
              let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]) else { return nil }
        let c = DateComponents(calendar: utc, timeZone: utc.timeZone, year: y, month: m, day: d)
        return c.isValidDate ? c.date : nil
    }

    private static func text(_ date: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// "2026-11-05": a night's date as the server writes it.
    public static func isDate(_ s: String) -> Bool { date(s) != nil }

    /// The day `days` before one.
    public static func day(_ s: String, minus days: Int) -> String? {
        guard let d = date(s), let before = utc.date(byAdding: .day, value: -days, to: d) else { return nil }
        return text(before)
    }

    /// The day a moment falls on, for a phone that has heard of no night yet.
    public static func day(at now: Double) -> String { text(Date(timeIntervalSince1970: now)) }
}

/// Everything about writing that is kept on the phone. It belongs to `owner`: for anyone else it is emptied, except
/// `wrote`, the kinds this phone has ever written (whoever for), which "Remove" goes by when the list is gone, and
/// `others`, the kinds it wrote for someone else than the person it works for now (HealthWrite.othersAfter).
public struct HealthWriteLedger: Codable, Equatable, Sendable {
    public var owner: HealthOwner?
    /// kind → source, for the kinds that are on.
    public var choices: [HealthKind: String] = [:]
    public var written: [String: HealthWrite.Written] = [:]
    public var report: HealthWrite.Report?
    /// The next run looks at the last 30 nights.
    public var full = false
    public var wrote: Set<HealthKind> = []
    /// Kinds written for another person or server, still in Apple Health: nothing is written until they are removed.
    public var others: Set<HealthKind> = []

    public init() {}

    enum CodingKeys: String, CodingKey { case owner, choices, written, report, full, wrote, others }

    private static func kinds(_ kept: [String]?) -> Set<HealthKind> {
        Set((kept ?? []).compactMap { HealthKind(rawValue: $0) }.filter(HealthWrite.kinds.contains))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        owner = (try? c.decodeIfPresent(HealthOwner.self, forKey: .owner)) ?? nil
        let chosen = (try? c.decodeIfPresent([String: String].self, forKey: .choices)) ?? [:]
        for kind in HealthWrite.kinds {
            if let src = chosen[kind.rawValue], !src.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { choices[kind] = src }
        }
        written = HealthWrite.sound((try? c.decodeIfPresent([String: HealthWrite.Written].self, forKey: .written)) ?? [:])
        report = (try? c.decodeIfPresent(HealthWrite.Report.self, forKey: .report)) ?? nil
        full = (try? c.decodeIfPresent(Bool.self, forKey: .full)) ?? false
        wrote = Self.kinds((try? c.decodeIfPresent([String].self, forKey: .wrote)) ?? nil)
        others = Self.kinds((try? c.decodeIfPresent([String].self, forKey: .others)) ?? nil)
        if owner == nil {                                                   // nobody's: nothing of it counts
            choices = [:]
            written = [:]
            report = nil
            full = false
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(owner, forKey: .owner)
        try c.encode(Dictionary(uniqueKeysWithValues: choices.map { ($0.key.rawValue, $0.value) }), forKey: .choices)
        try c.encode(written, forKey: .written)
        try c.encodeIfPresent(report, forKey: .report)
        try c.encode(full, forKey: .full)
        try c.encode(wrote.map(\.rawValue).sorted(), forKey: .wrote)
        try c.encode(others.map(\.rawValue).sorted(), forKey: .others)
    }

    /// What is left for another person, or on another server: the note of what this phone ever wrote, which is
    /// someone else's from now on.
    public func emptied() -> HealthWriteLedger {
        var out = HealthWriteLedger()
        out.wrote = wrote
        out.others = HealthWrite.othersAfter(keep: false, others: others, everWritten: wrote)
        return out
    }

    /// The choices after the person changed them. A changed choice makes the next run look at the last 30 nights.
    public mutating func choose(_ now: [HealthKind: String]) {
        let clean = now.filter { HealthWrite.kinds.contains($0.key) && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if clean.isEmpty { full = false } else if clean != choices { full = true }
        choices = clean
    }
}

extension HealthWrite {
    /// What one run did, kept for the page.
    public struct Report: Codable, Equatable, Sendable {
        /// When it ended, in seconds since 1970.
        public var ts: Double
        /// Nights written, per kind.
        public var nights: [HealthKind: Int] = [:]
        /// Nights of which something was taken back.
        public var removed = 0
        public var failed = 0
        public var gone: [HealthKind] = []
        public var full = false
        public var error: Trouble?
        public var have: [HealthKind: Int]?
        public var late: [HealthKind] = []

        public init(ts: Double) { self.ts = ts }

        enum CodingKeys: String, CodingKey { case ts, nights, removed, failed, gone, full, error, have, late }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ts = try c.decode(Double.self, forKey: .ts)
            nights = Report.counts((try? c.decodeIfPresent([String: Int].self, forKey: .nights)) ?? nil) ?? [:]
            removed = (try? c.decodeIfPresent(Int.self, forKey: .removed)) ?? 0
            failed = (try? c.decodeIfPresent(Int.self, forKey: .failed)) ?? 0
            gone = Report.kinds((try? c.decodeIfPresent([String].self, forKey: .gone)) ?? nil)
            full = (try? c.decodeIfPresent(Bool.self, forKey: .full)) ?? false
            error = (try? c.decodeIfPresent(Trouble.self, forKey: .error)) ?? nil
            have = Report.counts((try? c.decodeIfPresent([String: Int].self, forKey: .have)) ?? nil)
            late = Report.kinds((try? c.decodeIfPresent([String].self, forKey: .late)) ?? nil)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(ts, forKey: .ts)
            try c.encode(Report.plain(nights), forKey: .nights)
            try c.encode(removed, forKey: .removed)
            try c.encode(failed, forKey: .failed)
            try c.encode(gone.map(\.rawValue), forKey: .gone)
            try c.encode(full, forKey: .full)
            try c.encodeIfPresent(error, forKey: .error)
            try c.encodeIfPresent(have.map(Report.plain), forKey: .have)
            try c.encode(late.map(\.rawValue), forKey: .late)
        }

        private static func counts(_ kept: [String: Int]?) -> [HealthKind: Int]? {
            guard let kept else { return nil }
            var out: [HealthKind: Int] = [:]
            for (k, n) in kept { if let kind = HealthKind(rawValue: k) { out[kind] = n } }
            return out
        }
        private static func kinds(_ kept: [String]?) -> [HealthKind] { (kept ?? []).compactMap { HealthKind(rawValue: $0) } }
        private static func plain(_ counts: [HealthKind: Int]) -> [String: Int] {
            Dictionary(uniqueKeysWithValues: counts.map { ($0.key.rawValue, $0.value) })
        }
    }
}
