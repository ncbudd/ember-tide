import BackgroundTasks
import Foundation
import Observation
import SwiftUI
import UIKit
import EmberKit

/// Shares this phone's health data with the person's side of the bed: what they chose, what has been sent, and when to
/// look for more. It looks when the app comes to the front, when Apple Health has news (also in the background), a few
/// times a day when iOS allows it, and when somebody taps "Sync now". The other direction, the person's nights written
/// into Apple Health, is `writing`: it follows every look.
@MainActor @Observable
final class HealthSync {
    /// Something the person asked for that is still going on.
    enum Doing: Equatable { case connecting, syncing, importing, changing(HealthKind), stopping }

    private(set) var choices = HealthChoices()
    private(set) var progress = HealthProgress()
    private(set) var doing: Doing?
    /// What came of the last thing the person did, when the page doesn't show it by itself.
    private(set) var message: String?
    /// iOS wakes the app when there is something new.
    private(set) var background = false
    /// What the server has for the last nights.
    private(set) var nights: [WearableNight] = []
    let available: Bool
    /// The person's nights written into Apple Health, when they turned that on.
    let writing: HealthWriting

    @ObservationIgnored private let phone: any HealthPhone
    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private var opened = false                               // what was kept has been read
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var next: Task<Void, Never>?
    @ObservationIgnored private var tried = 0.0
    @ObservationIgnored private var spare = UIBackgroundTaskIdentifier.invalid

    nonisolated static let refresh = "app.embertide.health-sync"
    /// Coming back to the app looks for more when the last time is this long ago, as the Android app does.
    private static let stale: Double = 2 * 3600

    init(model: AppModel) {
        self.model = model
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--et-reset") { HealthFile.erase() }
        if let made = FakeHealth.asked() { phone = made } else { phone = AppleHealth() }
        #else
        phone = AppleHealth()
        #endif
        available = phone.available
        writing = HealthWriting(model: model)
        // now and not later: when Apple Health wakes the app in the background, this is all of it that runs
        open()
    }

    // MARK: What the page and the Settings tab show

    var row: String {
        if available, !choices.connected, writing.active { return HealthWriteWords.row }
        return HealthWords.row(available: available, connected: choices.connected, synced: progress.synced, now: HealthClock.now)
    }
    var needsALook: Bool {
        (choices.connected && (!choices.notAsked.isEmpty || progress.trouble != nil || progress.report?.warnings.isEmpty == false)) || writing.needsALook
    }

    // MARK: Whose data it is

    /// The person this phone belongs to now, on the server it is connected to now.
    private var here: HealthOwner? {
        guard !model.session.server.isEmpty, let person = model.meId else { return nil }
        return HealthOwner(address: model.session.server, server: model.session.serverId, person: person)
    }

    /// Whom to send for. In the background nobody may have asked the server yet who is signed in, so the person who
    /// connected Apple Health stands, unless this phone is known to be someone else's by now.
    private var owner: HealthOwner? {
        guard choices.connected, let owner = choices.owner, !model.session.server.isEmpty else { return nil }
        if model.auth?.enabled == true && model.auth?.me == nil { return nil }                                       // signed out
        if let person = model.meId, person != owner.person { return nil }
        let now = HealthOwner(address: model.session.server, server: model.session.serverId, person: owner.person)
        return owner.isSame(as: now) ? owner : nil
    }

    // MARK: Coming and going

    /// The app is in front, and knows whose phone this is.
    func settled() async {
        open()
        writing.arrive()
        await settledReading()
        await writing.catchUp()
    }

    private func settledReading() async {
        guard choices.connected, let here else { return }
        if let owner = choices.owner, owner.isSame(as: here) {
            if owner != here {                                                    // the same server at a new address
                choices.owner = here
                keep()
            }
            if HealthClock.now - (progress.synced ?? 0) > Self.stale { await quietly() }
        } else {
            await leave()
            message = "Apple Health was shared for someone else, or with another server. Connect it again to share it here."
        }
    }

    /// The app goes to the background: ask iOS for a moment later on, in case Apple Health's own wake-ups fail.
    func plan() {
        guard choices.connected || writing.active else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refresh)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// That moment.
    func refreshed() async {
        open()
        plan()
        await quietly()
    }

    /// Apple Health has something new. A night's sleep is worth a look at once; heart rate comes all day long.
    private func news(_ kind: HealthKind) async {
        open()
        guard kind == .sleep || kind == .skinTemp || HealthClock.now - tried > 15 * 60 else { return }
        await quietly()
    }

    /// Hear about new samples while the app runs, and be woken for them when it doesn't.
    private func listen() {
        let on = choices.connected ? choices.shared.filter(choices.asked.contains) : []
        // these come with a night or a workout; the others arrive along with them
        let first = on.filter { [.sleep, .skinTemp, .hr, .restingHr, .exercise].contains($0) }
        let kinds = first.isEmpty ? on : first
        guard available else { return }
        phone.watch(kinds) { [weak self] kind, done in
            Task { @MainActor in
                await self?.news(kind)
                done.call()
            }
        }
        guard choices.connected || background else { return }
        Task { background = await phone.wake(for: kinds) }
    }

    // MARK: Syncing

    /// Without the person waiting for it. Several at once are one.
    private func quietly() async {
        if let next { return await next.value }
        let task = Task {
            if let running { await running.value }
            next = nil
            await sync(asked: false)
        }
        next = task
        await task.value
    }

    /// Read, then write: a night the watch has just handed over may be one the person wants written back with the
    /// bed's own readings.
    private func sync(again: Bool = false, asked: Bool) async {
        await read(again: again, asked: asked)
        await writing.catchUp(afterRead: true)
    }

    /// One at a time.
    private func read(again: Bool = false, asked: Bool) async {
        while let running { await running.value }
        let kinds = choices.shared.filter(choices.asked.contains)
        guard let owner, !kinds.isEmpty else { return }
        let engine = HealthEngine(reader: phone, send: HealthEngine.sender(model.api))
        let start = progress, now = HealthClock.now
        tried = now
        let task = Task {
            _ = await engine.sync(kinds, for: owner.person, from: start, now: now, again: again, asked: asked) { [weak self] sofar in
                await self?.keep(sofar)
            }
            running = nil
        }
        running = task
        // iOS lets a sync that has begun go on for a moment after the app is left
        if spare == .invalid {
            spare = UIApplication.shared.beginBackgroundTask(withName: "Apple Health") { [weak self] in
                self?.running?.cancel()
                self?.giveBack()
            }
        }
        await task.value
        if running == nil { giveBack() }
    }

    private func halt() async {
        while let running {
            running.cancel()
            await running.value
        }
    }

    private func giveBack() {
        guard spare != .invalid else { return }
        UIApplication.shared.endBackgroundTask(spare)
        spare = .invalid
    }

    // MARK: What the person does

    private func perform(_ what: Doing, _ work: () async throws -> Void) async {
        guard doing == nil else { return }
        doing = what
        message = nil
        do { try await work() } catch HealthReadProblem.failed(let why) { message = why } catch { message = error.localizedDescription }
        await look()
        doing = nil
    }

    /// Connect, and also "Allow" for kinds that were switched on since.
    func connect() async {
        await perform(.connecting) {
            guard let here else { throw Say("Say first whose phone this is.") }
            let kinds = choices.shared
            writing.tell()
            try await phone.ask(for: kinds)
            choices.asked.formUnion(kinds)
            choices.owner = here
            choices.connected = true
            keep()
            listen()
            await sync(asked: true)
        }
    }

    func syncNow() async { await perform(.syncing) { await sync(asked: true) } }
    func importAgain() async { await perform(.importing) { await sync(again: true, asked: true) } }

    /// Switching a kind on asks for it, if that never happened, and reads it straight away.
    func share(_ kind: HealthKind, _ on: Bool) async {
        await perform(.changing(kind)) {
            if on { choices.on.insert(kind) } else { choices.on.remove(kind) }
            keep()
            guard choices.connected else { return }
            if on {
                if !choices.asked.contains(kind) {
                    writing.tell()
                    try await phone.ask(for: [kind])
                    choices.asked.insert(kind)
                    keep()
                }
                listen()
                await sync(asked: true)
            } else {
                listen()
                if running != nil {                                               // it may be on its way right now
                    await halt()
                    await sync(asked: false)
                }
                message = "\(kind.label): Ember & Tide has stopped reading it. To take the permission back as well, open the Health app, tap your picture, then Apps."
            }
        }
    }

    func disconnect() async {
        await perform(.stopping) {
            await leave()
            message = "Ember & Tide has stopped reading Apple Health. To take the permission back as well, open the Health app, tap your picture, then Apps."
        }
    }

    private func leave() async {
        choices.connected = false
        choices.owner = nil
        choices.asked = []
        await halt()
        progress = HealthProgress()
        nights = []
        keep()
        listen()
        background = false
    }

    /// Ask the server what it has for the last nights.
    func look() async {
        guard choices.connected, let here else { nights = []; return }
        if let found = try? await model.api.get("/api/people/\(here.person)/wearable/nights?days=7", as: [WearableNight].self) { nights = found }
    }

    // MARK: Remembering

    /// Read what was kept, and start listening: when the app starts, or later when the phone had not been unlocked yet
    /// since it was switched on.
    private func open() {
        guard !opened, let kept = try? HealthFile.read() else { return }
        opened = true
        choices = kept.choices
        progress = kept.progress
        tell()
        listen()
    }

    /// Say which kinds are read, for Apple's next sheet (`HealthAsk`).
    private func tell() {
        #if DEBUG && targetEnvironment(simulator)
        let real = phone is AppleHealth || phone is WrittenHealth
        #else
        let real = phone is AppleHealth
        #endif
        HealthAsk.reading = real && choices.connected ? Set(choices.shared.filter(choices.asked.contains)) : []
    }

    private func keep(_ now: HealthProgress) {
        guard choices.connected else { return }                                   // it was disconnected meanwhile
        progress = now
        keep()
    }

    private func keep() {
        guard opened else { return }
        tell()
        HealthFile.write(HealthFile.Contents(choices: choices, progress: progress))
    }
}

/// Tells the Health part when the app is in front and whose phone it is, and when it is left. A view of its own, behind
/// the app and with nothing in it: what it looks at changes with every snapshot, and the screens should not be drawn
/// again for that (a tap made at that moment can be lost).
struct HealthFollows: View {
    @Environment(AppModel.self) private var model
    @Environment(HealthSync.self) private var health
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .onChange(of: model.stage == .main ? model.meId : nil, initial: true) { _, me in
                if me != nil { Task { await health.settled() } }
            }
            .onChange(of: phase) { _, now in
                if now == .active, model.stage == .main { Task { await health.settled() } }
                if now == .background { health.plan() }
            }
    }
}
