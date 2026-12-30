import Foundation
import HealthKit
import EmberKit

/// Apple Health as the writer of the person's nights needs it: the store itself, or a stand-in for the states the
/// simulator cannot be brought into.
protocol HealthWritePhone: HealthWriteStore {
    var available: Bool { get }
    /// What Apple Health says about writing this kind right now.
    func leave(_ kind: HealthKind) -> HealthWriteWords.Leave
    /// Apple's sheet for writing these kinds. It shows only the kinds it was never shown for.
    func ask(for kinds: [HealthKind]) async throws
}

/// Writes into Apple Health itself: sleep, heart rate and breathing rate, and nothing else.
///
/// Everything it saves carries the night it belongs to (`HealthMark.night`), an id of its own and a version, and the
/// time zone of the night. It deletes only samples that come from this app and carry that mark, so nothing a watch,
/// another app or the person put in is ever touched (Apple Health would not let it either).
final class AppleHealthWriter: HealthWritePhone, @unchecked Sendable {
    private let store = HKHealthStore()

    var available: Bool { HKHealthStore.isHealthDataAvailable() }

    static func type(_ kind: HealthKind) -> HKSampleType? {
        switch kind {
        case .sleep: return HKCategoryType(.sleepAnalysis)
        case .hr: return HKQuantityType(.heartRate)
        case .respRate: return HKQuantityType(.respiratoryRate)
        default: return nil
        }
    }

    static let perMinute = HKUnit.count().unitDivided(by: .minute())

    func leave(_ kind: HealthKind) -> HealthWriteWords.Leave {
        guard available, let type = Self.type(kind) else { return .denied }
        switch store.authorizationStatus(for: type) {
        case .sharingAuthorized: return .allowed
        case .sharingDenied: return .denied
        case .notDetermined: return .notAsked
        @unknown default: return .notAsked
        }
    }

    func allowed(_ kind: HealthKind) async -> Bool { leave(kind) == .allowed }

    func ask(for kinds: [HealthKind]) async throws {
        let types = Set(kinds.compactMap { Self.type($0) })
        guard available, !types.isEmpty else { return }
        try await store.requestAuthorization(toShare: types, read: [])
    }

    func clear(_ kind: HealthKind, from: Int64?, to: Int64?) async throws {
        var parts: [NSPredicate] = [HKQuery.predicateForObjects(withMetadataKey: HealthMark.night)]
        if let from { parts.append(NSPredicate(format: "%K >= %@", HKPredicateKeyPathStartDate, Date(timeIntervalSince1970: Double(from)) as NSDate)) }
        if let to { parts.append(NSPredicate(format: "%K < %@", HKPredicateKeyPathStartDate, Date(timeIntervalSince1970: Double(to)) as NSDate)) }
        try await clear(kind, parts) { s in
            let at = s.startDate.timeIntervalSince1970
            return s.metadata?[HealthMark.night] != nil && (from.map { at >= Double($0) } ?? true) && (to.map { at < Double($0) } ?? true)
        }
    }

    func clear(_ kind: HealthKind, night: String) async throws {
        try await clear(kind, [HKQuery.predicateForObjects(withMetadataKey: HealthMark.night, operatorType: .equalTo, value: night)]) { s in
            s.metadata?[HealthMark.night] as? String == night
        }
    }

    /// Delete what the writer saved of a kind and `which` picks out. Asked of Apple Health with `parts`, and then
    /// looked at once more one by one: nothing goes that does not come from this app, carry the writer's mark and fit.
    private func clear(_ kind: HealthKind, _ parts: [NSPredicate], _ which: @escaping (HKSample) -> Bool) async throws {
        guard let type = Self.type(kind) else { return }
        guard leave(kind) == .allowed else { throw HealthWriteProblem.notAllowed }
        try await calling(saving: false) {
            let mine = NSCompoundPredicate(andPredicateWithSubpredicates: [HKQuery.predicateForObjects(from: HKSource.default())] + parts)
            let query = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: mine)], sortDescriptors: [])
            let found = try await query.result(for: self.store)
            let own = HKSource.default().bundleIdentifier
            let gone = found.filter { $0.sourceRevision.source.bundleIdentifier == own && $0.metadata?[HealthMark.night] != nil && which($0) }
            guard !gone.isEmpty else { return }
            try await self.store.delete(gone)
        }
    }

    func save(_ kind: HealthKind, _ samples: [HealthWrite.Sample], night: String, version: Int64, zone: String?, device: String) async throws {
        guard let type = Self.type(kind) else { return }
        guard leave(kind) == .allowed else { throw HealthWriteProblem.notAllowed }
        let objects = try Self.objects(type, samples, night: night, version: version, zone: zone, device: device)
        guard !objects.isEmpty else { return }
        try await calling(saving: true) { try await self.store.save(objects) }
    }

    /// The samples as Apple Health takes them. Whatever it would not take is found here: HealthKit does not answer a
    /// sample it cannot make with an error, it stops the app.
    static func objects(_ type: HKSampleType, _ samples: [HealthWrite.Sample], night: String, version: Int64, zone: String?,
                        device: String) throws -> [HKObject] {
        let from = HKDevice(name: device, manufacturer: nil, model: nil, hardwareVersion: nil, firmwareVersion: nil, softwareVersion: nil,
                            localIdentifier: nil, udiDeviceIdentifier: nil)
        var out: [HKObject] = []
        for s in samples {
            guard s.start > 0, s.end >= s.start, s.value.isFinite else { throw HealthWriteProblem.refused("a sample that ends before it begins") }
            let long = Double(s.end - s.start)
            guard long >= type.minimumAllowedDuration, long <= type.maximumAllowedDuration else {
                throw HealthWriteProblem.refused("a sample of \(Int(long)) seconds")
            }
            var meta: [String: Any] = [HKMetadataKeySyncIdentifier: s.id, HKMetadataKeySyncVersion: NSNumber(value: version), HealthMark.night: night]
            if let zone { meta[HKMetadataKeyTimeZone] = zone }
            let start = Date(timeIntervalSince1970: Double(s.start)), end = Date(timeIntervalSince1970: Double(s.end))
            if let type = type as? HKCategoryType {
                guard s.value == s.value.rounded(), let stage = HKCategoryValueSleepAnalysis(rawValue: Int(s.value)) else {
                    throw HealthWriteProblem.refused("a sleep stage Apple Health does not know")
                }
                out.append(HKCategorySample(type: type, value: stage.rawValue, start: start, end: end, device: from, metadata: meta))
            } else if let type = type as? HKQuantityType {
                guard s.value > 0 else { throw HealthWriteProblem.refused("a reading of nothing") }
                out.append(HKQuantitySample(type: type, quantity: HKQuantity(unit: perMinute, doubleValue: s.value), start: start, end: end,
                                            device: from, metadata: meta))
            }
        }
        return out
    }

    private func calling(saving: Bool, _ work: () async throws -> Void) async throws {
        do { try await work() } catch let e as HKError {
            switch e.code {
            case .errorDatabaseInaccessible: throw HealthWriteProblem.locked
            case .errorAuthorizationDenied, .errorAuthorizationNotDetermined: throw HealthWriteProblem.notAllowed
            case .errorInvalidArgument where saving: throw HealthWriteProblem.refused(e.localizedDescription)
            default: throw HealthWriteProblem.failed(e.localizedDescription)
            }
        } catch let e as HealthWriteProblem {
            throw e
        } catch {
            throw HealthWriteProblem.failed(error.localizedDescription)
        }
    }
}

#if DEBUG
/// Apple Health in the states a test cannot bring the simulator's into: `-et-health-write` in the launch arguments
/// with `locked` (sealed, as while the phone is locked), `failing` (takes nothing), `refusing` (does not accept the
/// samples as they are) or `denied` (the person said no in the Health app). It keeps what it is given in memory.
final class FakeHealthWriter: HealthWritePhone, @unchecked Sendable {
    private let mode: String
    private let lock = NSLock()
    private var saved: [HealthKind: [HealthWrite.Sample]] = [:]

    /// Nil unless a test asks for it.
    static func asked() -> FakeHealthWriter? {
        UserDefaults.standard.string(forKey: "et-health-write").map(FakeHealthWriter.init)
    }

    private init(_ mode: String) { self.mode = mode }

    var available: Bool { true }
    func leave(_ kind: HealthKind) -> HealthWriteWords.Leave { mode == "denied" ? .denied : .allowed }
    func allowed(_ kind: HealthKind) async -> Bool { leave(kind) == .allowed }
    func ask(for kinds: [HealthKind]) async throws {}

    func clear(_ kind: HealthKind, from: Int64?, to: Int64?) async throws {
        if mode == "locked" { throw HealthWriteProblem.locked }
        let lo = from ?? Int64.min, hi = to ?? Int64.max
        lock.withLock { saved[kind] = (saved[kind] ?? []).filter { $0.start < lo || $0.start >= hi } }
    }

    func clear(_ kind: HealthKind, night: String) async throws {
        if mode == "locked" { throw HealthWriteProblem.locked }
        lock.withLock { saved[kind] = (saved[kind] ?? []).filter { !$0.id.contains(":\(night):") } }
    }

    func save(_ kind: HealthKind, _ samples: [HealthWrite.Sample], night: String, version: Int64, zone: String?, device: String) async throws {
        if mode == "failing" { throw HealthWriteProblem.failed("made up for a test") }
        if mode == "refusing" { throw HealthWriteProblem.refused("made up for a test") }
        lock.withLock { saved[kind, default: []] += samples }
    }
}
#endif
