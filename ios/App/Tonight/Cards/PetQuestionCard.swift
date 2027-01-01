import SwiftUI
import Observation
import EmberKit

/// The one open question about a pet for a person (`GET /api/people/{id}/pet-question`). The server words all of it: the
/// question, what made it ask, the pets' names on the answers, and the thanks.
struct PetQuestion: Hashable, Identifiable {
    struct Choice: Hashable, Identifiable {
        let answer: String                  // "yes" | "me" | "unsure"
        let pet: String?
        let label: String
        var id: String { answer + (pet ?? "") }
    }

    let id: String
    let title: String
    let detail: String
    let choices: [Choice]

    init?(_ json: JSONValue) {
        guard let id = json["id"].string, let title = json["title"].string else { return nil }
        self.id = id
        self.title = title
        detail = json["detail"].string ?? ""
        choices = (json["choices"].array ?? []).compactMap { c in
            guard let answer = c["answer"].string, let label = c["label"].string else { return nil }
            return Choice(answer: answer, pet: c["pet"].string, label: label)
        }
    }
}

@MainActor @Observable
final class PetQuestionDesk {
    private(set) var question: PetQuestion?
    /// The server's thanks, for a few seconds after an answer.
    private(set) var said: String?
    private(set) var problem: String?
    private(set) var busy = false
    /// Goes up with every answer that was saved.
    private(set) var answers = 0
    private var person = ""
    /// Answered here: a reading that was already on its way may still have the question.
    @ObservationIgnored private var answered: Set<String> = []
    @ObservationIgnored private var quiet: Task<Void, Never>?

    func shows(for person: String) -> Bool { person == self.person && (said != nil || question != nil) }

    func load(_ person: String, _ model: AppModel) async {
        if person != self.person {
            quiet?.cancel()
            self.person = person
            (question, said, problem) = (nil, nil, nil)
        }
        guard let answer = try? await model.api.json("GET", "/api/people/\(person)/pet-question"),
              !Task.isCancelled, person == self.person else { return }
        let next = PetQuestion(answer).flatMap { answered.contains($0.id) ? nil : $0 }
        if next?.id != question?.id { problem = nil }
        question = next
        if next == nil { clearPushed() }
    }

    /// Nothing left to answer: the notifications that asked it go too (`web/src/petPush.ts`).
    private func clearPushed() { PushDesk.shared.clear(["pet_question", "pet_live"]) }

    func answer(_ choice: PetQuestion.Choice, _ model: AppModel) async {
        guard !busy, let asked = question else { return }
        let person = self.person
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let r = try await model.api.json("POST", "/api/people/\(person)/pet-question/\(asked.id)",
                                             body: ["answer": .string(choice.answer), "pet": choice.pet.map(JSONValue.string) ?? .null])
            answered.insert(asked.id)
            answers += 1
            clearPushed()
            guard person == self.person else { return }
            question = nil
            said = r["text"].string
            quiet?.cancel()
            quiet = Task {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if !Task.isCancelled { said = nil }
            }
        } catch {
            problem = "Couldn't save: \(error.localizedDescription)"
        }
    }
}

/// "Was Biscuit on the bed around 12:40 AM–1:10 AM?" with big answers. Like `web/src/components/PetQuestion.tsx`.
struct PetQuestionCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let person: String
    let desk: PetQuestionDesk

    var body: some View {
        if desk.shows(for: person) {
            if let said = desk.said {
                Text(said).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pet-said")
                    .card(palette)
            } else if let q = desk.question {
                asking(q)
            }
        }
    }

    private func asking(_ q: PetQuestion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                CardKicker("A quick question")
                Text(q.title).font(.headline).accessibilityIdentifier("pet-title")
                if !q.detail.isEmpty {
                    Text(q.detail).font(.footnote).foregroundStyle(palette.mute).accessibilityIdentifier("pet-detail")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let problem = desk.problem {
                ErrorLine(text: problem)                   // above the answers: below them it can be under the controls
            }
            ForEach(q.choices) { choice in
                let button = Button { Task { await desk.answer(choice, model) } } label: {
                    Text(choice.label).multilineTextAlignment(.center).padding(.horizontal, 12).padding(.vertical, 8)
                }
                .accessibilityIdentifier("pet-\(choice.answer)")
                if choice.answer == "yes" { button.buttonStyle(PrimaryButtonStyle()) } else { button.buttonStyle(SoftButtonStyle()) }
            }
            .disabled(desk.busy)
        }
        .card(palette)
        .asGroup("pet-question")
        .accessibilityLabel("A question about your pet")
    }
}

/// The question for a screen other than Tonight (the web app also asks it at the top of Sleep): it looks by itself.
struct PetQuestionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    let person: String
    @State private var desk = PetQuestionDesk()

    private struct Turn: Hashable { var person: String; var here: Bool }

    var body: some View {
        // a stack is there also while it is empty; nothing at all would never start looking
        VStack(spacing: 0) { PetQuestionCard(person: person, desk: desk) }
            .sensoryFeedback(.success, trigger: desk.answers)
            .task(id: Turn(person: person, here: phase != .background)) {
                guard phase != .background else { return }
                while !Task.isCancelled {
                    await desk.load(person, model)
                    try? await Task.sleep(nanoseconds: 300_000_000_000)
                }
            }
    }
}
