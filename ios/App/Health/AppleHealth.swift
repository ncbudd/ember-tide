import Foundation
import HealthKit
import EmberKit

/// Real Apple Health (`HealthKit`) implementation of `HealthStore`.
/// Read-only: never requests write permission and never writes to HealthKit.
final class AppleHealth: HealthStore, @unchecked Sendable {
    private let store = HKHealthStore()
    private let lock = NSLock()
    private var observerQueries: [HKObserverQuery] = []

    /// Per-sample-type serialized `HKQueryAnchor` map (handles multi-type kinds such as `bodyTemp`).
    private struct AnchorBundle: Codable {
        var byType: [String: Data]
    }

    var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    var availableKinds: Set<HealthKind> {
        isAvailable ? Set(HealthKind.allCases) : []
    }

    func requestReadAccess(for kinds: Set<HealthKind>) async throws {
        guard isAvailable else { throw HealthStoreError.unavailable }
        let readTypes = Set<HKObjectType>(kinds.flatMap { sampleTypes(for: $0) })
        guard !readTypes.isEmpty else { return }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            store.requestAuthorization(toShare: Set<HKSampleType>(), read: readTypes) { success, error in
                if let error {
                    cont.resume(throwing: HealthStoreError.authorizationFailed(error.localizedDescription))
                } else if !success {
                    cont.resume(throwing: HealthStoreError.authorizationFailed("Apple Health didn't finish setting up."))
                } else {
                    cont.resume(returning: ())
                }
            }
        }
    }

    func readSamples(kind: HealthKind, from: Date, to: Date, anchorData: Data?) async throws -> HealthReadResult {
        guard isAvailable else { throw HealthStoreError.unavailable }
        let types = sampleTypes(for: kind)
        let savedBundle = decodeAnchorBundle(anchorData)
        var nextBundle = savedBundle ?? AnchorBundle(byType: [:])
        var allSamples: [HealthSample] = []

        for sampleType in types {
            let savedAnchor = savedBundle?.byType[sampleType.identifier].flatMap { unarchiveAnchor($0) }
            let (hkSamples, newAnchor) = try await anchoredQuery(
                sampleType: sampleType,
                from: from,
                to: to,
                anchor: savedAnchor
            )
            if let newAnchor, let archived = archiveAnchor(newAnchor) {
                nextBundle.byType[sampleType.identifier] = archived
            }
            for sample in hkSamples {
                if let plain = convert(sample, kind: kind) {
                    allSamples.append(plain)
                }
            }
        }

        let nextAnchorData = try? JSONEncoder().encode(nextBundle)
        return HealthReadResult(samples: allSamples, newAnchorData: nextAnchorData)
    }

    func startObserving(
        kinds: Set<HealthKind>,
        onChange: @escaping @Sendable (HealthKind, @escaping @Sendable () -> Void) -> Void
    ) {
        stopObserving()
        guard isAvailable else { return }

        // Observe key overnight kinds so HealthKit wakes the app as new watch/ring data arrives.
        let observedKinds = kinds.filter { $0 == .hr || $0 == .sleep || $0 == .skinTemp }
        var queries: [HKObserverQuery] = []
        for kind in observedKinds {
            for sampleType in sampleTypes(for: kind) {
                let query = HKObserverQuery(sampleType: sampleType, predicate: nil) { _, completionHandler, error in
                    if error != nil {
                        completionHandler()
                        return
                    }
                    onChange(kind) {
                        completionHandler()
                    }
                }
                store.execute(query)
                queries.append(query)
            }
        }
        lock.withLock { observerQueries = queries }
    }

    func stopObserving() {
        let active: [HKObserverQuery] = lock.withLock {
            let current = observerQueries
            observerQueries = []
            return current
        }
        for q in active {
            store.stop(q)
        }
    }

    func enableBackgroundDelivery(for kinds: Set<HealthKind>) async {
        guard isAvailable else { return }
        let deliveryKinds = kinds.filter { $0 == .hr || $0 == .sleep || $0 == .skinTemp }
        for kind in deliveryKinds {
            for sampleType in sampleTypes(for: kind) {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    store.enableBackgroundDelivery(for: sampleType, frequency: .hourly) { _, _ in
                        cont.resume()
                    }
                }
            }
        }
    }

    func disableBackgroundDelivery() async {
        guard isAvailable else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            store.disableAllBackgroundDelivery { _, _ in
                cont.resume()
            }
        }
    }

    // MARK: - HealthKit type mapping

    func sampleTypes(for kind: HealthKind) -> [HKSampleType] {
        switch kind {
        case .hr:
            return [HKQuantityType(.heartRate)]
        case .hrv:
            return [HKQuantityType(.heartRateVariabilitySDNN)]
        case .respRate:
            return [HKQuantityType(.respiratoryRate)]
        case .spo2:
            return [HKQuantityType(.oxygenSaturation)]
        case .skinTemp:
            return [HKQuantityType(.appleSleepingWristTemperature)]
        case .restingHr:
            return [HKQuantityType(.restingHeartRate)]
        case .bodyTemp:
            return [HKQuantityType(.bodyTemperature), HKQuantityType(.basalBodyTemperature)]
        case .exercise:
            return [HKObjectType.workoutType()]
        case .steps:
            return [HKQuantityType(.stepCount)]
        case .activeKcal:
            return [HKQuantityType(.activeEnergyBurned)]
        case .caffeine:
            return [HKQuantityType(.dietaryCaffeine)]
        case .weight:
            return [HKQuantityType(.bodyMass)]
        case .sleep:
            return [HKCategoryType(.sleepAnalysis)]
        }
    }

    // MARK: - Queries & sample conversion

    private func anchoredQuery(
        sampleType: HKSampleType,
        from: Date,
        to: Date,
        anchor: HKQueryAnchor?
    ) async throws -> ([HKSample], HKQueryAnchor?) {
        // When starting from nil anchor (first sync, full re-import, or window read), bound the sample window.
        // When resuming from a stored anchor, omit the date predicate so late-written watch samples are caught.
        let predicate: NSPredicate? = anchor == nil
            ? HKQuery.predicateForSamples(withStart: from, end: to, options: [])
            : nil

        return try await withCheckedThrowingContinuation { cont in
            let query = HKAnchoredObjectQuery(
                type: sampleType,
                predicate: predicate,
                anchor: anchor,
                limit: HKObjectQueryNoLimit
            ) { _, added, _, newAnchor, error in
                if let error {
                    cont.resume(throwing: HealthStoreError.queryFailed(error.localizedDescription))
                } else {
                    cont.resume(returning: (added ?? [], newAnchor))
                }
            }
            store.execute(query)
        }
    }

    private func convert(_ sample: HKSample, kind: HealthKind) -> HealthSample? {
        let sourceId = sample.sourceRevision.source.bundleIdentifier
        let sourceName = sample.sourceRevision.source.name
        let productType = sample.sourceRevision.productType
        let tzId = sample.metadata?[HKMetadataKeyTimeZone] as? String
        let uuid = sample.uuid.uuidString

        switch kind {
        case .sleep:
            guard let cat = sample as? HKCategorySample else { return nil }
            let sleepVal = HealthSleepValue(rawValue: cat.value)
            return HealthSample(
                kind: .sleep,
                start: cat.startDate,
                end: cat.endDate,
                value: Double(cat.value),
                sourceId: sourceId,
                uuid: uuid,
                deviceName: sourceName,
                productType: productType,
                sleepStage: sleepVal,
                timeZoneId: tzId
            )

        case .exercise:
            guard let workout = sample as? HKWorkout else { return nil }
            return HealthSample(
                kind: .exercise,
                start: workout.startDate,
                end: workout.endDate,
                value: workout.duration / 60.0,
                sourceId: sourceId,
                uuid: uuid,
                deviceName: sourceName,
                productType: productType,
                timeZoneId: tzId
            )

        default:
            guard let q = sample as? HKQuantitySample else { return nil }
            guard let unit = hkUnit(for: kind) else { return nil }
            let raw = q.quantity.doubleValue(for: unit)
            let isRelative: Bool? = (kind == .skinTemp) ? (abs(raw) <= 5.0) : nil
            return HealthSample(
                kind: kind,
                start: q.startDate,
                end: q.endDate,
                value: raw,
                sourceId: sourceId,
                uuid: uuid,
                deviceName: sourceName,
                productType: productType,
                isRelative: isRelative,
                timeZoneId: tzId
            )
        }
    }

    private func hkUnit(for kind: HealthKind) -> HKUnit? {
        switch kind {
        case .hr, .restingHr, .respRate:
            return HKUnit.count().unitDivided(by: HKUnit.minute())
        case .hrv:
            return HKUnit.secondUnit(with: .milli)
        case .spo2:
            return HKUnit.percent()
        case .skinTemp, .bodyTemp:
            return HKUnit.degreeCelsius()
        case .steps:
            return HKUnit.count()
        case .activeKcal:
            return HKUnit.kilocalorie()
        case .caffeine:
            return HKUnit.gramUnit(with: .milli)
        case .weight:
            return HKUnit.gramUnit(with: .kilo)
        case .exercise, .sleep:
            return nil
        }
    }

    // MARK: - Anchor archiving

    private func decodeAnchorBundle(_ data: Data?) -> AnchorBundle? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(AnchorBundle.self, from: data)
    }

    private func archiveAnchor(_ anchor: HKQueryAnchor) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
    }

    private func unarchiveAnchor(_ data: Data) -> HKQueryAnchor? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
    }
}
