import SwiftUI
import EmberKit

/// The Sleep tab: a night with its summary and charts, its review with tonight's suggestions, and the history.
struct SleepView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let me = model.me, let snap = model.snapshot {
            SleepHome(me: me, snap: snap, book: SleepBook(person: me.id, api: model.api)).id(me.id)
        } else {
            Screen(title: "Sleep") { EmptyView() }
        }
    }
}

private struct SleepHome: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    let me: PersonView
    let snap: Snapshot
    @State private var book: SleepBook
    @State private var part = SleepPart.night
    @State private var opened: OpenedNight?
    /// Goes up with every return to this tab, so the history and the review are read again too.
    @State private var visit = 0
    /// The open question about a pet, asked here as well as on Tonight.
    @State private var pet = PetQuestionDesk()

    init(me: PersonView, snap: Snapshot, book: SleepBook) {
        self.me = me
        self.snap = snap
        _book = State(initialValue: book)
    }

    private var driver: String? { snap.system?.driver }

    var body: some View {
        Screen(title: "Sleep") {
            PetQuestionCard(person: me.id, desk: pet)
            Choice(options: [(.night, "Night"), (.review, "Review"), (.history, "History")], selection: $part)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Sleep sections")
            switch part {
            case .night: nightPart
            case .review: reviewPart
            case .history:
                SleepHistoryPart(person: me.id, visit: visit) { date, nights in opened = OpenedNight(date: date, nights: nights) }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            visit += 1
            await book.refresh(driver: driver)
        }
        .navigationDestination(item: $opened) { SleepNightPage(opened: $0, me: me, book: book) }
        .sensoryFeedback(.selection, trigger: part)
        .sensoryFeedback(.selection, trigger: book.date)
        .sensoryFeedback(.success, trigger: pet.answers)
        // read again with every return to this tab: it may have been answered on Tonight
        .task(id: visit) { await pet.load(me.id, model) }
        .onAppear {
            visit += 1
            Task { await book.refresh(driver: driver) }
        }
        .onChange(of: phase) { _, now in
            guard now == .active else { return }
            visit += 1
            Task { await book.refresh(driver: driver) }
        }
        .onChange(of: part) { Task { await book.refresh(driver: driver) } }
        // every two minutes while the night goes on, or while the bed's maker still records one that is over here
        // (its stages can arrive any moment)
        .onChange(of: Int(snap.now / 120)) {
            let n = book.open.night
            if n?.inProgress == true || (n?.date == book.date && n?.makerRecording != nil) { Task { await book.refreshIfIdle(driver: driver) } }
        }
        .onChange(of: model.sleepJump, initial: true) { _, jump in
            guard let jump else { return }
            model.sleepJump = nil
            opened = nil
            part = jump.part
            if let night = jump.night { book.pick(night, driver: driver) }
        }
    }

    // MARK: Night

    private var nightPart: some View {
        let list = book.nights ?? []
        let at = list.firstIndex { $0.date == book.date }
        return VStack(alignment: .leading, spacing: 14) {
            if !list.isEmpty || (book.nights == nil && !book.failed) {
                SleepDayNav(night: book.open.night ?? (book.open.failed ? book.night(book.date) : nil), older: at.flatMap { list.dropFirst($0 + 1).first?.date },
                            newer: at.flatMap { $0 > 0 ? list[$0 - 1].date : nil }) { book.pick($0, driver: driver) }
            }
            if list.count > 1 {
                SleepWeekStrip(nights: Array(list.prefix(7).reversed()), open: book.open.night, date: book.date) { book.pick($0, driver: driver) }
            }
            if book.open.night == nil, !book.open.failed || book.nights == nil {
                if book.failed && book.nights == nil, let why = book.refused {
                    Note(why).accessibilityIdentifier("sleep-refused")
                } else if book.failed && book.nights == nil {
                    SleepRetry("Couldn't load your nights right now.") { await book.refresh(driver: driver) }
                } else if book.nights?.isEmpty == true {
                    Note("No nights recorded yet.")
                } else {
                    Note("Loading…")
                }
            } else {
                SleepNightContent(state: book.open, me: me, snap: snap, pets: book.pets) { await book.refresh(driver: driver) }
            }
        }
    }

    // MARK: Review

    private var reviewPart: some View {
        let over = (book.nights ?? []).filter { $0.inProgress != true }
        let date = book.reviewDate
        let at = over.firstIndex { $0.date == date }
        var newer: String?
        if let at {
            newer = at > 0 ? over[at - 1].date : nil
        } else if let date {
            newer = over.last(where: { $0.date > date })?.date      // opened from further back: the arrow leads into the loaded nights
        }
        return SleepReviewPart(
            person: me.id, date: date, label: book.night(date)?.label ?? date.map { SleepTimes.day($0) } ?? "Last night", visit: visit,
            older: at.flatMap { over.dropFirst($0 + 1).first?.date }, newer: newer
        ) { book.pick($0, driver: driver) }
    }
}

/// A night opened from the history, and the nights before and after it there.
struct OpenedNight: Hashable, Identifiable {
    var date: String
    var nights: [SleepNight]
    var id: String { date }
}

/// One night from the history, on a page of its own: its review first, the night itself one tap away.
private struct SleepNightPage: View {
    @Environment(AppModel.self) private var model
    let me: PersonView
    let nights: [SleepNight]
    let pets: [SleepPet]
    @State private var date: String
    @State private var part = SleepPart.review
    @State private var state: SleepNightState

    init(opened: OpenedNight, me: PersonView, book: SleepBook) {
        self.me = me
        nights = opened.nights.filter(\.canOpen)
        pets = book.pets
        _date = State(initialValue: opened.date)
        _state = State(initialValue: SleepNightState(person: me.id, api: book.api))
    }

    private var at: Int? { nights.firstIndex { $0.date == date } }
    private var older: String? { at.flatMap { nights.dropFirst($0 + 1).first?.date } }
    private var newer: String? { at.flatMap { $0 > 0 ? nights[$0 - 1].date : nil } }
    private var label: String { nights.first { $0.date == date }?.label ?? SleepTimes.day(date) }

    var body: some View {
        Page(title: label) {
            Choice(options: [(.night, "Night"), (.review, "Review")], selection: $part)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Sleep sections")
            if part == .review {
                SleepReviewPart(person: me.id, date: date, label: label, visit: 0, older: older, newer: newer) { date = $0 }
            } else if let snap = model.snapshot {
                SleepDayNav(night: state.night ?? (state.failed ? nights.first { $0.date == date } : nil), older: older, newer: newer) { date = $0 }
                if state.night == nil && !state.failed {
                    Note("Loading…")
                } else {
                    SleepNightContent(state: state, me: model.me ?? me, snap: snap, pets: pets) { await read() }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .sensoryFeedback(.selection, trigger: date)
        .task(id: "\(date) \(part)") { if part == .night { await read() } }
    }

    private func read() async { await state.show(date, driver: model.snapshot?.system?.driver) }
}

/// Something could not be fetched: said in a line, with a way to try again.
struct SleepRetry: View {
    let text: String
    let again: () async -> Void
    init(_ text: String, again: @escaping () async -> Void) {
        self.text = text
        self.again = again
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Note(text).accessibilityIdentifier("sleep-error")
            BusyButton(action: again) { _ in Text("Try again") }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("sleep-retry")
        }
    }
}
