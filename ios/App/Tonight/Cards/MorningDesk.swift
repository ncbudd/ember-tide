import SwiftUI
import Observation
import EmberKit

/// One of the cards of "This morning" (`GET /api/people/{id}/morning`).
struct MorningCard: Hashable, Identifiable {
    enum Kind: String { case night, review, sugg }

    let id: String                          // "night-2026-11-05": the card and its night
    let kind: Kind
    // the night
    var inBedMin: Double?
    var settleMin: Double?
    var timesUp: Double
    var feel: String?
    // its review
    var working: Bool
    var answer: String
    var proposal: JSONValue
    // tonight's suggestions
    var items: [ReviewSuggestion]

    init?(_ json: JSONValue) {
        guard let id = json["id"].string, let kind = json["kind"].string.flatMap(Kind.init(rawValue:)) else { return nil }
        self.id = id
        self.kind = kind
        inBedMin = json["in_bed_min"].double
        settleMin = json["settle_min"].double
        timesUp = json["times_up"].double ?? 0
        feel = json["feel"].string
        working = json["state"].string == "working"
        answer = json["answer"].string ?? ""
        proposal = json["proposal"]
        items = (json["items"].array ?? []).compactMap { ReviewSuggestion($0) }
    }
}

struct MorningFeed: Hashable {
    let night: String
    /// The public demo's only: which run of it these cards are from.
    let demoRun: String?
    var cards: [MorningCard]

    init?(_ json: JSONValue) {
        guard let night = json["night"].string else { return nil }
        self.night = night
        demoRun = json["demo_run"].string
        cards = (json["cards"].array ?? []).compactMap { MorningCard($0) }
    }
}

/// The morning cards of each person, as the server last sent them, with what was done to them here on top: a reading
/// that was already on its way, or a save that takes a moment, never brings a card or an answer back.
@MainActor @Observable
final class MorningDesk {
    private var feeds: [String: MorningFeed] = [:]
    /// Cards and suggestions put away.
    private var away = MorningAway()
    /// How the night felt, as tapped here.
    private var felt: [String: String] = [:]
    /// Suggestions applied here, as they were then: a server before 0.1.56 goes on offering some of them, another step
    /// further, and a second tap would change the bed twice. A newer one no longer sends them.
    private var applied: [String: ReviewSuggestion] = [:]
    @ObservationIgnored private var leaving: [String: Task<Void, Never>] = [:]

    /// Go up with every tap on how it felt, and with every suggestion that was applied.
    private(set) var feels = 0
    private(set) var applies = 0

    private func key(_ person: String, _ id: String) -> String { "\(person) \(id)" }

    func feed(_ person: String) -> MorningFeed? {
        guard var feed = feeds[person] else { return nil }
        let run = feed.demoRun
        feed.cards = feed.cards.compactMap { (card) -> MorningCard? in
            guard !away.isAway(card.id, person, run: run) else { return nil }
            var card = card
            card.feel = felt[key(person, card.id)] ?? card.feel
            card.items = card.items.compactMap { (s) -> ReviewSuggestion? in
                if away.isAway(MorningAway.suggestion(s, on: card.id), person, run: run) { return nil }
                return applied[key(person, s.id)] ?? s
            }
            return card.kind == .sugg && card.items.isEmpty ? nil : card
        }
        return feed
    }

    func isApplied(_ person: String, _ s: ReviewSuggestion) -> Bool { applied[key(person, s.id)] != nil }

    /// A review is still being written: worth looking again soon.
    func reviewing(_ person: String) -> Bool { feeds[person]?.cards.contains { $0.kind == .review && $0.working } == true }

    func load(_ person: String, _ model: AppModel) async {
        await model.rhythmEdits.settled(person)                        // the suggestions are worked out from the rhythm
        guard let answer = try? await model.api.json("GET", "/api/people/\(person)/morning"), !Task.isCancelled,
              let feed = MorningFeed(answer) else { return }
        feeds[person] = feed
    }

    /// Gone on every device: the server keeps it.
    func putAway(_ card: MorningCard, _ person: String, _ model: AppModel) async {
        await hide([card.id], person, model) { try await Self.dismiss(card, person, model) }
    }

    /// Off the screen at once, and back with the reason if the server did not take it. The demo is not told (MorningAway).
    private func hide(_ what: [String], _ person: String, _ model: AppModel, tell: @MainActor () async throws -> Void) async {
        let run = feeds[person]?.demoRun
        withAnimation(.easeOut(duration: 0.2)) { away.putAway(what, person, run: run) }
        guard run == nil else { return }
        do { try await tell() } catch {
            withAnimation(.easeOut(duration: 0.2)) { away.bringBack(what, person) }
            model.say("Couldn't put that away: \(error.localizedDescription)")
        }
    }

    private static func dismiss(_ card: MorningCard, _ person: String, _ model: AppModel) async throws {
        _ = try await model.api.json("POST", "/api/people/\(person)/morning/dismiss", body: ["id": .string(card.id)])
    }

    /// True when it was saved.
    func feel(_ f: String, _ card: MorningCard, night: String, _ person: String, _ model: AppModel) async -> Bool {
        let k = key(person, card.id), before = felt[k]
        leaving[k]?.cancel()
        felt[k] = f
        feels += 1
        do {
            _ = try await model.api.json("POST", "/api/people/\(person)/feedback", body: ["date": .string(night), "temp": .string(f)])
        } catch {
            if felt[k] == f { felt[k] = before }                       // not saved, so not shown as if it were
            model.say("Couldn't save that")
            return false
        }
        // a moment to read the thanks, then the card goes, also when another tab is up by then (Sleep, Review keeps it)
        leaving[k]?.cancel()
        leaving[k] = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            leaving[k] = nil                                           // from here on nothing calls it off
            await putAway(card, person, model)
        }
        return true
    }

    func applyReview(_ card: MorningCard, _ person: String, _ model: AppModel) async {
        await model.rhythmEdits.settled(person)                        // or an edit on its way would write over the change
        do {
            let r = try await model.api.json("POST", "/api/people/\(person)/insights/apply",
                                             body: ["proposal": card.proposal, "source": "autopilot"])
            model.say("Applied: \(r["applied"].string ?? "")")
            applies += 1
        } catch { model.say("Couldn't apply: \(error.localizedDescription)") }
    }

    func apply(_ s: ReviewSuggestion, _ person: String, _ model: AppModel) async {
        await model.rhythmEdits.settled(person)
        do {
            _ = try await model.api.json("POST", "/api/people/\(person)/insights/apply",
                                         body: ["proposal": s.proposal, "insight_id": .string(s.id), "source": .string(s.source)])
            applied[key(person, s.id)] = s
            applies += 1
        } catch { model.say("Couldn't do that: \(error.localizedDescription)") }
    }

    /// "Not now" on one suggestion. The card goes with its last one, on every device.
    func later(_ s: ReviewSuggestion, on card: MorningCard, _ person: String, _ model: AppModel) async {
        let last = card.items.count == 1
        await hide([MorningAway.suggestion(s, on: card.id)] + (last ? [card.id] : []), person, model) {
            if s.source == "guide" {
                _ = try await model.api.json("POST", "/api/people/\(person)/insights/dismiss",
                                             body: ["id": .string(s.id), "sig": .string(SleepWords.signature(s.proposal))])
            } else {
                _ = try await model.api.json("POST", "/api/people/\(person)/autopilot/suggestions/\(s.id)/dismiss",
                                             body: ["forever": false])
            }
            if last { try await Self.dismiss(card, person, model) }
        }
    }
}
