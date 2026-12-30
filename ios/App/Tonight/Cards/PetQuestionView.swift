import SwiftUI
import Observation
import EmberKit

/// Holds the open pet question for one person (`GET /api/people/{id}/pet-question`) and handles answering it.
@MainActor @Observable
final class PetQuestionLoader {
    private(set) var question: PetQuestionData?
    private(set) var done: String?
    private(set) var busy = false
    private(set) var error: String?
    @ObservationIgnored private var clearTask: Task<Void, Never>?

    var isShowing: Bool { done != nil || question != nil }

    func filteredQuestion(start: Double?, end: Double?) -> PetQuestionData? {
        guard let q = question else { return nil }
        if let start, let end, (q.end ?? q.start) < start || q.start > end { return nil }
        return q
    }

    func reset() {
        question = nil
        done = nil
        error = nil
        clearTask?.cancel()
        clearTask = nil
    }

    func load(person: String, using api: APIClient) async {
        do {
            let json = try await api.json("GET", "/api/people/\(person)/pet-question")
            guard !Task.isCancelled else { return }
            question = json.isNull ? nil : PetQuestionData(json)
        } catch {
            // offline: try later
        }
    }

    func answer(_ choice: PetQuestionChoice, for q: PetQuestionData, person: String, using api: APIClient,
                onAnswered: (() -> Void)? = nil) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let body: JSONValue = [
                "answer": .string(choice.answer),
                "pet": choice.pet.map(JSONValue.string) ?? .null,
            ]
            let res = try await api.json("POST", "/api/people/\(person)/pet-question/\(q.id)", body: body)
            done = res["text"].string ?? "Thanks."
            question = nil
            onAnswered?()
            clearTask?.cancel()
            clearTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if !Task.isCancelled { self?.done = nil }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// "Was Biscuit on the bed around 12:40 AM–1:10 AM?" — the one open question for this person, with big answers.
/// Shown on Tonight (and reusable on Sleep). Nothing when there is no question. Matches `web/src/components/PetQuestion.tsx`.
struct PetQuestionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let person: String
    var start: Double?
    var end: Double?
    var onAnswered: (() -> Void)?

    @State private var loader = PetQuestionLoader()

    var body: some View {
        PetQuestionCardBody(loader: loader, person: person, start: start, end: end, onAnswered: onAnswered)
            .task(id: person) {
                loader.reset()
                while !Task.isCancelled {
                    await loader.load(person: person, using: model.api)
                    try? await Task.sleep(nanoseconds: 300_000_000_000)
                }
            }
            .onChange(of: scenePhase) { _, now in
                if now == .active { Task { await loader.load(person: person, using: model.api) } }
            }
    }
}

/// Renders the current state of a `PetQuestionLoader` (either the confirmation text or the question card).
struct PetQuestionCardBody: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let loader: PetQuestionLoader
    let person: String
    var start: Double?
    var end: Double?
    var onAnswered: (() -> Void)?

    var body: some View {
        if let done = loader.done {
            Text(done)
                .font(.subheadline)
                .foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .card(palette)
                .accessibilityIdentifier("pet-question-done")
        } else if let q = loader.filteredQuestion(start: start, end: end) {
            VStack(alignment: .leading, spacing: 8) {
                Text("A quick question")
                    .font(.caption.weight(.medium))
                    .textCase(.uppercase)
                    .tracking(0.8)
                    .foregroundStyle(palette.faint)

                Text(q.title)
                    .font(.headline)
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pet-question-title")

                if !q.detail.isEmpty {
                    Text(q.detail)
                        .font(.footnote)
                        .foregroundStyle(palette.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 2)
                        .accessibilityIdentifier("pet-question-detail")
                }

                VStack(spacing: 8) {
                    ForEach(q.choices) { choice in
                        choiceButton(choice, for: q)
                    }
                }

                if let err = loader.error {
                    ErrorLine(text: "Couldn't save: \(err)")
                        .accessibilityIdentifier("pet-question-error")
                }
            }
            .card(palette)
            .asGroup("pet-question")
            .accessibilityLabel("A question about your pet")
        }
    }

    @ViewBuilder private func choiceButton(_ choice: PetQuestionChoice, for q: PetQuestionData) -> some View {
        let id = "pet-choice-\(choice.answer)" + (choice.pet.map { "-\($0)" } ?? "")
        if choice.answer == "yes" {
            Button(choice.label) {
                Task { await loader.answer(choice, for: q, person: person, using: model.api, onAnswered: onAnswered) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(loader.busy)
            .accessibilityIdentifier(id)
        } else {
            Button(choice.label) {
                Task { await loader.answer(choice, for: q, person: person, using: model.api, onAnswered: onAnswered) }
            }
            .buttonStyle(SoftButtonStyle())
            .disabled(loader.busy)
            .accessibilityIdentifier(id)
        }
    }
}

/// The lower-priority notes on Tonight (after TwoPhonesNote, AwayQuestion and AwayNote): shows an open PetQuestion
/// (on "Me" while out of bed) first, otherwise CareTonight (when no side's night is running). Also reports whether
/// this slot is active to `TonightNotePresence` so `TodayCardView` can quiet its suggestion line.
struct TonightSecondaryNotes: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let state: TonightState

    @State private var petLoader = PetQuestionLoader()
    @State private var careLoader = CareLoader()

    private var canShowPet: Bool { state.mode == .me && state.me.presence?.present != true }
    private var running: Bool {
        state.snap.people.contains { $0.night.state == "rhythm" || $0.night.state == "out_of_bed_hold" }
    }
    private var petShowing: Bool { canShowPet && petLoader.isShowing }
    private var careShowing: Bool { !petShowing && !running && !careLoader.dueNow.isEmpty }

    var body: some View {
        Group {
            if petShowing {
                PetQuestionCardBody(loader: petLoader, person: state.me.id)
                    .showWhole()
            } else if careShowing {
                CareTonightCardBody(loader: careLoader)
                    .showWhole()
            }
        }
        .onChange(of: state.me.id) { _, _ in
            petLoader.reset()
        }
        .task(id: "\(state.me.id)-\(canShowPet)") {
            guard canShowPet else { return }
            while !Task.isCancelled {
                await petLoader.load(person: state.me.id, using: model.api)
                try? await Task.sleep(nanoseconds: 300_000_000_000)
            }
        }
        .task(id: running) {
            while !Task.isCancelled {
                await careLoader.load(using: model.api)
                try? await Task.sleep(nanoseconds: 900_000_000_000)
            }
        }
        .onChange(of: state.snap.system?.hub?.waterOk) { _, _ in
            Task { await careLoader.load(using: model.api) }
        }
        .onChange(of: scenePhase) { _, now in
            guard now == .active else { return }
            if canShowPet { Task { await petLoader.load(person: state.me.id, using: model.api) } }
            Task { await careLoader.load(using: model.api) }
        }
        .onReceive(NotificationCenter.default.publisher(for: CareLoader.changedNotification)) { _ in
            Task { await careLoader.load(using: model.api) }
        }
        .onAppear {
            TonightNotePresence.shared.secondarySlotMounted = true
            TonightNotePresence.shared.secondaryShowing = petShowing || careShowing
        }
        .onDisappear {
            TonightNotePresence.shared.secondarySlotMounted = false
            TonightNotePresence.shared.secondaryShowing = false
        }
        .onChange(of: petShowing || careShowing, initial: true) { _, now in
            TonightNotePresence.shared.secondaryShowing = now
        }
    }
}
