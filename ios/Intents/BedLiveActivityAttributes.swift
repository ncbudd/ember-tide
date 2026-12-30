import EmberKit
import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// ActivityKit attributes shared between the main app (which starts/updates/ends the Live Activity) and the
/// `EmberTideWidgets` extension (which renders it on the Lock Screen and Dynamic Island).
///
/// Covers two ongoing states:
/// - `.flash`: a running hot or cold flash with a live countdown, `+N min` and `Stop` buttons (Apple's equivalent
///   of Android's ongoing `FlashNotifier`).
/// - `.night`: a running night in progress with target temperature, current phase, next change, and quick controls.
public struct BedActivityAttributes: ActivityAttributes, Sendable {
    public enum Mode: String, Codable, Hashable, Sendable {
        case flash
        case night
    }

    public struct ContentState: Codable, Hashable, Sendable {
        public var mode: Mode
        public var isHotFlash: Bool
        public var tempText: String
        public var measuredText: String?
        public var stateText: String
        public var detailText: String?
        public var flashStartDate: Date?
        public var flashEndDate: Date?
        public var extendLabel: String
        public var phaseName: String?
        public var bedOnline: Bool
        public var updatedAt: Date

        public init(
            mode: Mode,
            isHotFlash: Bool = true,
            tempText: String,
            measuredText: String? = nil,
            stateText: String,
            detailText: String? = nil,
            flashStartDate: Date? = nil,
            flashEndDate: Date? = nil,
            extendLabel: String = "More time",
            phaseName: String? = nil,
            bedOnline: Bool = true,
            updatedAt: Date = Date()
        ) {
            self.mode = mode
            self.isHotFlash = isHotFlash
            self.tempText = tempText
            self.measuredText = measuredText
            self.stateText = stateText
            self.detailText = detailText
            self.flashStartDate = flashStartDate
            self.flashEndDate = flashEndDate
            self.extendLabel = extendLabel
            self.phaseName = phaseName
            self.bedOnline = bedOnline
            self.updatedAt = updatedAt
        }

        /// Builds the dynamic Live Activity state from a `BedStatus`, anchoring any flash countdown to `wallNow`
        /// so simulator or drifting server clocks still count down the real remaining time.
        public init(from status: BedStatus, wallNow: Date = Date()) {
            if let fl = status.flash {
                let interval = fl.wallInterval(relativeTo: wallNow)
                self.init(
                    mode: .flash,
                    isHotFlash: fl.isHot,
                    tempText: status.tempText,
                    measuredText: status.measuredText,
                    stateText: fl.title,
                    detailText: fl.thenText,
                    flashStartDate: interval.lowerBound,
                    flashEndDate: interval.upperBound,
                    extendLabel: fl.extendLabel,
                    phaseName: status.phaseName,
                    bedOnline: status.bedOnline,
                    updatedAt: wallNow
                )
            } else {
                self.init(
                    mode: .night,
                    isHotFlash: true,
                    tempText: status.tempText,
                    measuredText: status.measuredText,
                    stateText: status.stateText,
                    detailText: status.nextText,
                    flashStartDate: nil,
                    flashEndDate: nil,
                    extendLabel: "More time",
                    phaseName: status.phaseName,
                    bedOnline: status.bedOnline,
                    updatedAt: wallNow
                )
            }
        }
    }

    public let personId: String
    public let personName: String
    public let zone: String?
    public let colorKey: String

    public init(personId: String, personName: String, zone: String?, colorKey: String) {
        self.personId = personId
        self.personName = personName
        self.zone = zone
        self.colorKey = colorKey
    }

    public init(from status: BedStatus) {
        self.personId = status.personId
        self.personName = status.name
        self.zone = status.zone
        self.colorKey = status.colorKey
    }
}

/// Keeps the Lock Screen / Dynamic Island Live Activity in step with the latest `BedStatus`.
///
/// The main app calls `sync(with:allowStart: true)` on each snapshot while active (and `endAll()` on sign-out).
/// Background intents call `sync(with:allowStart: false)` so an existing Live Activity updates or ends right away
/// when a flash is extended, stopped, or turned off from Siri, a widget, or the Live Activity's own buttons.
public enum BedLiveActivityCoordinator {
    /// Starts, updates, or ends the Live Activity for `status`.
    ///
    /// - Parameters:
    ///   - status: Latest `BedStatus` for this phone's own side, or `nil` to leave existing activities unchanged.
    ///   - allowStart: Set `true` when called from the foreground app (iOS only permits `Activity.request` in the
    ///     foreground; background intents pass `false` and only update or end existing activities).
    ///   - includeNightInProgress: When `true`, starts/keeps a Live Activity for a running night even without a
    ///     flash; when `false`, only shows a Live Activity while a flash is running.
    public static func sync(
        with status: BedStatus?,
        allowStart: Bool = true,
        includeNightInProgress: Bool = true,
        wallNow: Date = Date()
    ) async {
        guard let status else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let shouldShow = !status.leakHold && (status.hasActiveFlash || (includeNightInProgress && status.isNightRunning))
        let existing = Activity<BedActivityAttributes>.activities

        guard shouldShow else {
            for activity in existing where activity.attributes.personId == status.personId {
                let finalState = BedActivityAttributes.ContentState(from: status, wallNow: wallNow)
                await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
            }
            return
        }

        let state = BedActivityAttributes.ContentState(from: status, wallNow: wallNow)
        let staleDate: Date
        if let end = state.flashEndDate {
            staleDate = end.addingTimeInterval(60)
        } else {
            staleDate = wallNow.addingTimeInterval(30 * 60)
        }
        let content = ActivityContent(state: state, staleDate: staleDate)

        if let current = existing.first(where: { $0.attributes.personId == status.personId }) {
            await current.update(content)
            return
        }

        // End activities belonging to another person (e.g. switched person on this phone) before starting a new one.
        for other in existing where other.attributes.personId != status.personId {
            await other.end(nil, dismissalPolicy: .immediate)
        }

        guard allowStart else { return }
        let attributes = BedActivityAttributes(from: status)
        _ = try? Activity.request(attributes: attributes, content: content, pushType: .token)
    }

    /// Ends every active Ember & Tide Live Activity (called on sign-out or server change).
    public static func endAll() async {
        for activity in Activity<BedActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
#endif
