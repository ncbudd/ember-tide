import Foundation
import EmberKit

/// The samples returned by one read of a `HealthKind`, along with the opaque cursor anchor to persist once accepted.
struct HealthReadResult: Sendable {
    let samples: [HealthSample]
    let newAnchorData: Data?

    init(samples: [HealthSample], newAnchorData: Data? = nil) {
        self.samples = samples
        self.newAnchorData = newAnchorData
    }
}

/// Errors produced by a `HealthStore` implementation.
enum HealthStoreError: LocalizedError, Sendable {
    case unavailable
    case authorizationFailed(String)
    case queryFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Apple Health isn't available on this phone."
        case .authorizationFailed(let reason):
            return reason
        case .queryFailed(let reason):
            return reason
        }
    }
}

/// Abstraction over Apple Health (`AppleHealth`) and the simulator test fixture (`FakeHealth`).
protocol HealthStore: Sendable {
    /// Whether Apple Health is available on this device.
    var isAvailable: Bool { get }
    /// Kinds supported on this device.
    var availableKinds: Set<HealthKind> { get }
    /// Ask the person for read-only access to the given kinds.
    /// Note: HealthKit never reveals whether read permission was granted; a denied kind simply returns no samples.
    func requestReadAccess(for kinds: Set<HealthKind>) async throws
    /// Read samples for `kind` since `anchorData` (when non-nil) or across `[from, to]`.
    func readSamples(kind: HealthKind, from: Date, to: Date, anchorData: Data?) async throws -> HealthReadResult
    /// Start observing changes for `kinds`. `onChange` receives the kind and a completion closure that MUST be called.
    func startObserving(
        kinds: Set<HealthKind>,
        onChange: @escaping @Sendable (HealthKind, @escaping @Sendable () -> Void) -> Void
    )
    /// Stop all active observer queries.
    func stopObserving()
    /// Enable HealthKit background delivery for `kinds`.
    func enableBackgroundDelivery(for kinds: Set<HealthKind>) async
    /// Disable all HealthKit background delivery.
    func disableBackgroundDelivery() async
}

/// Picks `FakeHealth` when launched with `-et-health fake` (UI tests / simulator), otherwise `AppleHealth`.
enum HealthStoreFactory {
    static func make(arguments: [String] = ProcessInfo.processInfo.arguments) -> any HealthStore {
        if useFake(arguments: arguments) {
            return FakeHealth.fromLaunchArguments(arguments)
        }
        return AppleHealth()
    }

    static func useFake(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        if arguments.contains("-et-health=fake") { return true }
        if let idx = arguments.firstIndex(of: "-et-health"),
           arguments.indices.contains(idx + 1),
           arguments[idx + 1] == "fake" {
            return true
        }
        return false
    }
}
