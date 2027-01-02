import SwiftUI
import WatchConnectivity
import EmberKit

// The phone's end of signing the Apple Watch in and out (the watch's end is Watch/PhoneLink.swift).
//
// The watch never gets the phone's sign-in. After sign-in, at sign-out, when the server changes and each time the app
// comes to the front, `WatchHandoff` (EmberKit) decides what the watch should know: the server's address, a watch key
// made for it (it reads the bed and acts on this person's own side, nothing else) and whose watch it is, or nothing at
// all. This file only carries that across with WatchConnectivity: as a message ("user info") that waits until the
// watch can take it and is gone once it has. Not as the "application context", which WatchConnectivity keeps on both
// devices for good: the key would then rest in a plain file next to the Keychain it belongs in.

/// What carries the word to the watch.
@MainActor
protocol WatchChannel: AnyObject {
    /// Called when the link is ready, and whenever a watch appears, goes, or gets or loses the app.
    var onChange: (() -> Void)? { get set }
    /// Called when the watch says that it has nothing that works.
    var onLost: (() -> Void)? { get set }
    func start()
    /// The link is up: only then is the rest known.
    var ready: Bool { get }
    /// A watch is paired with this phone and has Ember & Tide on it.
    var watchThere: Bool { get }
    /// What the watch was handed last; nil: nothing, or it was taken back.
    var handed: WatchHandoff.Receipt? { get }
    @discardableResult func send(_ word: WatchHandoff.Word) -> Bool
}

/// The paired Apple Watch, through WatchConnectivity.
@MainActor
final class PairedWatch: NSObject, WatchChannel, WCSessionDelegate {
    var onChange: (() -> Void)?
    var onLost: (() -> Void)?
    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    func start() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    var ready: Bool { session?.activationState == .activated }
    var watchThere: Bool { ready && session?.isPaired == true && session?.isWatchAppInstalled == true }

    private var receipt: WatchHandoff.ReceiptFile { WatchHandoff.ReceiptFile(folder: ready ? session?.watchDirectoryURL : nil) }
    var handed: WatchHandoff.Receipt? { receipt.read() }

    func send(_ word: WatchHandoff.Word) -> Bool {
        guard watchThere, let session else { return false }       // no watch any more: said again when one is there
        // only the last word counts: one that still waits for the watch is taken back
        for waiting in session.outstandingUserInfoTransfers { waiting.cancel() }
        session.transferUserInfo(WatchHandoff.message(word))
        if case .hand(let access) = word { receipt.write(WatchHandoff.Receipt(access)) } else { receipt.write(nil) }
        return true
    }

    /// It never arrived: handed over again the next time the app comes to the front.
    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        guard error != nil, case .hand(let access)? = WatchHandoff.word(userInfoTransfer.userInfo) else { return }
        let sent = WatchHandoff.Receipt(access)
        Task { @MainActor in if self.handed == sent { self.receipt.write(nil) } }
    }

    /// The watch has nothing that works: the same, or at once while the app is open.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard WatchHandoff.isLost(message) else { return }
        Task { @MainActor in
            self.receipt.write(nil)
            self.onLost?()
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

    /// Opens the link, once. Called when the app starts, also in the background, where the watch can wake it.
    func start() {
        guard !started else { return }
        started = true
        channel.onChange = { [weak self] in
            guard let self, let model = self.model else { return }
            self.keep(model)
        }
        channel.onLost = { [weak self] in
            guard let self, let model = self.model else { return }
            self.keep(model, making: false)
        }
        channel.start()
    }

    /// Brings the watch in line with the phone. One after the other: two keys asked for at the same moment would
    /// leave the watch with the one the server has already replaced. Not in the background: a watch that turns up
    /// there, or asks, is served when the app is opened, which is what it tells the person to do.
    func keep(_ model: AppModel, making: Bool = true) {
        self.model = model
        start()
        guard channel.ready else { return }           // it calls back when it is
        guard UIApplication.shared.applicationState != .background else { return }
        let session = model.session, api = model.api, auth = model.auth
        let channel = self.channel, keys = self.keys
        let before = keeping
        keeping = Task { [weak self] in
            await before?.value
            let word = await WatchHandoff.keep(session: session, api: api, auth: auth, watch: channel.watchThere, told: channel.handed, making: making, in: keys)
            guard let word else { return }
            let sent = channel.send(word)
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
    struct Who: Equatable {
        let server: String
        let auth: AuthState?
        /// Gone at once when someone signs out, also while the server cannot be asked who is signed in now.
        let me: String?
    }
    let who: Who
    let front: Bool
    /// The server has answered since the app came to the front.
    let visit: Int
}

private struct FollowsWatch: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            // app start, sign-in, sign-out, another server, and each time the app comes to the front (a key revoked
            // elsewhere is made again; a watch paired since then gets its first)
            .onChange(of: WatchFor(who: .init(server: model.session.server, auth: model.auth, me: model.meId), front: phase == .active, visit: model.visits),
                      initial: true) { was, now in
                if now.front || was.who != now.who { WatchLink.shared.keep(model) }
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
// so a stand-in takes its place and a small line on the screen says what the watch was told last. The UI tests read
// that line. The stand-in is a watch with the app on it; with --et-watch-link-none there is no watch, or none with the
// app on it; with --et-watch-link-later the app gets onto the watch while the phone's app is away; with
// --et-watch-link-lost the watch says once that it lost what it was handed.

enum WatchLinkBench {
    private static let args = ProcessInfo.processInfo.arguments
    static let on = args.contains { $0.hasPrefix("--et-watch-link") }

    @MainActor static var channel: WatchChannel? {
        guard on else { return nil }
        let later = args.contains("--et-watch-link-later")
        return StandInWatch(there: !later && !args.contains("--et-watch-link-none"), comes: later, loses: args.contains("--et-watch-link-lost"))
    }
}

@MainActor
private final class StandInWatch: WatchChannel {
    var onChange: (() -> Void)?
    var onLost: (() -> Void)?
    private(set) var ready = false
    private(set) var watchThere: Bool
    private(set) var handed: WatchHandoff.Receipt?
    private let comes: Bool
    private var loses: Bool

    init(there: Bool, comes: Bool, loses: Bool) {
        watchThere = there
        self.comes = comes
        self.loses = loses
    }

    func start() {
        // like the real one: ready a moment later
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            self.ready = true
            self.onChange?()
            guard self.comes else { return }
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didEnterBackgroundNotification) { break }
            self.watchThere = true
            self.onChange?()
        }
    }

    func send(_ word: WatchHandoff.Word) -> Bool {
        guard watchThere else { return false }
        handed = nil
        guard case .hand(let access) = word else { return true }
        handed = WatchHandoff.Receipt(access)
        if loses {
            loses = false
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self.handed = nil
                self.onLost?()
            }
        }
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
