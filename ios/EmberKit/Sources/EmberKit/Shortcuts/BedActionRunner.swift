import Foundation

/// Which side of the bed an intent or shortcut acts on.
public enum BedSideChoice: String, CaseIterable, Hashable, Sendable, Codable {
    case mine
    case other
    case both
}

/// Honest failures returned when an intent or shortcut cannot run.
public enum BedActionFailure: Error, LocalizedError, Equatable, Sendable {
    case needsServer(String)
    case signedOut(String)
    case personNotChosen(String)
    case noPartner(String)
    case serverUnreachable(String)
    case serverRefused(String)

    public var message: String {
        switch self {
        case .needsServer(let m),
             .signedOut(let m),
             .personNotChosen(let m),
             .noPartner(let m),
             .serverUnreachable(let m),
             .serverRefused(let m):
            return m
        }
    }

    public var errorDescription: String? { message }
}

/// Result of carrying out one `BedAction` from Siri, Shortcuts, a widget, Control Center, or a Live Activity.
public struct BedActionOutcome: Equatable, Sendable {
    /// Spoken sentence from `BedCommand.said(after:)` (or the honest reason nothing changed).
    public let spoken: String
    /// The newest snapshot after the action (or the fetched snapshot when nothing was sent).
    public let snapshot: Snapshot
    /// Updated `BedStatus` for this phone's own side (if known), ready for widgets and Live Activities.
    public let myStatus: BedStatus?
    /// True when at least one write request was sent to the server.
    public let changed: Bool
}

/// Result of asking "How is my bed?".
public struct BedStatusOutcome: Equatable, Sendable {
    public let spoken: String
    public let primary: BedStatus
    public let partner: BedStatus?
    public let snapshot: Snapshot
}

/// Result of refreshing a home-screen or lock-screen widget.
public enum WidgetStatusResult: Equatable, Sendable {
    case needsServer
    case signedOut
    case needsPersonChoice
    case loaded(BedStatus, partner: BedStatus?)
    case offline(cached: BedStatus?)
}

/// Runs bed actions and status lookups directly against `APIClient` using a `SharedSession` — no `AppModel`
/// and no UI, so App Intents, widgets, Control Center, and Live Activity buttons all share one tested path.
///
/// Every bed mutation goes through `BedCommand.make` and speaks `BedCommand.said(after:)`.
public struct BedActionRunner: Sendable {
    public let shared: SharedSession
    public let api: APIClient

    public init(shared: SharedSession, transport: HTTPTransport = URLSessionTransport()) {
        self.shared = shared
        self.api = APIClient(session: shared.session, transport: transport)
    }

    public init(shared: SharedSession, api: APIClient) {
        self.shared = shared
        self.api = api
    }

    // MARK: Side resolution

    /// Resolves which person is "mine" and which target person(s) `side` refers to.
    ///
    /// Handles:
    /// - Single sleeper / whole-bed solo layout
    /// - Two people on one phone account (requires a saved side choice for `.mine` / `.other`, while `.both`
    ///   still works on every side)
    /// - Signed-in account tied to a specific person (`SharedSession.accountPerson`)
    public static func resolveTargets(
        in snapshot: Snapshot,
        side: BedSideChoice,
        preferredPersonId: String?
    ) -> Result<(mine: PersonView?, targets: [PersonView]), BedActionFailure> {
        guard !snapshot.people.isEmpty else {
            return .failure(.serverRefused("No sides are set up on this bed yet."))
        }

        let mine = resolveMine(in: snapshot, preferredPersonId: preferredPersonId)

        switch side {
        case .mine:
            guard let mine else {
                return .failure(.personNotChosen("Open Ember & Tide to choose which side is yours first."))
            }
            return .success((mine, [mine]))

        case .other:
            guard let mine else {
                return .failure(.personNotChosen("Open Ember & Tide to choose which side is yours first."))
            }
            guard let partner = snapshot.people.first(where: { $0.id != mine.id }) else {
                return .failure(.noPartner("There is no other side set up on this bed."))
            }
            return .success((mine, [partner]))

        case .both:
            if let mine {
                let ordered = [mine] + snapshot.people.filter { $0.id != mine.id }
                return .success((mine, ordered))
            }
            return .success((nil, snapshot.people))
        }
    }

    /// Resolves this phone's own side from `snapshot`, or `nil` when two people share one phone account and
    /// nobody has picked a side yet.
    public static func resolveMine(in snapshot: Snapshot, preferredPersonId: String?) -> PersonView? {
        if let preferredPersonId, let matched = snapshot.person(preferredPersonId) {
            return matched
        }
        if let layout = snapshot.layout, layout.usual == "whole", layout.live == "whole",
           let sleeper = snapshot.person(layout.sleeper) {
            return sleeper
        }
        if snapshot.people.count == 1 {
            return snapshot.people[0]
        }
        return nil
    }

    // MARK: Actions

    /// Carries out `action` on `side` through `BedCommand.make` and returns the spoken sentence from
    /// `BedCommand.said(after:)`.
    public func perform(
        _ action: BedAction,
        side: BedSideChoice = .mine,
        source: String = "voice",
        locale: Locale = .current
    ) async throws -> BedActionOutcome {
        try requireReady()
        var latest = try await fetchSnapshot()

        let resolved: (mine: PersonView?, targets: [PersonView])
        switch Self.resolveTargets(in: latest, side: side, preferredPersonId: shared.effectivePersonId) {
        case .success(let value): resolved = value
        case .failure(let error): throw error
        }

        var lines: [String] = []
        var changed = false
        let multiple = resolved.targets.count > 1

        for target in resolved.targets {
            let current = latest.person(target.id) ?? target
            guard let command = BedCommand.make(
                action,
                for: current,
                now: latest.now,
                source: source,
                limits: latest.bedLimits
            ) else {
                let line = Self.notApplicableMessage(for: action, person: current, isOwnSide: current.id == resolved.mine?.id)
                lines.append(multiple ? "\(current.name): \(line)" : line)
                continue
            }

            guard let path = command.path else {
                lines.append(multiple ? "\(current.name): \(command.say)" : command.say)
                continue
            }

            do {
                let updated = try await api.post(path, command.body, as: Snapshot.self)
                latest = updated
                changed = true
                let said = command.said(after: updated.person(current.id))
                lines.append(multiple ? "\(current.name): \(said)" : said)
            } catch let error as APIError {
                let mapped = mapError(error)
                if !multiple {
                    throw mapped
                }
                // For "both sides", a session expiry or unreachable server aborts immediately; a per-side refusal
                // (e.g. partner hasn't shared control) is reported alongside the other side's result.
                switch mapped {
                case .signedOut, .serverUnreachable, .needsServer:
                    throw mapped
                case .serverRefused(let detail), .personNotChosen(let detail), .noPartner(let detail):
                    lines.append("\(current.name): \(detail)")
                }
            }
        }

        let updatedMine = resolved.mine.flatMap { latest.person($0.id) }
        let myStatus = updatedMine.map { BedStatus(snapshot: latest, person: $0, isOther: false, locale: locale) }
        if let myStatus {
            shared.saveCachedStatus(myStatus)
        }

        let spoken = Self.joinSpoken(lines)
        return BedActionOutcome(spoken: spoken, snapshot: latest, myStatus: myStatus, changed: changed)
    }

    // MARK: Spoken status ("How is my bed?")

    public func status(
        side: BedSideChoice = .mine,
        locale: Locale = .current
    ) async throws -> BedStatusOutcome {
        try requireReady()
        let snapshot = try await fetchSnapshot()

        let resolved: (mine: PersonView?, targets: [PersonView])
        switch Self.resolveTargets(in: snapshot, side: side, preferredPersonId: shared.effectivePersonId) {
        case .success(let value): resolved = value
        case .failure(let error): throw error
        }

        let viewerF = resolved.mine?.settings.fahrenheit
        let viewerClock = resolved.mine.map { Fmt.Clock(setting: $0.settings.clock) }

        let statuses = resolved.targets.map { target in
            let isOther = resolved.mine != nil && target.id != resolved.mine?.id
            return BedStatus(
                snapshot: snapshot,
                person: target,
                isOther: isOther,
                fahrenheit: viewerF ?? target.settings.fahrenheit,
                clockStyle: viewerClock ?? Fmt.Clock(setting: target.settings.clock),
                locale: locale
            )
        }

        if let mine = resolved.mine {
            let mineStatus = BedStatus(snapshot: snapshot, person: mine, isOther: false, locale: locale)
            shared.saveCachedStatus(mineStatus)
        }

        let spoken: String
        if statuses.count == 1 {
            let isOwn = resolved.mine != nil && resolved.targets[0].id == resolved.mine?.id
            spoken = statuses[0].spokenSummary(asOwnSide: isOwn)
        } else if statuses.first?.leakHold == true {
            // Leak hold affects both sides equally; say it once.
            spoken = statuses[0].spokenSummary(asOwnSide: true)
        } else {
            spoken = statuses.enumerated().map { idx, st in
                let isOwn = resolved.mine != nil && resolved.targets[idx].id == resolved.mine?.id
                return st.spokenSummary(asOwnSide: isOwn)
            }.joined(separator: " ")
        }

        let primary = statuses[0]
        let partner = statuses.count > 1 ? statuses[1] : nil
        return BedStatusOutcome(spoken: spoken, primary: primary, partner: partner, snapshot: snapshot)
    }

    // MARK: Widget refresh

    /// Fetches the current widget state, keeping the last good reading through up to 2 transient misses
    /// (matching Android's `EmberWidget.java`) before showing Offline.
    public func fetchWidgetStatus(locale: Locale = .current) async -> WidgetStatusResult {
        switch shared.readiness {
        case .needsServer: return .needsServer
        case .signedOut: return .signedOut
        case .ready: break
        }

        do {
            let snapshot = try await fetchSnapshot()
            guard let mine = Self.resolveMine(in: snapshot, preferredPersonId: shared.effectivePersonId) else {
                return .needsPersonChoice
            }
            let status = BedStatus(snapshot: snapshot, person: mine, isOther: false, locale: locale)
            shared.saveCachedStatus(status)
            let partner = snapshot.people.first { $0.id != mine.id }.map {
                BedStatus(
                    snapshot: snapshot,
                    person: $0,
                    isOther: true,
                    fahrenheit: mine.settings.fahrenheit,
                    clockStyle: Fmt.Clock(setting: mine.settings.clock),
                    locale: locale
                )
            }
            return .loaded(status, partner: partner)
        } catch BedActionFailure.signedOut(_) {
            return .signedOut
        } catch {
            let misses = shared.recordFetchFailure()
            if misses < 3, let cached = shared.loadCachedStatus() {
                return .offline(cached: cached.markedStale())
            }
            return .offline(cached: nil)
        }
    }

    // MARK: Helpers

    private func requireReady() throws {
        switch shared.readiness {
        case .ready: return
        case .needsServer:
            throw BedActionFailure.needsServer("Open Ember & Tide to connect to your server first.")
        case .signedOut:
            throw BedActionFailure.signedOut("Open Ember & Tide to sign in first.")
        }
    }

    private func fetchSnapshot() async throws -> Snapshot {
        do {
            return try await api.get("/api/snapshot", as: Snapshot.self)
        } catch let error as APIError {
            throw mapError(error)
        } catch {
            throw BedActionFailure.serverUnreachable("Can't reach your server right now.")
        }
    }

    private func mapError(_ error: APIError) -> BedActionFailure {
        if error.status == 401 {
            shared.markSignedOut()
            return .signedOut("You're signed out. Open Ember & Tide to sign in again.")
        }
        if error.status == nil {
            return .serverUnreachable("Can't reach your server right now.")
        }
        return .serverRefused(error.message)
    }

    private static func notApplicableMessage(for action: BedAction, person: PersonView, isOwnSide: Bool) -> String {
        let side = isOwnSide ? "Your side" : "\(person.name)'s side"
        switch action {
        case .stop:
            return "No flash is running right now"
        case .extend:
            return "No flash is running right now"
        case .on:
            return person.night.targetC != nil || person.night.guest?.on == true
                ? "\(side) is already on"
                : "\(side) has no rhythm temperature set"
        case .warmer, .cooler:
            return "\(side) has no temperature set"
        default:
            return "Nothing to change right now"
        }
    }

    private static func joinSpoken(_ lines: [String]) -> String {
        guard lines.count > 1 else { return lines.first ?? "" }
        return lines.map { line in
            line.hasSuffix(".") || line.hasSuffix("!") || line.hasSuffix("?") ? line : line + "."
        }.joined(separator: " ")
    }
}
