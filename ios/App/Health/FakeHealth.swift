#if DEBUG
import Foundation
import EmberKit

/// Made-up health data for the simulator, which has none: `-et-health fake` in the launch arguments, with
/// `-et-health-woke` for the moment (seconds since 1970) the person last got up, which everything else is placed around.
///
/// The last three nights with an Apple Watch, under them the phone's own idea of the same nights, and for the last one
/// a third app's. The wrist temperature of eight nights, heart rate every five minutes in the night and every half
/// hour after it, and a little of everything else.
///
/// Instead of `fake`: `silent` answers like Apple Health does when the person refused everything (no error, and
/// nothing to read), `broken` cannot show Apple's sheet, `missing` is a device without Apple Health.
/// `-et-health-late 1` adds what the watch only hands over later: a reading from the night, and more steps.
/// `written`: see WrittenHealth.swift.
final class FakeHealth: HealthPhone, @unchecked Sendable {
    private let mode: String
    private(set) var samples: [HealthKind: [HealthSample]] = [:]
    private(set) var totals: [HealthKind: [HealthHour]] = [:]

    /// Nil unless a test asks for it.
    static func asked() -> (any HealthPhone)? {
        let set = UserDefaults.standard
        guard let mode = set.string(forKey: "et-health") else { return nil }
        let woke = set.double(forKey: "et-health-woke"), late = set.bool(forKey: "et-health-late")
        #if targetEnvironment(simulator)
        if mode == "written" { return WrittenHealth(FakeHealth("fake", woke: woke, late: false), woke: woke, late: late) }
        #endif
        return FakeHealth(mode, woke: woke, late: late)
    }

    private init(_ mode: String, woke: Double, late: Bool) {
        self.mode = mode
        guard mode == "fake" else { return }
        let watch = HealthSource(id: "com.apple.health.WATCH", name: "Left's Apple Watch", product: "Watch7,5")
        let phone = HealthSource(id: "com.apple.health.PHONE", name: "Left's iPhone", product: "iPhone17,1")
        let app = HealthSource(id: "com.example.sleepapp", name: "A sleep app", product: "iPhone17,1")
        let scale = HealthSource(id: "com.withings.wiScaleNG", name: "Withings", product: "iPhone17,1")
        let hour = 3600.0, day = 86400.0

        func add(_ kind: HealthKind, _ start: Double, _ end: Double?, _ value: Double, _ source: HealthSource) {
            let id = "\(kind.rawValue)-\(source.id)-\(Int(start))-\(value)"
            samples[kind, default: []].append(HealthSample(id: id, start: start, end: end, value: value, source: source))
        }
        for back in [2.0, 1, 0] {
            let up = woke - back * day, bed = up - 8 * hour
            // minutes into the night, and the stage from there on (HealthKit's own numbers)
            let stages: [(Double, HealthSleep.Value)] = [(0, .awake), (12, .core), (45, .deep), (95, .core), (130, .rem), (150, .core), (215, .deep),
                                                         (250, .core), (290, .rem), (330, .awake), (336, .core), (400, .rem), (450, .core), (480, .awake)]
            for (a, b) in zip(stages, stages.dropFirst()) { add(.sleep, bed + a.0 * 60, bed + b.0 * 60, Double(a.1.rawValue), watch) }
            add(.sleep, bed - 0.5 * hour, up + 0.2 * hour, Double(HealthSleep.Value.inBed.rawValue), phone)
            add(.sleep, bed, up, Double(HealthSleep.Value.asleep.rawValue), phone)
            for i in 0..<96 { add(.hr, bed + Double(i) * 300, nil, 52 + Double((i * 7) % 9), watch) }
            for i in 0..<16 { add(.respRate, bed + Double(i) * 1800, nil, 13.5 + Double(i % 4) / 2, watch) }
            for i in 0..<8 { add(.spo2, bed + Double(i) * hour, nil, 0.95 + Double(i % 3) / 100, watch) }
            for i in 0..<8 { add(.hrv, bed + Double(i) * hour, nil, 80, watch) }
            add(.restingHr, up - 7 * hour, up + 2 * hour, 51 + back, watch)
        }
        for i in 1...4 { add(.hr, woke + Double(i) * 1800, nil, 70 + Double(i), watch) }
        for back in stride(from: 7.0, through: 0, by: -1) {
            add(.skinTemp, woke - back * day - 8 * hour, woke - back * day, back == 0 ? 35.5 : 35 + back / 100, watch)
        }
        add(.sleep, woke - 8.1 * hour, woke - 3 * hour, Double(HealthSleep.Value.core.rawValue), app)
        add(.sleep, woke - 3 * hour, woke + 0.1 * hour, Double(HealthSleep.Value.deep.rawValue), app)
        add(.bodyTemp, woke + 0.5 * hour, nil, 36.7, scale)
        add(.weight, woke + 0.6 * hour, nil, 72.4, scale)
        add(.caffeine, woke + 1 * hour, nil, 95, HealthSource(id: "com.apple.Health", name: "Health"))
        add(.exercise, woke - 13 * hour, woke - 12.25 * hour, 0, watch)
        for i in 0..<30 {
            let start = woke - Double(30 - i) * hour
            let awake = i < 13 || i > 22
            totals[.steps, default: []].append(HealthHour(start: start, total: awake ? 400 + Double(i * 10) : 0))
            totals[.activeKcal, default: []].append(HealthHour(start: start, total: awake ? 40 + Double(i) : 0))
        }
        if late {
            add(.hr, woke - 4 * hour + 150, nil, 55, watch)
            totals[.steps]?[29] = HealthHour(start: woke - hour, total: 1234)
        }
    }

    var available: Bool { mode != "missing" }

    func ask(for kinds: [HealthKind]) async throws {
        if mode == "broken" { throw HealthReadProblem.failed("The sheet didn't open.") }
    }

    func page(_ kind: HealthKind, since mark: Data?, from: Double, limit: Int) async throws -> HealthPage {
        let all = samples[kind] ?? []
        let done = mark.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
        let next = min(all.count, done + limit)
        return HealthPage(all[min(done, next)..<next].filter { $0.end >= from }, next: Data("\(next)".utf8))
    }
    func all(_ kind: HealthKind, from: Double, to: Double) async throws -> [HealthSample] {
        (samples[kind] ?? []).filter { $0.end > from && $0.start < to }
    }
    func hours(_ kind: HealthKind, from: Double, to: Double) async throws -> [HealthHour] {
        (totals[kind] ?? []).filter { $0.start >= from && $0.start < to }
    }
    func watch(_ kinds: [HealthKind], _ changed: @escaping @Sendable (HealthKind, HealthDone) -> Void) {}
    func wake(for kinds: [HealthKind]) async -> Bool { !kinds.isEmpty }
}
#endif
