import BackgroundTasks
import Foundation
import Observation
import EmberKit

/// Coordinates Apple Health reading and uploading to `/api/people/{pid}/wearable` and `/api/people/{pid}/stages`.
/// Serializes overlapping triggers, persists cursors only after server acceptance, and backs off on errors.
actor HealthSync {
    static let stateStorageKey = "health.state"
    static let backgroundTaskIdentifier = "app.embertide.health-sync"

    private let store: any HealthStore
    private let api: APIClient
    private let storage: KeyValueStore
    private let personIdProvider: @Sendable () async -> String?
    private var state: HealthSyncState
    private var syncing = false

    init(
        store: any HealthStore,
        api: APIClient,
        storage: KeyValueStore = DefaultsStore(),
        reset: Bool = false,
        personIdProvider: @escaping @Sendable () async -> String?
    ) {
        self.store = store
        self.api = api
        self.storage = storage
        self.personIdProvider = personIdProvider
        if reset {
            storage.set(nil, for: Self.stateStorageKey)
            self.state = HealthSyncState()
        } else if let raw = storage.string(Self.stateStorageKey),
                  let data = raw.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(HealthSyncState.self, from: data) {
            self.state = decoded
        } else {
            self.state = HealthSyncState()
        }
    }

    // MARK: - State inspection & configuration

    var isAvailable: Bool { store.isAvailable }
    var availableKinds: Set<HealthKind> { store.availableKinds }

    func currentState() -> HealthSyncState { state }

    /// Clears persisted Health sync state (used on `--et-reset` or when switching servers).
    func reset() async {
        store.stopObserving()
        await store.disableBackgroundDelivery()
        state = HealthSyncState()
        storage.set(nil, for: Self.stateStorageKey)
    }

    func setEnabledKinds(_ kinds: Set<HealthKind>) -> HealthSyncState {
        state.enabledKinds = kinds.intersection(store.availableKinds)
        persist()
        return state
    }

    /// Requests read access for all currently enabled kinds, marks connected, and starts background observers.
    func connect() async throws -> HealthSyncState {
        guard store.isAvailable else { throw HealthStoreError.unavailable }
        let wanted = state.enabledKinds.intersection(store.availableKinds)
        if !wanted.isEmpty {
            try await store.requestReadAccess(for: wanted)
            state.requestedKinds.formUnion(wanted)
        }
        state.connected = true
        state.backgroundEnabled = true
        state.lastError = nil
        state.consecutiveFailures = 0
        state.nextRetryAt = nil
        persist()
        await startBackgroundWork()
        return state
    }

    /// Requests read access for any enabled kinds not yet requested (e.g. a newly toggled day switch).
    func requestMissingPermissions() async throws -> HealthSyncState {
        let missing = Set(state.needsPermission)
        guard !missing.isEmpty else { return state }
        try await store.requestReadAccess(for: missing)
        state.requestedKinds.formUnion(missing)
        persist()
        return state
    }

    /// Stops syncing, stops observers, disables background delivery, and marks disconnected.
    /// Note: iOS HealthKit does not allow apps to programmatically revoke read permissions; the person can also
    /// turn access off in the Apple Health app.
    func disconnect() async -> HealthSyncState {
        store.stopObserving()
        await store.disableBackgroundDelivery()
        cancelBackgroundRefresh()
        state.connected = false
        state.backgroundEnabled = false
        state.lastError = nil
        state.consecutiveFailures = 0
        state.nextRetryAt = nil
        persist()
        return state
    }

    /// Ensures observers and background delivery are running when connected.
    func startBackgroundWork() async {
        guard state.connected, store.isAvailable else { return }
        let activeKinds = state.enabledKinds.intersection(store.availableKinds)
        await store.enableBackgroundDelivery(for: activeKinds)
        store.startObserving(kinds: activeKinds) { [weak self] kind, done in
            Task {
                _ = try? await self?.sync(trigger: .observer(kind))
                done()
            }
        }
        scheduleBackgroundRefresh()
    }

    // MARK: - Sync execution

    /// Runs a sync according to `HealthSyncPlan`. Returns the new report if a sync ran, or the previous report if skipped.
    @discardableResult
    func sync(
        trigger: HealthSyncTrigger,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) async throws -> HealthSyncReport? {
        guard !syncing else { return state.lastReport }
        guard store.isAvailable else {
            if trigger.isManual { throw HealthStoreError.unavailable }
            return state.lastReport
        }

        let plan = HealthSyncPlan.make(state: state, now: now, trigger: trigger, timeZone: timeZone)
        guard plan.shouldRun else { return state.lastReport }

        guard let pid = await personIdProvider(), !pid.isEmpty else {
            if trigger.isManual { throw Say("Sign in first") }
            return state.lastReport
        }

        syncing = true
        defer { syncing = false }

        var readCounts: [String: Int] = [:]
        var details: [HealthTallyDetail] = []
        var stored: [String: Int] = [:]
        var already: [String: Int] = [:]
        var warnings: [String] = []
        var warningSet = Set<String>()
        var notes: [String] = []
        var noteSet = Set<String>()
        var totalCopiesSkipped = 0
        var copyApps = Set<String>()
        var nightsRechecked = 0
        var nextSentSessions = state.sentSessions
        var firstError: Error?

        func addWarning(_ text: String) {
            if warningSet.insert(text).inserted { warnings.append(text) }
        }
        func addNote(_ text: String) {
            if noteSet.insert(text).inserted { notes.append(text) }
        }

        for readPlan in plan.reads {
            if Task.isCancelled { break }
            do {
                let result = try await store.readSamples(
                    kind: readPlan.kind,
                    from: readPlan.queryFrom,
                    to: readPlan.to,
                    anchorData: readPlan.useAnchor ? readPlan.anchorData : nil
                )
                let existingUUIDs = state.cursors[readPlan.kind]?.sentUUIDs ?? [:]
                let prepared = HealthPayloadBuilder.prepare(
                    kind: readPlan.kind,
                    samples: result.samples,
                    now: readPlan.to,
                    queryFrom: readPlan.queryFrom,
                    sentUUIDs: existingUUIDs,
                    sentSessions: nextSentSessions,
                    full: readPlan.full
                )

                readCounts[readPlan.kind.readKey, default: 0] += prepared.readCount
                details.append(contentsOf: prepared.detail)
                totalCopiesSkipped += prepared.copiesSkipped
                copyApps.formUnion(prepared.copyAppNames)

                var acceptedUUIDs: [String: Double] = [:]
                var kindFailed = false

                // 1. Send metric batches to POST /api/people/{pid}/wearable
                for batch in prepared.wearableBatches {
                    do {
                        let rep = try await api.post(
                            batch.path(for: pid),
                            batch.jsonBody,
                            as: WearableImportResponse.self,
                            limit: 30
                        )
                        stored[batch.metric, default: 0] += rep.stored ?? 0
                        if let dup = rep.rejected?["duplicate"], dup > 0 {
                            already[batch.metric, default: 0] += dup
                        }
                        for w in rep.warnings ?? [] { addWarning("\(batch.device): \(w)") }
                        for n in rep.notes ?? [] { addNote("\(batch.device): \(n)") }
                        nightsRechecked += rep.rechecked?.count ?? 0
                        for (uuid, ts) in batch.sampleUUIDs {
                            acceptedUUIDs[uuid] = ts
                        }
                    } catch {
                        kindFailed = true
                        if firstError == nil { firstError = error }
                        break
                    }
                }

                // 2. Send sleep stage sessions to POST /api/people/{pid}/stages
                if !kindFailed && readPlan.kind == .sleep {
                    var sentCount = 0
                    let unchangedCount = prepared.unchangedSessions.count
                    for (k, v) in prepared.unchangedSessions {
                        nextSentSessions[k] = v
                    }
                    for batch in prepared.stageBatches {
                        do {
                            let rep = try await api.post(
                                batch.path(for: pid),
                                batch.jsonBody,
                                as: StagesImportResponse.self,
                                limit: 30
                            )
                            sentCount += 1
                            nextSentSessions[batch.sessionKey] = batch.fingerprint
                            for (uuid, ts) in batch.sampleUUIDs {
                                acceptedUUIDs[uuid] = ts
                            }
                            for w in rep.warnings ?? [] { addWarning("Sleep \(batch.device): \(w)") }
                        } catch let apiErr as APIError where (400...499).contains(apiErr.status ?? 0) {
                            // Server couldn't use this session (e.g. no usable stages): record note and don't resend forever.
                            let day = Self.localDayString(batch.start, timeZone: timeZone)
                            addNote("A sleep session from \(batch.device) on \(day) couldn't be used, so the bed's estimate is shown for that night.")
                            nextSentSessions[batch.sessionKey] = batch.fingerprint
                        } catch {
                            kindFailed = true
                            if firstError == nil { firstError = error }
                            break
                        }
                    }
                    if sentCount > 0 { stored["sleep_sessions", default: 0] += sentCount }
                    if unchangedCount > 0 { already["sleep_sessions", default: 0] += unchangedCount }
                    if prepared.sessionsWithoutStages > 0 {
                        let n = prepared.sessionsWithoutStages
                        addNote("\(n) sleep session\(n > 1 ? "s" : "") came without sleep stages, so the bed's estimate is used for \(n > 1 ? "those nights" : "that night").")
                    }
                }

                if kindFailed {
                    // Do NOT advance anchor or sentUUIDs for the failed kind; persist backoff so retry happens later.
                    HealthSyncPlan.recordKindFailure(state: &state, kind: readPlan.kind, now: now)
                    persist()
                } else {
                    // Persist cursor ONLY after the server accepted every batch for this kind.
                    HealthSyncPlan.recordKindSuccess(
                        state: &state,
                        kind: readPlan.kind,
                        newAnchorData: result.newAnchorData,
                        acceptedUUIDs: acceptedUUIDs,
                        now: now
                    )
                    persist()
                }
            } catch {
                HealthSyncPlan.recordKindFailure(state: &state, kind: readPlan.kind, now: now)
                persist()
                if firstError == nil { firstError = error }
            }
        }

        if totalCopiesSkipped > 0 {
            let apps = copyApps.sorted().joined(separator: " and ")
            addNote("\(totalCopiesSkipped) readings were copies that \(apps.isEmpty ? "another app" : apps) made of your watch's own, so only the originals were sent.")
        }

        if let firstError {
            HealthSyncPlan.recordSyncFailure(state: &state, message: firstError.localizedDescription, now: now)
            persist()
            throw firstError
        }

        let totalRead = readCounts.values.reduce(0, +)
        if totalRead == 0 && !plan.reads.isEmpty && (state.lastSyncAt == nil || plan.full) {
            // HealthKit never tells an app whether READ permission was refused; explain calmly when nothing arrives.
            addNote("Apple Health didn't return any readings. Apple Health doesn't tell apps whether access was allowed — if you left switches off, turn them on in the Apple Health app.")
        }

        let report = HealthSyncReport(
            ts: now.timeIntervalSince1970,
            from: plan.windowFrom.timeIntervalSince1970,
            queryFrom: plan.queryFrom.timeIntervalSince1970,
            read: readCounts,
            detail: details,
            stored: stored,
            already: already,
            copiesSkipped: totalCopiesSkipped,
            warnings: warnings,
            notes: notes,
            nightsRechecked: nightsRechecked
        )
        HealthSyncPlan.recordSyncSuccess(
            state: &state,
            report: report,
            sentSessions: nextSentSessions,
            now: now,
            timeZone: timeZone
        )
        persist()
        return report
    }

    // MARK: - Persistence & background refresh

    private func persist() {
        if let data = try? JSONEncoder().encode(state), let str = String(data: data, encoding: .utf8) {
            storage.set(str, for: Self.stateStorageKey)
        }
    }

    nonisolated func scheduleBackgroundRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: Self.backgroundTaskIdentifier)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3600)
        try? BGTaskScheduler.shared.submit(req)
    }

    nonisolated func cancelBackgroundRefresh() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundTaskIdentifier)
    }

    private static func localDayString(_ date: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}

// MARK: - SwiftUI / App lifecycle bridge

/// Main-actor observable bridge around `HealthSync` for `HealthSettingsView` and app lifecycle hooks.
@MainActor @Observable
final class HealthController {
    static let shared = HealthController()

    private(set) var available = true
    private(set) var availableKinds: Set<HealthKind> = Set(HealthKind.allCases)
    private(set) var state = HealthSyncState()
    private(set) var busy: String?
    private(set) var message: String?
    private(set) var nights: [WearableNight] = []

    @ObservationIgnored private var syncActor: HealthSync?
    @ObservationIgnored private weak var boundModel: AppModel?
    @ObservationIgnored private var registeredBackgroundTask = false
    @ObservationIgnored private var resetApplied = false

    private init() {}

    /// Binds to the app's `AppModel` (idempotent; safe to call from both `EmberTideApp` and `HealthSettingsView`).
    func bind(to model: AppModel) {
        if boundModel === model, syncActor != nil { return }
        boundModel = model
        let store = HealthStoreFactory.make()
        var shouldReset = false
        #if DEBUG
        if !resetApplied && ProcessInfo.processInfo.arguments.contains("--et-reset") {
            resetApplied = true
            shouldReset = true
        }
        #endif
        let actor = HealthSync(store: store, api: model.api, reset: shouldReset) { [weak model] in
            await MainActor.run { model?.me?.id ?? model?.meId }
        }
        syncActor = actor
        available = store.isAvailable
        availableKinds = store.availableKinds

        Task {
            state = await actor.currentState()
            if state.connected {
                await actor.startBackgroundWork()
            }
        }
    }

    /// Registers the `BGAppRefreshTask` handler once at launch (see `SETUP.md`).
    func registerBackgroundTask() {
        guard !registeredBackgroundTask else { return }
        registeredBackgroundTask = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: HealthSync.backgroundTaskIdentifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                await self.handleBackgroundRefresh(refreshTask)
            }
        }
    }

    /// Called when the app returns to the foreground (runs a quiet sync if > 2 hours since last sync).
    func becameActive() {
        guard let actor = syncActor else { return }
        Task {
            state = await actor.currentState()
            guard state.connected else { return }
            await actor.startBackgroundWork()
            _ = try? await actor.sync(trigger: .foreground)
            state = await actor.currentState()
        }
    }

    /// Handles a `BGAppRefreshTask` wake-up from iOS.
    func handleBackgroundRefresh(_ task: BGAppRefreshTask) async {
        guard let actor = syncActor else {
            task.setTaskCompleted(success: false)
            return
        }
        actor.scheduleBackgroundRefresh()
        let work = Task { () -> Bool in
            do {
                _ = try await actor.sync(trigger: .backgroundRefresh)
                return true
            } catch {
                return false
            }
        }
        task.expirationHandler = { work.cancel() }
        let ok = await work.value
        state = await actor.currentState()
        task.setTaskCompleted(success: ok)
    }

    /// Reloads local state and the server's 7-day wearable night coverage (`GET /api/people/{pid}/wearable/nights?days=7`).
    func reload(model: AppModel) async {
        bind(to: model)
        if let actor = syncActor {
            state = await actor.currentState()
        }
        guard let pid = model.me?.id else {
            nights = []
            return
        }
        if let list = try? await model.api.get("/api/people/\(pid)/wearable/nights?days=7", as: [WearableNight].self) {
            nights = list
        } else {
            nights = []
        }
    }

    func connect(model: AppModel) async {
        await run("connect", model: model) { actor in
            let next = try await actor.connect()
            self.state = next
            if next.connected {
                _ = try await actor.sync(trigger: .manual(full: false))
            }
        }
    }

    func allowMissing(model: AppModel) async {
        await run("connect", model: model) { actor in
            let next = try await actor.requestMissingPermissions()
            self.state = next
            if next.connected {
                _ = try await actor.sync(trigger: .manual(full: true))
            }
        }
    }

    func syncNow(model: AppModel, full: Bool = false) async {
        await run("sync", model: model) { actor in
            _ = try await actor.sync(trigger: .manual(full: full))
        }
    }

    func toggle(_ kind: HealthKind, on: Bool, model: AppModel) async {
        await run("t:\(kind.rawValue)", model: model) { actor in
            var nextKinds = self.state.enabledKinds
            if on { nextKinds.insert(kind) } else { nextKinds.remove(kind) }
            var s = await actor.setEnabledKinds(nextKinds)
            self.state = s
            if on && s.connected && s.needsPermission.contains(kind) {
                s = try await actor.requestMissingPermissions()
                self.state = s
            }
            if on && s.connected {
                _ = try await actor.sync(trigger: .manual(full: true))
            }
            if !on && s.connected && s.requestedKinds.contains(kind) {
                self.message = "Ember & Tide has stopped reading it. To take the permission back as well, open Apple Health."
            }
        }
    }

    func disconnect(model: AppModel) async {
        await run("off", model: model) { actor in
            self.state = await actor.disconnect()
        }
    }

    private func run(_ label: String, model: AppModel, work: (HealthSync) async throws -> Void) async {
        bind(to: model)
        guard let actor = syncActor else { return }
        busy = label
        message = nil
        do {
            try await work(actor)
        } catch {
            message = error.localizedDescription
        }
        state = await actor.currentState()
        if let pid = model.me?.id {
            nights = (try? await model.api.get("/api/people/\(pid)/wearable/nights?days=7", as: [WearableNight].self)) ?? []
        }
        busy = nil
    }
}
