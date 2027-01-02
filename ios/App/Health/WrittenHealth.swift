#if DEBUG && targetEnvironment(simulator)
import Foundation
import HealthKit
import EmberKit

/// The made-up data of FakeHealth.swift, written into the simulator's own Apple Health and read back from there the
/// way the app reads a person's: `-et-health written`. Everything then comes from this app, so of the sleep only the
/// watch's is written, and the time in bed. Apple lets no app write the wrist temperature. Every sample carries
/// `HealthMark.test`: without it the reader would pass it over, like everything else this app saves.
///
/// With `-et-health-late 1` nothing is written but a little more sleep, twelve seconds after the start.
final class WrittenHealth: HealthPhone, @unchecked Sendable {
    private let apple = AppleHealth()
    private let store = HKHealthStore()
    private let made: FakeHealth

    init(_ made: FakeHealth, woke: Double, late: Bool) {
        self.made = made
        guard late else { return }
        Task { [store] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            try? await store.save(HKCategorySample(type: HKCategoryType(.sleepAnalysis), value: HealthSleep.Value.core.rawValue,
                                                   start: Date(timeIntervalSince1970: woke), end: Date(timeIntervalSince1970: woke + 1200),
                                                   metadata: Self.mark))
        }
    }

    var available: Bool { apple.available }

    private static let mark: [String: Any] = [HealthMark.test: true]

    func ask(for kinds: [HealthKind]) async throws {
        let types = kinds.compactMap { apple.sampleType($0) }
        let share = types.filter { $0 != HKQuantityType(.appleSleepingWristTemperature) }
        try await store.requestAuthorization(toShare: Set(share), read: Set(types))
        for kind in kinds where kind != .skinTemp { try await write(kind) }
        try await apple.ask(for: kinds)
    }

    private func write(_ kind: HealthKind) async throws {
        guard let type = apple.sampleType(kind) else { return }
        func at(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }
        let samples = made.samples[kind] ?? []
        if kind == .exercise {
            for s in samples {
                let how = HKWorkoutConfiguration()
                how.activityType = .running
                let workout = HKWorkoutBuilder(healthStore: store, configuration: how, device: nil)
                try await workout.beginCollection(at: at(s.start))
                try await workout.addMetadata(Self.mark)
                try await workout.endCollection(at: at(s.end))
                _ = try await workout.finishWorkout()
            }
            return
        }
        var out: [HKObject] = []
        if let type = type as? HKCategoryType {
            for s in samples where s.source.device == "Apple Watch" || Int(s.value) == HealthSleep.Value.inBed.rawValue {
                out.append(HKCategorySample(type: type, value: Int(s.value), start: at(s.start), end: at(s.end), metadata: Self.mark))
            }
        } else if let type = type as? HKQuantityType, let unit = apple.sentIn(kind) {
            for s in samples {
                out.append(HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: s.value), start: at(s.start), end: at(s.end), metadata: Self.mark))
            }
            for h in made.totals[kind] ?? [] where h.total > 0 {
                let start = (h.start / 3600).rounded() * 3600                     // Apple Health splits what runs over an hour
                out.append(HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: h.total), start: at(start), end: at(start + 3600),
                                            metadata: Self.mark))
            }
        }
        if !out.isEmpty { try await store.save(out) }
    }

    func page(_ kind: HealthKind, since mark: Data?, from: Double, limit: Int) async throws -> HealthPage {
        try await apple.page(kind, since: mark, from: from, limit: limit)
    }
    func all(_ kind: HealthKind, from: Double, to: Double) async throws -> [HealthSample] { try await apple.all(kind, from: from, to: to) }
    func hours(_ kind: HealthKind, from: Double, to: Double) async throws -> [HealthHour] { try await apple.hours(kind, from: from, to: to) }
    func watch(_ kinds: [HealthKind], _ changed: @escaping @Sendable (HealthKind, HealthDone) -> Void) { apple.watch(kinds, changed) }
    func wake(for kinds: [HealthKind]) async -> Bool { await apple.wake(for: kinds) }
}
#endif
