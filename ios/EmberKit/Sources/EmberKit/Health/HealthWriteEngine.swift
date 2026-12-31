import Foundation

/// Why Apple Health did not do what the writer asked.
public enum HealthWriteProblem: Error, Equatable, Sendable {
    /// The person does not let the app write this kind (any more).
    case notAllowed
    /// Apple Health is sealed while the phone is locked.
    case locked
    /// Apple Health does not accept these samples as they are.
    case refused(String)
    case failed(String)
}

/// The phone's Apple Health as the writer needs it. It only ever touches what the writer itself saved there: never
/// what a watch, another app or the person put in.
public protocol HealthWriteStore: Sendable {
    /// May the app write this kind right now?
    func allowed(_ kind: HealthKind) async -> Bool
    /// Take out what the writer saved of this kind that begins at `from` or later and before `to` (seconds since
    /// 1970). Nil: without that end.
    func clear(_ kind: HealthKind, from: Int64?, to: Int64?) async throws
    /// Take out what the writer saved of this kind for one night ("2026-12-29"), wherever it lies.
    func clear(_ kind: HealthKind, night: String) async throws
    /// Save these samples of one night. `zone`: the time zone the person lived the night in. `device`: the source's
    /// short name.
    func save(_ kind: HealthKind, _ samples: [HealthWrite.Sample], night: String, version: Int64, zone: String?, device: String) async throws
}

/// Where the choices and the list of what was written are kept. A run works for one person on one server; once the
/// phone is somebody else's, or nobody's, the book is closed to it.
public protocol HealthWriteBook: Sendable {
    /// What is kept now. Nil: it is not this run's any more.
    func ledger() async -> HealthWriteLedger?
    /// Change it and put it on disk before anything else happens. False: it is not this run's any more, and nothing
    /// was changed.
    func change(_ edit: @Sendable (inout HealthWriteLedger) -> Void) async -> Bool
}

/// Writes the person's nights into Apple Health: asks the server for them, makes the calls in the one order that
/// leaves nothing twice, and keeps the list. A night goes in like this: marked as started, what the writer saved of
/// that kind inside the night's span deleted and whatever it saved for that night before, the new samples saved,
/// marked as written. A run that stops anywhere in between leaves the night "started", and the next run does it again.
public struct HealthWriteEngine: Sendable {
    /// One answer of the server for a path under the person (`/health-export?days=7`). Throws `APIError`.
    public typealias Ask = @Sendable (_ path: String) async throws -> Data

    /// This many nights failed in one run: leave the rest to the next run.
    static let failedNights = 2

    let store: any HealthWriteStore
    let book: any HealthWriteBook
    let person: String
    let ask: Ask

    public init(store: any HealthWriteStore, book: any HealthWriteBook, person: String, ask: @escaping Ask) {
        self.store = store
        self.book = book
        self.person = person
        self.ask = ask
    }

    /// The phone became somebody else's, or the run was cut off.
    struct Stopped: Error {}
    /// Something on the way went wrong; `trouble` is what the page explains.
    struct Halt: Error { let trouble: HealthWrite.Trouble }

    /// One run: the last week of finished nights (the last 30 after a choice changed, or with `again`), each written
    /// or taken back as `HealthWrite.plan` says. Returns the report, which is also kept for the page; nil when there
    /// was nothing to do at all (nothing chosen, nothing allowed) or the run was cut off.
    public func run(again: Bool = false, now: Double) async -> HealthWrite.Report? {
        guard let start = await book.ledger(), !start.choices.isEmpty else { return nil }
        guard HealthWrite.mayChoose(others: start.others, start.choices) else { return nil }     // never next to someone else's samples
        var use: [HealthKind: String] = [:]
        for kind in HealthWrite.kinds {
            if let source = start.choices[kind], await store.allowed(kind) { use[kind] = source }
        }
        guard !use.isEmpty else { return nil }
        var pass = Pass(engine: self, chosen: start.choices, use: use, again: again, full: again || start.full, now: now, written: start.written)
        do {
            try await pass.work()
        } catch is Stopped {
            return nil
        } catch let halt as Halt {
            pass.error = halt.trouble
        } catch HealthWriteProblem.notAllowed {
            pass.error = .permission
        } catch HealthWriteProblem.locked {
            pass.error = .locked
        } catch {
            if Task.isCancelled { return nil }
            pass.error = .health
        }
        return await pass.end()
    }

    /// What "Remove" came to.
    public struct Removal: Equatable, Sendable {
        /// The kinds the app may not write, which it therefore could not delete or even look for.
        public let leftover: HealthWrite.Leftover
        /// Apple Health did not let it finish: something of these kinds may still be there.
        public let failed: [HealthKind]
        /// Kinds written for someone else that are still there afterwards.
        public let others: [HealthKind]
        public init(leftover: HealthWrite.Leftover, failed: [HealthKind], others: [HealthKind] = []) {
            self.leftover = leftover
            self.failed = failed
            self.others = others
        }
    }

    /// "Remove what Ember & Tide wrote": turns writing off, then deletes what the writer saved of sleep, heart rate
    /// and breathing rate, for all time and whoever it was written for. Only of a kind the app may still write:
    /// Apple Health lets an app delete nothing else. Every other kind is named in the answer.
    public func removeAll() async -> Removal {
        let before = await book.ledger() ?? HealthWriteLedger()
        // first: whatever happens next, nothing is written again
        _ = await book.change { ledger in
            ledger.choose([:])
            ledger.report = nil
        }
        let listed = Set(before.written.keys.compactMap { HealthWrite.kind(of: $0) })
        var allowed: Set<HealthKind> = []
        for kind in HealthWrite.kinds {
            if await store.allowed(kind) { allowed.insert(kind) }
        }
        var failed: [HealthKind] = []
        for kind in HealthWrite.kinds where allowed.contains(kind) {
            do {
                try await store.clear(kind, from: nil, to: nil)
            } catch {
                failed.append(kind)
                continue
            }
            _ = await book.change { ledger in
                ledger.wrote.remove(kind)
                ledger.others = HealthWrite.othersLeft(ledger.others, removed: [kind])
                ledger.written = ledger.written.filter { HealthWrite.kind(of: $0.key) != kind }
            }
        }
        let still = await book.ledger()?.others ?? before.others
        return Removal(leftover: HealthWrite.leftover(allowed: allowed, listed: listed, everWritten: before.wrote), failed: failed,
                       others: HealthWrite.kinds.filter(still.contains))
    }
}

/// One run while it goes on.
private struct Pass {
    let engine: HealthWriteEngine
    /// What the person chose when the run began, and the part of it Apple Health allows.
    let chosen: [HealthKind: String]
    let use: [HealthKind: String]
    let again: Bool
    let full: Bool
    let now: Double
    var written: [String: HealthWrite.Written]
    /// night|kind written; a night counts once however often the run came back to it.
    var done: Set<String> = []
    /// Nights that did not go through: not tried again in this run.
    var failed: Set<String> = []
    /// Nights of which something was taken back: a night counts once, whatever kinds of it went.
    var removed: Set<String> = []
    var error: HealthWrite.Trouble?
    var gone: Set<HealthKind> = []
    var outlook: HealthWrite.Outlook?
    var today: String

    init(engine: HealthWriteEngine, chosen: [HealthKind: String], use: [HealthKind: String], again: Bool, full: Bool, now: Double,
         written: [String: HealthWrite.Written]) {
        self.engine = engine
        self.chosen = chosen
        self.use = use
        self.again = again
        self.full = full
        self.now = now
        self.written = written
        today = HealthWrite.day(at: now)
    }

    /// The list changes only for the person the run started for, and is on disk before the next step. `full`: a night
    /// was set back to "started" that may be older than a week, so the next run looks at 30. `wrote`: a kind about to
    /// be written.
    private func keep(full: Bool = false, wrote: HealthKind? = nil) async throws {
        let list = HealthWrite.prune(written, today: today)
        let kept = await engine.book.change { ledger in
            ledger.written = list
            if full { ledger.full = true }
            if let wrote { ledger.wrote.insert(wrote) }
        }
        if !kept { throw HealthWriteEngine.Stopped() }
    }

    /// Before every call to Apple Health: is the phone still this person's?
    private func still() async throws {
        if Task.isCancelled { throw HealthWriteEngine.Stopped() }
        if await engine.book.ledger() == nil { throw HealthWriteEngine.Stopped() }
    }

    /// One answer of the server. `list`: the list of nights. Nil: that night is no night any more, pass it over.
    private func answer(_ path: String, list: Bool) async throws -> Data? {
        var body: Data?
        do {
            body = try await engine.ask(path)
        } catch let e as APIError {
            if Task.isCancelled { throw HealthWriteEngine.Stopped() }
            switch HealthWrite.refusal(status: e.status, message: e.message, list: list) {
            case .noNight: body = nil
            case .trouble(let trouble): throw HealthWriteEngine.Halt(trouble: trouble)
            }
        } catch {
            if Task.isCancelled { throw HealthWriteEngine.Stopped() }
            throw HealthWriteEngine.Halt(trouble: .server)
        }
        try await still()                              // the answer counts only if it was asked as this person
        return body
    }

    mutating func work() async throws {
        guard let body = try await answer("/health-export?days=\(HealthWrite.lookBack(full: full))", list: true),
              let listing = try? HealthWrite.parseListing(body) else { throw HealthWriteEngine.Halt(trouble: .server) }
        gone = HealthWrite.gone(listing, use)
        outlook = HealthWrite.outlook(listing, use)
        if let newest = listing.nights.map(\.date).max() { today = newest }
        for round in 0..<2 {                           // a second look: nights the first one unsettled
            let steps = HealthWrite.plan(listing, choices: use, written: written, again: again && round == 0, skip: failed)
            if steps.isEmpty { break }
            if again && round == 0 {                   // what this run does not get to is left to the next one
                let marked = HealthWrite.askedAgain(written, steps)
                if marked != written {
                    written = marked
                    try await keep(full: true)
                }
            }
            var dates: [String] = []                   // newest first, each once
            for step in steps where !dates.contains(step.date) { dates.append(step.date) }
            for date in dates {
                try await night(date, steps.filter { $0.date == date })
            }
        }
        if !failed.isEmpty { error = .health }
    }

    private mutating func night(_ date: String, _ steps: [HealthWrite.Step]) async throws {
        var writes: [(kind: HealthKind, source: String)] = []
        for step in steps {
            switch step {
            case .remove(_, let kind): try await takeBack(date, kind)
            case .write(_, let kind, let source, _): writes.append((kind: kind, source: source))
            }
        }
        guard !writes.isEmpty else { return }
        guard let body = try await answer("/health-export/night?date=\(date)", list: false) else { return }
        guard let night = try? HealthWrite.parseNight(body) else {
            failed.insert(date)
            return
        }
        guard night.over, night.date == date else { return }
        for write in writes {
            // changed since the list was read: the next run
            guard let entry = night.entries[write.kind]?[write.source] else { continue }
            let went = try await put(night, entry)
            if !went { return }
        }
    }

    /// The chosen source has nothing for this night any more: what was written of it comes out.
    private mutating func takeBack(_ date: String, _ kind: HealthKind) async throws {
        let k = HealthWrite.key(date, kind)
        guard let was = written[k] else { return }
        if !was.refused {                              // (of a refused night nothing is in Apple Health)
            try await still()
            try await engine.store.clear(kind, night: date)      // exactly that night's samples: no other night's are touched
            removed.insert(date)
        }
        written[k] = nil
        try await keep()
    }

    /// One kind of one night. False: Apple Health did not take it; the night waits for the next run.
    private mutating func put(_ night: HealthWrite.Night, _ entry: HealthWrite.Entry) async throws -> Bool {
        let kind = entry.kind, k = HealthWrite.key(night.date, kind)
        let samples = HealthWrite.samples(person: engine.person, night: night, entry: entry)
        guard let range = HealthWrite.range(samples) else { return true }
        let version = HealthWrite.nextVersion(before: written[k]?.version, now: Int64(now))
        let zone = HealthWrite.zone(night.tz, fallbackS: night.offsetS)
        let marked = HealthWrite.unsettled(written, kind: kind, spanStart: night.spanStart, spanEnd: night.spanEnd, except: k)
        let disturbed = HealthWrite.unsettledAny(written, marked)
        written = HealthWrite.started(marked, k, source: entry.source, range: range, version: version, records: samples.count)
        try await keep(full: disturbed, wrote: kind)   // "started" is on disk before anything is deleted
        var accepted = true
        do {
            try await still()
            // what the writer saved of this kind in the night's span, whichever night, source or version it was for
            // (that can take samples of a neighbouring night: those nights were set back to "started" above) ...
            try await engine.store.clear(kind, from: night.spanStart, to: night.spanEnd)
            // ... and what it saved for this night before, should that lie outside the span the night has now
            try await engine.store.clear(kind, night: night.date)
            do {
                for chunk in HealthWrite.chunks(samples) {
                    try await still()
                    try await engine.store.save(kind, chunk, night: night.date, version: version, zone: zone, device: entry.device)
                }
            } catch HealthWriteProblem.refused(_) {
                accepted = false
                try await still()
                try await engine.store.clear(kind, night: night.date)                // whatever part of it went in comes out again
            }
        } catch is HealthWriteEngine.Stopped {
            throw HealthWriteEngine.Stopped()
        } catch HealthWriteProblem.notAllowed {
            throw HealthWriteProblem.notAllowed
        } catch HealthWriteProblem.locked {
            throw HealthWriteProblem.locked
        } catch {
            if Task.isCancelled { throw HealthWriteEngine.Stopped() }
            // It stays "started" and is done again by the next run, not by this one. One night that does not go
            // through does not hold up the others; several is Apple Health saying "not now".
            failed.insert(night.date)
            if failed.count >= HealthWriteEngine.failedNights { throw HealthWriteEngine.Halt(trouble: .health) }
            return false
        }
        if accepted {
            written = HealthWrite.finished(written, k, rev: entry.rev)
            done.insert(k)
        } else {
            written = HealthWrite.refused(written, k, source: entry.source, rev: entry.rev, version: version)
        }
        try await keep()
        return true
    }

    /// The report, kept for the page. "Look at 30 nights" ends only when this run did, without trouble, for the
    /// choices as they still are and with every chosen kind allowed; a choice changed meanwhile, or a night left
    /// "started", keeps it.
    func end() async -> HealthWrite.Report? {
        var report = HealthWrite.Report(ts: now)
        report.nights = HealthWrite.counted(done)
        report.removed = removed.count
        report.failed = failed.count
        report.gone = HealthWrite.kinds.filter(gone.contains)
        report.full = full
        report.error = error
        report.have = outlook?.have
        report.late = HealthWrite.kinds.filter { outlook?.late.contains($0) == true }
        let began = chosen, allAllowed = use.count == chosen.count, ranFull = full, trouble = error, day = today, final = report
        // a run with nothing to do, right after one that wrote, leaves that one's report as the last word
        let idle = done.isEmpty && removed.isEmpty && failed.isEmpty && error == nil
        let last = await engine.book.ledger()?.report
        let stands = last.map {
            HealthWrite.reportStands(lastTs: $0.ts, did: !$0.nights.isEmpty || $0.removed > 0, trouble: $0.error != nil, now: now, idle: idle)
        } ?? false
        let kept = await engine.book.change { ledger in
            let same = ledger.choices == began && allAllowed
            ledger.full = HealthWrite.fullNext(flag: ledger.full, ranFull: ranFull, error: trouble, sameChoices: same, written: ledger.written, today: day)
            if !stands { ledger.report = final }
        }
        guard kept else { return nil }
        return stands ? last : final
    }
}
