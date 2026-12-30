import UIKit
import EmberKit

// How the Rhythm tab's edits (`RhythmEdits`, in EmberKit) reach the server and the person.

extension AppModel {
    func makeRhythmEdits() -> RhythmEdits {
        let api = self.api
        return RhythmEdits(link: .init(
            read: { person in
                let hold = BackgroundHold("read-rhythm")                  // an edit may be waiting for it
                defer { hold.end() }
                let answer = try await api.json("GET", "/api/people/\(person)/rhythms")
                guard let list = answer.array else { throw APIError("the server's answer couldn't be read", write: false) }
                return list.compactMap { Rhythm($0) }
            },
            save: { person, rhythm in
                let hold = BackgroundHold("save-rhythm")
                defer { hold.end() }
                _ = try await api.data("PUT", "/api/people/\(person)/rhythms/\(rhythm.id)", body: rhythm.json)
            },
            refused: { error in
                guard let status = (error as? APIError)?.status else { return false }
                return [400, 403, 404, 422].contains(status)
            },
            saved: { [weak self] in self?.say("Saved") },
            failed: { [weak self] person, why in
                // on the tab itself a line stays until it is put right (`NotSavedBar`)
                guard let self, !(self.tab == .rhythm && self.meId == person) else { return }
                self.say("Couldn't save: \(why)")
            }))
    }
}

/// Asks iOS for a little time, so a save on its way can finish after the app is put away.
@MainActor
private final class BackgroundHold {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
