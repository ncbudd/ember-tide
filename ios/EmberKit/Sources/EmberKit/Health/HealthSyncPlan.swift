import Foundation

/// What triggered a health sync.
public enum HealthSyncTrigger: Hashable, Sendable {
    /// The person tapped "Sync now" (`full: false`), "Re-import last 7 days" (`full: true`), or enabled a switch.
    case manual(full: Bool)
    /// The app came to the foreground (syncs quietly if more than 2 hours since the last sync).
    case foreground
    /// HealthKit's `HKObserverQuery` reported new data for a kind.
    case observer(HealthKind)
    /// A `BGAppRefreshTask` woke up in the background.
    case backgroundRefresh

    public var isManual: Bool {
        if case .manual = self { return true }
        return false
    }

    public var isFull: Bool {
        if case .manual(let full) = self { return full }
        return false
    }
}

/// Why `HealthSyncPlan` decided not to run right now.
public enum HealthSyncSkipReason: String, Hashable, Sendable {
    case notConnected
    case noEnabledKinds
    case tooSoonForForeground
    case backingOff
}

/// What to read for one enabled kind during a sync.
public struct HealthKindReadPlan: Hashable, Sendable {
    public var kind: HealthKind
    /// Whether to pass the stored `anchorData` to `HKAnchoredObjectQuery` (nil anchor reads the full window).
    public var useAnchor: Bool
    public var anchorData: Data?
    /// Logical window start (shown in the sync report).
    public var windowFrom: Date
    /// Underlying query start (`windowFrom - 24h`) so multi-hour records starting earlier are included.
    public var queryFrom: Date
    public var to: Date
    public var full: Bool

    public init(
        kind: HealthKind,
        useAnchor: Bool,
        anchorData: Data?,
        windowFrom: Date,
        queryFrom: Date,
        to: Date,
        full: Bool
    ) {
        self.kind = kind
        self.useAnchor = useAnchor
        self.anchorData = anchorData
        self.windowFrom = windowFrom
        self.queryFrom = queryFrom
        self.to = to
        self.full = full
    }
}

/// Exponential backoff intervals for failed automatic syncs (30 s → 30 min).
public enum HealthBackoff {
    public static let baseSeconds: TimeInterval = 30
    public static let maxSeconds: TimeInterval = 1800

    public static func delay(afterFailures failures: Int) -> TimeInterval {
        let clamped = max(1, min(failures, 10))
        return min(maxSeconds, baseSeconds * pow(2.0, Double(clamped - 1)))
    }
}

/// Pure, HealthKit-free planner that decides whether to sync, how far back to look, and which cursors to use.
public struct HealthSyncPlan: Hashable, Sendable {
    public static let hourSeconds: TimeInterval = 3600
    public static let daySeconds: TimeInterval = 24 * 3600
    /// First sync and "Re-import last 7 days" (matches `HealthMerge.FIRST_DAYS`).
    public static let firstLookbackDays: Double = 7
    /// Every incremental sync re-reads at least 48 hours (matches `HealthMerge.TRAIL_MS`).
    public static let trailHours: Double = 48
    /// Overlap before the previous sync when it was longer than 48 h ago (matches `HealthMerge.OVERLAP_MS`).
    public static let overlapHours: Double = 2
    /// Query starts 24 h earlier than `windowFrom` so multi-hour records starting earlier are caught (matches `HealthMerge.RECORD_SPAN_MS`).
    public static let recordSpanHours: Double = 24
    /// Maximum catch-up window when a phone was off for many days (prevents unbounded reads).
    public static let maxCatchUpDays: Double = 30
    /// Quiet foreground auto-sync cadence (matches `web/src/native.ts` `healthAutoSync` = 2 hours).
    public static let foregroundIntervalSeconds: TimeInterval = 2 * 3600
    /// Sent UUIDs older than this are pruned from stored cursor state.
    public static let sentUUIDRetentionDays: Double = 14
    /// Safety cap on stored sent UUIDs per kind.
    public static let maxSentUUIDsPerKind: Int = 50_000

    public var shouldRun: Bool
    public var skipReason: HealthSyncSkipReason?
    public var windowFrom: Date
    public var queryFrom: Date
    public var to: Date
    public var full: Bool
    public var timeZoneChanged: Bool
    public var reads: [HealthKindReadPlan]

    public init(
        shouldRun: Bool,
        skipReason: HealthSyncSkipReason? = nil,
        windowFrom: Date,
        queryFrom: Date,
        to: Date,
        full: Bool,
        timeZoneChanged: Bool = false,
        reads: [HealthKindReadPlan]
    ) {
        self.shouldRun = shouldRun
        self.skipReason = skipReason
        self.windowFrom = windowFrom
        self.queryFrom = queryFrom
        self.to = to
        self.full = full
        self.timeZoneChanged = timeZoneChanged
        self.reads = reads
    }

    /// Computes the logical `windowFrom` date (mirrors `HealthMerge.readFrom`, capped at `maxCatchUpDays`).
    public static func readFrom(now: Date, lastSyncAt: Date?, full: Bool) -> Date {
        if full || lastSyncAt == nil {
            return now.addingTimeInterval(-firstLookbackDays * daySeconds)
        }
        guard let last = lastSyncAt else {
            return now.addingTimeInterval(-firstLookbackDays * daySeconds)
        }
        let fromLast = last.addingTimeInterval(-overlapHours * hourSeconds)
        let fromTrail = now.addingTimeInterval(-trailHours * hourSeconds)
        let earliest = now.addingTimeInterval(-maxCatchUpDays * daySeconds)
        return max(earliest, min(fromLast, fromTrail))
    }

    /// Computes the underlying query start (`windowFrom - 24h`, mirrors `HealthMerge.queryFrom`).
    public static func queryFrom(windowFrom: Date) -> Date {
        windowFrom.addingTimeInterval(-recordSpanHours * hourSeconds)
    }

    /// Builds a sync plan from the stored state, current clock, trigger, and current time zone.
    public static func make(
        state: HealthSyncState,
        now: Date = Date(),
        trigger: HealthSyncTrigger,
        timeZone: TimeZone = .current
    ) -> HealthSyncPlan {
        let full = trigger.isFull
        let overallWindow = readFrom(now: now, lastSyncAt: state.lastSyncAt, full: full)
        let overallQuery = queryFrom(windowFrom: overallWindow)

        guard state.connected else {
            return HealthSyncPlan(
                shouldRun: false, skipReason: .notConnected,
                windowFrom: overallWindow, queryFrom: overallQuery, to: now, full: full, reads: []
            )
        }

        let enabled = state.orderedEnabledKinds
        guard !enabled.isEmpty else {
            return HealthSyncPlan(
                shouldRun: false, skipReason: .noEnabledKinds,
                windowFrom: overallWindow, queryFrom: overallQuery, to: now, full: full, reads: []
            )
        }

        if !trigger.isManual {
            if let retryAt = state.nextRetryAt, now < retryAt {
                return HealthSyncPlan(
                    shouldRun: false, skipReason: .backingOff,
                    windowFrom: overallWindow, queryFrom: overallQuery, to: now, full: full, reads: []
                )
            }
            if case .foreground = trigger, let last = state.lastSyncAt,
               now.timeIntervalSince(last) < foregroundIntervalSeconds {
                return HealthSyncPlan(
                    shouldRun: false, skipReason: .tooSoonForForeground,
                    windowFrom: overallWindow, queryFrom: overallQuery, to: now, full: full, reads: []
                )
            }
        }

        let tzChanged = state.lastTimeZoneId != nil && state.lastTimeZoneId != timeZone.identifier

        // Observer wakes prioritize the observed kind first (plus any other enabled kinds that are due or have no cursor).
        let targetKinds: [HealthKind]
        if case .observer(let observed) = trigger {
            if enabled.contains(observed) {
                let others = enabled.filter { k in
                    guard k != observed else { return false }
                    guard let last = state.cursors[k]?.lastSyncedAt else { return true }
                    return now.timeIntervalSince(last) >= foregroundIntervalSeconds
                }
                targetKinds = [observed] + others
            } else {
                targetKinds = []
            }
        } else {
            targetKinds = enabled
        }

        let reads: [HealthKindReadPlan] = targetKinds.compactMap { kind in
            let cursor = state.cursors[kind]
            if !trigger.isManual, let kindRetry = cursor?.nextRetryAt, now < kindRetry {
                return nil
            }
            let kindWindow = readFrom(now: now, lastSyncAt: cursor?.lastSyncedAt ?? state.lastSyncAt, full: full)
            let kindQuery = queryFrom(windowFrom: kindWindow)

            // Use stored HealthKit anchor for discrete point metrics on incremental runs when time zone hasn't changed;
            // hourly cumulative metrics (steps/active_kcal) and sleep stages read the full window so buckets/nights stay complete.
            let canUseAnchor = !full
                && !tzChanged
                && !kind.requiresWindowRead
                && cursor?.anchorData != nil

            return HealthKindReadPlan(
                kind: kind,
                useAnchor: canUseAnchor,
                anchorData: canUseAnchor ? cursor?.anchorData : nil,
                windowFrom: kindWindow,
                queryFrom: kindQuery,
                to: now,
                full: full
            )
        }

        guard !reads.isEmpty else {
            return HealthSyncPlan(
                shouldRun: false, skipReason: .backingOff,
                windowFrom: overallWindow, queryFrom: overallQuery, to: now, full: full,
                timeZoneChanged: tzChanged, reads: []
            )
        }

        let earliestWindow = reads.map(\.windowFrom).min() ?? overallWindow
        let earliestQuery = reads.map(\.queryFrom).min() ?? overallQuery

        return HealthSyncPlan(
            shouldRun: true,
            skipReason: nil,
            windowFrom: earliestWindow,
            queryFrom: earliestQuery,
            to: now,
            full: full,
            timeZoneChanged: tzChanged,
            reads: reads
        )
    }

    // MARK: - Pure cursor state transitions

    /// Updates a kind's cursor ONLY after the server accepted all batches for that kind.
    public static func recordKindSuccess(
        state: inout HealthSyncState,
        kind: HealthKind,
        newAnchorData: Data?,
        acceptedUUIDs: [String: Double],
        now: Date
    ) {
        var cursor = state.cursors[kind] ?? KindCursor()
        if let newAnchorData {
            cursor.anchorData = newAnchorData
        }
        cursor.lastSyncedAt = now
        cursor.consecutiveFailures = 0
        cursor.nextRetryAt = nil
        for (uuid, ts) in acceptedUUIDs {
            cursor.sentUUIDs[uuid] = ts
        }
        cursor.sentUUIDs = pruneSentUUIDs(cursor.sentUUIDs, now: now)
        state.cursors[kind] = cursor
    }

    /// Records a failure for one kind WITHOUT advancing its anchor or sentUUIDs, and sets its backoff.
    public static func recordKindFailure(
        state: inout HealthSyncState,
        kind: HealthKind,
        now: Date
    ) {
        var cursor = state.cursors[kind] ?? KindCursor()
        cursor.consecutiveFailures += 1
        cursor.nextRetryAt = now.addingTimeInterval(HealthBackoff.delay(afterFailures: cursor.consecutiveFailures))
        state.cursors[kind] = cursor
    }

    /// Records a top-level sync failure and sets the overall backoff window.
    public static func recordSyncFailure(
        state: inout HealthSyncState,
        message: String,
        now: Date
    ) {
        state.consecutiveFailures += 1
        state.nextRetryAt = now.addingTimeInterval(HealthBackoff.delay(afterFailures: state.consecutiveFailures))
        state.lastError = message
    }

    /// Records top-level sync completion (all planned kinds succeeded).
    public static func recordSyncSuccess(
        state: inout HealthSyncState,
        report: HealthSyncReport,
        sentSessions: [String: String]?,
        now: Date,
        timeZone: TimeZone
    ) {
        state.lastSyncAt = now
        state.lastReport = report
        state.consecutiveFailures = 0
        state.nextRetryAt = nil
        state.lastError = nil
        state.lastTimeZoneId = timeZone.identifier
        if let sentSessions {
            state.sentSessions = sentSessions
        }
    }

    /// Drops sent UUIDs older than `sentUUIDRetentionDays` and caps total count per kind.
    public static func pruneSentUUIDs(_ uuids: [String: Double], now: Date) -> [String: Double] {
        let cutoff = now.timeIntervalSince1970 - sentUUIDRetentionDays * daySeconds
        var kept = uuids.filter { $0.value >= cutoff }
        if kept.count > maxSentUUIDsPerKind {
            let newest = kept.sorted { $0.value > $1.value }.prefix(maxSentUUIDsPerKind)
            kept = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
        return kept
    }
}
