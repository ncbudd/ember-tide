import Foundation
import EmberKit

/// JSON-fixture-driven `HealthStore` for the iOS Simulator and UI tests (`-et-health fake`).
final class FakeHealth: HealthStore, @unchecked Sendable {
    struct FixtureFile: Codable, Sendable {
        let samples: [FixtureItem]
    }

    /// One sample in a JSON fixture. Supports relative hour offsets (so timestamps are always fresh for the test
    /// server regardless of date/clock) or absolute epoch seconds.
    struct FixtureItem: Codable, Sendable {
        let kind: HealthKind
        let startOffsetHours: Double?
        let endOffsetHours: Double?
        let start: Double?
        let end: Double?
        let value: Double
        let sourceId: String
        let uuid: String
        let deviceName: String?
        let productType: String?
        let isRelative: Bool?
        let sleepStage: HealthSleepValue?
        let timeZoneId: String?
    }

    let isAvailable: Bool
    private let denyReads: Bool
    private let refuseAuth: Bool
    private let items: [FixtureItem]
    private let referenceNow: Date
    private let lock = NSLock()
    private var observerHandler: (@Sendable (HealthKind, @escaping @Sendable () -> Void) -> Void)?
    private var observedKinds: Set<HealthKind> = []

    init(
        isAvailable: Bool = true,
        denyReads: Bool = false,
        refuseAuth: Bool = false,
        items: [FixtureItem],
        referenceNow: Date = Date()
    ) {
        self.isAvailable = isAvailable
        self.denyReads = denyReads
        self.refuseAuth = refuseAuth
        self.items = items
        self.referenceNow = referenceNow
    }

    var availableKinds: Set<HealthKind> {
        isAvailable ? Set(HealthKind.allCases) : []
    }

    static func fromLaunchArguments(_ arguments: [String]) -> FakeHealth {
        let unavailable = arguments.contains("-et-health-unavailable")
        let denyReads = arguments.contains("-et-health-deny")
        let refuseAuth = arguments.contains("-et-health-refuse")

        var jsonData: Data?
        if let idx = arguments.firstIndex(of: "-et-health-fixture"), arguments.indices.contains(idx + 1) {
            let path = arguments[idx + 1]
            jsonData = try? Data(contentsOf: URL(fileURLWithPath: path))
        }
        let data = jsonData ?? Data(defaultFixtureJSON.utf8)
        let decoded = (try? JSONDecoder().decode(FixtureFile.self, from: data))?.samples ?? []
        return FakeHealth(
            isAvailable: !unavailable,
            denyReads: denyReads,
            refuseAuth: refuseAuth,
            items: decoded
        )
    }

    func requestReadAccess(for kinds: Set<HealthKind>) async throws {
        guard isAvailable else { throw HealthStoreError.unavailable }
        if refuseAuth {
            throw HealthStoreError.authorizationFailed("Apple Health access wasn't allowed.")
        }
    }

    func readSamples(kind: HealthKind, from: Date, to: Date, anchorData: Data?) async throws -> HealthReadResult {
        guard isAvailable else { throw HealthStoreError.unavailable }
        let token = Data("fake-anchor-\(kind.rawValue)-v1".utf8)
        // HealthKit-realistic refused read permission: authorization succeeded, queries simply return nothing.
        if denyReads {
            return HealthReadResult(samples: [], newAnchorData: token)
        }
        // Incremental anchored query with our existing token means nothing new arrived since last read.
        if anchorData == token {
            return HealthReadResult(samples: [], newAnchorData: token)
        }

        // Anchor offsets to the top of the current hour so hourly steps/calories always land on clean hour boundaries.
        let baseSec = floor(referenceNow.timeIntervalSince1970 / 3600.0) * 3600.0
        let resolved: [HealthSample] = items.compactMap { item in
            guard item.kind == kind else { return nil }
            let startSec: Double
            let endSec: Double
            if let sOff = item.startOffsetHours {
                startSec = baseSec + sOff * 3600.0
                endSec = baseSec + (item.endOffsetHours ?? sOff) * 3600.0
            } else if let s = item.start {
                startSec = s
                endSec = item.end ?? s
            } else {
                return nil
            }
            let startDate = Date(timeIntervalSince1970: startSec)
            let endDate = Date(timeIntervalSince1970: endSec)
            guard endDate >= from, startDate <= to else { return nil }
            return HealthSample(
                kind: item.kind,
                start: startDate,
                end: endDate,
                value: item.value,
                sourceId: item.sourceId,
                uuid: item.uuid,
                deviceName: item.deviceName,
                productType: item.productType,
                isRelative: item.isRelative,
                sleepStage: item.sleepStage,
                timeZoneId: item.timeZoneId
            )
        }
        return HealthReadResult(samples: resolved, newAnchorData: token)
    }

    func startObserving(
        kinds: Set<HealthKind>,
        onChange: @escaping @Sendable (HealthKind, @escaping @Sendable () -> Void) -> Void
    ) {
        lock.withLock {
            observedKinds = kinds
            observerHandler = onChange
        }
    }

    func stopObserving() {
        lock.withLock {
            observedKinds = []
            observerHandler = nil
        }
    }

    func enableBackgroundDelivery(for kinds: Set<HealthKind>) async {}
    func disableBackgroundDelivery() async {}

    /// Built-in JSON fixture covering all 13 kinds, placed 25–34 hours in the past so samples are always inside the
    /// 48-hour / 7-day read window and strictly before any simulated bed clock on the test server.
    static let defaultFixtureJSON: String = #"""
    {
      "samples": [
        {
          "kind": "skin_temp",
          "startOffsetHours": -32.0,
          "endOffsetHours": -25.0,
          "value": 36.1,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-skin-1",
          "deviceName": "Alex's Apple Watch",
          "productType": "Watch7,5",
          "isRelative": false
        },
        {
          "kind": "hr",
          "startOffsetHours": -31.5,
          "endOffsetHours": -31.5,
          "value": 58.0,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-hr-1",
          "deviceName": "Alex's Apple Watch",
          "productType": "Watch7,5"
        },
        {
          "kind": "hr",
          "startOffsetHours": -30.5,
          "endOffsetHours": -30.5,
          "value": 54.0,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-hr-2",
          "deviceName": "Alex's Apple Watch",
          "productType": "Watch7,5"
        },
        {
          "kind": "hr",
          "startOffsetHours": -29.5,
          "endOffsetHours": -29.5,
          "value": 52.0,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-hr-3",
          "deviceName": "Alex's Apple Watch",
          "productType": "Watch7,5"
        },
        {
          "kind": "hr",
          "startOffsetHours": -28.5,
          "endOffsetHours": -28.5,
          "value": 55.0,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-hr-4",
          "deviceName": "Alex's Apple Watch",
          "productType": "Watch7,5"
        },
        {
          "kind": "hrv",
          "startOffsetHours": -29.0,
          "endOffsetHours": -29.0,
          "value": 46.5,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-hrv-1",
          "productType": "Watch7,5"
        },
        {
          "kind": "resp_rate",
          "startOffsetHours": -29.0,
          "endOffsetHours": -29.0,
          "value": 13.8,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-resp-1",
          "productType": "Watch7,5"
        },
        {
          "kind": "spo2",
          "startOffsetHours": -29.0,
          "endOffsetHours": -29.0,
          "value": 0.98,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-spo2-1",
          "productType": "Watch7,5"
        },
        {
          "kind": "resting_hr",
          "startOffsetHours": -25.0,
          "endOffsetHours": -25.0,
          "value": 51.0,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-rhr-1",
          "productType": "Watch7,5"
        },
        {
          "kind": "body_temp",
          "startOffsetHours": -25.0,
          "endOffsetHours": -25.0,
          "value": 36.6,
          "sourceId": "com.withings.wiScaleNG",
          "uuid": "fake-btemp-1",
          "deviceName": "Withings Thermo"
        },
        {
          "kind": "sleep",
          "startOffsetHours": -32.0,
          "endOffsetHours": -25.0,
          "value": 0,
          "sourceId": "com.apple.health.FAKEPHONE",
          "uuid": "fake-sleep-phone-inbed",
          "productType": "iPhone16,2",
          "sleepStage": 0
        },
        {
          "kind": "sleep",
          "startOffsetHours": -32.0,
          "endOffsetHours": -25.0,
          "value": 1,
          "sourceId": "com.apple.health.FAKEPHONE",
          "uuid": "fake-sleep-phone-unspec",
          "productType": "iPhone16,2",
          "sleepStage": 1
        },
        {
          "kind": "sleep",
          "startOffsetHours": -32.0,
          "endOffsetHours": -30.5,
          "value": 3,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-sleep-w1",
          "productType": "Watch7,5",
          "sleepStage": 3
        },
        {
          "kind": "sleep",
          "startOffsetHours": -30.5,
          "endOffsetHours": -28.5,
          "value": 4,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-sleep-w2",
          "productType": "Watch7,5",
          "sleepStage": 4
        },
        {
          "kind": "sleep",
          "startOffsetHours": -28.5,
          "endOffsetHours": -26.5,
          "value": 5,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-sleep-w3",
          "productType": "Watch7,5",
          "sleepStage": 5
        },
        {
          "kind": "sleep",
          "startOffsetHours": -26.5,
          "endOffsetHours": -26.25,
          "value": 2,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-sleep-w4",
          "productType": "Watch7,5",
          "sleepStage": 2
        },
        {
          "kind": "sleep",
          "startOffsetHours": -26.25,
          "endOffsetHours": -25.0,
          "value": 3,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-sleep-w5",
          "productType": "Watch7,5",
          "sleepStage": 3
        },
        {
          "kind": "exercise",
          "startOffsetHours": -36.0,
          "endOffsetHours": -35.25,
          "value": 45.0,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-ex-1",
          "productType": "Watch7,5"
        },
        {
          "kind": "caffeine",
          "startOffsetHours": -38.0,
          "endOffsetHours": -38.0,
          "value": 110.0,
          "sourceId": "com.apple.Health",
          "uuid": "fake-caf-1",
          "productType": "iPhone16,2"
        },
        {
          "kind": "steps",
          "startOffsetHours": -35.8,
          "endOffsetHours": -35.2,
          "value": 1850.0,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-steps-1",
          "productType": "Watch7,5"
        },
        {
          "kind": "active_kcal",
          "startOffsetHours": -35.8,
          "endOffsetHours": -35.2,
          "value": 240.5,
          "sourceId": "com.apple.health.FAKEWATCH",
          "uuid": "fake-kcal-1",
          "productType": "Watch7,5"
        },
        {
          "kind": "weight",
          "startOffsetHours": -25.0,
          "endOffsetHours": -25.0,
          "value": 76.4,
          "sourceId": "com.withings.wiScaleNG",
          "uuid": "fake-wt-1",
          "deviceName": "Withings Body"
        }
      ]
    }
    """#
}
