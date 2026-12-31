import SwiftUI
import WatchConnectivity
import EmberKit

// The phone's end of signing the Apple Watch in and out (the watch's end is Watch/PhoneLink.swift).
//
// The watch never gets the phone's sign-in. After sign-in, at sign-out, when the server changes and each time the app
// starts or comes to the front, `WatchHandoff` (EmberKit) decides what the watch should know: the server's address, a
// watch key made for it (it reads the bed and acts on this person's own side, nothing else) and whose watch it is, or
// nothing at all. This file only carries that across with WatchConnectivity, which keeps the latest message until the
// watch can take it.

/// What carries the word to the watch.
@MainActor
protocol WatchChannel: AnyObject {
    /// Called when the link is ready, and whenever a watch appears, goes, or gets or loses the app.
    var onChange: (() -> Void)? { get set }
    func start()
    /// The link is up: only then is the rest known.
    var ready: Bool { get }
    /// A watch is paired with this phone and has Ember & Tide on it.
    var watchThere: Bool { get }
    /// What the watch was told last.
    var lastSent: [String: Any] { get }
    @discardableResult func send(_ context: [String: Any]) -> Bool
}

/// The paired Apple Watch, through WatchConnectivity.
@MainActor
final class PairedWatch: NSObject, WatchChannel, WCSessionDelegate {
    var onChange: (() -> Void)?
    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    func start() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    var ready: Bool { session?.activationState == .activated }
    var watchThere: Bool { ready && session?.isPaired == true && session?.isWatchAppInstalled == true }
    var lastSent: [String: Any] { ready ? session?.applicationContext ?? [:] : [:] }

    func send(_ context: [String: Any]) -> Bool {
        guard ready, let session else { return false }
        do {
            try session.updateApplicationContext(context)
            return true
        } catch {
            return false                              // no watch any more: said again when one is there
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.onChange?() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.onChange?() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The phone was switched to another watch: start again for that one.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}

@MainActor @Observable
final class WatchLink {
    static let shared = WatchLink()

    @ObservationIgnored private let channel: WatchChannel
    /// The watch key this phone asked for, in the app's own part of the Keychain: no extension can read it.
    @ObservationIgnored private let keys: WatchHandoff.KeyStore
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var keeping: Task<Void, Never>?
    @ObservationIgnored private var started = false
    #if DEBUG
    /// For the UI tests: what the watch was told last, and how many times it has been told something.
    private(set) var said = "nothing"
    @ObservationIgnored private var times = 0
    #endif

    private init() {
        #if DEBUG
        if let bench = WatchLinkBench.channel {
            channel = bench
            keys = WatchHandoff.KeyStore(MemoryStore())
            return
        }
        #endif
        channel = PairedWatch()
        keys = WatchHandoff.KeyStore(KeychainStore(service: "app.embertide.watch"))
    }

    /// Brings the watch in line with the phone. One after the other: two keys asked for at the same moment would
    /// leave the watch with the one the server has already replaced.
    func keep(_ model: AppModel) {
        self.model = model
        if !started {
            started = true
            channel.onChange = { [weak self] in
                guard let self, let model = self.model else { return }
                self.keep(model)
            }
            channel.start()
        }
        guard channel.ready else { return }           // it calls back when it is
        let session = model.session, api = model.api, auth = model.auth
        let channel = self.channel, keys = self.keys
        let before = keeping
        keeping = Task { [weak self] in
            await before?.value
            let told = WatchHandoff.told(channel.lastSent)
            let word = await WatchHandoff.keep(session: session, api: api, auth: auth, watch: channel.watchThere, told: told, in: keys)
            guard let word else { return }
            let sent = channel.send(WatchHandoff.context(word, at: Date().timeIntervalSince1970 * 1000))
            #if DEBUG
            if sent { self?.note(word) }
            #endif
        }
    }

    #if DEBUG
    private func note(_ word: WatchHandoff.Word) {
        times += 1
        switch word {
        case .hand(let access):
            said = "hand \(times) · \(access.person) · \(access.server) · \(access.token.hasPrefix("et_d_") ? "watch key" : "no key")"
        case .signOut:
            said = "sign out \(times)"
        }
    }
    #endif
}

/// Who the watch is for, as far as the app knows: when any of it changes, the watch is brought in line.
private struct WatchFor: Equatable {
    let server: String
    let auth: AuthState?
    let front: Bool
}

private struct FollowsWatch: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            // app start, sign-in, sign-out, another server, and each time the app comes to the front (a key revoked
            // elsewhere is made again; a watch paired since then gets its first)
            .onChange(of: WatchFor(server: model.session.server, auth: model.auth, front: phase == .active), initial: true) { _, _ in
                WatchLink.shared.keep(model)
            }
            #if DEBUG
            .modifier(WatchLinkBenchDoor())
            #endif
    }
}

extension View {
    /// Keeps the Apple Watch app signed in to the same server as the phone, and signed out when the phone is.
    func followsWatch() -> some View { modifier(FollowsWatch()) }
}

#if DEBUG
// Only in a test build, and only when the app is started with --et-watch-link: no watch is paired with a simulator,
// so a stand-in takes its place (a watch with the app on it; with --et-watch-link-none a phone without a watch) and a
// small line on the screen says what the watch was told last. The UI tests read that line.

enum WatchLinkBench {
    private static let args = ProcessInfo.processInfo.arguments
    static let on = args.contains("--et-watch-link") || args.contains("--et-watch-link-none")

    @MainActor static var channel: WatchChannel? { on ? StandInWatch(there: !args.contains("--et-watch-link-none")) : nil }
}

@MainActor
private final class StandInWatch: WatchChannel {
    var onChange: (() -> Void)?
    private(set) var ready = false
    let watchThere: Bool
    private(set) var lastSent: [String: Any] = [:]

    init(there: Bool) { watchThere = there }

    func start() {
        // like the real one: ready a moment later
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            self.ready = true
            self.onChange?()
        }
    }

    func send(_ context: [String: Any]) -> Bool {
        lastSent = context
        return true
    }
}

struct WatchLinkBenchDoor: ViewModifier {
    @State private var link = WatchLink.shared

    func body(content: Content) -> some View {
        if WatchLinkBench.on {
            content.overlay(alignment: .topTrailing) {
                Text(link.said)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.trailing, 6)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("watch-link-said")
            }
        } else {
            content
        }
    }
}
#endif
