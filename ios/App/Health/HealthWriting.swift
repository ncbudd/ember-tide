import Foundation
import Observation
import UIKit
import EmberKit

/// Writes the person's nights into Apple Health when they turned that on (Settings → Watch or ring → Write to Apple
/// Health): sleep with its stages, heart rate and breathing rate, each from the source they picked. Off until then.
///
/// What to write is EmberKit's decision (HealthWrite, HealthWriteEngine); this keeps the choices and the list of what
/// was written on the phone, asks Apple Health for permission when a switch is turned on, and starts the runs: after
/// Apple Health was read, when the app comes to the front and the last run is a while ago, on the background refresh,
/// and for "Write again". It works for one person on one server, and only with their own nights.
@MainActor @Observable
final class HealthWriting {
    /// Something the person asked for that is still going on.
    enum Doing: Equatable { case changing(HealthKind), allowing, writing, removing }

    private(set) var ledger = HealthWriteLedger()
    /// What Apple Health says about writing each kind.
    private(set) var leave: [HealthKind: HealthWriteWords.Leave] = [:]
    /// What the server offers to write for this person, once it has answered.
    private(set) var offers: HealthWriteWords.Offers?
    /// The server is from before it could say what can be written.
    private(set) var old = false
    /// The server did not answer the last time it was asked.
    private(set) var unreached = false
    private(set) var doing: Doing?
    /// A run nobody is waiting for is going on.
    private(set) var quiet = false
    /// What came of the last thing the person did.
    private(set) var note: String?
    let available: Bool

    @ObservationIgnored private let phone: any HealthWritePhone
    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private var opened = false                               // what was kept has been read
    @ObservationIgnored private var running: Task<HealthWrite.Report?, Never>?
    @ObservationIgnored private var spare = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var offeredFor: String?

    init(model: AppModel) {
        self.model = model
        #if DEBUG
        if let made = FakeHealthWriter.asked() { phone = made } else { phone = AppleHealthWriter() }
        #else
        phone = AppleHealthWriter()
        #endif
        available = phone.available
        open()
    }

    // MARK: What the page and the Settings tab show

    var status: HealthWriteWords.Status { HealthWriteWords.Status(ledger, leave: leave) }
    /// Something is switched on.
    var active: Bool { !ledger.choices.isEmpty }
    var needsALook: Bool {
        guard available, case .mine = standing else { return false }
        return HealthWriteWords.needsALook(status, offers)
    }

    // MARK: Whose nights

    /// May the nights this phone shows go into its Apple Health?
    var standing: HealthWriteWords.Standing {
        let auth = model.auth
        return HealthWriteWords.standing(signInOn: auth?.enabled, role: auth?.me.map { $0.role ?? "member" }, account: auth?.me?.person,
                                         me: model.meId, demo: auth?.demo == true)
    }

    /// The person whose nights are written, on the server the phone is connected to now.
    private var here: HealthOwner? {
        guard case .mine(let person) = standing, !model.session.server.isEmpty else { return nil }
        return HealthOwner(address: model.session.server, server: model.session.serverId, person: person)
    }

    /// Whom a run may work for right now. In the background nobody may have asked the server yet who is signed in, so
    /// the person the choices were made for stands, unless this phone is known to be someone else's by now.
    private var runner: HealthOwner? {
        guard opened, let owner = ledger.owner, !model.session.server.isEmpty else { return nil }
        if model.auth != nil {
            guard let here, HealthWrite.handover(from: owner, to: here).keep else { return nil }
            return owner
        }
        if let person = model.meId, person != owner.person { return nil }
        let now = HealthOwner(address: model.session.server, server: model.session.serverId, person: owner.person)
        return HealthWrite.handover(from: owner, to: now).keep ? owner : nil
    }

    // MARK: Coming and going

    /// The app is in front and knows whose phone this is: are the choices and the list still this person's? For
    /// anyone else, or on another server, they are emptied before anything can be written, and what the phone wrote
    /// so far is remembered as someone else's: nothing is written next to it until it is removed.
    func arrive() {
        open()
        check()
        guard opened, let here, ledger.owner != nil else { return }
        let hand = HealthWrite.handover(from: ledger.owner, to: here)
        if !hand.keep {
            let had = !ledger.choices.isEmpty
            // (with someone else's samples still in Apple Health the page says that instead, and what to do)
            if set({ $0 = $0.emptied() }), had, ledger.others.isEmpty { note = HealthWriteWords.handedOver }
        } else if hand.owner != ledger.owner {                                   // the same server at a new address, or its id learned
            set { $0.owner = hand.owner }
        }
    }

    /// Write quietly when it is time: `afterRead`, Apple Health was just read (a new night may have arrived with it).
    func catchUp(afterRead: Bool = false) async {
        open()
        await phone.learn()
        check()
        guard doing == nil, !quiet, runner != nil else { return }
        let now = HealthClock.now, st = status
        guard st.ready else { return }
        guard HealthWriteWords.due(st, now: now) || (afterRead && now - (ledger.report?.ts ?? 0) > 300) else { return }
        quiet = true
        _ = await run()
        quiet = false
    }

    // MARK: Runs

    /// One at a time. Nil: there was nothing to do, or it was cut off.
    private func run(again: Bool = false) async -> HealthWrite.Report? {
        while let running { _ = await running.value }
        // nothing is begun while Apple Health is sealed (the phone is locked): it could neither be looked at nor deleted from
        guard available, let owner = runner, UIApplication.shared.isProtectedDataAvailable else { return nil }
        let api = model.api, person = owner.person
        let engine = HealthWriteEngine(store: phone, book: HealthWriteDesk(writing: self, owner: owner), person: person) { path in
            try await api.data("GET", "/api/people/\(person)\(path)", limit: 30)
        }
        let now = HealthClock.now
        let task = Task { () -> HealthWrite.Report? in
            let report = await engine.run(again: again, now: now)
            running = nil
            return report
        }
        running = task
        // iOS lets a run that has begun go on for a moment after the app is left
        if spare == .invalid {
            spare = UIApplication.shared.beginBackgroundTask(withName: "Write to Apple Health") { [weak self] in
                self?.running?.cancel()
                self?.giveBack()
            }
        }
        let report = await task.value
        if running == nil { giveBack() }
        check()
        return report
    }

    /// Stop a run that is on its way: what it had begun stays "started" and is done again by the next one.
    private func halt() async {
        while let running {
            running.cancel()
            _ = await running.value
        }
    }

    private func giveBack() {
        guard spare != .invalid else { return }
        UIApplication.shared.endBackgroundTask(spare)
        spare = .invalid
    }

    // MARK: What the person does

    private func perform(_ what: Doing, _ work: () async -> Void) async {
        guard doing == nil else { return }
        doing = what
        note = nil
        await work()
        check()
        doing = nil
    }

    /// A switch was moved. On takes the best source the server offers, asks Apple Health when it was never asked, and
    /// writes at once what is allowed.
    func turn(_ kind: HealthKind, _ on: Bool) async {
        await perform(.changing(kind)) {
            let next = HealthWriteWords.switched(ledger.choices, offers, kind, on: on)
            guard await choose(next) else { return }
            if on {
                await ask([kind])
                // the line under the switch says what Apple Health answered; VoiceOver hears it too
                if let said = HealthWriteWords.afterSwitchOn(status, kind) { UIAccessibility.post(notification: .announcement, argument: said) }
            } else {
                note = HealthWriteWords.switchedOff
            }
            if status.ready { _ = await run() }
        }
    }

    /// Another source for a kind that is on.
    func pick(_ kind: HealthKind, _ source: String) async {
        await perform(.changing(kind)) {
            let next = HealthWriteWords.picked(ledger.choices, offers, kind, source: source)
            guard await choose(next) else { return }
            if status.ready { _ = await run() }
        }
    }

    /// "Allow": Apple's sheet for what is on and was never asked for.
    func allow() async {
        await perform(.allowing) {
            await ask(status.toAsk)
            if status.ready { _ = await run() }
        }
    }

    /// "Write again": the last 30 nights, whatever the list says (the person may have deleted them in the Health app).
    func again() async {
        await perform(.writing) {
            await halt()
            _ = await run(again: true)
        }
    }

    /// "Remove what Ember & Tide wrote": writing off, then everything the writer saved taken out again.
    func remove() async {
        await perform(.removing) {
            await halt()
            let engine = HealthWriteEngine(store: phone, book: HealthWriteDesk(writing: self, owner: nil), person: "") { _ in
                throw APIError("nothing is asked for a removal", write: false)
            }
            let removal = await engine.removeAll()
            check()
            note = HealthWriteWords.removedText(removal, listed: !status.written.isEmpty)
        }
    }

    /// Keep new choices, for the person this phone belongs to now. False: nothing changed.
    private func choose(_ next: [HealthKind: String]) async -> Bool {
        guard let here else { return false }
        await halt()                                                              // a run on its way goes by the old choices
        let mine = ledger.owner != nil && HealthWrite.handover(from: ledger.owner, to: here).keep
        guard next != ledger.choices || !mine else { return false }
        var mixing = false
        let kept = set { ledger in
            if !mine { ledger = ledger.emptied() }
            // never next to what this phone wrote for someone else: that has to be removed first
            guard HealthWrite.mayChoose(others: ledger.others, next) else {
                mixing = true
                return
            }
            ledger.owner = HealthWrite.handover(from: ledger.owner, to: here).owner
            ledger.choose(next)
        }
        if mixing { return false }
        if !kept { note = "That couldn't be kept on this phone just now. Try again in a moment." }
        return kept
    }

    /// Say which kinds are on, for Apple's next sheet (`HealthAsk`).
    func tell() {
        open()
        HealthAsk.writing = phone is AppleHealthWriter ? Set(ledger.choices.keys).intersection(HealthWrite.kinds) : []
    }

    private func ask(_ kinds: [HealthKind]) async {
        tell()
        await phone.learn()
        check()
        let need = kinds.filter { (leave[$0] ?? .notAsked) == .notAsked }
        guard !need.isEmpty else { return }
        do { try await phone.ask(for: need) } catch { note = "Apple Health couldn't be asked: \(error.localizedDescription)" }
        await phone.learn()
        check()
    }

    // MARK: Looking

    /// The page is shown: what Apple Health allows, and what the server offers to write.
    func look() async {
        open()
        await phone.learn()
        check()
        guard available, case .mine(let person) = standing else {
            offers = nil
            offeredFor = nil
            return
        }
        if offeredFor != person { offers = nil }
        offeredFor = person
        do {
            let answer = try await model.api.data("GET", "/api/people/\(person)/health-export?days=1")
            let found = try HealthWrite.parseListing(answer).kinds
            guard offeredFor == person else { return }
            offers = found
            old = false
            unreached = false
        } catch let e as APIError {
            guard offeredFor == person else { return }
            old = HealthWriteWords.serverTooOld(status: e.status, message: e.message)
            unreached = !old
        } catch {
            unreached = true
        }
    }

    /// What Apple Health allows right now (the person may have changed it in the Health app meanwhile).
    private func check() {
        guard available else { return }
        let now = Dictionary(uniqueKeysWithValues: HealthWrite.kinds.map { ($0, phone.leave($0)) })
        if now != leave { leave = now }
    }

    // MARK: Remembering

    /// Read what was kept: when the app starts, or later when the phone had not been unlocked yet since it was
    /// switched on.
    private func open() {
        guard !opened, let kept = try? HealthFile.written() else { return }
        opened = true
        ledger = kept
        check()
    }

    /// Change what is kept, on disk first. False: it could not be written, and nothing changed.
    @discardableResult
    private func set(_ edit: (inout HealthWriteLedger) -> Void) -> Bool {
        guard opened else { return false }
        var next = ledger
        edit(&next)
        if next == ledger { return true }
        guard HealthFile.keep(next) else { return false }
        ledger = next
        return true
    }

    /// For a run: what is kept, as long as the phone is still the person's the run began for (`owner`; nil: whoever's).
    fileprivate func kept(for owner: HealthOwner?) -> HealthWriteLedger? {
        guard opened else { return nil }
        if let owner {
            guard let now = runner, HealthWrite.handover(from: owner, to: now).keep else { return nil }
        }
        return ledger
    }

    fileprivate func change(for owner: HealthOwner?, _ edit: (inout HealthWriteLedger) -> Void) -> Bool {
        guard kept(for: owner) != nil else { return false }
        return set(edit)
    }
}

/// The book a run keeps: closed to it as soon as the phone is no longer the person's it began for.
private struct HealthWriteDesk: HealthWriteBook {
    let writing: HealthWriting
    let owner: HealthOwner?

    func ledger() async -> HealthWriteLedger? { await writing.kept(for: owner) }
    func change(_ edit: @Sendable (inout HealthWriteLedger) -> Void) async -> Bool { await writing.change(for: owner, edit) }
}
