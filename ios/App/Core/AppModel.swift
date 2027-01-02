import Foundation
import Observation
import EmberKit

/// Something to tell the person in their own words (shown under the form they were filling in).
struct Say: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

/// Everything the screens share: where the server is, who is signed in, the live snapshot, and the one-line messages.
@MainActor @Observable
final class AppModel {
    enum Stage: Equatable { case needServer, connecting, setup, signIn, whoAmI, main }
    enum Tab: Hashable { case tonight, rhythm, sleep, settings }

    let session: Session
    let api: APIClient
    @ObservationIgnored private let live: LiveConnection

    private(set) var needServer: Bool
    private(set) var auth: AuthState?
    /// The server did not answer the last time it was asked who is signed in.
    private(set) var down = false
    /// ... and has not for a few seconds: only then is it worth saying so.
    private(set) var downLong = false
    /// An Ember & Tide server answered at the home address, but not the one this phone was connected to.
    private(set) var stranger = false
    private(set) var snapshot: Snapshot?
    private(set) var connected = false
    /// The server's answers cannot be read by this version of the app (the reason, for a support note).
    private(set) var unreadable: String?
    /// Parts of the newest snapshot this app could not read; the rest of it is shown.
    private(set) var leftOut: [String] = []
    private(set) var meId: String?
    private(set) var toast: String?
    /// Goes up once each time the app comes to the front, when the server has answered. A phone that was just unlocked
    /// often has no connection yet; what is looked after whenever the app is opened (the keys of the watch and the
    /// widgets, this phone's place on the list for notifications) is looked after once more then.
    private(set) var visits = 0
    /// The tab that is showing.
    var tab = Tab.tonight
    /// The night screen is up in place of Tonight: the whole app is black for as long.
    var nightScreen = false
    /// A setting some other screen asked to see (a registry id such as "autopilot"); the Settings tab opens it and
    /// sets this back to nil.
    var settingJump: String?
    /// A night (or its review) some other screen asked to see; the Sleep tab opens it and sets this back to nil.
    var sleepJump: SleepJump?
    /// The server's encrypted address, waiting for the person's yes or no.
    var secureOffer: String?

    /// Rhythm edits on their way to the server: kept here and not in the Rhythm tab, so they outlive it, and end with
    /// the sign-in. Whoever else reads or saves a rhythm waits for `rhythmEdits.settled` first.
    @ObservationIgnored private(set) lazy var rhythmEdits: RhythmEdits = makeRhythmEdits()

    /// Called before the sign-in at a server is dropped (signing out, choosing another server), with one that still
    /// counts there: this phone is taken off that server's list for notifications first (App/Notifications).
    @ObservationIgnored var onLeaving: (@MainActor (Session) async -> Void)?

    @ObservationIgnored private var toastTask: Task<Void, Never>?
    /// The tap that was sent last: the next one waits for its answer.
    @ObservationIgnored private var lastAct: Task<Bool, Never>?
    /// Goes up when what was asked before no longer counts: signed out, another server, or a tap nobody answered.
    @ObservationIgnored private var round = 0
    /// Deleting the account got no answer: it may be gone.
    @ObservationIgnored private var maybeDeleted = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var longTask: Task<Void, Never>?
    @ObservationIgnored private var active = false
    /// In front, and the server has not answered since.
    @ObservationIgnored private var arriving = false
    @ObservationIgnored private var hooked = false

    init(session: Session, transport: URLSessionTransport = URLSessionTransport()) {
        let api = APIClient(session: session, transport: transport)
        self.session = session
        self.api = api
        self.live = LiveConnection(api: api, session: session, transport: transport)
        self.needServer = session.server.isEmpty
        self.meId = session.person
        live.onSnapshot = { [weak self] s in
            self?.snapshot = s
            self?.unreadable = nil
        }
        live.onUnreadable = { [weak self] why in self?.unreadable = why }
        live.onPartly = { [weak self] parts in if self?.leftOut != parts { self?.leftOut = parts } }
        live.onConnected = { [weak self] c in self?.connected = c }
    }

    /// The app as it runs on a phone: address in UserDefaults, sign-in in the Keychain.
    static func live() -> AppModel {
        let session = Session(plain: DefaultsStore(), secret: KeychainStore())
        #if DEBUG
        // UI tests start from a phone that has never seen a server (the Keychain outlives an uninstall)
        if ProcessInfo.processInfo.arguments.contains("--et-reset") { session.forgetServer() }
        #endif
        return AppModel(session: session)
    }

    // MARK: Where the app is

    var stage: Stage {
        if needServer { return .needServer }
        guard let auth else { return .connecting }
        if auth.setupNeeded == true { return .setup }
        if auth.me == nil { return .signIn }
        if snapshot == nil { return .connecting }
        return me == nil ? .whoAmI : .main
    }

    /// Signed in as someone with a side: that is "me". The owner (or an install without sign-in) picks.
    var locked: Bool { auth?.enabled == true && auth?.me?.role != "owner" && auth?.me?.person != nil }
    var me: PersonView? { snapshot?.person(meId) }
    var partner: PersonView? { snapshot?.people.first { $0.id != meId } }
    var isOwner: Bool { auth?.isOwner == true }
    var serverHost: String {
        session.server.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
    }

    func setMe(_ id: String) {
        guard !locked else { return }
        meId = id
        session.person = id
    }

    /// Show one setting, from anywhere in the app.
    func openSetting(_ id: String) {
        settingJump = id
        tab = .settings
    }

    /// Show a night in the Sleep tab, or its review: last night when no date ("2026-11-05") is given.
    func openSleep(_ part: SleepPart = .night, night: String? = nil) {
        sleepJump = SleepJump(night: night, part: part)
        tab = .sleep
    }

    // MARK: Coming and going

    func becameActive() {
        active = true
        arriving = true
        if needServer {
            if session.server.isEmpty {
                session.token = ""                   // the Keychain outlives the app: a sign-in from before it was deleted
                return
            }
            needServer = false                       // started before the phone's first unlock, when nothing could be read yet
            meId = session.person
        }
        if !hooked {
            hooked = true
            Task { await api.whenSignedOut { [weak self] in Task { @MainActor in await self?.probe() } } }
        }
        Task {
            await api.forgetLan()                    // the phone may be on another network than when it left
            await probe()
            await api.learnServerId()
            if secureOffer == nil { secureOffer = await api.secureAddressOffer() }
        }
    }

    /// Battery: no live connection while the app is in the background.
    func becameInactive() {
        active = false
        arriving = false
        retryTask?.cancel()
        retryTask = nil
        longTask?.cancel()
        longTask = nil
        live.stop()
    }

    /// Who is signed in? Decides between first-time setup, sign-in and the app. Keeps trying while the server is silent.
    @discardableResult
    func probe() async -> Bool {
        if await probeOnce() { return true }
        keepTrying()
        return false
    }

    private func probeOnce() async -> Bool {
        do {
            let state = try await api.get("/api/auth/state", as: AuthState.self)
            auth = state
            stranger = false
            down = false
            downLong = false
            longTask?.cancel()
            longTask = nil
            if state.me != nil && state.setupNeeded != true {
                if locked { meId = state.me?.person } else if meId == nil, state.enabled == true { meId = state.me?.person }
                if active && !live.running { live.start() }
            } else {
                live.stop()
                snapshot = nil
                rhythmEdits.forget()
                tab = .tonight                       // whoever signs in next starts there, not where the last one was
            }
            if arriving {
                arriving = false
                visits += 1
            }
            return true
        } catch {
            stranger = (error as? APIError)?.isAnotherServer == true
            down = true
            return false
        }
    }

    /// While the server does not answer: try again after 1.5 s (a phone just woken often fails the first try), then
    /// after 4, 8, 15 and every 30 s. It is only called unreachable once that has lasted 5 s.
    private func keepTrying() {
        guard active else { return }
        if longTask == nil {
            longTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.down { self.downLong = true }
            }
        }
        guard retryTask == nil else { return }
        retryTask = Task { [weak self] in
            var waits: [Double] = [1.5, 4, 8, 15]
            while !Task.isCancelled {
                let wait = waits.isEmpty ? 30 : waits.removeFirst()
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                if await self.probeOnce() { break }
            }
            self?.retryTask = nil
        }
    }

    /// "Try again now" on the can't-reach screen.
    func retryNow() async {
        await api.forgetLan()                        // now means now: what was found out a moment ago is asked again
        await probe()
    }

    // MARK: Choosing a server, signing in and out

    /// The first screen's Continue: is there an Ember & Tide server at what was typed?
    func chooseServer(_ typed: String) async throws {
        let plan: ServerAddress.Plan
        do {
            plan = try ServerAddress.plan(for: typed)
        } catch ServerAddress.Problem.empty {
            throw Say("Type your server's address first.")
        } catch ServerAddress.Problem.needsHTTPS {
            throw Say("Use https:// for an address outside your home network, so your password is encrypted.")
        } catch {
            throw Say("That doesn't look like an address.")
        }
        for url in plan.tries {
            // it really is an Ember & Tide server
            if let h = try? await api.health(at: url, timeout: 8), h.ok == true, h.version != nil {
                session.forgetServer()
                await api.forgetLan()
                session.serverId = h.id
                session.server = url
                meId = nil
                auth = nil
                snapshot = nil
                rhythmEdits.forget()
                needServer = false
                becameActive()                       // a home http address is offered its https one next
                return
            }
        }
        throw Say(plan.home
            ? "Couldn't reach Ember & Tide there. Check the address and port (usually 8790), that the server is running, and that your phone is on your home Wi-Fi."
            : "Couldn't reach Ember & Tide there. Check the address, and that it opens in your phone's browser.")
    }

    /// "Server: … · change": forget this server and start from the first screen.
    func changeServer() {
        round += 1
        live.stop()
        retryTask?.cancel()
        retryTask = nil
        longTask?.cancel()
        longTask = nil
        let held = session.held()
        Task {
            await onLeaving?(held)
            // the sign-in this phone had there ends too, and with it the keys made for its widgets and its watch
            if !held.token.isEmpty { _ = try? await APIClient(session: held).json("POST", "/api/auth/logout", body: [:]) }
        }
        session.forgetServer()
        Task { await api.forgetLan() }
        auth = nil
        snapshot = nil
        meId = nil
        down = false
        downLong = false
        stranger = false
        secureOffer = nil
        rhythmEdits.forget()
        tab = .tonight
        needServer = true
    }

    private struct TokenAnswer: Decodable { let token: String? }

    func signIn(username: String, password: String) async throws {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = try await api.post("/api/auth/login", ["username": .string(name), "password": .string(password)], as: TokenAnswer.self)
        if let t = r.token, !t.isEmpty { session.token = t }
        await probe()
    }

    func signOut() async {
        round += 1
        await onLeaving?(session.held())
        _ = try? await api.json("POST", "/api/auth/logout", body: [:])
        await signedOut()
    }

    /// Deletes the signed-in account on the server, with `erase` also what is stored about its person, and leaves like
    /// `signOut`. Throws the server's reason when it said no: nothing has changed then.
    func deleteAccount(password: String, erase: Bool) async throws {
        let held = session.held()
        do {
            // (a sync that is storing something right now is waited for, so this may take longer than most things)
            _ = try await api.json("POST", "/api/auth/me/delete", body: ["password": .string(password), "erase": .bool(erase)], limit: 270)
        } catch let e as APIError where e.status == 401 {
            // nobody is signed in any more: the account went with an earlier try whose answer never arrived, or this
            // phone was signed out from elsewhere, and then the account is still there
            guard maybeDeleted else { throw Say("This phone has been signed out, so nothing was deleted. Sign in again and try once more.") }
        } catch let e as APIError where e.status == nil {
            maybeDeleted = true
            throw e
        }
        maybeDeleted = false
        // the server has already dropped this phone: this takes the keys and the messages still shown off the phone
        await onLeaving?(held)
        await signedOut()
    }

    /// This phone forgets who was signed in. The watch follows (WatchLink), and so do the widgets (OutsideDesk).
    private func signedOut() async {
        round += 1
        maybeDeleted = false
        session.token = ""
        live.stop()
        snapshot = nil
        if auth?.enabled == true { meId = nil; session.person = nil }
        await probe()
    }

    func answerSecureOffer(_ yes: Bool) async {
        guard let secure = secureOffer else { return }
        secureOffer = nil
        if !yes { session.declinedSecure = secure; return }       // remembered: not asked again for this address
        if await api.switchToSecureAddress(secure) { await probe() }
    }

    // MARK: Doing things

    /// A tap that changes something: the server answers with the new snapshot, shown at once. Taps go out one after
    /// the other, in the order they were made: two quick presses of Warmer sent side by side could be answered the
    /// wrong way round, and the screen then showed the first one's answer, one step short, until the bed's next news.
    ///
    /// True when the server took it: say "done" only then. When a tap gets no answer, the ones waiting behind it are
    /// dropped with it (`round`): carried out a minute later, by a server that is back, they would surprise whoever is
    /// in the bed by then.
    @discardableResult
    func act(_ path: String, _ body: JSONValue = [:]) async -> Bool {
        let before = lastAct, mine = round
        let tap = Task { [weak self] () -> Bool in
            _ = await before?.value
            guard let self, self.round == mine else { return false }
            do {
                let answer = try await self.api.post(path, body, as: Snapshot.self)
                if self.round == mine { self.snapshot = answer }
                return true
            } catch {
                guard self.round == mine else { return false }
                if (error as? APIError)?.status == nil { self.round += 1 }
                self.say("Couldn't do that: \(error.localizedDescription)")
                return false
            }
        }
        lastAct = tap
        return await tap.value
    }

    /// A change made elsewhere than through `act` was answered with the new snapshot: show it at once.
    func show(_ answer: Snapshot) { snapshot = answer }

    /// Save a few of this person's settings.
    func saveSettings(_ changes: JSONValue, for person: String) async {
        let mine = round
        do {
            let answer = try await api.patch("/api/people/\(person)/settings", changes, as: Snapshot.self)
            if round == mine { snapshot = answer }
            say("Saved")
        } catch { say("Couldn't save: \(error.localizedDescription)") }
    }

    func refresh() async { await live.refresh() }

    /// One short line at the bottom of the screen, gone after a moment.
    func say(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }
}
