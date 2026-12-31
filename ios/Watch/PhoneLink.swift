import Foundation
import WatchConnectivity
import EmberKit

/// The watch's end of the sign-in: the phone app sends the server's address, a watch key and whose watch this is
/// (`WatchHandoff` in EmberKit; the phone's end is App/Core/WatchLink.swift). The newest message wins, and the same
/// keys sent empty mean the phone signed out. The watch never sees the phone's own sign-in and has no sign-in screen.
final class PhoneLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = PhoneLink()

    @MainActor private var bed: WatchBed?
    private let lock = NSLock()
    private var active = false

    @MainActor func start(_ bed: WatchBed) {
        self.bed = bed
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        lock.withLock { active = true }
        // what the phone sent while the app was not running
        took(session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        took(applicationContext)
    }

    private func took(_ context: [String: Any]) {
        let told = WatchHandoff.told(context)
        Task { @MainActor in self.apply(told) }
    }

    /// Keeps what arrived and shows it. Nothing happens when it is what the watch has already.
    @MainActor func apply(_ told: WatchHandoff.Told) {
        let access: WatchAccess
        switch told {
        case .nothing: return
        case .signedOut: access = .none
        case .access(let handed): access = handed
        }
        guard WatchDesk.access() != access else { return }
        WatchDesk.keep(access)
        bed?.accessChanged()
    }

    /// Woken in the background for a message from the phone: give it a moment to arrive and be kept.
    func settle() async {
        for _ in 0..<20 {
            if lock.withLock({ active }) { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
    }
}
