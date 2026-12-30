import Foundation

// MARK: - Outbound server request payloads

/// One `POST /api/people/{pid}/wearable` request batch.
public struct WearableBatch: Hashable, Sendable {
    public var kind: HealthKind
    public var device: String
    public var metric: String
    public var points: [[Double]]
    public var unit: String?
    public var relative: Bool?
    public var sampleUUIDs: [String: Double]

    public init(
        kind: HealthKind,
        device: String,
        metric: String,
        points: [[Double]],
        unit: String? = nil,
        relative: Bool? = nil,
        sampleUUIDs: [String: Double] = [:]
    ) {
        self.kind = kind
        self.device = device
        self.metric = metric
        self.points = points
        self.unit = unit
        self.relative = relative
        self.sampleUUIDs = sampleUUIDs
    }

    public func path(for personId: String) -> String {
        "/api/people/\(personId)/wearable"
    }

    /// Exact JSON body accepted by `core/embertide/autopilot_api.py` (`WearableBody`).
    public var jsonBody: JSONValue {
        var obj: [String: JSONValue] = [
            "device": .string(device),
            "metric": .string(metric),
            "platform": .string("ios"),
            "points": .array(points.map { .array($0.map { .number($0) }) }),
        ]
        if let unit { obj["unit"] = .string(unit) }
        if let relative { obj["relative"] = .bool(relative) }
        return .object(obj)
    }
}

/// One sleep stage segment in `POST /api/people/{pid}/stages`.
public struct StageSegmentPayload: Codable, Hashable, Sendable {
    public var start: Double
    public var end: Double
    public var stage: HealthSleepStage

    public init(start: Double, end: Double, stage: HealthSleepStage) {
        self.start = start
        self.end = end
        self.stage = stage
    }
}

/// One `POST /api/people/{pid}/stages` request batch (one picked night or nap).
public struct StagesBatch: Hashable, Sendable {
    /// Stable identifier for tracking whether this session changed since last sent.
    public var sessionKey: String
    /// Deterministic fingerprint of this session's stage segments.
    public var fingerprint: String
    public var device: String
    public var source: String
    public var label: String
    public var start: Date
    public var end: Date
    public var segments: [StageSegmentPayload]
    public var sampleUUIDs: [String: Double]

    public init(
        sessionKey: String,
        fingerprint: String,
        device: String,
        source: String = "apple-health",
        label: String,
        start: Date,
        end: Date,
        segments: [StageSegmentPayload],
        sampleUUIDs: [String: Double] = [:]
    ) {
        self.sessionKey = sessionKey
        self.fingerprint = fingerprint
        self.device = device
        self.source = source
        self.label = label
        self.start = start
        self.end = end
        self.segments = segments
        self.sampleUUIDs = sampleUUIDs
    }

    public func path(for personId: String) -> String {
        "/api/people/\(personId)/stages"
    }

    /// Exact JSON body accepted by `core/embertide/studio_api.py` (`StagesBody`).
    public var jsonBody: JSONValue {
        .object([
            "source": .string(source),
            "label": .string(label),
            "segments": .array(segments.map { seg in
                .object([
                    "start": .number(seg.start),
                    "end": .number(seg.end),
                    "stage": .string(seg.stage.rawValue),
                ])
            }),
        ])
    }
}

// MARK: - Build outputs

/// Everything produced locally from raw samples before hitting the network.
public struct PreparedKindPayload: Hashable, Sendable {
    public var kind: HealthKind
    public var readCount: Int
    public var detail: [HealthTallyDetail]
    public var wearableBatches: [WearableBatch]
    public var stageBatches: [StagesBatch]
    public var unchangedSessions: [String: String]
    public var copiesSkipped: Int
    public var copyAppNames: [String]
    public var sessionsWithoutStages: Int

    public init(
        kind: HealthKind,
        readCount: Int = 0,
        detail: [HealthTallyDetail] = [],
        wearableBatches: [WearableBatch] = [],
        stageBatches: [StagesBatch] = [],
        unchangedSessions: [String: String] = [:],
        copiesSkipped: Int = 0,
        copyAppNames: [String] = [],
        sessionsWithoutStages: Int = 0
    ) {
        self.kind = kind
        self.readCount = readCount
        self.detail = detail
        self.wearableBatches = wearableBatches
        self.stageBatches = stageBatches
        self.unchangedSessions = unchangedSessions
        self.copiesSkipped = copiesSkipped
        self.copyAppNames = copyAppNames
        self.sessionsWithoutStages = sessionsWithoutStages
    }
}

// MARK: - Payload builder, deduplication & sleep-stage merger

/// Converts plain `HealthSample` values into server-ready `/wearable` and `/stages` batches.
/// Mirrors Android's `HealthSync.kt` and `HealthMerge.kt`, plus iOS-specific handling for sleep stages,
/// Watch-over-iPhone hourly totals, SpO2 fractions, and nightly sleeping wrist temperature.
public enum HealthPayloadBuilder {
    /// Maximum points per `/wearable` request (matches `HealthSync.kt` CHUNK = 20000; server cap is 50000).
    public static let wearableChunkSize = 20_000
    /// Maximum segments per `/stages` request (server cap is 5000 and body cap is 512 KB).
    public static let stagesChunkSize = 4_000
    /// Copy-app timestamp match tolerance in seconds (matches `HealthMerge.COPY_S = 30.0`).
    public static let copyToleranceSeconds = 30.0
    /// Seconds in one hour.
    public static let hourSeconds = 3600.0
    /// Maximum gap between stage samples in the same sleep session (2 hours).
    public static let sleepSessionGapSeconds = 2.0 * 3600.0
    /// Maximum single stage segment duration accepted by the server (`studio_api.py`: `12 * 3600`).
    public static let maxStageSegmentSeconds = 12.0 * 3600.0

    /// Builds outbound request batches for a single `HealthKind`.
    public static func prepare(
        kind: HealthKind,
        samples: [HealthSample],
        now: Date,
        queryFrom: Date,
        sentUUIDs: [String: Double] = [:],
        sentSessions: [String: String] = [:],
        full: Bool = false
    ) -> PreparedKindPayload {
        // Only consider samples matching this kind, deduplicating exact UUID repeats in the input first.
        var seenInputUUIDs = Set<String>()
        let filtered = samples.filter { s in
            guard s.kind == kind else { return false }
            if !s.uuid.isEmpty {
                return seenInputUUIDs.insert(s.uuid).inserted
            }
            return true
        }

        if kind == .sleep {
            return prepareSleep(
                samples: filtered,
                sentSessions: sentSessions,
                full: full
            )
        }

        return prepareMetric(
            kind: kind,
            samples: filtered,
            now: now,
            queryFrom: queryFrom,
            sentUUIDs: sentUUIDs,
            full: full
        )
    }

    // MARK: - Metric preparation

    private struct MetricPoint {
        var t: Double
        var v: Double
        var uuid: String
    }

    private struct SeriesKey: Hashable {
        var metric: String
        var device: String
        var sourceId: String
        var relative: Bool
    }

    private struct MutableSeries {
        var key: SeriesKey
        var fromCopyApp: Bool
        var isWatch: Bool
        var isPhone: Bool
        var points: [MetricPoint] = []
    }

    private static func prepareMetric(
        kind: HealthKind,
        samples: [HealthSample],
        now: Date,
        queryFrom: Date,
        sentUUIDs: [String: Double],
        full: Bool
    ) -> PreparedKindPayload {
        guard let metric = kind.serverMetric else { return PreparedKindPayload(kind: kind) }

        // For non-hourly metrics, skip UUIDs already accepted by the server unless doing a full re-import.
        let candidates: [HealthSample]
        if kind.isHourlyCumulative || full {
            candidates = samples
        } else {
            candidates = samples.filter { $0.uuid.isEmpty || sentUUIDs[$0.uuid] == nil }
        }

        var readCount = 0
        var tallies: [String: (records: Int, samples: Int, firstMs: Int64, lastMs: Int64)] = [:]
        var tallyOrder: [String] = []

        func recordTally(origin: String, start: Date, end: Date) {
            let sMs = Int64((start.timeIntervalSince1970 * 1000.0).rounded())
            let eMs = Int64((end.timeIntervalSince1970 * 1000.0).rounded())
            if var existing = tallies[origin] {
                existing.records += 1
                existing.samples += 1
                existing.firstMs = min(existing.firstMs, sMs)
                existing.lastMs = max(existing.lastMs, eMs)
                tallies[origin] = existing
            } else {
                tallyOrder.append(origin)
                tallies[origin] = (1, 1, sMs, eMs)
            }
        }

        // For hourly cumulative metrics (steps, active_kcal), prefer Apple Watch over iPhone per hour
        // so simultaneous iPhone + Watch recordings are never double-counted.
        let effectiveCandidates: [HealthSample]
        if kind.isHourlyCumulative {
            effectiveCandidates = deduplicateHourlyPhoneVsWatch(candidates)
        } else {
            effectiveCandidates = candidates
        }

        var seriesMap: [SeriesKey: MutableSeries] = [:]
        var seriesOrder: [SeriesKey] = []

        func ensureSeries(for s: HealthSample, relative: Bool = false) -> SeriesKey {
            let dev = HealthSourceClassifier.deviceLabel(
                sourceId: s.sourceId,
                productType: s.productType,
                deviceName: s.deviceName
            )
            let key = SeriesKey(metric: metric, device: dev, sourceId: s.sourceId, relative: relative)
            if seriesMap[key] == nil {
                seriesOrder.append(key)
                seriesMap[key] = MutableSeries(
                    key: key,
                    fromCopyApp: HealthSourceClassifier.isCopyApp(s.sourceId),
                    isWatch: HealthSourceClassifier.isAppleWatch(
                        sourceId: s.sourceId,
                        productType: s.productType,
                        deviceName: s.deviceName
                    ),
                    isPhone: HealthSourceClassifier.isPhoneSource(
                        sourceId: s.sourceId,
                        productType: s.productType,
                        deviceName: s.deviceName
                    )
                )
            }
            return key
        }

        let nowSec = now.timeIntervalSince1970
        let qFromSec = queryFrom.timeIntervalSince1970

        for s in effectiveCandidates {
            let dev = HealthSourceClassifier.deviceLabel(
                sourceId: s.sourceId,
                productType: s.productType,
                deviceName: s.deviceName
            )

            switch kind {
            case .hr, .hrv, .respRate, .restingHr:
                guard s.value.isFinite else { continue }
                readCount += 1
                recordTally(origin: dev, start: s.start, end: s.end)
                let k = ensureSeries(for: s)
                seriesMap[k]?.points.append(MetricPoint(t: s.start.timeIntervalSince1970, v: s.value, uuid: s.uuid))

            case .spo2:
                guard s.value.isFinite else { continue }
                readCount += 1
                recordTally(origin: dev, start: s.start, end: s.end)
                // HealthKit reports oxygen saturation as a 0.0...1.0 fraction; server expects 50...100.
                let pct = (s.value * 1000.0).rounded() / 10.0
                let k = ensureSeries(for: s)
                seriesMap[k]?.points.append(MetricPoint(t: s.start.timeIntervalSince1970, v: pct, uuid: s.uuid))

            case .skinTemp:
                guard s.value.isFinite else { continue }
                readCount += 1
                recordTally(origin: dev, start: s.start, end: s.end)
                let isRel = s.isRelative ?? (abs(s.value) <= 5.0)
                // Nightly sleeping wrist temp spans bedtime..wake; midpoint lands inside the bed night.
                let ts = s.end > s.start
                    ? (s.start.timeIntervalSince1970 + s.end.timeIntervalSince1970) / 2.0
                    : s.start.timeIntervalSince1970
                let k = ensureSeries(for: s, relative: isRel)
                seriesMap[k]?.points.append(MetricPoint(t: ts, v: s.value, uuid: s.uuid))

            case .bodyTemp:
                guard s.value.isFinite else { continue }
                readCount += 1
                recordTally(origin: dev, start: s.start, end: s.end)
                let k = ensureSeries(for: s)
                seriesMap[k]?.points.append(MetricPoint(t: s.start.timeIntervalSince1970, v: s.value, uuid: s.uuid))

            case .exercise:
                let durationMin: Double
                if s.end > s.start {
                    durationMin = (s.end.timeIntervalSince1970 - s.start.timeIntervalSince1970) / 60.0
                } else {
                    durationMin = s.value
                }
                guard durationMin.isFinite else { continue }
                readCount += 1
                recordTally(origin: dev, start: s.start, end: s.end)
                if durationMin > 0 {
                    let rounded = (durationMin * 10.0).rounded() / 10.0
                    let k = ensureSeries(for: s)
                    seriesMap[k]?.points.append(MetricPoint(t: s.end.timeIntervalSince1970, v: rounded, uuid: s.uuid))
                }

            case .steps, .activeKcal:
                guard s.value.isFinite, s.value >= 0 else { continue }
                readCount += 1
                recordTally(origin: dev, start: s.start, end: s.end)
                let bucketEnd = ceil(s.end.timeIntervalSince1970 / hourSeconds) * hourSeconds
                // Only complete hours strictly inside the query window (matches HealthSync.kt `hourly`).
                guard bucketEnd <= nowSec, bucketEnd - hourSeconds >= qFromSec + hourSeconds else { continue }
                let k = ensureSeries(for: s)
                seriesMap[k]?.points.append(MetricPoint(t: bucketEnd, v: s.value, uuid: s.uuid))

            case .caffeine:
                guard s.value.isFinite, s.value > 0 else { continue }
                readCount += 1
                recordTally(origin: dev, start: s.start, end: s.end)
                let k = ensureSeries(for: s)
                seriesMap[k]?.points.append(MetricPoint(t: s.start.timeIntervalSince1970, v: s.value, uuid: s.uuid))

            case .weight:
                guard s.value.isFinite, s.value > 0 else { continue }
                readCount += 1
                recordTally(origin: dev, start: s.start, end: s.end)
                let rounded = (s.value * 10.0).rounded() / 10.0
                let k = ensureSeries(for: s)
                seriesMap[k]?.points.append(MetricPoint(t: s.start.timeIntervalSince1970, v: rounded, uuid: s.uuid))

            case .sleep:
                break
            }
        }

        // Collapse hourly cumulative series into one point per hour (summing all samples in that hour).
        if kind.isHourlyCumulative {
            for key in seriesOrder {
                guard var ser = seriesMap[key], !ser.points.isEmpty else { continue }
                var byHour: [Double: Double] = [:]
                for p in ser.points {
                    byHour[p.t, default: 0.0] += p.v
                }
                ser.points = byHour
                    .sorted { $0.key < $1.key }
                    .map { (hour, sum) in
                        let clean = kind == .steps ? sum.rounded() : (sum * 10.0).rounded() / 10.0
                        return MetricPoint(t: hour, v: clean, uuid: "")
                    }
                seriesMap[key] = ser
            }
        }

        // Drop copy-app points within 30 s of an original app's point (matches HealthMerge.dropCopies).
        let copyAppNames = Array(Set(seriesOrder.compactMap { k -> String? in
            guard let ser = seriesMap[k], ser.fromCopyApp else { return nil }
            return ser.key.device
        })).sorted()

        let originals = seriesOrder
            .compactMap { seriesMap[$0] }
            .filter { !$0.fromCopyApp }
            .flatMap { $0.points.map(\.t) }
            .sorted()

        var copiesSkipped = 0
        if !originals.isEmpty {
            for key in seriesOrder {
                guard var ser = seriesMap[key], ser.fromCopyApp else { continue }
                let before = ser.points.count
                ser.points.removeAll { hasNear(sorted: originals, target: $0.t, tolerance: copyToleranceSeconds) }
                copiesSkipped += before - ser.points.count
                seriesMap[key] = ser
            }
        }

        // Build sorted, intra-batch deduplicated, chunked WearableBatch items.
        var batches: [WearableBatch] = []
        for key in seriesOrder {
            guard var ser = seriesMap[key], !ser.points.isEmpty else { continue }
            ser.points.sort { $0.t < $1.t }

            // Intra-batch dedup on (rounded second, 0.1-rounded value) for non-hourly metrics.
            var deduped: [MetricPoint] = []
            var seenPair = Set<String>()
            for p in ser.points {
                let pairKey = "\(Int64(p.t.rounded()))|\(Int64((p.v * 10.0).rounded()))"
                if seenPair.insert(pairKey).inserted {
                    deduped.append(p)
                }
            }

            let unit: String? = (metric == "skin_temp" || metric == "body_temp") ? "C" : nil
            let relative: Bool? = metric == "skin_temp" ? key.relative : nil

            for startIdx in stride(from: 0, to: deduped.count, by: wearableChunkSize) {
                let slice = deduped[startIdx..<min(startIdx + wearableChunkSize, deduped.count)]
                var uuids: [String: Double] = [:]
                for p in slice where !p.uuid.isEmpty {
                    uuids[p.uuid] = p.t
                }
                batches.append(WearableBatch(
                    kind: kind,
                    device: key.device,
                    metric: metric,
                    points: slice.map { [$0.t, $0.v] },
                    unit: unit,
                    relative: relative,
                    sampleUUIDs: uuids
                ))
            }
        }

        let details = tallyOrder.compactMap { origin -> HealthTallyDetail? in
            guard let t = tallies[origin] else { return nil }
            return HealthTallyDetail(
                kind: kind.readKey,
                from: origin,
                records: t.records,
                samples: t.samples,
                firstMs: t.firstMs,
                lastMs: t.lastMs
            )
        }

        return PreparedKindPayload(
            kind: kind,
            readCount: readCount,
            detail: details,
            wearableBatches: batches,
            copiesSkipped: copiesSkipped,
            copyAppNames: copyAppNames
        )
    }

    /// For hourly cumulative metrics (`steps`, `active_kcal`), when both Apple Watch and iPhone record in the
    /// same hour, keep the Watch's samples for that hour and drop iPhone's so activity isn't double-counted.
    private static func deduplicateHourlyPhoneVsWatch(_ samples: [HealthSample]) -> [HealthSample] {
        var watchHours = Set<Int64>()
        for s in samples where HealthSourceClassifier.isAppleWatch(
            sourceId: s.sourceId,
            productType: s.productType,
            deviceName: s.deviceName
        ) {
            let h = Int64(ceil(s.end.timeIntervalSince1970 / hourSeconds))
            watchHours.insert(h)
        }
        guard !watchHours.isEmpty else { return samples }
        return samples.filter { s in
            if HealthSourceClassifier.isPhoneSource(
                sourceId: s.sourceId,
                productType: s.productType,
                deviceName: s.deviceName
            ) {
                let h = Int64(ceil(s.end.timeIntervalSince1970 / hourSeconds))
                return !watchHours.contains(h)
            }
            return true
        }
    }

    /// Binary search check: is there any value in `sorted` within `tolerance` of `target`?
    public static func hasNear(sorted: [Double], target: Double, tolerance: Double) -> Bool {
        var lo = 0
        var hi = sorted.count
        let lowerBound = target - tolerance
        while lo < hi {
            let mid = (lo + hi) / 2
            if sorted[mid] < lowerBound {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo < sorted.count && sorted[lo] <= target + tolerance
    }

    // MARK: - Sleep stages merging & Watch-over-Phone picking

    private struct RawStageItem {
        var start: Double
        var end: Double
        var sleepValue: HealthSleepValue
        var stage: HealthSleepStage
        var uuid: String
    }

    private struct CandidateSleepSession {
        var sourceId: String
        var device: String
        var priority: Int
        var hasDetailedStages: Bool
        var start: Double
        var end: Double
        var segments: [StageSegmentPayload]
        var uuids: [String: Double]
    }

    private static func prepareSleep(
        samples: [HealthSample],
        sentSessions: [String: String],
        full: Bool
    ) -> PreparedKindPayload {
        // Group all raw samples by sourceId to tally both stage and inBed-only sessions.
        var bySource: [String: [HealthSample]] = [:]
        var sourceOrder: [String] = []
        for s in samples {
            if bySource[s.sourceId] == nil { sourceOrder.append(s.sourceId) }
            bySource[s.sourceId, default: []].append(s)
        }

        var tallies: [String: (records: Int, samples: Int, firstMs: Int64, lastMs: Int64)] = [:]
        var tallyOrder: [String] = []
        var candidates: [CandidateSleepSession] = []
        var sessionsWithoutStages = 0

        for sourceId in sourceOrder {
            guard let sourceSamples = bySource[sourceId], let firstSample = sourceSamples.first else { continue }
            let dev = HealthSourceClassifier.deviceLabel(
                sourceId: sourceId,
                productType: firstSample.productType,
                deviceName: firstSample.deviceName
            )
            let priority = HealthSourceClassifier.sleepPriority(
                sourceId: sourceId,
                productType: firstSample.productType,
                deviceName: firstSample.deviceName
            )

            // Convert valid stage samples (dropping `inBed` and invalid/overlong durations).
            var stageItems: [RawStageItem] = []
            var inBedSpans: [(Double, Double)] = []
            for s in sourceSamples {
                let a = s.start.timeIntervalSince1970
                let b = s.end.timeIntervalSince1970
                guard b > a, (b - a) <= maxStageSegmentSeconds else { continue }
                guard let sv = s.resolvedSleepValue else { continue }
                if let stage = sv.serverStage {
                    stageItems.append(RawStageItem(start: a, end: b, sleepValue: sv, stage: stage, uuid: s.uuid))
                } else if sv == .inBed {
                    inBedSpans.append((a, b))
                }
            }

            if stageItems.isEmpty {
                if !inBedSpans.isEmpty {
                    sessionsWithoutStages += 1
                    let minStart = inBedSpans.map(\.0).min() ?? 0
                    let maxEnd = inBedSpans.map(\.1).max() ?? 0
                    let sMs = Int64((minStart * 1000.0).rounded())
                    let eMs = Int64((maxEnd * 1000.0).rounded())
                    if tallies[dev] == nil { tallyOrder.append(dev) }
                    tallies[dev] = (
                        records: (tallies[dev]?.records ?? 0) + 1,
                        samples: tallies[dev]?.samples ?? 0,
                        firstMs: min(tallies[dev]?.firstMs ?? sMs, sMs),
                        lastMs: max(tallies[dev]?.lastMs ?? eMs, eMs)
                    )
                }
                continue
            }

            // Drop `asleepUnspecified` samples overlapped by detailed stages from the same source.
            let detailed = stageItems.filter { $0.sleepValue.isDetailedStage }
            if !detailed.isEmpty {
                stageItems.removeAll { item in
                    item.sleepValue == .asleepUnspecified && detailed.contains { d in
                        min(d.end, item.end) > max(d.start, item.start)
                    }
                }
            }

            // Sort by start, then higher specificity (detailed > awake > unspecified), then end.
            stageItems.sort { lhs, rhs in
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                let lRank = lhs.sleepValue.isDetailedStage ? 0 : (lhs.sleepValue == .awake ? 1 : 2)
                let rRank = rhs.sleepValue.isDetailedStage ? 0 : (rhs.sleepValue == .awake ? 1 : 2)
                if lRank != rRank { return lRank < rRank }
                return lhs.end < rhs.end
            }

            // Cluster into sessions separated by gaps > 2 hours.
            var clusters: [[RawStageItem]] = []
            for item in stageItems {
                if var last = clusters.last, let lastEnd = last.map(\.end).max(),
                   item.start - lastEnd <= sleepSessionGapSeconds {
                    last.append(item)
                    clusters[clusters.count - 1] = last
                } else {
                    clusters.append([item])
                }
            }

            for cluster in clusters {
                let resolved = resolveOverlaps(cluster)
                guard let first = resolved.first, let last = resolved.last else { continue }
                let hasDetailed = cluster.contains { $0.sleepValue.isDetailedStage }
                var uuids: [String: Double] = [:]
                for item in cluster where !item.uuid.isEmpty {
                    uuids[item.uuid] = item.end
                }
                candidates.append(CandidateSleepSession(
                    sourceId: sourceId,
                    device: dev,
                    priority: priority,
                    hasDetailedStages: hasDetailed,
                    start: first.start,
                    end: last.end,
                    segments: resolved,
                    uuids: uuids
                ))
                let sMs = Int64((first.start * 1000.0).rounded())
                let eMs = Int64((last.end * 1000.0).rounded())
                if tallies[dev] == nil { tallyOrder.append(dev) }
                tallies[dev] = (
                    records: (tallies[dev]?.records ?? 0) + 1,
                    samples: (tallies[dev]?.samples ?? 0) + resolved.count,
                    firstMs: min(tallies[dev]?.firstMs ?? sMs, sMs),
                    lastMs: max(tallies[dev]?.lastMs ?? eMs, eMs)
                )
            }
        }

        // Pick one session per overlapping night/nap: Watch/Ring > other app > iPhone > Copy app,
        // then detailed stages over unspecified, then more segments (matches HealthMerge.pickSessions).
        let ordered = candidates.sorted { a, b in
            if a.priority != b.priority { return a.priority < b.priority }
            if a.hasDetailedStages != b.hasDetailedStages { return a.hasDetailedStages }
            if a.segments.count != b.segments.count { return a.segments.count > b.segments.count }
            return a.sourceId < b.sourceId
        }

        var picked: [CandidateSleepSession] = []
        for candidate in ordered {
            let len = max(1.0, candidate.end - candidate.start)
            let overlapsKept = picked.contains { kept in
                let overlap = min(kept.end, candidate.end) - max(kept.start, candidate.start)
                let minLen = min(len, max(1.0, kept.end - kept.start))
                return overlap > 0.5 * minLen
            }
            if !overlapsKept {
                picked.append(candidate)
            }
        }
        picked.sort { $0.start < $1.start }

        var stageBatches: [StagesBatch] = []
        var unchangedSessions: [String: String] = [:]

        for session in picked {
            let key = sleepSessionKey(sourceId: session.sourceId, start: session.start)
            let fp = sleepFingerprint(session.segments)
            if !full && sentSessions[key] == fp {
                unchangedSessions[key] = fp
                continue
            }

            let label = String("\(session.device) · Apple Health".prefix(120))
            // Chunk only if a single session exceeds stagesChunkSize (rare).
            let chunks = stride(from: 0, to: session.segments.count, by: stagesChunkSize).map { i in
                Array(session.segments[i..<min(i + stagesChunkSize, session.segments.count)])
            }
            for (idx, chunk) in chunks.enumerated() {
                guard let cFirst = chunk.first, let cLast = chunk.last else { continue }
                let chunkKey = chunks.count == 1 ? key : "\(key)#\(idx)"
                stageBatches.append(StagesBatch(
                    sessionKey: chunkKey,
                    fingerprint: fp,
                    device: session.device,
                    source: "apple-health",
                    label: label,
                    start: Date(timeIntervalSince1970: cFirst.start),
                    end: Date(timeIntervalSince1970: cLast.end),
                    segments: chunk,
                    sampleUUIDs: session.uuids
                ))
            }
        }

        let details = tallyOrder.compactMap { origin -> HealthTallyDetail? in
            guard let t = tallies[origin] else { return nil }
            return HealthTallyDetail(
                kind: HealthKind.sleep.readKey,
                from: origin,
                records: t.records,
                samples: t.samples,
                firstMs: t.firstMs,
                lastMs: t.lastMs
            )
        }

        return PreparedKindPayload(
            kind: .sleep,
            readCount: candidates.count + sessionsWithoutStages,
            detail: details,
            stageBatches: stageBatches,
            unchangedSessions: unchangedSessions,
            sessionsWithoutStages: sessionsWithoutStages
        )
    }

    /// Trims intra-source overlaps so segments are strictly non-overlapping and sorted ascending.
    private static func resolveOverlaps(_ items: [RawStageItem]) -> [StageSegmentPayload] {
        var out: [StageSegmentPayload] = []
        for item in items {
            var start = item.start
            let end = item.end
            if let prev = out.last {
                // Skip exact duplicate segment
                if abs(prev.start - start) < 0.5 && abs(prev.end - end) < 0.5 && prev.stage == item.stage {
                    continue
                }
                if start < prev.end {
                    start = prev.end
                }
            }
            guard end > start else { continue }
            out.append(StageSegmentPayload(start: start, end: end, stage: item.stage))
        }
        return out
    }

    private static func sleepSessionKey(sourceId: String, start: Double) -> String {
        // Bucket start to nearest 30 min so slight start-time adjustments still update the same session entry.
        let bucket = Int64((start / 1800.0).rounded())
        return "\(sourceId)|\(bucket)"
    }

    /// Deterministic FNV-1a 64-bit hex fingerprint of a session's stage segments (stable across app launches).
    public static func sleepFingerprint(_ segments: [StageSegmentPayload]) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        let prime: UInt64 = 1_099_511_628_211
        for seg in segments {
            let line = "\(Int64(seg.start.rounded())):\(Int64(seg.end.rounded())):\(seg.stage.rawValue);"
            for byte in line.utf8 {
                hash ^= UInt64(byte)
                hash &*= prime
            }
        }
        return String(format: "%016llx", hash)
    }
}
