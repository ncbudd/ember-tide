#if DEBUG && targetEnvironment(simulator)
import Foundation
import HealthKit
import SwiftUI
import EmberKit

/// For the tests in the simulator only (`-et-health-audit <address>` in the launch arguments): a button on the
/// "Watch or ring" page that tells the test what really is in the simulator's Apple Health, so the test can compare
/// it with the server's night number by number instead of believing what the page says.
///
/// Before it looks for the first time it can do one thing to Apple Health behind the writer's back
/// (`-et-health-probe`), to show how Apple Health and the writer behave:
/// - `resave`: saves every sample the writer wrote once more under the same id with the next version, without
///   deleting anything. Apple Health should replace each one, not keep two.
/// - `older`: the same with a lower version. Apple Health should keep what it has.
/// - `half`: deletes every second heart rate sample the writer wrote, as a person can in the Health app.
/// - `unmarked`: saves a sleep, a heart rate and a breathing rate sample from this app without the writer's mark at
///   `-et-health-probe-at` (seconds since 1970). The writer must never delete them, and the reader must not read them.
/// - `testdata`: saves one heart rate reading with the test mark at that moment. The reader reads it.
/// - `wipe`: deletes everything this app saved that does not carry the writer's mark (what the two above left, and
///   the made-up data of other tests).
///
/// `-et-health-batch <n>` makes the writer take samples out n at a time, so that a few nights are several rounds.
enum HealthAudit {
    static var address: String? { UserDefaults.standard.string(forKey: "et-health-audit") }
    private static var probe: String { UserDefaults.standard.string(forKey: "et-health-probe") ?? "" }
    private static var at: Double { UserDefaults.standard.double(forKey: "et-health-probe-at") }
    static var batch: Int? { let n = UserDefaults.standard.integer(forKey: "et-health-batch"); return n > 0 ? n : nil }

    /// The probe is done once, the first time the button is tapped.
    @MainActor private static var disturbed = false

    private static let types: [(HealthKind, HKSampleType)] = HealthWrite.kinds.compactMap { kind in AppleHealthWriter.type(kind).map { (kind, $0) } }

    /// Do what was asked, look, and tell the test. Returns a few words for the page.
    @MainActor static func run() async -> String {
        guard let address, let url = URL(string: address + "/audit") else { return "no address" }
        let store = HKHealthStore()
        var notes: [String] = []
        if !disturbed {
            disturbed = true
            do { notes = try await disturb(store) } catch { notes = ["probe \(probe) failed: \(error)"] }
        }
        var rows: [[Any]] = []
        for (kind, type) in types {
            do {
                let query = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: nil)], sortDescriptors: [SortDescriptor(\.startDate)])
                for s in try await query.result(for: store) { rows.append(row(kind, s)) }
            } catch let e as HKError where e.code == .errorAuthorizationNotDetermined || e.code == .errorAuthorizationDenied {
                notes.append("\(kind.rawValue): nothing to see, Apple Health was not asked or said no")
            } catch {
                notes.append("\(kind.rawValue) could not be read: \(error)")
            }
        }
        let writer = AppleHealthWriter()
        await writer.learn()
        let leave = Dictionary(uniqueKeysWithValues: HealthWrite.kinds.map { ($0.rawValue, writer.leave($0).rawValue) })
        let raw = await writer.raw()
        let body: [String: Any] = ["probe": probe, "notes": notes, "leave": leave, "raw": raw, "own": HKSource.default().bundleIdentifier, "samples": rows]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 30
        do {
            let (_, answer) = try await URLSession.shared.data(for: request)
            return "\((answer as? HTTPURLResponse)?.statusCode ?? 0): \(rows.count) samples"
        } catch {
            return "not sent: \(error.localizedDescription)"
        }
    }

    /// kind, start, end, value, id, version, time zone, night, test mark, source, device
    private static func row(_ kind: HealthKind, _ s: HKSample) -> [Any] {
        var value = 0.0
        if let q = s as? HKQuantitySample { value = q.quantity.doubleValue(for: AppleHealthWriter.perMinute) }
        else if let c = s as? HKCategorySample { value = Double(c.value) }
        let meta = s.metadata ?? [:]
        return [kind.rawValue, s.startDate.timeIntervalSince1970, s.endDate.timeIntervalSince1970, value,
                meta[HKMetadataKeySyncIdentifier] as? String ?? "", (meta[HKMetadataKeySyncVersion] as? NSNumber)?.int64Value ?? 0,
                meta[HKMetadataKeyTimeZone] as? String ?? "", meta[HealthMark.night] as? String ?? "", meta[HealthMark.test] != nil,
                s.sourceRevision.source.bundleIdentifier, s.device?.name ?? ""]
    }

    private static func own(_ store: HKHealthStore, _ type: HKSampleType) async throws -> [HKSample] {
        let query = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: HKQuery.predicateForObjects(from: HKSource.default()))],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store)
    }

    private static func disturb(_ store: HKHealthStore) async throws -> [String] {
        var notes: [String] = []
        func when(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }
        switch probe {
        case "resave", "older":
            for (kind, type) in types where store.authorizationStatus(for: type) == .sharingAuthorized {
                var again: [HKObject] = []
                for s in try await own(store, type) {
                    guard var meta = s.metadata, meta[HealthMark.night] != nil, let version = (meta[HKMetadataKeySyncVersion] as? NSNumber)?.int64Value else { continue }
                    meta[HKMetadataKeySyncVersion] = NSNumber(value: probe == "resave" ? version + 1 : version - 1)
                    if let q = s as? HKQuantitySample {
                        again.append(HKQuantitySample(type: q.quantityType, quantity: q.quantity, start: s.startDate, end: s.endDate, device: s.device, metadata: meta))
                    } else if let c = s as? HKCategorySample {
                        again.append(HKCategorySample(type: c.categoryType, value: c.value, start: s.startDate, end: s.endDate, device: s.device, metadata: meta))
                    }
                }
                if !again.isEmpty { try await store.save(again) }
                notes.append("\(probe) \(kind.rawValue): \(again.count)")
            }
        case "half":
            let mine = try await own(store, HKQuantityType(.heartRate)).filter { $0.metadata?[HealthMark.night] != nil }
            let gone = mine.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
            if !gone.isEmpty { try await store.delete(gone) }
            notes.append("half hr: \(gone.count) of \(mine.count)")
        case "unmarked":
            let rate = HKQuantity(unit: AppleHealthWriter.perMinute, doubleValue: 77)
            try await store.save([
                HKCategorySample(type: HKCategoryType(.sleepAnalysis), value: HealthSleep.Value.core.rawValue, start: when(at), end: when(at + 600)),
                HKQuantitySample(type: HKQuantityType(.heartRate), quantity: rate, start: when(at), end: when(at + 60)),
                HKQuantitySample(type: HKQuantityType(.respiratoryRate), quantity: rate, start: when(at), end: when(at + 60)),
            ] as [HKObject])
            notes.append("unmarked: 3")
        case "testdata":
            try await store.save(HKQuantitySample(type: HKQuantityType(.heartRate), quantity: HKQuantity(unit: AppleHealthWriter.perMinute, doubleValue: 61),
                                                  start: when(at), end: when(at), metadata: [HealthMark.test: true]))
            notes.append("testdata: 1")
        case "wipe":
            for (kind, type) in types where store.authorizationStatus(for: type) == .sharingAuthorized {
                let other = try await own(store, type).filter { $0.metadata?[HealthMark.night] == nil }
                if !other.isEmpty { try await store.delete(other) }
                notes.append("wipe \(kind.rawValue): \(other.count)")
            }
        default: break
        }
        return notes
    }
}

/// The button, and what came of it.
struct HealthAuditButton: View {
    @State private var said = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(busy ? "Looking…" : "Tell the test what is in Apple Health") {
                busy = true
                said = ""
                Task {
                    said = await HealthAudit.run()
                    busy = false
                }
            }
            .buttonStyle(SoftButtonStyle())
            .disabled(busy)
            .accessibilityIdentifier("health-audit")
            if !said.isEmpty { Text(said).font(.footnote).accessibilityIdentifier("health-audit-said") }
        }
    }
}
#endif
