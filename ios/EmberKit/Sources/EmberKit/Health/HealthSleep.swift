import Foundation

/// Makes nights of sleep stages out of the many small samples Apple Health keeps, so that no minute is counted twice
/// however many watches, rings and apps were watching.
public enum HealthSleep {
    /// HealthKit's own numbers (`HKCategoryValueSleepAnalysis`).
    public enum Value: Int, Sendable {
        case inBed = 0, asleep = 1, awake = 2, core = 3, deep = 4, rem = 5
    }

    public enum Stage: String, Hashable, Sendable {
        case awake, light, deep, rem
    }

    public struct Piece: Hashable, Sendable {
        public var start: Double
        public var end: Double
        public var stage: Stage
        public init(_ start: Double, _ end: Double, _ stage: Stage) {
            self.start = start
            self.end = end
            self.stage = stage
        }
    }

    /// One stretch of sleep from one device, its pieces in order and never on top of each other.
    public struct Night: Hashable, Sendable {
        public var device: String
        var rank: Int
        public var pieces: [Piece]
        public var start: Double { pieces.first?.start ?? 0 }
        public var end: Double { pieces.last?.end ?? 0 }
        var asleep: Double { pieces.reduce(0) { $0 + ($1.stage == .awake ? 0 : $1.end - $1.start) } }
    }

    public struct Span: Hashable, Sendable {
        public var start: Double
        public var end: Double
        public init(_ start: Double, _ end: Double) {
            self.start = start
            self.end = end
        }
    }

    /// A night the server has: where it lay and what was in it.
    public struct Sent: Codable, Hashable, Sendable {
        public var start: Double
        public var end: Double
        public var print: String
    }

    /// Samples of one device further apart than this belong to two sleeps.
    static let gap: Double = 2 * 3600

    // MARK: One device

    /// Each device's own sleeps: the ones with stages, and the times of those that only say "asleep". Being in bed is
    /// not sleep, so those samples (the phone's sleep schedule writes them) count for nothing.
    static func nights(_ samples: [HealthSample]) -> (staged: [Night], plain: [Span]) {
        var staged: [Night] = [], plain: [Span] = []
        let asleep = samples.filter { $0.end > $0.start && (value($0) ?? .inBed) != .inBed }
        for list in Dictionary(grouping: asleep, by: \.source.id).values {
            for sleep in together(list) {
                let values = Set(sleep.compactMap(value))
                if !values.isDisjoint(with: [.core, .deep, .rem]) {
                    let pieces = flat(sleep)
                    if let source = sleep.first?.source, !pieces.isEmpty {
                        staged.append(Night(device: source.device, rank: source.rank, pieces: pieces))
                    }
                } else if values.contains(.asleep) {
                    plain.append(Span(sleep.map(\.start).min() ?? 0, sleep.map(\.end).max() ?? 0))
                }
            }
        }
        return (staged.sorted { ($0.rank, $0.device, $0.start) < ($1.rank, $1.device, $1.start) }, plain)
    }

    static func value(_ s: HealthSample) -> Value? { s.value.isFinite ? Value(rawValue: Int(s.value.rounded())) : nil }

    private static func together(_ samples: [HealthSample]) -> [[HealthSample]] {
        var out: [[HealthSample]] = []
        var end = -Double.infinity
        for s in samples.sorted(by: { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }) {
            if s.start - end > gap { out.append([]) }
            out[out.count - 1].append(s)
            end = max(end, s.end)
        }
        return out
    }

    /// One device's samples without overlaps. A stage counts more than a plain "asleep" over the same minutes, and of
    /// two stages the one that began last. "Asleep" without a stage is light sleep, as the server takes it from others.
    private static func flat(_ samples: [HealthSample]) -> [Piece] {
        let list = samples.map { (start: $0.start.rounded(), end: $0.end.rounded(), value: value($0) ?? .asleep) }.filter { $0.end > $0.start }
        let edges = Set(list.flatMap { [$0.start, $0.end] }).sorted()
        var out: [Piece] = []
        for (a, b) in zip(edges, edges.dropFirst()) {
            let over = list.filter { $0.start <= a && $0.end >= b }
            guard let top = over.max(by: { (($0.value == .asleep ? 0 : 1), $0.start) < (($1.value == .asleep ? 0 : 1), $1.start) }) else { continue }
            let stage: Stage
            switch top.value {
            case .awake: stage = .awake
            case .deep: stage = .deep
            case .rem: stage = .rem
            default: stage = .light
            }
            if let last = out.last, last.end == a, last.stage == stage { out[out.count - 1].end = b } else { out.append(Piece(a, b, stage)) }
        }
        return out
    }

    // MARK: Several devices

    /// One device for each sleep: a watch or ring before other apps before the phone, then the one that saw most
    /// sleep. Another device's sleep that lies mostly under a chosen one is the same sleep and is left out; one that
    /// lies mostly outside (the watch ran empty) fills only the time nothing chosen covers.
    static func chosen(_ all: [Night]) -> [Night] {
        let order = all.sorted { ($0.rank, -$0.asleep, $0.start, $0.device) < ($1.rank, -$1.asleep, $1.start, $1.device) }
        var kept: [Night] = []
        for night in order {
            let free = outside(Span(night.start, night.end), kept)
            let covered = night.end - night.start - free.reduce(0) { $0 + $1.end - $1.start }
            guard covered <= 0.5 * (night.end - night.start) else { continue }
            for span in free {
                let part = Night(device: night.device, rank: night.rank, pieces: cut(night.pieces, to: span))
                if part.asleep > 0 { kept.append(part) }
            }
        }
        return kept.sorted { $0.start < $1.start }
    }

    /// The parts of a span that none of these nights lie over.
    private static func outside(_ span: Span, _ nights: [Night]) -> [Span] {
        var out: [Span] = []
        var from = span.start
        for n in nights.sorted(by: { $0.start < $1.start }) where n.end > span.start && n.start < span.end {
            if n.start > from { out.append(Span(from, n.start)) }
            from = max(from, n.end)
        }
        if span.end > from { out.append(Span(from, span.end)) }
        return out
    }

    private static func cut(_ pieces: [Piece], to span: Span) -> [Piece] {
        pieces.compactMap { p in
            let a = max(p.start, span.start), b = min(p.end, span.end)
            return b > a ? Piece(a, b, p.stage) : nil
        }
    }

    /// The server replaces only what begins inside the night it is sent. When an earlier choice for the same sleep
    /// reached further (the ring's night came first, the watch's an hour later), its ends would stay behind under the
    /// new night, so the night goes out over all of that time: the chosen device's stages, and at the ends what the
    /// other device saw there.
    static func replacing(_ sent: [Sent], with kept: [Night], from all: [Night]) -> [Night] {
        var out: [Night] = []
        for (i, night) in kept.enumerated() {
            let before = sent.filter { $0.start < night.end && $0.end > night.start }
            let from = max(out.last?.end ?? -.infinity, min(night.start, before.map(\.start).min() ?? night.start))
            let to = min(i + 1 < kept.count ? kept[i + 1].start : .infinity, max(night.end, before.map(\.end).max() ?? night.end))
            var full = night
            if from < night.start { full.pieces = fill(Span(from, night.start), all) + full.pieces }
            if to > night.end { full.pieces += fill(Span(night.end, to), all) }
            out.append(full)
        }
        return out
    }

    private static func fill(_ span: Span, _ all: [Night]) -> [Piece] {
        let parts = all.map { cut($0.pieces, to: span) }
        return parts.max { $0.reduce(0) { $0 + $1.end - $1.start } < $1.reduce(0) { $0 + $1.end - $1.start } } ?? []
    }

    /// Sleeps without stages that no chosen night covers, each night once.
    static func bare(_ plain: [Span], _ kept: [Night]) -> [Span] {
        var out: [Span] = []
        for s in plain.sorted(by: { $0.start < $1.start }) {
            let free = outside(s, kept).reduce(0) { $0 + $1.end - $1.start }
            guard free > 0.5 * (s.end - s.start) else { continue }
            if let last = out.last, s.start - last.end <= gap { out[out.count - 1].end = max(last.end, s.end) } else { out.append(s) }
        }
        return out
    }

    /// Two nights with the same print are the same night.
    static func print(_ night: Night) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        let text = night.device + night.pieces.map { "|\(Int64($0.start))-\(Int64($0.end))\($0.stage.rawValue)" }.joined()
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return String(hash, radix: 16)
    }
}

/// Apple Watch measures the wrist all night and keeps one number for it, in °C. By itself that says little (a loose
/// strap reads low), so the Health app shows it against the person's usual, and so does the server.
public enum HealthTemps {
    /// Nights of the same watch before one can be compared (the Health app waits for about as many).
    public static let needed = 5
    static let usualOver: Double = 30 * 86400

    struct Night: Hashable { var end: Double; var value: Double; var source: HealthSource }

    /// One number a night for each watch: of two that end within half a day, the longer one.
    static func nights(_ samples: [HealthSample]) -> [[Night]] {
        Dictionary(grouping: samples.filter { $0.value.isFinite }, by: \.source.id).values.map { list in
            var out: [HealthSample] = []
            for s in list.sorted(by: { ($0.end, $0.id) < ($1.end, $1.id) }) {
                if let last = out.last, s.end - last.end < 12 * 3600 {
                    if s.end - s.start > last.end - last.start { out[out.count - 1] = s }
                } else { out.append(s) }
            }
            return out.map { Night(end: $0.end.rounded(), value: $0.value, source: $0.source) }
        }
    }

    /// How much warmer or cooler each night was than the middle one of that watch's nights in the 30 days before.
    static func compared(_ samples: [HealthSample]) -> [(t: Double, v: Double, device: String)] {
        nights(samples).flatMap { list in
            list.compactMap { night -> (t: Double, v: Double, device: String)? in
                let before = list.filter { $0.end < night.end && $0.end >= night.end - usualOver }.map(\.value).sorted()
                guard before.count >= needed else { return nil }
                let n = before.count
                let usual = n % 2 == 1 ? before[n / 2] : (before[n / 2 - 1] + before[n / 2]) / 2
                return (t: night.end, v: ((night.value - usual) * 100).rounded() / 100, device: night.source.device)
            }
        }.sorted { $0.t < $1.t }
    }
}
