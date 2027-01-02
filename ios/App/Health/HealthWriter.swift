import Foundation
import HealthKit
import EmberKit

/// Apple Health as the writer of the person's nights needs it: the store itself, or a stand-in for the states the
/// simulator cannot be brought into.
protocol HealthWritePhone: HealthWriteStore {
    var available: Bool { get }
    /// What Apple Health says about writing this kind right now.
    func leave(_ kind: HealthKind) -> HealthWriteWords.Leave
    /// Ask Apple Health which kinds its sheet would still be shown for; `leave` goes by the last answer.
    func learn() async
    /// Apple's sheet for writing these kinds. It shows only the kinds it was never shown for.
    func ask(for kinds: [HealthKind]) async throws
}

/// What the app reads from Apple Health and what it writes there, for whoever shows Apple's sheet next.
///
/// Apple's sheet settles reading and writing of a kind in one go, and Apple Health forgets the half the sheet did
/// not name: a sheet for reading heart rate takes back the permission to write it, without the person having said
/// so (seen in the simulator; `HealthWriteTests.testWritingNextToReading`). So every request names both halves as
/// they stand: the kinds the person switched on for writing, and the kinds the app reads.
enum HealthAsk {
    private static let lock = NSLock()
    private static var read: Set<HealthKind> = []
    private static var write: Set<HealthKind> = []

    /// The kinds Apple Health was asked to let the app read, while it is connected.
    static var reading: Set<HealthKind> {
        get { lock.withLock { read } }
        set { lock.withLock { read = newValue } }
    }

    /// The kinds the person switched on for writing.
    static var writing: Set<HealthKind> {
        get { lock.withLock { write } }
        set { lock.withLock { write = newValue } }
    }
}

extension HKHealthStore {
    /// Apple's sheet; asked for once more when Apple Health was too slow to open it (`HealthAsking`).
    func askPatiently(write: Set<HKSampleType>, read: Set<HKObjectType>) async throws {
        try await HealthAsking.patiently(closed: { ($0 as? HKError)?.code == .errorUserCanceled }) {
            try await requestAuthorization(toShare: write, read: read)
        }
    }
}

/// Writes into Apple Health itself: sleep, heart rate and breathing rate, and nothing else.
///
/// Everything it saves carries the night it belongs to (`HealthMark.night`), an id of its own and a version, and the
/// time zone of the night. It deletes only samples that come from this app and carry that mark, so nothing a watch,
/// another app or the person put in is ever touched (Apple Health would not let it either).
final class AppleHealthWriter: HealthWritePhone, @unchecked Sendable {
    private let store = HKHealthStore()
    private let lock = NSLock()
    /// Kinds Apple's sheet would be shown for if writing them were asked for now.
    private var unasked: Set<HealthKind> = []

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
        // Apple Health also says "denied" for a kind whose writing the person was never asked about, once its sheet
        // was shown for reading that kind. Only a kind the sheet would not be shown for again was really refused.
        case .sharingDenied: return lock.withLock({ unasked.contains(kind) }) ? .notAsked : .denied
        case .notDetermined: return .notAsked
        @unknown default: return .notAsked
        }
    }

    func learn() async {
        guard available else { return }
        var found: Set<HealthKind> = []
        for kind in HealthWrite.kinds {
            guard let type = Self.type(kind) else { continue }
            let asked = try? await store.statusForAuthorizationRequest(toShare: [type], read: [])
            if asked == .shouldRequest { found.insert(kind) }
        }
        let now = found
        lock.withLock { unasked = now }
    }

    #if DEBUG
    /// For the tests: what Apple Health itself answers for each kind, before this app reads anything into it: may it
    /// be written, would Apple's sheet be shown for writing it, and would it be shown for reading it.
    func raw() async -> [String: String] {
        var out: [String: String] = [:]
        for kind in HealthWrite.kinds {
            guard let type = Self.type(kind) else { continue }
            let status: String
            switch store.authorizationStatus(for: type) {
            case .sharingAuthorized: status = "authorized"
            case .sharingDenied: status = "denied"
            case .notDetermined: status = "notDetermined"
            @unknown default: status = "unknown"
            }
            let asked = try? await store.statusForAuthorizationRequest(toShare: [type], read: [])
            let sheet = asked == .shouldRequest ? "sheet" : asked == .unnecessary ? "no sheet" : "unknown"
            let reading = try? await store.statusForAuthorizationRequest(toShare: [], read: [type])
            let read = reading == .shouldRequest ? "sheet" : reading == .unnecessary ? "no sheet" : "unknown"
            out[kind.rawValue] = "\(status), \(sheet), to read: \(read)"
        }
        return out
    }
    #endif

    func allowed(_ kind: HealthKind) async -> Bool { leave(kind) == .allowed }

    func ask(for kinds: [HealthKind]) async throws {
        let types = Set(kinds.compactMap { Self.type($0) })
        guard available, !types.isEmpty else { return }
        let reader = AppleHealth()
        let read = Set(HealthAsk.reading.compactMap { reader.sampleType($0) as HKObjectType? })
        try await store.askPatiently(write: types.union(HealthAsk.writing.compactMap { Self.type($0) }), read: read)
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

    /// Samples looked at and deleted at a time: years of nights with a heart rate for every minute don't fit in memory.
    private static var batch: Int {
        #if DEBUG && targetEnvironment(simulator)
        if let few = HealthAudit.batch { return few }
        #endif
        return 2000
    }

    /// Delete what the writer saved of a kind and `which` picks out. Asked of Apple Health with `parts`, and then
    /// looked at once more one by one: nothing goes that does not come from this app, carry the writer's mark and fit.
    /// Cut off half way, it is simply done again: what is gone is gone, and the list still names the kind until all of
    /// it is.
    private func clear(_ kind: HealthKind, _ parts: [NSPredicate], _ which: @escaping (HKSample) -> Bool) async throws {
        guard let type = Self.type(kind) else { return }
        guard leave(kind) == .allowed else { throw HealthWriteProblem.notAllowed }
        try await calling(saving: false) {
            let mine = NSCompoundPredicate(andPredicateWithSubpredicates: [HKQuery.predicateForObjects(from: HKSource.default())] + parts)
            let batch = Self.batch
            let query = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: mine)], sortDescriptors: [], limit: batch)
            let own = HKSource.default().bundleIdentifier
            var before: Set<UUID> = []
            while true {
                try Task.checkCancellation()
                let found = try await query.result(for: self.store)
                let gone = found.filter { $0.sourceRevision.source.bundleIdentifier == own && $0.metadata?[HealthMark.night] != nil && which($0) }
                guard !gone.isEmpty else { return }
                // (never seen: Apple Health still has what it said it deleted. Then this must not go on for ever)
                let ids = Set(gone.map(\.uuid))
                guard before.isDisjoint(with: ids) else { throw HealthWriteProblem.failed("it kept what was deleted") }
                try await self.store.delete(gone)
                if found.count < batch { return }
                before = ids
            }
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
    func learn() async {}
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
