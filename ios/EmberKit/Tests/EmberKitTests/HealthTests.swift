import XCTest
@testable import EmberKit

final class HealthTests: XCTestCase {
    private let baseTime: Double = 1_767_000_000 // 2025-12-29T09:20:00Z
    private var now: Date { Date(timeIntervalSince1970: baseTime + 3600 * 6) }
    private var queryFrom: Date { now.addingTimeInterval(-72 * 3600) }

    // MARK: - Kinds, groups, units, and defaults

    func testKindsMatchAndroidAndServerSpecification() {
        XCTAssertEqual(HealthKind.allCases.count, 13)
        XCTAssertEqual(HealthKind.nightKinds.map(\.rawValue), [
            "skin_temp", "hr", "sleep", "hrv", "resp_rate", "spo2", "resting_hr", "body_temp",
        ])
        XCTAssertEqual(HealthKind.dayKinds.map(\.rawValue), [
            "exercise", "caffeine", "steps", "active_kcal", "weight",
        ])
        XCTAssertEqual(HealthKind.defaultOn, Set(HealthKind.nightKinds))

        // Every metric name must be accepted by core/embertide/autopilot_api.py WearableBody.metric
        let serverMetrics: Set<String> = [
            "skin_temp", "hr", "hrv", "resp_rate", "spo2", "resting_hr", "body_temp",
            "steps", "active_kcal", "exercise_min", "caffeine_mg", "weight_kg",
        ]
        for kind in HealthKind.allCases {
            if kind == .sleep {
                XCTAssertNil(kind.serverMetric)
            } else {
                let m = try? XCTUnwrap(kind.serverMetric)
                XCTAssertNotNil(m)
                XCTAssertTrue(serverMetrics.contains(m!), "unexpected metric \(m!)")
            }
        }

        XCTAssertEqual(HealthKind.hr.unit, .countPerMinute)
        XCTAssertEqual(HealthKind.hrv.unit, .milliseconds)
        XCTAssertEqual(HealthKind.spo2.unit, .percentFraction)
        XCTAssertEqual(HealthKind.skinTemp.unit, .degreesCelsius)
        XCTAssertEqual(HealthKind.bodyTemp.unit, .degreesCelsius)
        XCTAssertEqual(HealthKind.activeKcal.unit, .kilocalories)
        XCTAssertEqual(HealthKind.weight.unit, .kilograms)
        XCTAssertEqual(HealthKind.caffeine.unit, .milligrams)
        XCTAssertEqual(HealthKind.hr.readKey, "heart_rate")
        XCTAssertEqual(HealthKind.respRate.readKey, "breathing")
    }

    // MARK: - Sleep stage mapping

    func testSleepAnalysisValuesMapToServerStageNames() {
        XCTAssertEqual(HealthSleepValue.asleepCore.serverStage, .light)
        XCTAssertEqual(HealthSleepValue.asleepDeep.serverStage, .deep)
        XCTAssertEqual(HealthSleepValue.asleepREM.serverStage, .rem)
        XCTAssertEqual(HealthSleepValue.awake.serverStage, .awake)
        XCTAssertEqual(HealthSleepValue.asleepUnspecified.serverStage, .light)
        XCTAssertNil(HealthSleepValue.inBed.serverStage)

        // Raw values must match HKCategoryValueSleepAnalysis (iOS 16+)
        XCTAssertEqual(HealthSleepValue.inBed.rawValue, 0)
        XCTAssertEqual(HealthSleepValue.asleepUnspecified.rawValue, 1)
        XCTAssertEqual(HealthSleepValue.awake.rawValue, 2)
        XCTAssertEqual(HealthSleepValue.asleepCore.rawValue, 3)
        XCTAssertEqual(HealthSleepValue.asleepDeep.rawValue, 4)
        XCTAssertEqual(HealthSleepValue.asleepREM.rawValue, 5)
    }

    // MARK: - Request bodies against server expectations

    func testWearableBodiesMatchServerSchemaAndUnits() throws {
        let t = Date(timeIntervalSince1970: baseTime)
        let samples: [HealthSample] = [
            HealthSample(kind: .hr, start: t, value: 57, sourceId: "com.apple.health.W1", uuid: "u-hr", deviceName: "Alex's Apple Watch", productType: "Watch7,5"),
            HealthSample(kind: .hrv, start: t, value: 44.5, sourceId: "com.apple.health.W1", uuid: "u-hrv", productType: "Watch7,5"),
            HealthSample(kind: .respRate, start: t, value: 14.2, sourceId: "com.apple.health.W1", uuid: "u-rr", productType: "Watch7,5"),
            HealthSample(kind: .spo2, start: t, value: 0.975, sourceId: "com.apple.health.W1", uuid: "u-spo2", productType: "Watch7,5"),
            HealthSample(kind: .restingHr, start: t, value: 51, sourceId: "com.apple.health.W1", uuid: "u-rhr", productType: "Watch7,5"),
            HealthSample(kind: .bodyTemp, start: t, value: 36.8, sourceId: "com.withings.scale", uuid: "u-bt"),
            HealthSample(kind: .exercise, start: t, end: t.addingTimeInterval(37 * 60 + 24), value: 0, sourceId: "com.apple.health.W1", uuid: "u-ex", productType: "Watch7,5"),
            HealthSample(kind: .caffeine, start: t, value: 95, sourceId: "com.apple.Health", uuid: "u-caf", productType: "iPhone16,2"),
            HealthSample(kind: .caffeine, start: t.addingTimeInterval(60), value: 0, sourceId: "com.apple.Health", uuid: "u-caf-zero", productType: "iPhone16,2"),
            HealthSample(kind: .weight, start: t, value: 78.36, sourceId: "com.withings.scale", uuid: "u-wt"),
        ]

        // HR: anonymized device name "Apple Watch", platform "ios", no unit/relative
        let hr = HealthPayloadBuilder.prepare(kind: .hr, samples: samples, now: now, queryFrom: queryFrom)
        let hrBatch = try XCTUnwrap(hr.wearableBatches.first)
        XCTAssertEqual(hrBatch.path(for: "p1"), "/api/people/p1/wearable")
        let hrBody = hrBatch.jsonBody
        XCTAssertEqual(hrBody["device"].string, "Apple Watch")
        XCTAssertEqual(hrBody["metric"].string, "hr")
        XCTAssertEqual(hrBody["platform"].string, "ios")
        XCTAssertTrue(hrBody["unit"].isNull)
        XCTAssertTrue(hrBody["relative"].isNull)
        XCTAssertEqual(hrBody["points"][0][0].double, baseTime)
        XCTAssertEqual(hrBody["points"][0][1].double, 57.0)

        // SpO2: fraction 0.975 -> 97.5 (server range 50...100)
        let spo2 = HealthPayloadBuilder.prepare(kind: .spo2, samples: samples, now: now, queryFrom: queryFrom)
        let spo2Body = try XCTUnwrap(spo2.wearableBatches.first?.jsonBody)
        XCTAssertEqual(spo2Body["metric"].string, "spo2")
        XCTAssertEqual(spo2Body["points"][0][1].double ?? 0, 97.5, accuracy: 1e-9)

        // HRV (SDNN in ms) -> metric "hrv"
        let hrv = HealthPayloadBuilder.prepare(kind: .hrv, samples: samples, now: now, queryFrom: queryFrom)
        let hrvBody = try XCTUnwrap(hrv.wearableBatches.first?.jsonBody)
        XCTAssertEqual(hrvBody["metric"].string, "hrv")
        XCTAssertEqual(hrvBody["points"][0][1].double ?? 0, 44.5, accuracy: 1e-9)

        // Body temp: unit "C", no relative key
        let bt = HealthPayloadBuilder.prepare(kind: .bodyTemp, samples: samples, now: now, queryFrom: queryFrom)
        let btBody = try XCTUnwrap(bt.wearableBatches.first?.jsonBody)
        XCTAssertEqual(btBody["device"].string, "Withings")
        XCTAssertEqual(btBody["metric"].string, "body_temp")
        XCTAssertEqual(btBody["unit"].string, "C")
        XCTAssertTrue(btBody["relative"].isNull)

        // Exercise: duration rounded to 0.1 min, stamped at end
        let ex = HealthPayloadBuilder.prepare(kind: .exercise, samples: samples, now: now, queryFrom: queryFrom)
        let exBody = try XCTUnwrap(ex.wearableBatches.first?.jsonBody)
        XCTAssertEqual(exBody["metric"].string, "exercise_min")
        XCTAssertEqual(exBody["points"][0][0].double, baseTime + 37 * 60 + 24)
        XCTAssertEqual(exBody["points"][0][1].double ?? 0, 37.4, accuracy: 1e-9)

        // Caffeine: zero value filtered out, positive mg kept
        let caf = HealthPayloadBuilder.prepare(kind: .caffeine, samples: samples, now: now, queryFrom: queryFrom)
        XCTAssertEqual(caf.readCount, 1)
        let cafBody = try XCTUnwrap(caf.wearableBatches.first?.jsonBody)
        XCTAssertEqual(cafBody["metric"].string, "caffeine_mg")
        XCTAssertEqual(cafBody["points"].array?.count, 1)
        XCTAssertEqual(cafBody["points"][0][1].double, 95.0)

        // Weight: rounded to 0.1 kg
        let wt = HealthPayloadBuilder.prepare(kind: .weight, samples: samples, now: now, queryFrom: queryFrom)
        let wtBody = try XCTUnwrap(wt.wearableBatches.first?.jsonBody)
        XCTAssertEqual(wtBody["metric"].string, "weight_kg")
        XCTAssertEqual(wtBody["points"][0][1].double ?? 0, 78.4, accuracy: 1e-9)
    }

    func testSkinTempSupportsBothAbsoluteWristTempAndRelativeDeviations() throws {
        let nightStart = Date(timeIntervalSince1970: baseTime - 8 * 3600)
        let nightEnd = Date(timeIntervalSince1970: baseTime)
        let samples: [HealthSample] = [
            // Apple Watch nightly sleeping wrist temp (absolute °C spanning bedtime..wake)
            HealthSample(kind: .skinTemp, start: nightStart, end: nightEnd, value: 36.2,
                         sourceId: "com.apple.health.W1", uuid: "st-abs", productType: "Watch7,5"),
            // Relative deviation from baseline (inferred when |v| <= 5)
            HealthSample(kind: .skinTemp, start: nightStart, end: nightEnd, value: 0.35,
                         sourceId: "com.ouraring.oura", uuid: "st-rel"),
        ]

        let prepared = HealthPayloadBuilder.prepare(kind: .skinTemp, samples: samples, now: now, queryFrom: queryFrom)
        XCTAssertEqual(prepared.wearableBatches.count, 2)

        let absBatch = try XCTUnwrap(prepared.wearableBatches.first { $0.device == "Apple Watch" })
        XCTAssertEqual(absBatch.jsonBody["unit"].string, "C")
        XCTAssertEqual(absBatch.jsonBody["relative"].bool, false)
        // Midpoint of bedtime..wake lands squarely inside the night
        XCTAssertEqual(absBatch.jsonBody["points"][0][0].double, baseTime - 4 * 3600)
        XCTAssertEqual(absBatch.jsonBody["points"][0][1].double, 36.2)

        let relBatch = try XCTUnwrap(prepared.wearableBatches.first { $0.device == "Oura" })
        XCTAssertEqual(relBatch.jsonBody["unit"].string, "C")
        XCTAssertEqual(relBatch.jsonBody["relative"].bool, true)
        XCTAssertEqual(relBatch.jsonBody["points"][0][1].double ?? 0, 0.35, accuracy: 1e-9)
    }

    // MARK: - Hourly steps & active calories + Watch-over-Phone dedup

    func testHourlyAggregationKeepsOnlyCompleteHoursAndPrefersWatchOverPhone() throws {
        // Align timestamps to exact hour boundaries (1_767_002_400 is divisible by 3600)
        let h0 = 1_767_002_400.0
        let localQueryFrom = Date(timeIntervalSince1970: h0 - 3 * 3600)
        let localNow = Date(timeIntervalSince1970: h0 + 2 * 3600 + 1800) // 2.5 hours after h0

        let samples: [HealthSample] = [
            // First hour of query (h0 - 2h): excluded because bucketEnd - 1h < queryFrom + 1h
            HealthSample(kind: .steps, start: Date(timeIntervalSince1970: h0 - 2 * 3600 - 600),
                         end: Date(timeIntervalSince1970: h0 - 2 * 3600 - 60), value: 300,
                         sourceId: "com.apple.health.W1", uuid: "s-early", productType: "Watch7,5"),
            // Complete hour ending at h0 + 1h: Watch has two samples (200 + 150 = 350), iPhone also recorded 340 -> Watch wins
            HealthSample(kind: .steps, start: Date(timeIntervalSince1970: h0 + 60),
                         end: Date(timeIntervalSince1970: h0 + 900), value: 200,
                         sourceId: "com.apple.health.W1", uuid: "s-w1", productType: "Watch7,5"),
            HealthSample(kind: .steps, start: Date(timeIntervalSince1970: h0 + 1200),
                         end: Date(timeIntervalSince1970: h0 + 2400), value: 150,
                         sourceId: "com.apple.health.W1", uuid: "s-w2", productType: "Watch7,5"),
            HealthSample(kind: .steps, start: Date(timeIntervalSince1970: h0 + 60),
                         end: Date(timeIntervalSince1970: h0 + 2400), value: 340,
                         sourceId: "com.apple.health.P1", uuid: "s-p1", productType: "iPhone16,2"),
            // Complete hour ending at h0 + 2h: only iPhone recorded (Watch was charging) -> kept!
            HealthSample(kind: .steps, start: Date(timeIntervalSince1970: h0 + 3700),
                         end: Date(timeIntervalSince1970: h0 + 5000), value: 520,
                         sourceId: "com.apple.health.P1", uuid: "s-p2", productType: "iPhone16,2"),
            // Current incomplete hour (ending at h0 + 3h > now): excluded until hour finishes
            HealthSample(kind: .steps, start: Date(timeIntervalSince1970: h0 + 2 * 3600 + 60),
                         end: Date(timeIntervalSince1970: h0 + 2 * 3600 + 900), value: 90,
                         sourceId: "com.apple.health.W1", uuid: "s-cur", productType: "Watch7,5"),
        ]

        let prepared = HealthPayloadBuilder.prepare(kind: .steps, samples: samples, now: localNow, queryFrom: localQueryFrom)
        let watchBatch = try XCTUnwrap(prepared.wearableBatches.first { $0.device == "Apple Watch" })
        XCTAssertEqual(watchBatch.points, [[h0 + 3600, 350]])
        let phoneBatch = try XCTUnwrap(prepared.wearableBatches.first { $0.device == "iPhone" })
        XCTAssertEqual(phoneBatch.points, [[h0 + 7200, 520]])
    }

    // MARK: - Deduplication (copy apps & UUIDs) and batching

    func testCopyAppReadingsWithin30SecondsAreDroppedWhileUniqueOnesStay() throws {
        let t = baseTime
        let samples: [HealthSample] = [
            HealthSample(kind: .hr, start: Date(timeIntervalSince1970: t), value: 60, sourceId: "com.apple.health.W1", uuid: "w1", productType: "Watch7,5"),
            HealthSample(kind: .hr, start: Date(timeIntervalSince1970: t + 60), value: 61, sourceId: "com.apple.health.W1", uuid: "w2", productType: "Watch7,5"),
            // Copy app mirrors first two within 10 s, plus has one unique reading an hour later
            HealthSample(kind: .hr, start: Date(timeIntervalSince1970: t + 5), value: 60, sourceId: "nl.appyhapps.healthsync", uuid: "c1"),
            HealthSample(kind: .hr, start: Date(timeIntervalSince1970: t + 70), value: 61, sourceId: "nl.appyhapps.healthsync", uuid: "c2"),
            HealthSample(kind: .hr, start: Date(timeIntervalSince1970: t + 3600), value: 63, sourceId: "nl.appyhapps.healthsync", uuid: "c3"),
        ]

        let prepared = HealthPayloadBuilder.prepare(kind: .hr, samples: samples, now: now, queryFrom: queryFrom)
        XCTAssertEqual(prepared.copiesSkipped, 2)
        XCTAssertEqual(prepared.copyAppNames, ["Health Sync"])

        let watch = try XCTUnwrap(prepared.wearableBatches.first { $0.device == "Apple Watch" })
        XCTAssertEqual(watch.points.count, 2)
        let copy = try XCTUnwrap(prepared.wearableBatches.first { $0.device == "Health Sync" })
        XCTAssertEqual(copy.points, [[t + 3600, 63]])
    }

    func testAlreadySentUUIDsAreSkippedOnIncrementalSyncButIncludedOnFullReimport() {
        let t = Date(timeIntervalSince1970: baseTime)
        let samples = [
            HealthSample(kind: .hr, start: t, value: 60, sourceId: "com.apple.health.W1", uuid: "u1", productType: "Watch7,5"),
            HealthSample(kind: .hr, start: t.addingTimeInterval(60), value: 62, sourceId: "com.apple.health.W1", uuid: "u2", productType: "Watch7,5"),
        ]

        let inc = HealthPayloadBuilder.prepare(kind: .hr, samples: samples, now: now, queryFrom: queryFrom,
                                               sentUUIDs: ["u1": baseTime], full: false)
        XCTAssertEqual(inc.wearableBatches.first?.points.count, 1)
        XCTAssertEqual(inc.wearableBatches.first?.points[0][1], 62)

        let full = HealthPayloadBuilder.prepare(kind: .hr, samples: samples, now: now, queryFrom: queryFrom,
                                                sentUUIDs: ["u1": baseTime], full: true)
        XCTAssertEqual(full.wearableBatches.first?.points.count, 2)
    }

    func testLargeMetricSeriesIsChunkedAt20000PointsAndSortedAscending() {
        let count = 20_500
        // Deliberately reversed order to verify ascending sort before chunking
        let samples = (0..<count).reversed().map { i in
            HealthSample(kind: .hr, start: Date(timeIntervalSince1970: baseTime + Double(i) * 5),
                         value: 60, sourceId: "com.apple.health.W1", uuid: "u-\(i)", productType: "Watch7,5")
        }
        let prepared = HealthPayloadBuilder.prepare(kind: .hr, samples: samples, now: now, queryFrom: queryFrom)
        XCTAssertEqual(prepared.wearableBatches.count, 2)
        XCTAssertEqual(prepared.wearableBatches[0].points.count, 20_000)
        XCTAssertEqual(prepared.wearableBatches[1].points.count, 500)
        XCTAssertLessThan(prepared.wearableBatches[0].points.first![0], prepared.wearableBatches[0].points.last![0])
        XCTAssertLessThan(prepared.wearableBatches[0].points.last![0], prepared.wearableBatches[1].points.first![0])
    }

    // MARK: - Sleep merging: Watch over Phone, no double-count, naps, fingerprints

    func testSleepPicksWatchOverPhoneDropsInBedAndPreservesNap() throws {
        let t0 = baseTime - 10 * 3600
        let samples: [HealthSample] = [
            // Phone records inBed + coarse asleepUnspecified for the whole night
            HealthSample(kind: .sleep, start: Date(timeIntervalSince1970: t0), end: Date(timeIntervalSince1970: t0 + 8 * 3600),
                         value: 0, sourceId: "com.apple.health.P1", uuid: "p-inbed", productType: "iPhone16,2", sleepStage: .inBed),
            HealthSample(kind: .sleep, start: Date(timeIntervalSince1970: t0), end: Date(timeIntervalSince1970: t0 + 8 * 3600),
                         value: 1, sourceId: "com.apple.health.P1", uuid: "p-unspec", productType: "iPhone16,2", sleepStage: .asleepUnspecified),
            // Watch records detailed stages + an overlapping asleepUnspecified that must not double-count
            HealthSample(kind: .sleep, start: Date(timeIntervalSince1970: t0 + 300), end: Date(timeIntervalSince1970: t0 + 7200),
                         value: 3, sourceId: "com.apple.health.W1", uuid: "w-core", productType: "Watch7,5", sleepStage: .asleepCore),
            HealthSample(kind: .sleep, start: Date(timeIntervalSince1970: t0 + 300), end: Date(timeIntervalSince1970: t0 + 7200),
                         value: 1, sourceId: "com.apple.health.W1", uuid: "w-unspec", productType: "Watch7,5", sleepStage: .asleepUnspecified),
            HealthSample(kind: .sleep, start: Date(timeIntervalSince1970: t0 + 7200), end: Date(timeIntervalSince1970: t0 + 14400),
                         value: 4, sourceId: "com.apple.health.W1", uuid: "w-deep", productType: "Watch7,5", sleepStage: .asleepDeep),
            HealthSample(kind: .sleep, start: Date(timeIntervalSince1970: t0 + 14400), end: Date(timeIntervalSince1970: t0 + 21600),
                         value: 5, sourceId: "com.apple.health.W1", uuid: "w-rem", productType: "Watch7,5", sleepStage: .asleepREM),
            HealthSample(kind: .sleep, start: Date(timeIntervalSince1970: t0 + 21600), end: Date(timeIntervalSince1970: t0 + 22200),
                         value: 2, sourceId: "com.apple.health.W1", uuid: "w-awake", productType: "Watch7,5", sleepStage: .awake),
            // Afternoon nap 6 hours later from Watch: kept as a separate session
            HealthSample(kind: .sleep, start: Date(timeIntervalSince1970: t0 + 43200), end: Date(timeIntervalSince1970: t0 + 45000),
                         value: 3, sourceId: "com.apple.health.W1", uuid: "w-nap", productType: "Watch7,5", sleepStage: .asleepCore),
        ]

        let prepared = HealthPayloadBuilder.prepare(kind: .sleep, samples: samples, now: now, queryFrom: queryFrom)
        XCTAssertEqual(prepared.stageBatches.count, 2, "main night (Watch) + afternoon nap, never iPhone duplicate")

        let mainNight = prepared.stageBatches[0]
        XCTAssertEqual(mainNight.path(for: "p1"), "/api/people/p1/stages")
        XCTAssertEqual(mainNight.device, "Apple Watch")
        XCTAssertEqual(mainNight.source, "apple-health")
        XCTAssertEqual(mainNight.label, "Apple Watch · Apple Health")
        XCTAssertEqual(mainNight.segments.map(\.stage), [.light, .deep, .rem, .awake])

        // Verify JSON body matches StagesBody exactly and segments do not overlap
        let body = mainNight.jsonBody
        XCTAssertEqual(body["source"].string, "apple-health")
        XCTAssertEqual(body["label"].string, "Apple Watch · Apple Health")
        let segs = try XCTUnwrap(body["segments"].array)
        XCTAssertEqual(segs.count, 4)
        for i in 1..<segs.count {
            XCTAssertGreaterThanOrEqual(segs[i]["start"].double ?? 0, segs[i - 1]["end"].double ?? 0)
        }

        // Re-running with the sent session fingerprint skips sending it again unless full == true
        let sent = [mainNight.sessionKey: mainNight.fingerprint]
        let second = HealthPayloadBuilder.prepare(kind: .sleep, samples: samples, now: now, queryFrom: queryFrom,
                                                  sentSessions: sent, full: false)
        XCTAssertEqual(second.stageBatches.count, 1, "only the unsent nap remains")
        XCTAssertEqual(second.unchangedSessions.count, 1)

        let forced = HealthPayloadBuilder.prepare(kind: .sleep, samples: samples, now: now, queryFrom: queryFrom,
                                                  sentSessions: sent, full: true)
        XCTAssertEqual(forced.stageBatches.count, 2)
    }

    func testFixtureFileProducesValidServerPayloads() throws {
        struct FixtureFile: Decodable { let samples: [HealthSample] }
        let data = try fixture("health-samples")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let decoded = try decoder.decode(FixtureFile.self, from: data)
        XCTAssertGreaterThan(decoded.samples.count, 10)

        let fixtureNow = Date(timeIntervalSince1970: 1_767_010_000)
        let fixtureQueryFrom = fixtureNow.addingTimeInterval(-72 * 3600)

        let hr = HealthPayloadBuilder.prepare(kind: .hr, samples: decoded.samples, now: fixtureNow, queryFrom: fixtureQueryFrom)
        XCTAssertEqual(hr.copiesSkipped, 1, "Health Sync HR copy dropped")
        XCTAssertEqual(hr.wearableBatches.count, 1)
        XCTAssertEqual(hr.wearableBatches[0].device, "Apple Watch")
        XCTAssertEqual(hr.wearableBatches[0].points.count, 2)

        let sleep = HealthPayloadBuilder.prepare(kind: .sleep, samples: decoded.samples, now: fixtureNow, queryFrom: fixtureQueryFrom)
        XCTAssertEqual(sleep.stageBatches.count, 1)
        XCTAssertEqual(sleep.stageBatches[0].device, "Apple Watch")
        XCTAssertEqual(sleep.stageBatches[0].segments.map(\.stage), [.light, .deep, .rem, .awake, .light])
    }

    // MARK: - HealthSyncPlan, cursors, backoff, phone off for days, DST & time zones

    func testSyncPlanLookbackWindowsAndPhoneOffForDays() {
        let h = HealthSyncPlan.hourSeconds
        let d = HealthSyncPlan.daySeconds

        // First sync looks back 7 days
        XCTAssertEqual(HealthSyncPlan.readFrom(now: now, lastSyncAt: nil, full: false), now.addingTimeInterval(-7 * d))
        // Full re-import always looks back 7 days
        XCTAssertEqual(HealthSyncPlan.readFrom(now: now, lastSyncAt: now.addingTimeInterval(-h), full: true), now.addingTimeInterval(-7 * d))
        // Recent sync still re-reads 48 hours
        XCTAssertEqual(HealthSyncPlan.readFrom(now: now, lastSyncAt: now.addingTimeInterval(-300), full: false), now.addingTimeInterval(-48 * h))
        // Phone off for 5 days -> reads from lastSync - 2h (5d + 2h)
        XCTAssertEqual(HealthSyncPlan.readFrom(now: now, lastSyncAt: now.addingTimeInterval(-5 * d), full: false),
                       now.addingTimeInterval(-5 * d - 2 * h))
        // Phone off for 60 days -> capped at 30 days
        XCTAssertEqual(HealthSyncPlan.readFrom(now: now, lastSyncAt: now.addingTimeInterval(-60 * d), full: false),
                       now.addingTimeInterval(-30 * d))
        // queryFrom starts 24 h earlier than windowFrom
        let w = now.addingTimeInterval(-48 * h)
        XCTAssertEqual(HealthSyncPlan.queryFrom(windowFrom: w), now.addingTimeInterval(-72 * h))
    }

    func testSyncPlanTriggersBackoffAndTimeZoneChanges() throws {
        let ny = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let la = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        var state = HealthSyncState(connected: false)

        // Disconnected -> never runs
        XCTAssertEqual(HealthSyncPlan.make(state: state, now: now, trigger: .foreground, timeZone: ny).skipReason, .notConnected)

        // Connected with no prior sync -> foreground runs, no anchor yet
        state.connected = true
        let first = HealthSyncPlan.make(state: state, now: now, trigger: .foreground, timeZone: ny)
        XCTAssertTrue(first.shouldRun)
        XCTAssertEqual(first.reads.count, HealthKind.nightKinds.count)
        XCTAssertTrue(first.reads.allSatisfy { !$0.useAnchor })

        // Save anchor for HR and mark sync recent
        HealthSyncPlan.recordKindSuccess(state: &state, kind: .hr, newAnchorData: Data("a1".utf8),
                                         acceptedUUIDs: ["u1": now.timeIntervalSince1970], now: now)
        HealthSyncPlan.recordSyncSuccess(state: &state, report: HealthSyncReport(ts: now.timeIntervalSince1970, from: now.timeIntervalSince1970 - 3600, queryFrom: now.timeIntervalSince1970 - 7200),
                                         sentSessions: [:], now: now, timeZone: ny)

        // 30 minutes later: foreground skips (2h interval), manual runs and uses HR anchor
        let later30m = now.addingTimeInterval(30 * 60)
        XCTAssertEqual(HealthSyncPlan.make(state: state, now: later30m, trigger: .foreground, timeZone: ny).skipReason, .tooSoonForForeground)
        let manual = HealthSyncPlan.make(state: state, now: later30m, trigger: .manual(full: false), timeZone: ny)
        XCTAssertTrue(manual.shouldRun)
        let hrPlan = try XCTUnwrap(manual.reads.first { $0.kind == .hr })
        XCTAssertTrue(hrPlan.useAnchor)
        XCTAssertEqual(hrPlan.anchorData, Data("a1".utf8))
        let sleepPlan = try XCTUnwrap(manual.reads.first { $0.kind == .sleep })
        XCTAssertFalse(sleepPlan.useAnchor, "sleep always reads full window so nights stay complete")

        // Travel to another time zone: invalidates anchors so window is re-read cleanly
        let travel = HealthSyncPlan.make(state: state, now: now.addingTimeInterval(3 * 3600), trigger: .foreground, timeZone: la)
        XCTAssertTrue(travel.shouldRun)
        XCTAssertTrue(travel.timeZoneChanged)
        XCTAssertFalse(try XCTUnwrap(travel.reads.first { $0.kind == .hr }).useAnchor)

        // Backoff after error: automatic triggers skip, manual bypasses
        HealthSyncPlan.recordSyncFailure(state: &state, message: "offline", now: later30m)
        XCTAssertEqual(state.consecutiveFailures, 1)
        let duringBackoff = later30m.addingTimeInterval(10)
        XCTAssertEqual(HealthSyncPlan.make(state: state, now: duringBackoff, trigger: .backgroundRefresh, timeZone: ny).skipReason, .backingOff)
        XCTAssertTrue(HealthSyncPlan.make(state: state, now: duringBackoff, trigger: .manual(full: false), timeZone: ny).shouldRun)

        // Observer trigger prioritizes observed kind first
        state.nextRetryAt = nil
        let obs = HealthSyncPlan.make(state: state, now: later30m, trigger: .observer(.hr), timeZone: ny)
        XCTAssertTrue(obs.shouldRun)
        XCTAssertEqual(obs.reads.first?.kind, .hr)
    }

    func testCursorAnchorIsNotAdvancedOnFailureAndRoundTripsCodable() throws {
        var state = HealthSyncState(connected: true)
        HealthSyncPlan.recordKindSuccess(state: &state, kind: .hr, newAnchorData: Data("anchor-1".utf8),
                                         acceptedUUIDs: ["u1": baseTime], now: now)
        HealthSyncPlan.recordKindFailure(state: &state, kind: .hr, now: now.addingTimeInterval(60))

        XCTAssertEqual(state.cursors[.hr]?.anchorData, Data("anchor-1".utf8))
        XCTAssertEqual(state.cursors[.hr]?.consecutiveFailures, 1)
        XCTAssertNotNil(state.cursors[.hr]?.nextRetryAt)

        // Codable round-trip
        let encoded = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(HealthSyncState.self, from: encoded)
        XCTAssertEqual(decoded, state)
    }

    func testDSTTransitionsProduceMonotonicNonOverlappingStagesAndBuckets() throws {
        // US spring-forward: 2026-03-08 02:00 EST -> 03:00 EDT (epoch 1_772_953_200 is 07:00 UTC)
        let dstMoment = 1_772_953_200.0
        let samples: [HealthSample] = [
            HealthSample(kind: .sleep, start: Date(timeIntervalSince1970: dstMoment - 3600),
                         end: Date(timeIntervalSince1970: dstMoment), value: 4,
                         sourceId: "com.apple.health.W1", uuid: "dst-1", productType: "Watch7,5",
                         sleepStage: .asleepDeep, timeZoneId: "America/New_York"),
            HealthSample(kind: .sleep, start: Date(timeIntervalSince1970: dstMoment),
                         end: Date(timeIntervalSince1970: dstMoment + 3600), value: 5,
                         sourceId: "com.apple.health.W1", uuid: "dst-2", productType: "Watch7,5",
                         sleepStage: .asleepREM, timeZoneId: "America/New_York"),
        ]
        let dstNow = Date(timeIntervalSince1970: dstMoment + 6 * 3600)
        let prepared = HealthPayloadBuilder.prepare(kind: .sleep, samples: samples, now: dstNow,
                                                    queryFrom: dstNow.addingTimeInterval(-48 * 3600))
        let batch = try XCTUnwrap(prepared.stageBatches.first)
        XCTAssertEqual(batch.segments.count, 2)
        XCTAssertEqual(batch.segments[0].end, batch.segments[1].start)
        XCTAssertEqual(batch.segments[1].end - batch.segments[0].start, 7200)
    }

    // MARK: - Server response decoding & wording parity

    func testServerResponseDecodingIsLenient() throws {
        let wearJSON = Data(#"{"ok":true,"device":"Apple Watch","metric":"hr","platform":"ios","received":10,"stored":8,"not_worn":false,"rejected":{"duplicate":2},"warnings":[],"notes":["Shifted by 0"],"rechecked":[{"date":"2026-12-28"}]}"#.utf8)
        let (wear, wearLeftOut) = try EmberJSON.read(WearableImportResponse.self, from: wearJSON)
        XCTAssertEqual(wearLeftOut, [])
        XCTAssertEqual(wear.stored, 8)
        XCTAssertEqual(wear.rejected?["duplicate"], 2)
        XCTAssertEqual(wear.rechecked?.count, 1)

        let stageJSON = Data(#"{"ok":true,"stored":24,"rejected":0,"coverage_in_bed":0.95,"warnings":[]}"#.utf8)
        let (st, stageLeftOut) = try EmberJSON.read(StagesImportResponse.self, from: stageJSON)
        XCTAssertEqual(stageLeftOut, [])
        XCTAssertEqual(st.stored, 24)
        XCTAssertEqual(st.coverageInBed ?? 0, 0.95, accuracy: 1e-9)

        let nightsJSON = Data(#"[{"date":"2026-12-28","text":"Whole night covered.","stages":["Apple Watch · Apple Health"],"hr":{"Apple Watch":0.96},"live":null,"not_worn":[]}]"#.utf8)
        let (nights, nightsLeftOut) = try EmberJSON.read([WearableNight].self, from: nightsJSON)
        XCTAssertEqual(nightsLeftOut, [])
        XCTAssertEqual(nights.first?.date, "2026-12-28")
        XCTAssertEqual(nights.first?.stages?.count, 1)
    }

    func testHealthWordsMatchHealthConnectTSX() {
        let empty = HealthSyncReport(ts: baseTime, from: baseTime - 3600, queryFrom: baseTime - 7200)
        XCTAssertEqual(HealthWords.reportSummary(empty), "Nothing new since the last sync.")

        let added = HealthSyncReport(
            ts: baseTime,
            from: baseTime - 3600,
            queryFrom: baseTime - 7200,
            stored: ["hr": 1240, "sleep_sessions": 2],
            already: ["hr": 15, "sleep_sessions": 1],
            warnings: ["Apple Watch: clock shifted"]
        )
        XCTAssertEqual(
            HealthWords.reportSummary(added, locale: Locale(identifier: "en_US")),
            "Added 1,240 heart rate, 2 sleep nights. 15 readings were already here. 1 thing to check."
        )

        let singleAlready = HealthSyncReport(
            ts: baseTime, from: baseTime - 3600, queryFrom: baseTime - 7200,
            stored: ["sleep_sessions": 1], already: ["hr": 1]
        )
        XCTAssertEqual(
            HealthWords.reportSummary(singleAlready, locale: Locale(identifier: "en_US")),
            "Added 1 sleep night. 1 reading was already here."
        )

        XCTAssertEqual(HealthWords.foldSummary(available: false, connected: false, lastSyncAt: nil, trouble: false, now: now), "Not on this phone")
        XCTAssertEqual(HealthWords.foldSummary(available: true, connected: false, lastSyncAt: nil, trouble: false, now: now), "Not connected")
        XCTAssertEqual(HealthWords.foldSummary(available: true, connected: true, lastSyncAt: nil, trouble: false, now: now), "Connected · not synced yet")
        XCTAssertEqual(HealthWords.foldSummary(available: true, connected: true, lastSyncAt: now.addingTimeInterval(-30), trouble: false, now: now), "Connected · synced just now")
        XCTAssertEqual(HealthWords.foldSummary(available: true, connected: true, lastSyncAt: now.addingTimeInterval(-30), trouble: true, now: now), "Connected · synced just now · needs a look")
        XCTAssertEqual(HealthWords.syncStatusLine(lastSyncAt: now.addingTimeInterval(-30), backgroundEnabled: true, now: now), "Synced just now · syncs every 6 hours")
        XCTAssertEqual(HealthWords.syncStatusLine(lastSyncAt: nil, backgroundEnabled: false, now: now), "Not synced yet · syncs when you open the app")
        XCTAssertEqual(HealthWords.needsPermissionLine([.caffeine, .weight]), "Not allowed yet: caffeine, weight")
        XCTAssertEqual(HealthWords.nightLabel("2026-12-28"), "Mon, Dec 28")
    }
}
