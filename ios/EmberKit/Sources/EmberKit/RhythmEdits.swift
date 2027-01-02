import Foundation
import Observation

/// The Rhythm tab's edits on their way to the server. They live outside the screen, so leaving it and coming back can
/// neither lose an edit nor start from a copy that is missing one (the whole rhythm is saved each time, so the next
/// save would undo it). The same rules as the web app's `rhythmEdits.ts`:
///
/// - an edit shows at once and is saved after a short pause, so rapid taps are one save;
/// - each rhythm has one save on its way at a time, always with every edit so far;
/// - an answer from the server never replaces a newer edit, and is only trusted when no save was on its way meanwhile;
/// - nothing is saved on top of a copy that is being read again, or could not be: it waits for the answer, so it cannot
///   undo what was changed elsewhere (the web app shows nothing until the answer is there, this one shows its copy);
/// - an edit that could not be saved is kept and tried again; one the server refused is kept on screen to be put right;
/// - a save that got no answer may have arrived all the same: found on the server later, it does not count as changed
///   elsewhere, and the newest edit goes on top of it.
@MainActor @Observable
public final class RhythmEdits {
    /// What this needs from outside: the server, a timer, and what to do when a save has ended.
    public struct Link {
        public var read: @MainActor (_ person: String) async throws -> [Rhythm]
        /// Replaces the whole rhythm.
        public var save: @MainActor (_ person: String, _ rhythm: Rhythm) async throws -> Void
        /// The server's own no: the same rhythm would be refused again.
        public var refused: @MainActor (Error) -> Bool
        public var saved: @MainActor () -> Void
        public var failed: @MainActor (_ person: String, _ why: String) -> Void
        /// A timer, in seconds; returns how to cancel it.
        public var later: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> @MainActor () -> Void

        public init(read: @escaping @MainActor (String) async throws -> [Rhythm],
                    save: @escaping @MainActor (String, Rhythm) async throws -> Void,
                    refused: @escaping @MainActor (Error) -> Bool,
                    saved: @escaping @MainActor () -> Void,
                    failed: @escaping @MainActor (String, String) -> Void,
                    later: @escaping @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> @MainActor () -> Void = RhythmEdits.timer) {
            self.read = read
            self.save = save
            self.refused = refused
            self.saved = saved
            self.failed = failed
            self.later = later
        }
    }

    /// Why the newest edits of a rhythm are not on the server.
    public struct Problem: Hashable, Sendable {
        public let why: String
        /// The server said no: only another edit helps.
        public let refused: Bool
    }

    private struct Key: Hashable { let person: String; let rhythm: String }

    /// One rhythm of one person.
    private struct Entry {
        var stored: Rhythm                   // what the server has, as far as we know
        var latest: Rhythm                   // what the person sees
        var edits = 0                        // how many edits went into `latest`
        var kept = 0                         // ... and how many of those `stored` has
        var sent: [Rhythm] = []              // what was in saves that failed on the way: any of them may have arrived
        var refused = false
        var why: String?                     // what went wrong with the last save
        var open: Bool { edits != kept && !refused }
    }

    /// A save on its way.
    private struct Sending {
        let edits: Int
        let task: Task<Void, Never>
        var again = false                    // newer edits are due as soon as it has ended
    }

    private var order: [String: [String]] = [:]                             // each person's rhythms, as the server lists them
    private var entries: [Key: Entry] = [:]
    @ObservationIgnored private var sending: [Key: Sending] = [:]
    @ObservationIgnored private var pauses: [Key: @MainActor () -> Void] = [:]   // cancels the short pause after the last edit
    @ObservationIgnored private var turns: [String: Int] = [:]              // moves on with every save sent and every read taken
    @ObservationIgnored private var reading: [String: Int] = [:]            // reads on their way
    @ObservationIgnored private var stale: Set<String> = []                 // a read has begun and none has come back since
    @ObservationIgnored private var life = 0                                // moves on when everything is forgotten
    @ObservationIgnored private let link: Link
    @ObservationIgnored private let pause: TimeInterval

    public init(link: Link, pause: TimeInterval = 0.7) {
        self.link = link
        self.pause = pause
    }

    // MARK: What the screen shows

    /// This person's rhythms with every edit so far. Nil until they have been loaded once.
    public func rhythms(_ person: String) -> [Rhythm]? {
        order[person]?.compactMap { entries[Key(person: person, rhythm: $0)]?.latest }
    }

    public func rhythm(_ person: String, _ id: String) -> Rhythm? { entries[Key(person: person, rhythm: id)]?.latest }

    public func problem(_ person: String, _ rhythm: String) -> Problem? {
        guard let e = entries[Key(person: person, rhythm: rhythm)], let why = e.why else { return nil }
        return Problem(why: why, refused: e.refused)
    }

    /// Some edits still have to reach the server (not counting those it refused).
    public func unsaved(_ person: String) -> Bool { entries.contains { $0.key.person == person && $0.value.open } }

    // MARK: Changing and saving

    /// Change a rhythm: shown at once, saved after the short pause.
    public func edit(_ person: String, _ rhythm: String, _ change: (inout Rhythm) -> Void) {
        let key = Key(person: person, rhythm: rhythm)
        guard var e = entries[key] else { return }                          // deleted meanwhile, see `take`
        var next = e.latest
        change(&next)
        guard next != e.latest else { return }
        e.latest = next
        e.edits += 1
        e.refused = false
        e.why = nil
        entries[key] = e
        pauses[key]?()
        pauses[key] = link.later(pause) { [weak self] in self?.send(key) }
    }

    /// Save what is not saved yet now, without the pause: the screen or the app is being left.
    public func flush(_ person: String) {
        for (key, e) in entries where key.person == person && e.open && sending[key]?.edits != e.edits { send(key) }
    }

    /// One save at a time for each rhythm: what changes meanwhile goes out right after it.
    private func send(_ key: Key) {
        pauses.removeValue(forKey: key)?()
        guard var e = entries[key] else { return }
        if let now = sending[key] {
            sending[key]?.again = now.edits != e.edits
            return
        }
        e.why = nil
        if e.sent.isEmpty && e.latest == e.stored {                         // changed and changed back
            e.kept = e.edits
            entries[key] = e
            link.saved()
            return
        }
        entries[key] = e
        if stale.contains(key.person) {                                     // `take` sends it when the answer is there
            if reading[key.person, default: 0] == 0 { Task { [weak self] in try? await self?.load(key.person, keepRefused: true) } }
            return
        }
        turns[key.person, default: 0] += 1
        let rhythm = e.latest, edits = e.edits, life = self.life, save = link.save
        sending[key] = Sending(edits: edits, task: Task { [weak self] in
            var problem: Error?
            do { try await save(key.person, rhythm) } catch { problem = error }
            self?.ended(key, rhythm, edits, life, problem)
        })
    }

    private func ended(_ key: Key, _ rhythm: Rhythm, _ edits: Int, _ life: Int, _ problem: Error?) {
        guard life == self.life else { return }                             // from before everything was forgotten
        let again = sending.removeValue(forKey: key)?.again ?? false
        guard var e = entries[key] else { return }
        if let problem {
            let no = link.refused(problem)
            if !no && !e.sent.contains(rhythm) { e.sent.append(rhythm) }
            e.refused = no && e.edits == edits
            e.why = problem.localizedDescription
            entries[key] = e                                                // the edit stays in `latest`: the next save has it too
            link.failed(key.person, problem.localizedDescription)
        } else {
            e.stored = rhythm
            e.kept = edits
            e.sent = []
            entries[key] = e
            if e.edits == edits { link.saved() }                            // with newer edits waiting, their save says it
        }
        if again { send(key) }
    }

    // MARK: Reading

    /// Resolves when no save for this person is on its way or waiting to be. Read a rhythm elsewhere only after this, or
    /// the answer may be older than an edit.
    public func settled(_ person: String) async {
        await savesEnded(person)
        if stale.contains(person) && unsaved(person) {
            try? await load(person, keepRefused: true)
            await savesEnded(person)
        }
    }

    private func savesEnded(_ person: String) async {
        while let task = sending.first(where: { $0.key.person == person })?.value.task { await task.value }
    }

    /// Fetch this person's rhythms. Edits that are not saved yet stay on top, and those that could not be saved are
    /// sent again. An edit the server refused is dropped, unless the person is looking at it (`keepRefused`).
    public func load(_ person: String, keepRefused: Bool = false) async throws {
        let life = self.life, read = link.read
        stale.insert(person)
        reading[person, default: 0] += 1
        do {
            while true {
                await savesEnded(person)
                let turn = turns[person, default: 0]
                // a task of its own: leaving the screen cancels whoever asked, not the read an edit may be waiting for
                let list = try await Task { try await read(person) }.value
                guard life == self.life else { return }
                guard turn == turns[person, default: 0] else { continue }   // something was saved meanwhile: this may be from before it
                reading[person, default: 1] -= 1
                return take(person, list, keepRefused)
            }
        } catch {
            guard life == self.life else { throw error }
            reading[person, default: 1] -= 1
            if reading[person] == 0 && stale.contains(person) { waitedInVain(person, error) }
            throw error
        }
    }

    /// The read has failed that some edits were waiting for: they could not be saved either.
    private func waitedInVain(_ person: String, _ error: Error) {
        let waiting = entries.filter { $0.key.person == person && $0.value.open && $0.value.why == nil && pauses[$0.key] == nil }
        for key in waiting.keys {
            entries[key]?.why = error.localizedDescription
            link.failed(person, error.localizedDescription)
        }
    }

    private func take(_ person: String, _ list: [Rhythm], _ keepRefused: Bool) {
        turns[person, default: 0] += 1
        stale.remove(person)
        let ids = Set(list.map(\.id))
        for key in Array(entries.keys) where key.person == person && !ids.contains(key.rhythm) {
            pauses.removeValue(forKey: key)?()                              // deleted: saving it would bring it back
            entries[key] = nil
        }
        order[person] = list.map(\.id)
        for r in list {
            let key = Key(person: person, rhythm: r.id)
            guard var e = entries[key], e.open || (keepRefused && e.refused) else {
                entries[key] = Entry(stored: r, latest: r)
                continue
            }
            e.latest = Rhythm.merged(from: e.stored, mine: e.latest, onto: r, sent: e.sent)
            e.stored = r
            e.sent = []
            if e.latest == r {
                e.kept = e.edits
                e.refused = false
                e.why = nil
            }
            entries[key] = e
            if pauses[key] == nil && e.open { send(key) }                   // couldn't be saved before: try again
        }
    }

    /// The sign-in has ended or the server is another one: nothing of this may reach the next.
    public func forget() {
        life += 1
        pauses.values.forEach { $0() }
        pauses = [:]
        sending = [:]
        turns = [:]
        reading = [:]
        stale = []
        entries = [:]
        order = [:]
    }

    /// The timer used outside the tests.
    public static func timer(_ seconds: TimeInterval, _ run: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { run() }
        }
        return { task.cancel() }
    }
}
