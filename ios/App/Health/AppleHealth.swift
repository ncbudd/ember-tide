import Foundation
import HealthKit
import EmberKit

/// Apple Health itself, as the app reads it. (Writing the person's nights into it, when they turned that on, is
/// HealthWriter.swift.) What this app saved there itself is never read back as if a watch had measured it, and neither
/// are another app's copies of it.
final class AppleHealth: HealthPhone, @unchecked Sendable {
    private let store = HKHealthStore()
    private let lock = NSLock()
    private var watching: [HKObserverQuery] = []

    var available: Bool { HKHealthStore.isHealthDataAvailable() }

    func sampleType(_ kind: HealthKind) -> HKSampleType? {
        switch kind {
        case .skinTemp: return HKQuantityType(.appleSleepingWristTemperature)
        case .hr: return HKQuantityType(.heartRate)
        case .sleep: return HKCategoryType(.sleepAnalysis)
        case .hrv: return nil
        case .respRate: return HKQuantityType(.respiratoryRate)
        case .spo2: return HKQuantityType(.oxygenSaturation)
        case .restingHr: return HKQuantityType(.restingHeartRate)
        case .bodyTemp: return HKQuantityType(.bodyTemperature)
        case .exercise: return HKObjectType.workoutType()
        case .caffeine: return HKQuantityType(.dietaryCaffeine)
        case .steps: return HKQuantityType(.stepCount)
        case .activeKcal: return HKQuantityType(.activeEnergyBurned)
        case .weight: return HKQuantityType(.bodyMass)
        }
    }

    func sentIn(_ kind: HealthKind) -> HKUnit? {
        switch kind {
        case .skinTemp, .bodyTemp: return .degreeCelsius()
        case .hr, .respRate, .restingHr: return HKUnit.count().unitDivided(by: .minute())
        case .spo2: return .percent()                                            // 0...1
        case .caffeine: return .gramUnit(with: .milli)
        case .steps: return .count()
        case .activeKcal: return .kilocalorie()
        case .weight: return .gramUnit(with: .kilo)
        case .sleep, .exercise, .hrv: return nil
        }
    }

    /// Apple's sheet for reading these kinds. The request also names what is read and written already (`HealthAsk`):
    /// Apple Health shows only what it has not asked before, and would forget what a sheet leaves out.
    func ask(for kinds: [HealthKind]) async throws {
        let read = Set(kinds).union(HealthAsk.reading).compactMap { sampleType($0) as HKObjectType? }
        let write = HealthAsk.writing.compactMap { AppleHealthWriter.type($0) }
        try await store.askPatiently(write: Set(write), read: Set(read))
    }

    // MARK: Reading

    func page(_ kind: HealthKind, since mark: Data?, from: Double, limit: Int) async throws -> HealthPage {
        guard let type = sampleType(kind) else { return HealthPage([], next: nil) }
        return try await reading {
            var anchor = mark.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
            let recent = HKQuery.predicateForSamples(withStart: Date(timeIntervalSince1970: from), end: nil)
            while true {
                let query = HKAnchoredObjectQueryDescriptor(predicates: [.sample(type: type, predicate: recent)], anchor: anchor, limit: limit)
                let found = try await query.result(for: self.store)
                anchor = found.newAnchor
                let added = try await self.others(found.addedSamples, type, kind)
                // samples taken out again, and the app's own, are no news for the server, but there may be new ones behind them
                if added.isEmpty && (!found.deletedObjects.isEmpty || !found.addedSamples.isEmpty) { continue }
                let next = try NSKeyedArchiver.archivedData(withRootObject: found.newAnchor, requiringSecureCoding: true)
                return HealthPage(added, next: next)
            }
        }
    }

    func all(_ kind: HealthKind, from: Double, to: Double) async throws -> [HealthSample] {
        guard let type = sampleType(kind) else { return [] }
        return try await reading {
            let query = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: Self.span(from, to))], sortDescriptors: [])
            return try await self.others(try await query.result(for: self.store), type, kind)
        }
    }

    func hours(_ kind: HealthKind, from: Double, to: Double) async throws -> [HealthHour] {
        guard let type = sampleType(kind) as? HKQuantityType, let unit = sentIn(kind) else { return [] }
        return try await reading {
            let query = HKStatisticsCollectionQueryDescriptor(predicate: .quantitySample(type: type, predicate: Self.span(from, to)), options: .cumulativeSum,
                                                              anchorDate: Date(timeIntervalSince1970: from), intervalComponents: DateComponents(hour: 1))
            let found: HKStatisticsCollection
            do { found = try await query.result(for: self.store) } catch let e as HKError where e.code == .errorNoData { return [] }
            var out: [HealthHour] = []
            found.enumerateStatistics(from: Date(timeIntervalSince1970: from), to: Date(timeIntervalSince1970: to)) { hour, _ in
                out.append(HealthHour(start: hour.startDate.timeIntervalSince1970, total: hour.sumQuantity()?.doubleValue(for: unit) ?? 0))
            }
            return out
        }
    }

    /// Saved by this app itself: the nights it writes into Apple Health. Only a debug build's made-up test data
    /// (WrittenHealth.swift) is read like anyone else's.
    static func ours(_ s: HKSample) -> Bool {
        let own = s.sourceRevision.source.bundleIdentifier == HKSource.default().bundleIdentifier
        #if DEBUG
        return HealthMark.passOver(own: own, test: s.metadata?[HealthMark.test] != nil, debug: true)
        #else
        return HealthMark.passOver(own: own, test: false, debug: false)
        #endif
    }

    /// Of these, what others saved: without this app's own samples and without other apps' copies of them. For the
    /// kinds this app writes its own samples of that time are looked up, to know a copy by.
    private func others(_ found: [HKSample], _ type: HKSampleType, _ kind: HealthKind) async throws -> [HealthSample] {
        let samples = found.filter { !Self.ours($0) }.map { plain($0, kind) }
        guard HealthWrite.kinds.contains(kind), let from = samples.map(\.start).min(), let to = samples.map(\.end).max() else { return samples }
        let here = NSCompoundPredicate(andPredicateWithSubpredicates: [HKQuery.predicateForObjects(from: HKSource.default()), Self.span(from - 1, to + 1)])
        let query = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: here)], sortDescriptors: [])
        let own = try await query.result(for: store).filter { Self.ours($0) }.map { plain($0, kind) }
        return HealthMark.withoutCopies(kind, samples, of: own)
    }

    private static func span(_ from: Double, _ to: Double) -> NSPredicate {
        HKQuery.predicateForSamples(withStart: Date(timeIntervalSince1970: from), end: Date(timeIntervalSince1970: to))
    }

    private func reading<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch let e as HKError {
            switch e.code {
            case .errorDatabaseInaccessible: throw HealthReadProblem.locked
            case .errorUserCanceled: throw CancellationError()
            default: throw HealthReadProblem.failed(e.localizedDescription)
            }
        } catch let e as CancellationError { throw e } catch { throw HealthReadProblem.failed(error.localizedDescription) }
    }

    private func plain(_ s: HKSample, _ kind: HealthKind) -> HealthSample {
        let from = s.sourceRevision
        var value = 0.0
        if let q = s as? HKQuantitySample, let unit = sentIn(kind) { value = q.quantity.doubleValue(for: unit) }
        else if let c = s as? HKCategorySample { value = Double(c.value) }
        return HealthSample(id: s.uuid.uuidString, start: s.startDate.timeIntervalSince1970, end: s.endDate.timeIntervalSince1970, value: value,
                            source: HealthSource(id: from.source.bundleIdentifier, name: from.source.name, product: from.productType))
    }

    // MARK: Hearing about new samples

    func watch(_ kinds: [HealthKind], _ changed: @escaping @Sendable (HealthKind, HealthDone) -> Void) {
        let queries = kinds.compactMap { kind in
            sampleType(kind).map { type in
                HKObserverQuery(sampleType: type, predicate: nil) { _, done, error in
                    if error == nil { changed(kind, HealthDone(call: done)) } else { done() }
                }
            }
        }
        let before = lock.withLock { () -> [HKObserverQuery] in
            defer { watching = queries }
            return watching
        }
        for query in before { store.stop(query) }
        for query in queries { store.execute(query) }
    }

    func wake(for kinds: [HealthKind]) async -> Bool {
        guard available else { return false }
        var works = false
        for kind in HealthKind.allCases {
            guard let type = sampleType(kind) else { continue }
            if kinds.contains(kind) {
                do {
                    try await store.enableBackgroundDelivery(for: type, frequency: .hourly)
                    works = true
                } catch {
                    // the app is not allowed to (its entitlement is missing), or this kind doesn't do it
                }
            } else {
                try? await store.disableBackgroundDelivery(for: type)
            }
        }
        return works
    }
}
