import Foundation

/// What this app itself put into Apple Health is told apart by these marks on each sample.
public enum HealthMark {
    /// On every sample the writer saves: the night it belongs to ("2026-12-29"). Only samples that carry it are ever
    /// deleted by the writer.
    public static let night = "EmberTideNight"
    /// On the made-up samples a debug build saves for its tests in the simulator.
    public static let test = "EmberTideTestData"

    /// Should the reader pass a sample over? What this app saved is never read back as if a watch had measured it.
    /// `own`: the sample's source is this app. The one exception is a debug build's made-up test data (`test`).
    public static func passOver(own: Bool, test: Bool, debug: Bool) -> Bool { own && !(debug && test) }

    /// Another app can copy what this app wrote, under its own name. Read back, the bed's night would come home as a
    /// watch's. These are `samples` without such copies of `own`: the same start, end and value. (The Android app does
    /// it too: HealthMerge.kt.)
    ///
    /// A watch's reading can fall on the same minute with the same value by chance, so an app is only taken for a
    /// copier where it plainly is one: when four in five of its samples inside a night this app wrote are the same.
    /// Of a sleep everything that app has there goes then, so that no night with holes is left.
    public static func withoutCopies(_ kind: HealthKind, _ samples: [HealthSample], of own: [HealthSample]) -> [HealthSample] {
        struct Print: Hashable {
            let start, end, value: Double
            init(_ s: HealthSample) {
                start = s.start.rounded()
                end = s.end.rounded()
                value = (s.value * 10).rounded()
            }
        }
        let mine = Set(own.map(Print.init)), apps = Dictionary(grouping: samples, by: \.source.id).values
        var nights: [(from: Double, to: Double)] = []
        for s in own.sorted(by: { $0.start < $1.start }) {
            if let last = nights.last, s.start - last.to <= 3600 { nights[nights.count - 1].to = max(last.to, s.end) } else { nights.append((s.start, s.end)) }
        }
        var gone: Set<String> = []
        for night in nights {
            for app in apps {
                let inside = app.filter { $0.start >= night.from - 1 && $0.end <= night.to + 1 }
                let same = inside.filter { mine.contains(Print($0)) }
                guard same.count >= (kind == .sleep ? 2 : 10), Double(same.count) >= 0.8 * Double(inside.count) else { continue }
                gone.formUnion((kind == .sleep ? inside : same).map(\.id))
            }
        }
        return gone.isEmpty ? samples : samples.filter { !gone.contains($0.id) }
    }
}

/// "Write to Apple Health" on the Settings page: every decision and every sentence (web/src/healthWrite.ts, in the
/// iPhone's words). The phone does the writing; the server says what can be written and from which source.
public enum HealthWriteWords {
    public typealias Offers = [HealthKind: [HealthWrite.Offer]]

    /// What Apple Health says about writing one kind.
    public enum Leave: String, Equatable, Sendable {
        case allowed
        /// The person said no, on Apple's sheet or in the Health app. Apple's sheet is not shown again for it.
        case denied
        /// Apple's sheet has not been shown for it yet.
        case notAsked
    }

    /// Where the part stands: what is kept on the phone, and what Apple Health allows.
    public struct Status: Equatable, Sendable {
        /// kind → source, for the kinds that are on.
        public var choices: [HealthKind: String]
        public var leave: [HealthKind: Leave]
        public var written: [HealthKind: HealthWrite.Sum]
        public var report: HealthWrite.Report?
        /// Nights Apple Health did not accept: left out, and not tried again as they are.
        public var refused: Int
        /// Kinds this phone has ever written.
        public var wrote: Set<HealthKind>
        /// Kinds this phone wrote for someone else, still in Apple Health, in the page's order: to be removed first.
        public var others: [HealthKind]

        public init(choices: [HealthKind: String] = [:], leave: [HealthKind: Leave] = [:], written: [HealthKind: HealthWrite.Sum] = [:],
                    report: HealthWrite.Report? = nil, refused: Int = 0, wrote: Set<HealthKind> = [], others: Set<HealthKind> = []) {
            self.choices = choices.filter { HealthWrite.kinds.contains($0.key) }
            self.leave = leave
            self.written = written
            self.report = report
            self.refused = refused
            self.wrote = wrote
            self.others = HealthWrite.kinds.filter(others.contains)
        }

        public init(_ ledger: HealthWriteLedger, leave: [HealthKind: Leave]) {
            self.init(choices: ledger.choices, leave: leave, written: HealthWrite.summary(ledger.written), report: ledger.report,
                      refused: HealthWrite.refusedNights(ledger.written, kinds: Set(ledger.choices.keys)), wrote: ledger.wrote, others: ledger.others)
        }

        /// The kinds that are on, in the page's order.
        public var on: [HealthKind] { HealthWrite.kinds.filter { choices[$0] != nil } }
        public func allowed(_ kind: HealthKind) -> Bool { leave[kind] == .allowed }
        /// On, but Apple Health does not allow it (yet).
        public var waiting: [HealthKind] { on.filter { !allowed($0) } }
        /// Of those, the ones Apple's sheet can still be shown for.
        public var toAsk: [HealthKind] { on.filter { (leave[$0] ?? .notAsked) == .notAsked } }
        /// Something is on and allowed: a run has something to do.
        public var ready: Bool { on.contains(where: allowed) }
    }

    // MARK: The three kinds

    public static func label(_ kind: HealthKind) -> String {
        switch kind {
        case .sleep: return "Sleep"
        case .hr: return "Heart rate"
        case .respRate: return "Breathing rate"
        default: return kind.label
        }
    }

    static func name(_ kind: HealthKind) -> String { label(kind).lowercased() }

    public static func what(_ kind: HealthKind) -> String {
        kind == .sleep ? "When you slept, with sleep stages where the source has them." : "One reading a minute while you're in bed."
    }

    public static func none(_ kind: HealthKind) -> String {
        switch kind {
        case .sleep: return "There is no night to write yet."
        case .hr: return "Your bed doesn't report heart rate."
        default: return "Your bed doesn't report breathing rate."
        }
    }

    public static let intro = "Ember & Tide can put your nights into Apple Health, so other health apps can use them. Nothing is written until you turn a switch on."
    /// Where the person allows or takes back what an app may do with their health data.
    static let inHealthApp = "open the Health app, tap your picture, then Apps, then Ember & Tide"

    // MARK: Whose nights

    /// Whether the nights of the side this phone shows may go into this phone's Apple Health.
    public enum Standing: Equatable, Sendable {
        /// Yes: they are this person's own.
        case mine(String)
        /// Not known yet (the server has not said who is signed in, or nobody said whose phone this is).
        case unknown
        case signedOut
        /// The account only looks at someone else's nights.
        case viewer
        /// The account has no side of the bed.
        case noSide
        /// The owner is looking at the other side.
        case other
        /// The demo: its nights are made up.
        case demo
    }

    /// Only a person's own nights belong in their phone's health data. With sign-in on that is the account's own
    /// side, and never a view-only account's; with sign-in off it is the person this phone was said to be used by.
    /// `account`: the signed-in account's own person. `me`: whose phone this is.
    public static func standing(signInOn: Bool?, role: String?, account: String?, me: String?, demo: Bool) -> Standing {
        if demo { return .demo }
        guard let signInOn else { return .unknown }
        if signInOn {
            guard let role else { return .signedOut }
            if role == "viewer" { return .viewer }
            guard let account, !account.isEmpty else { return .noSide }
            guard let me, !me.isEmpty else { return .unknown }
            return account == me ? .mine(me) : .other
        }
        guard let me, !me.isEmpty else { return .unknown }
        return .mine(me)
    }

    /// Why the part has no switches. Nil: it has them, or there is nothing to say.
    public static func blocked(_ standing: Standing) -> String? {
        switch standing {
        case .mine, .unknown, .signedOut: return nil
        case .viewer: return "This account only looks at someone else's nights. They don't belong in this phone's Apple Health."
        case .noSide: return "Your account has no side of the bed, so there are no nights of your own to write."
        case .other: return "You are looking at the other side of the bed. Only your own nights are written to this phone's Apple Health."
        case .demo: return "This is the demo. Its nights are made up, so they are not written to Apple Health."
        }
    }

    // MARK: What the server offers

    /// The list of what can be written was refused: is this a server from before it could? Only when it does not know
    /// the route at all ("Not Found", or the wrong method). A server that knows the route answers 404 too, for a
    /// person it does not have, and says so; that, like no answer at all, is not a reason to ask for an update.
    public static func serverTooOld(status: Int?, message: String) -> Bool {
        status == 405 || (status == 404 && !message.lowercased().contains("unknown person"))
    }

    public static let serverOld = "Your Ember & Tide server needs an update before nights can be written."
    /// Next to the switches when the server did not answer what can be written (away from home): they can't be changed now.
    public static let offersUnreached = "Your server couldn't be reached, so these can't be changed right now."

    /// May a kind's switch be moved now? Not while the server did not say what can be written (`unreached`): the
    /// page says they can't be changed, so they don't move. Otherwise a kind that is on can be turned off, and one
    /// that is off can be turned on when there is a source for it.
    public static func canSwitch(_ offers: Offers?, _ kind: HealthKind, on: Bool, unreached: Bool) -> Bool {
        !unreached && (on || !offered(offers, kind).isEmpty)
    }

    /// The status line under the "your server needs an update" note: left out when it would only be that sentence again.
    public static func statusUnderNote(_ line: String, old: Bool) -> String { old && line == serverOld ? "" : line }

    static func offered(_ offers: Offers?, _ kind: HealthKind) -> [HealthWrite.Offer] { offers?[kind] ?? [] }

    /// The source a kind is written from, when it is on and the server still offers that source.
    public static func chosen(_ st: Status, _ offers: Offers?, _ kind: HealthKind) -> HealthWrite.Offer? {
        guard let id = st.choices[kind] else { return nil }
        return offered(offers, kind).first { $0.id == id }
    }

    /// On, but its source is no longer offered (a ring taken off for good, the estimate switched off): pick another.
    public static func sourceGone(_ st: Status, _ offers: Offers?, _ kind: HealthKind) -> Bool {
        guard let id = st.choices[kind], let offers else { return false }
        return !offered(offers, kind).contains { $0.id == id }
    }

    /// The choices after a switch was moved. On takes the best source offered; a kind with no source can't be turned on.
    public static func switched(_ choices: [HealthKind: String], _ offers: Offers?, _ kind: HealthKind, on: Bool) -> [HealthKind: String] {
        var next = choices
        guard on else {
            next[kind] = nil
            return next
        }
        let all = offered(offers, kind)
        guard HealthWrite.kinds.contains(kind), let first = all.first else { return next }
        if let had = next[kind], all.contains(where: { $0.id == had }) { return next }
        next[kind] = first.id
        return next
    }

    /// The choices after another source was picked for a kind that is on. Only a source the server offers is taken.
    public static func picked(_ choices: [HealthKind: String], _ offers: Offers?, _ kind: HealthKind, source: String) -> [HealthKind: String] {
        guard choices[kind] != nil, offered(offers, kind).contains(where: { $0.id == source }) else { return choices }
        var next = choices
        next[kind] = source
        return next
    }

    // MARK: Sentences

    static func list(_ parts: [String]) -> String {
        guard parts.count > 1, let last = parts.last else { return parts.joined() }
        return "\(parts.dropLast().joined(separator: ", ")) and \(last)"
    }

    static func nights(_ n: Int) -> String { "\(n) night\(n == 1 ? "" : "s")" }

    private static func cap(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// The line under each switch.
    public static func kindLine(_ st: Status, _ offers: Offers?, _ kind: HealthKind) -> String {
        guard HealthWrite.kinds.contains(kind) else { return "" }
        guard let offers else { return what(kind) }
        let all = offered(offers, kind)
        if st.choices[kind] != nil {
            if sourceGone(st, offers, kind) {
                return all.isEmpty ? "\(none(kind)) Nothing more is written." : "Its source is no longer available. Choose another one."
            }
            switch st.leave[kind] ?? .notAsked {
            case .allowed: break
            case .denied: return "Apple Health doesn't allow this. To allow it, \(inHealthApp)."
            case .notAsked: return "Apple Health hasn't been asked yet. Tap Allow below."
            }
        }
        if all.isEmpty { return none(kind) }
        return all.count == 1 ? "\(what(kind)) From: \(all[0].label)." : what(kind)
    }

    /// Next to the Allow button: the kinds that are on and may not be written (never asked for, refused, or taken
    /// away later in the Health app: the words fit all three).
    public static func notAllowed(_ kinds: [HealthKind]) -> String { "Not allowed right now: \(kinds.map(name).joined(separator: ", "))" }

    /// What went wrong on the last run, in words. `partial`: something was written or taken back before it. Nil: nothing did.
    public static func troubleText(_ trouble: HealthWrite.Trouble?, partial: Bool = false) -> String? {
        let later = "It is tried again the next time you open the app."
        switch trouble {
        case nil: return nil
        case .signin: return "Sign in again so your nights can be written."
        case .serverOld: return serverOld
        case .person: return "Your server no longer has this person, so nothing is written."
        case .server:
            return partial ? "Then your server couldn't be reached, so the rest wasn't written. \(later)"
                : "Your server couldn't be reached, so nothing new was written. \(later)"
        case .permission: return "Apple Health no longer allows this. To allow it again, \(inHealthApp)."
        case .locked:
            return partial ? "Then your phone was locked, and Apple Health with it, so the rest wasn't written. \(later)"
                : "Apple Health is locked while your phone is locked, so nothing new was written. \(later)"
        case .health: return "Apple Health didn't take everything this time. The rest is written the next time you open the app."
        }
    }

    /// Why a run that wrote nothing wrote nothing. "Already written" is said only when the list has nights.
    private static func idle(_ st: Status, _ report: HealthWrite.Report) -> String {
        let allowed = st.on.filter(st.allowed)
        if let have = report.have, !allowed.isEmpty, allowed.allSatisfy({ (have[$0] ?? 0) <= 0 }) { return "There was no finished night to write yet" }
        if allowed.allSatisfy({ (st.written[$0]?.nights ?? 0) == 0 }) { return "Nothing new was written" }
        return "Your nights were already written"
    }

    /// Is the source a kind is written from gone? As the server says now, or, when it has not answered, as the last run found it.
    private static func gone(_ st: Status, _ offers: Offers?, _ kind: HealthKind) -> Bool {
        offers != nil ? sourceGone(st, offers, kind) : st.report?.gone.contains(kind) == true
    }

    /// The chosen sleep source has nothing for the newest finished night yet (the bed maker scores a night some time
    /// after it ended; a ring's account syncs when its app does).
    private static func lateText(_ st: Status, _ offers: Offers?) -> String? {
        guard st.report?.late.contains(.sleep) == true, st.choices[.sleep] != nil, st.allowed(.sleep) else { return nil }
        let name = chosen(st, offers, .sleep)?.name ?? ""
        return "\(name.isEmpty ? "Your sleep source" : name) has nothing for your last night yet. It is written once it arrives."
    }

    /// The status line under the switches: what happened last. Empty while nothing is on and nothing was written.
    public static func statusLine(_ st: Status, now: Double, offers: Offers? = nil) -> String {
        let on = st.on
        guard !on.isEmpty else {
            let left = HealthWrite.kinds.filter { (st.written[$0]?.nights ?? 0) > 0 }
            if !left.isEmpty { return "Writing is off. What was written earlier (\(list(left.map(name)))) is still in Apple Health." }
            let once = HealthWrite.kinds.filter(st.wrote.contains)
            return once.isEmpty ? "" : "Writing is off. What this phone wrote earlier (\(list(once.map(name)))) may still be in Apple Health."
        }
        if st.waiting.count == on.count { return "Nothing is written until Apple Health allows it." }
        if on.allSatisfy({ !st.allowed($0) || gone(st, offers, $0) }) { return "Nothing is written until you choose another source above." }
        guard let r = st.report else { return "Your last nights are written the next time you open the app." }
        let wrote = HealthWrite.kinds.compactMap { kind -> String? in
            guard let n = r.nights[kind], n > 0 else { return nil }
            return "\(name(kind)) for \(nights(n))"
        }
        // taken back: the chosen source has nothing for that night (any more): the night is gone, was a night away
        // after all, or the source was changed to one that has no such night
        let took = r.removed > 0 ? "\(wrote.isEmpty ? "Took" : "took") back \(nights(r.removed)) the source you chose has nothing for" : ""
        let partial = !wrote.isEmpty || r.removed > 0
        let trouble = troubleText(r.error, partial: partial)
        let did = wrote.isEmpty ? (took.isEmpty ? idle(st, r) : took) : "Wrote \(list(wrote))\(took.isEmpty ? "" : " and \(took)")"
        var out: [String] = []
        if let trouble, !partial {
            out.append(trouble)
        } else {
            let then = trouble.map { " " + $0 } ?? ""
            out.append("\(did), \(HealthWords.ago(max(0, now - r.ts))).\(then)")
        }
        if trouble == nil || partial, let late = lateText(st, offers) { out.append(late) }
        if st.refused > 0 { out.append("Apple Health did not accept \(nights(st.refused)), so \(st.refused == 1 ? "it is" : "they are") left out.") }
        return out.joined(separator: " ")
    }

    /// What the list says was written, per kind: "sleep for 7 nights up to Mon, Dec 28". Empty: nothing.
    public static func writtenLine(_ st: Status, locale: Locale = .current) -> String {
        let parts = HealthWrite.kinds.compactMap { kind -> String? in
            guard let sum = st.written[kind], sum.nights > 0 else { return nil }
            return "\(name(kind)) for \(nights(sum.nights)) up to \(HealthWords.night(sum.newest, locale: locale))"
        }
        return parts.isEmpty ? "" : "Written to Apple Health: \(parts.joined(separator: " · "))"
    }

    /// Apple Health keeps one set of samples for this app, whoever they were written for. After the phone became
    /// another person's (or works with another server) what it wrote before is still there and is not this
    /// person's. Nothing is written next to it and nothing is deleted on its own: the part shows this line and
    /// Remove in place of the switches. Someone coming back gets it too (the phone no longer knows the samples for
    /// theirs). Empty when there is nothing of the kind.
    public static func othersLine(_ st: Status) -> String {
        guard !st.others.isEmpty else { return "" }
        func names(_ kinds: [HealthKind]) -> String { list(kinds.map(name)) }
        let locked = othersLocked(st)
        return "This phone wrote \(names(st.others)) for another account into Apple Health. Remove \(st.others.count == 1 ? "it" : "them") first, so two people's nights don't mix."
            + (locked.isEmpty ? "" : " Apple Health doesn't let Ember & Tide change \(names(locked)) right now: to allow it, \(inHealthApp), then remove.")
    }

    /// Of those, the kinds Remove cannot delete as things are: Apple Health lets an app delete only what it may write.
    public static func othersLocked(_ st: Status) -> [HealthKind] { st.others.filter { !st.allowed($0) } }

    /// Does this part need the person's eye (the section opens itself and says so)?
    public static func needsALook(_ st: Status, _ offers: Offers?) -> Bool {
        if !st.others.isEmpty { return true }
        let on = st.on
        guard !on.isEmpty else { return false }
        if on.contains(where: { !st.allowed($0) || sourceGone(st, offers, $0) }) { return true }
        guard let error = st.report?.error else { return false }
        return [.signin, .serverOld, .permission].contains(error)
    }

    /// The fold's one-line summary.
    public static func summary(_ st: Status, _ offers: Offers?) -> String {
        if !st.others.isEmpty { return "Needs a look" }
        let on = st.on
        if on.isEmpty { return "Off" }
        if needsALook(st, offers) { return "Needs a look" }
        return cap(list(on.map(name)))
    }

    /// The row of the Settings tab, when Apple Health is not read but written.
    public static let row = "Writes your nights"

    /// When the app comes to the front: write quietly when something is on and allowed, and the last run is over two
    /// hours old, or went wrong (then at once, a few seconds apart: what the trouble sentences promise).
    public static func due(_ st: Status, now: Double) -> Bool {
        guard st.ready else { return false }
        guard let report = st.report else { return true }
        return now - report.ts > (report.error == nil ? 2 * 3600 : 5)
    }

    /// Remove is there whenever something of this app's may be in Apple Health: a kind is on, the list has nights,
    /// the phone remembers having written, or writing is still allowed (an install that lost its list cannot know better).
    public static func mayHaveWritten(_ st: Status) -> Bool {
        !st.on.isEmpty || !st.written.isEmpty || !st.wrote.isEmpty || !st.others.isEmpty || HealthWrite.kinds.contains(where: st.allowed)
    }

    /// After "Remove what Ember & Tide wrote". Apple Health lets an app delete only what it may write. A kind that was
    /// written and may no longer be is still there, and is said first. A kind it may not write and has no note of
    /// having written could not be looked at: said too, so "Removed" never claims more than was done. `listed`: the
    /// list still has nights of a kind afterwards, so the status line next to this already says "Writing is off" and
    /// what is still there.
    public static func removedText(_ removal: HealthWriteEngine.Removal, listed: Bool = false) -> String {
        let left = removal.leftover.left
        let blind = removal.leftover.unchecked.filter { !left.contains($0) }
        func names(_ kinds: [HealthKind]) -> String { list(kinds.map(name)) }
        if !removal.failed.isEmpty {
            return "Writing is off. Apple Health didn't let Ember & Tide remove \(names(removal.failed)) just now, so that part may still be there. Tap Remove again in a moment."
        }
        // someone else's samples that are still there: the line above stays, names them and says what to do
        if !removal.others.isEmpty { return "Ember & Tide could not remove \(names(removal.others))." }
        if !left.isEmpty {
            let how = "To allow it again, \(inHealthApp), then remove once more. Or delete it in the Health app itself."
            return listed ? "Apple Health doesn't let Ember & Tide change \(names(left)). \(how)"
                : "Writing is off. Apple Health doesn't let Ember & Tide change \(names(left)), so that part is still there. \(how)"
        }
        if blind.count == HealthWrite.kinds.count {
            return "Writing is off. Ember & Tide may not write to Apple Health, so it could not look for anything to remove. If it wrote there before, delete it in the Health app itself."
        }
        if !blind.isEmpty {
            return "Removed. Writing is off. Ember & Tide may not write \(names(blind)) to Apple Health, so it did not look for \(blind.count == 1 ? "that" : "those")."
        }
        return "Removed. Writing is off."
    }

    /// After a switch was turned on and Apple Health was asked.
    public static func afterSwitchOn(_ st: Status, _ kind: HealthKind) -> String? {
        guard st.choices[kind] != nil else { return nil }
        switch st.leave[kind] ?? .notAsked {
        case .allowed: return nil
        case .denied: return "Apple Health didn't allow it, so nothing is written. To allow it, \(inHealthApp)."
        case .notAsked: return "Apple Health hasn't allowed it yet, so nothing is written. Tap Allow below."
        }
    }

    public static let switchedOff = "Ember & Tide has stopped writing it. What it already wrote stays in Apple Health until you remove it below."
    public static let removeTitle = "Remove it from Apple Health?"
    public static let removeText = "This deletes the sleep, heart rate and breathing rate that Ember & Tide wrote into Apple Health, and turns writing off. "
        + "What your watch or other apps wrote is not touched, and your nights in Ember & Tide stay as they are."
    /// The choices were made for someone else, or on another server.
    public static let handedOver = "Writing to Apple Health was set up for someone else, or with another server, so it is off here. Turn it on again to write your own nights."
}
