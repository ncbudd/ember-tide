import SwiftUI
import Observation
import EmberKit

/// The bed's care jobs (`GET /api/care`), as far as Tonight needs them: the ones due now.
@MainActor @Observable
final class CareDesk {
    struct Job: Hashable, Identifiable {
        let id: String
        let title: String
        let status: String
    }

    private(set) var dueNow: [Job] = []
    /// Goes up with every job marked done or put off.
    private(set) var settled = 0

    func load(_ model: AppModel) async {
        guard let answer = try? await model.api.json("GET", "/api/care"), !Task.isCancelled else { return }
        dueNow = (answer["tasks"].array ?? []).compactMap { t in
            guard t["due_now"].bool == true, let id = t["id"].string else { return nil }
            return Job(id: id, title: t["title"].string ?? "", status: t["status_text"].string ?? "")
        }
    }

    func done(_ job: Job, _ model: AppModel) async { await run(job, "done", saying: "Marked as done.", model) }
    func later(_ job: Job, _ model: AppModel) async { await run(job, "snooze", saying: "OK, I'll remind you next week.", model) }

    private func run(_ job: Job, _ what: String, saying: String, _ model: AppModel) async {
        do {
            _ = try await model.api.json("POST", "/api/care/\(job.id)/\(what)", body: [:])
            model.say(saying)
            settled += 1
        } catch {
            model.say(error.localizedDescription)
            return
        }
        await load(model)
    }
}

/// One calm line, only when a care job is due (and not put off). Like `CareTonight` in `web/src/components/Care.tsx`.
struct CareTonight: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let desk: CareDesk

    var body: some View {
        if let job = desk.dueNow.first {
            SayAndDo {
                VStack(alignment: .leading, spacing: 2) {
                    (Text(job.title).font(.subheadline.weight(.semibold))
                        + Text(desk.dueNow.count > 1 ? " · and \(desk.dueNow.count - 1) more" : "")
                            .font(.footnote).foregroundStyle(palette.mute))
                        .accessibilityIdentifier("care-title")
                    Text(job.status).font(.footnote).foregroundStyle(palette.mute)
                        .accessibilityIdentifier("care-status")
                }
                .fixedSize(horizontal: false, vertical: true)
            } buttons: {
                FlowRow(spacing: 8, lineSpacing: 8) {
                    BusyButton { await desk.done(job, model) } label: { _ in Text("Done") }
                        .accessibilityIdentifier("care-done")
                    BusyButton { await desk.later(job, model) } label: { _ in Text("Later") }
                        .accessibilityLabel("Remind me next week")
                        .accessibilityIdentifier("care-later")
                }
                .buttonStyle(PillButtonStyle())
                .layoutPriority(1)                         // side by side: the words wrap before they do
            }
            .id(job.id)                                    // the next job's buttons are not the last one's, still busy
            .card(palette)
            .asGroup("care-tonight")
        }
    }
}
