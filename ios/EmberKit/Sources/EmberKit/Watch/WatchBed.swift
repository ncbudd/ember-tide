import Foundation
import Observation

/// What the watch app's screen shows and does: the Wear OS app's `BedModel`, with the same order of requests and the
/// same words. All networking goes through `WatchApi` (the address and watch key the widgets use too).
@MainActor @Observable
public final class WatchBed {
    public enum Problem: Equatable, Sendable { case notSignedIn, signedOut, noSide, unreachable }

    /// A few words after a tap: what happened, and whether it worked.
    public struct Toast: Equatable, Sendable {
        public let text: String
        public let ok: Bool
    }

    /// How a line is coloured: in the person's colour, as a problem, or quietly.
    public enum Tone: Equatable, Sendable { case accent, problem, quiet }

    public struct Line: Equatable, Sendable {
        public let text: String
        public let tone: Tone
    }

    public private(set) var snap: WatchLogic.Snap?
    /// The watch's own clock (`WatchClock`) at the last good fetch.
    public private(set) var fetchedAt: Int64 = 0
    public private(set) var problem: Problem?
    public private(set) var loading = true
    public private(set) var busy = false
    public private(set) var toast: Toast?
    /// Temperature steps tapped or turned, not sent yet.
    public private(set) var pending = 0
    /// While the side is off: -/+ steps for what "Turn on now" starts at (nothing is sent).
    public private(set) var preset = 0
    /// Page 1's layout: the in-bed one at once; back to the full one only after "not in bed" has held for a while.
    public private(set) var layout = WatchLogic.Layout.full
    /// What the phone handed over, as it was at the last fetch.
    public private(set) var access = WatchAccess.none

    /// A short buzz when something worked, another one when it didn't.
    @ObservationIgnored public var onBuzz: ((Bool) -> Void)?
    /// Something changed the bed: the widgets and complications follow.
    @ObservationIgnored public var onChanged: (() -> Void)?

    @ObservationIgnored private let api: WatchApi
    @ObservationIgnored private let readAccess: @Sendable () -> WatchAccess
    @ObservationIgnored private let clock: @Sendable () -> Int64
    @ObservationIgnored private let pause: @Sendable (Int64) async -> Void

    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private var nudgeTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var holdTask: Task<Void, Never>?
    @ObservationIgnored private var sending = false
    /// The steps on their way to the server right now (part of `pending`).
    @ObservationIgnored private var inFlight = 0
    /// What the server answered 401 to: not asked with again and again.
    @ObservationIgnored private var refused: WatchAccess?
    @ObservationIgnored private var absentAt: Int64?

    /// `pause` waits some milliseconds (tests put their own in).
    public init(api: WatchApi, access: @escaping @Sendable () -> WatchAccess,
                clock: @escaping @Sendable () -> Int64 = { WatchClock.ms() },
                pause: @escaping @Sendable (Int64) async -> Void = { ms in try? await Task.sleep(nanoseconds: UInt64(max(0, ms)) * 1_000_000) }) {
        self.api = api
        self.readAccess = access
        self.clock = clock
        self.pause = pause
        self.access = access()
    }

    // MARK: One thing after the other

    /// Fetches and changes never overlap: each waits for the one before it.
    @discardableResult
    private func inTurn(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let before = last
        let mine = Task { @MainActor in
            await before?.value
            await work()
        }
        last = mine
        return mine
    }

    /// Everything asked for so far has been answered.
    public func settled() async {
        while let waiting = last {
            await waiting.value
            if last == waiting { break }
        }
    }

    // MARK: Fetching

    /// `opened`: the person just looked (the app came to the screen, or "Try again"). Only then is a key the server has
    /// refused tried once more; until the phone hands over another one there is nothing to ask for.
    public func refresh(opened: Bool = false) {
        inTurn { [weak self] in
            if opened { self?.refused = nil }
            await self?.fetch()
        }
    }

    /// The phone handed over something new (or took it back): the widgets are drawn again at once (the watch may have
    /// woken the app for this moment only), what was kept is forgotten, and the server is asked again.
    public func accessChanged() {
        onChanged?()
        inTurn { [weak self] in
            guard let self else { return }
            self.refused = nil
            await self.api.invalidateSnapshot()
            await self.fetch()
        }
    }

    private func fetch() async {
        let a = readAccess()
        access = a
        guard a.ready else {
            snap = nil
            problem = .notSignedIn
            loading = false
            return
        }
        if a == refused { return }                             // signed out, and nothing new since
        do {
            let hit = try await api.snapshotWithAge()
            if let s = WatchLogic.snap(hit.snapshot, personId: a.person) {
                snap = s
                fetchedAt = clock() - hit.ageMs
                problem = nil
                if !WatchLogic.canPreset(s.me) { preset = 0 }
                settleLayout(s)
            } else {
                snap = nil
                problem = .noSide
            }
        } catch WatchApi.Failure.http(401) {
            // the watch key was revoked or the phone signed out; opening the app on the phone hands over a new one
            snap = nil
            problem = .signedOut
            refused = a
        } catch {
            problem = .unreachable
        }
        loading = false
    }

    private func settleLayout(_ s: WatchLogic.Snap) {
        let inBed = s.me.inBed == true
        let t = clock()
        if inBed { absentAt = nil } else if absentAt == nil { absentAt = t }
        layout = WatchLogic.layoutFor(previous: layout, inBed: inBed, absentMs: absentAt.map { t - $0 } ?? 0)
        holdTask?.cancel()
        holdTask = nil
        if layout == .inBed && !inBed {
            holdTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.pause(WatchLogic.outHoldMs)
                if Task.isCancelled { return }
                self.layout = WatchLogic.layoutFor(previous: self.layout, inBed: false, absentMs: self.clock() - (self.absentAt ?? t))
            }
        }
    }

    /// The in-bed layout is up.
    public var bedMode: Bool { snap != nil && layout == .inBed }

    /// Milliseconds since the last good fetch, by the watch's own clock.
    public func sinceFetch(now: Int64? = nil) -> Int64 {
        snap == nil ? 0 : (now ?? clock()) - fetchedAt
    }

    // MARK: Saying what happened

    private func say(_ text: String, _ ok: Bool) {
        toast = Toast(text: text, ok: ok)
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.pause(3500)
            if !Task.isCancelled { self.toast = nil }
        }
        onBuzz?(ok)
    }

    /// Run one change, then show the result: a buzz and a few words, the screen and the widgets drawn again.
    private func act(_ okText: @escaping @MainActor () -> String, _ block: @escaping @MainActor () async throws -> Void) {
        if busy { return }
        busy = true
        let who = access
        inTurn { [weak self] in
            guard let self else { return }
            do {
                // the phone handed over somebody else's side since the tap: it was not meant for that one
                guard self.readAccess() == who else { throw WatchApi.Failure.unreachable }
                try await block()
                self.say(okText(), true)
            } catch {
                self.say(WatchLogic.failed(error), false)
            }
            await self.fetch()
            self.onChanged?()
            self.busy = false
        }
    }

    // MARK: Flashes

    public func flash(_ kind: String) {
        let api = self.api
        act({ "\(kind == "hot" ? "Hot" : "Cold") flash started" }) { try await WatchActions.flash(api, kind: kind) }
    }

    public func extendFlash() {
        let api = self.api
        act({ [weak self] in WatchLogic.moreTime(self?.snap?.me.flash?.extendMin) }) { try await WatchActions.extendFlash(api) }
    }

    public func stopFlash() {
        let api = self.api
        act({ "Flash stopped" }) { try await WatchActions.stopFlash(api) }
    }

    // MARK: Power (same rules as the widget; see WatchLogic.powerAction)

    public func power() {
        guard !busy, let snap else { return }
        let plan = WatchLogic.powerAction(snap.me)
        let api = self.api, preset = self.preset, person = access.person
        dropSteps()
        act({ WatchLogic.powerDoneText(plan) }) {
            try await WatchActions.power(api, plan, snap: snap, preset: preset, person: person)
        }
    }

    /// Steps that were not sent yet are not sent any more: after "Off" the server would take a late degree warmer as
    /// "I want my side back" and turn it on again.
    private func dropSteps() {
        if !sending {
            nudgeTask?.cancel()
            nudgeTask = nil
        }
        pending = inFlight
    }

    // MARK: Temperature: taps and crown turns are gathered for a moment, then sent once

    public func nudge(_ steps: Int) {
        guard let s = snap else { return }
        if steps == 0 || busy || problem == .notSignedIn { return }        // busy: the crown waits like the buttons
        let dir = steps > 0 ? 1 : -1
        if WatchLogic.canPreset(s.me) {                    // off: choose the starting temperature, send nothing
            if WatchLogic.canPresetStep(s.me, s, presetSteps: preset, dir: dir) { preset += dir }
            return
        }
        if !WatchLogic.canStep(s.me, s, pendingSteps: pending, dir: dir) { return }
        pending += dir
        if !sending {
            nudgeTask?.cancel()
            nudgeTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.pause(600)
                if Task.isCancelled { return }
                await self.flushNudge()
            }
        }
    }

    private func flushNudge() async {
        sending = true
        let steps = pending
        inFlight = steps
        let api = self.api, who = access
        await inTurn { [weak self] in
            // worked out from the side as it is when its turn comes; steps for a side that has gone off meanwhile, or
            // that is somebody else's now, are not sent
            guard let self, self.readAccess() == who, let s = self.snap, WatchLogic.isOn(s.me),
                  let plan = WatchLogic.adjustPlan(s.me, s, steps: steps) else { return }
            do {
                try await WatchActions.adjust(api, plan)
                self.say("Set", true)
            } catch {
                self.say(WatchLogic.failed(error), false)
            }
            await self.fetch()
            self.onChanged?()
        }.value
        pending -= steps
        inFlight = 0
        sending = false
        if pending != 0 {
            nudgeTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.pause(300)
                if Task.isCancelled { return }
                await self.flushNudge()
            }
        }
    }

    // MARK: The pages' words

    /// The first page while there is no bed to show: a title, a sentence, and whether "Try again" is offered.
    public var standIn: (title: String, body: String, retry: Bool) {
        switch problem {
        case .notSignedIn:
            return ("Sign in on your phone", "Open Ember & Tide on your phone. It hands your bed to this watch by itself.", false)
        case .signedOut:
            return ("Sign in on your phone", "This watch was signed out. Open Ember & Tide on your phone to sign it in again.", false)
        case .noSide:
            return ("No side found", "This account has no side of the bed.", false)
        case .unreachable:
            return ("Can't reach your bed right now", "Check that your phone or Wi-Fi can reach your server.", true)
        case nil:
            return (WatchFace.appName, "Loading…", false)
        }
    }

    /// The main page's one line for whatever matters most: a result, a problem, what to do now (`crown`: the number was
    /// tapped and the crown changes it), or the times (as two short lines).
    public func infoLine(since: Int64, crown: Bool = false) -> Line? {
        guard let snap else { return nil }
        if let toast { return Line(text: toast.text, tone: toast.ok ? .accent : .problem) }
        if problem == .unreachable { return Line(text: "Can't reach your bed right now · \(WatchLogic.ageText(since).lowercased())", tone: .problem) }
        if problem != nil { return Line(text: WatchLogic.ageText(since), tone: .problem) }
        if crown { return Line(text: "Turn the crown", tone: .quiet) }
        if WatchLogic.isStale(since) { return Line(text: WatchLogic.ageText(since), tone: .quiet) }
        return WatchLogic.timesLine(snap.me, snap).map { Line(text: $0.replacingOccurrences(of: " · ", with: "\n"), tone: .quiet) }
    }

    /// The in-bed layout's one quiet line at the top: only when something is wrong or old.
    public func bedLine(since: Int64) -> Line? {
        if let toast, !toast.ok { return Line(text: toast.text, tone: .problem) }
        if problem == .unreachable { return Line(text: "Can't reach your bed", tone: .problem) }
        if problem != nil { return Line(text: "Sign in on your phone", tone: .problem) }
        if WatchLogic.isStale(since) { return Line(text: WatchLogic.ageText(since), tone: .quiet) }
        return nil
    }

    /// The settings page: who is signed in.
    public var signedInLine: String {
        if let snap { return "Signed in as \(snap.me.name)" }
        return problem == .unreachable ? "Signed in" : "Not signed in"
    }

    /// The server's name under it, while the watch has what it needs to ask.
    public var hostLine: String? {
        let host = access.host
        return !host.isEmpty && access.ready ? host : nil
    }

    /// The settings page says how to sign in while there is no bed to show and the server is not just out of reach.
    public var signInHint: String? {
        snap == nil && problem != .unreachable ? "Sign in on your phone. Open Ember & Tide there and this watch follows." : nil
    }
}
