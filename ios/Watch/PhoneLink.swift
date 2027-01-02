import Foundation
import WatchConnectivity
import EmberKit

/// The watch's end of the sign-in: the phone app sends the server's address, a watch key and whose watch this is
/// (`WatchHandoff` in EmberKit; the phone's end is App/Core/WatchLink.swift), and the same keys empty when it signs out.
/// Messages arrive one after the other, in the order they were sent, also those from while this app was closed. The
/// watch never sees the phone's own sign-in and has no sign-in screen.
final class PhoneLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = PhoneLink()

    @MainActor private var bed: WatchBed?

    @MainActor func start(_ bed: WatchBed) {
        self.bed = bed
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.sayIfLost() }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let word = WatchHandoff.word(userInfo) else { return }
        Task { @MainActor in self.apply(word) }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.sayIfLost() }
    }

    /// Keeps what arrived and shows it. Nothing happens when it is what the watch has already.
    @MainActor func apply(_ word: WatchHandoff.Word) {
        let access: WatchAccess
        switch word {
        case .signOut: access = .none
        case .hand(let handed): access = handed
        }
        guard WatchDesk.access() != access else { return }
        WatchDesk.keep(access)
        bed?.accessChanged()
    }

    /// While the watch says "open Ember & Tide on your phone": tells the phone that it has nothing that works, so that
    /// opening the app there really hands it over again, also when the phone thinks this watch has it already.
    @MainActor func sayIfLost() {
        guard let problem = bed?.problem, problem == .notSignedIn || problem == .signedOut, WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(WatchHandoff.lost, replyHandler: nil, errorHandler: { _ in })
    }

    /// Woken in the background for messages from the phone: until they have all arrived, and a moment to be kept.
    func settle() async {
        for _ in 0..<50 {
            let session = WCSession.default
            if session.activationState == .activated && !session.hasContentPending { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
    }
}
