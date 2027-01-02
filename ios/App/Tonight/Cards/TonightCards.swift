import SwiftUI
import Observation
import EmberKit

/// What the cards on Tonight show, read from the server while the screen is up. It is kept beside the cards and not in
/// them: a card with nothing to show is not on the screen, so it could not go and look for itself.
@MainActor @Observable
final class TonightCards {
    let morning = MorningDesk()
    let pet = PetQuestionDesk()
    let care = CareDesk()
    let today = TodayDesk()

    /// The notes that come last (after two phones, and away): a pet question, else a care job that is due.
    enum LateNote { case pet, care }

    func lateNote(_ state: TonightState) -> LateNote? {
        if state.asksAboutPets, pet.shows(for: state.me.id) { return .pet }
        // never while a night is running
        let running = state.snap.people.contains { $0.night.state == "rhythm" || $0.night.state == "out_of_bed_hold" }
        return !running && !care.dueNow.isEmpty ? .care : nil
    }
}

extension TonightState {
    /// The morning cards show between getting up and going to bed again. In bed for the night (it is about to begin) or
    /// with a hot or cold flash running, tonight's buttons belong on the screen: last night would push them off it.
    var betweenNights: Bool {
        me.night.state != "rhythm" && me.night.state != "out_of_bed_hold"
            && !(me.night.state == "waiting" && me.presence?.present == true) && !flashOn
    }
    /// On your own view, and not while you are in bed.
    var asksAboutPets: Bool { mode == .me && me.presence?.present != true }
    /// The daytime note has its place above "Turn on", on your own side.
    var hasTodayNote: Bool { showTurnOn && !others && !special && !flashOn && night.state != "out_of_bed" }
}

/// Keeps `TonightCards` up to date for as long as Tonight is on the screen, and hands it to the cards. Everything is
/// read again on coming back to the tab or to the app.
struct TonightCardsLoader: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    let state: TonightState
    @State private var cards = TonightCards()

    /// What a reader depends on: when any of it changes, it starts over.
    private struct Turn: Hashable {
        var person = ""
        var on: Bool
        var every: Double = 0
        var also = ""
    }

    func body(content: Content) -> some View {
        let me = state.me.id, here = phase != .background
        let morning = Turn(person: me, on: here && state.mode == .me && state.betweenNights,
                           every: cards.morning.reviewing(me) ? 30 : 120)
        let pet = Turn(person: me, on: here && state.asksAboutPets, every: 300)
        // the hub's own "water is low" makes a job due at once
        let care = Turn(on: here, every: 900, also: state.snap.system?.hub?.waterOk.map { "\($0)" } ?? "")
        let today = Turn(person: me, on: here && state.hasTodayNote,
                         also: "\(Int(state.snap.now / 3600)) \(state.me.night.away != nil) \(cards.today.again)")
        content
            .environment(cards)
            .task(id: morning) { await keep(morning) { await cards.morning.load(me, model) } }
            .task(id: pet) { await keep(pet) { await cards.pet.load(me, model) } }
            .task(id: care) { await keep(care) { await cards.care.load(model) } }
            .task(id: today) { if today.on { await cards.today.load(me, state.snap, model) } }
            .task(id: here) { if here { await BedSideNaming.shared.refresh(model.api) } }
            .sensoryFeedback(.selection, trigger: cards.morning.feels)
            .sensoryFeedback(.success, trigger: cards.morning.applies + cards.pet.answers + cards.care.settled)
    }

    private func keep(_ turn: Turn, _ look: @MainActor () async -> Void) async {
        guard turn.on else { return }
        while !Task.isCancelled {
            await look()
            try? await Task.sleep(nanoseconds: UInt64(turn.every * 1_000_000_000))
        }
    }
}

extension TonightNotes {
    /// One of the notes that come before the pet question and the care job is up.
    static func urgent(_ state: TonightState, _ phones: PhonesInfo?) -> Bool {
        (state.mode == .me && showsPhones(phones)) || (!state.others && state.night.awayCheck != nil) || state.night.away != nil
    }
}

/// The last places among Tonight's notes: an open question about a pet, else a care job that is due.
struct TonightLateNotes: View {
    @Environment(TonightCards.self) private var cards
    let state: TonightState

    var body: some View {
        switch cards.lateNote(state) {
        case .pet: PetQuestionCard(person: state.me.id, desk: cards.pet).showWhole()
        case .care: CareTonight(desk: cards.care).showWhole()
        case nil: EmptyView()
        }
    }
}

/// The small word above a card's own title ("Review", "Today").
struct CardKicker: View {
    @Environment(\.palette) private var palette
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .textCase(.uppercase)
            .tracking(0.8)
            .foregroundStyle(palette.faint)
    }
}
