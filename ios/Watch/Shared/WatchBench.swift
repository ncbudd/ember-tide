#if DEBUG
import Foundation
import EmberKit

// For the UI tests only (this file is not in a release build): a test starts the app with `--et-watch-test` and says
// in its environment which server, watch key and person the watch has been handed, as the phone would have done.
// Without that argument nothing here does anything.

enum WatchBench {
    private static let env = ProcessInfo.processInfo.environment
    private static let args = ProcessInfo.processInfo.arguments

    static let on = args.contains("--et-watch-test")

    /// What the test says the phone handed over (nothing: not signed in).
    static var handed: WatchAccess {
        WatchAccess(server: env["ET_WATCH_SERVER"] ?? "", token: env["ET_WATCH_TOKEN"] ?? "", person: env["ET_WATCH_PERSON"] ?? "")
    }

    /// Kept in memory, so one test never sees what another left behind. With `--et-watch-keychain` the real
    /// Keychain is used instead (and `--et-watch-forget` empties it first): the test of what survives a restart.
    static let store: WatchAccessStore? = {
        guard on, !args.contains("--et-watch-keychain") else { return nil }
        let store = WatchAccessStore(MemoryStore())
        if !args.contains("--et-watch-later") { store.save(handed) }
        return store
    }()

    /// A server that takes its time (`ET_WATCH_SLOW`, seconds for each answer) or goes away after some answers
    /// (`ET_WATCH_OFFLINE_AFTER`): for the pages that show loading and "can't reach".
    static let transport: HTTPTransport? = {
        guard on else { return nil }
        let slow = Double(env["ET_WATCH_SLOW"] ?? "") ?? 0
        let offlineAfter = Int(env["ET_WATCH_OFFLINE_AFTER"] ?? "")
        guard slow > 0 || offlineAfter != nil else { return nil }
        return BenchTransport(slow: slow, offlineAfter: offlineAfter)
    }()

    /// Called once when the app starts. With the real Keychain: put there what the test hands over, or empty it.
    static func prepare() {
        guard on, args.contains("--et-watch-keychain") else { return }
        if args.contains("--et-watch-forget") { WatchDesk.keep(.none) } else if handed.ready { WatchDesk.keep(handed) }
    }

    /// The few words after a tap stay 3.5 seconds; a test on a slow simulator needs longer to read them.
    static let pause: @Sendable (Int64) async -> Void = { ms in
        try? await Task.sleep(nanoseconds: UInt64(max(0, ms == 3500 ? 9000 : ms)) * 1_000_000)
    }

    /// The widget pages instead of the app (`--et-watch-gallery`).
    static let gallery = on && args.contains("--et-watch-gallery")

    /// With `--et-watch-later`: the app starts signed out and is handed the access a few seconds later, the way it
    /// arrives from the phone. With `ET_WATCH_SIGN_OUT_AFTER` (seconds) the phone takes it back after that.
    static var later: Double? { on && args.contains("--et-watch-later") ? 4 : nil }
    static var signOutAfter: Double? { on ? Double(env["ET_WATCH_SIGN_OUT_AFTER"] ?? "") : nil }
}

private final class BenchTransport: HTTPTransport, @unchecked Sendable {
    private let real = URLSessionTransport()
    private let slow: Double
    private let offlineAfter: Int?
    private let lock = NSLock()
    private var answered = 0

    init(slow: Double, offlineAfter: Int?) {
        self.slow = slow
        self.offlineAfter = offlineAfter
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if slow > 0 { try await Task.sleep(nanoseconds: UInt64(slow * 1_000_000_000)) }
        let gone = lock.withLock { () -> Bool in
            if let offlineAfter, answered >= offlineAfter { return true }
            answered += 1
            return false
        }
        if gone { throw URLError(.cannotConnectToHost) }
        return try await real.send(request)
    }
}
#endif
