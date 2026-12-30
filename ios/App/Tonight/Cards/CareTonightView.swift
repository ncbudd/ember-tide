import SwiftUI
import Observation
import EmberKit

/// Fetches `/api/care` and runs "Done" / "Remind me next week" actions (matching `useCare` and `useCareActions` in
/// `web/src/components/Care.tsx`).
@MainActor @Observable
final class CareLoader {
    static let changedNotification = Notification.Name("EmberTideCareChanged")

    private(set) var care: CareData?
    private(set) var failed = false

    var dueNow: [CareTask] {
        (care?.tasks ?? []).filter { $0.dueNow == true }
    }

    func load(using api: APIClient) async {
        do {
            let data = try await api.get("/api/care", as: CareData.self)
            guard !Task.isCancelled else { return }
            care = data
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    func markDone(_ task: CareTask, on date: String? = nil, model: AppModel) async {
        var body: [String: JSONValue] = [:]
        if let date { body["on"] = .string(date) }
        await run(model: model, ok: "Marked as done.") {
            _ = try await model.api.json("POST", "/api/care/\(task.id)/done", body: .object(body))
        }
    }

    func snooze(_ task: CareTask, model: AppModel) async {
        await run(model: model, ok: "OK, I'll remind you next week.") {
            _ = try await model.api.json("POST", "/api/care/\(task.id)/snooze", body: [:])
        }
    }

    private func run(model: AppModel, ok: String, work: () async throws -> Void) async {
        do {
            try await work()
            model.say(ok)
            await load(using: model.api)
            NotificationCenter.default.post(name: Self.changedNotification, object: nil)
        } catch {
            let msg = error.localizedDescription
            model.say(msg.isEmpty ? "That didn't work." : msg)
        }
    }
}

/// Tonight: one calm line, only when a care job is due or overdue (and not put off), never while a night is running.
/// Matches `CareTonight` in `web/src/components/Care.tsx`.
struct CareTonightView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let running: Bool

    @State private var loader = CareLoader()

    var body: some View {
        Group {
            if !running && !loader.dueNow.isEmpty {
                CareTonightCardBody(loader: loader)
            }
        }
        .task {
            while !Task.isCancelled {
                await loader.load(using: model.api)
                try? await Task.sleep(nanoseconds: 900_000_000_000)
            }
        }
        .onChange(of: model.snapshot?.system?.hub?.waterOk) { _, _ in
            Task { await loader.load(using: model.api) }
        }
        .onChange(of: scenePhase) { _, now in
            if now == .active { Task { await loader.load(using: model.api) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: CareLoader.changedNotification)) { _ in
            Task { await loader.load(using: model.api) }
        }
    }
}

/// The card body of `CareTonight`, shared with `TonightSecondaryNotes`.
struct CareTonightCardBody: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let loader: CareLoader

    var body: some View {
        let due = loader.dueNow
        if let first = due.first {
            SayAndDo {
                VStack(alignment: .leading, spacing: 2) {
                    (Text(first.title).font(.subheadline.weight(.semibold)).foregroundStyle(palette.text)
                        + (due.count > 1
                           ? Text(" · and \(due.count - 1) more").font(.footnote).foregroundStyle(palette.mute)
                           : Text("")))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("care-tonight-title")
                    if let status = first.statusText, !status.isEmpty {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(palette.mute)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("care-tonight-status")
                    }
                }
            } buttons: {
                FlowRow(spacing: 8, lineSpacing: 8) {
                    BusyButton { await loader.markDone(first, model: model) } label: { _ in Text("Done") }
                        .buttonStyle(PillButtonStyle())
                        .accessibilityIdentifier("care-tonight-done")
                    BusyButton { await loader.snooze(first, model: model) } label: { _ in Text("Later") }
                        .buttonStyle(PillButtonStyle())
                        .accessibilityLabel("Remind me next week")
                        .accessibilityIdentifier("care-tonight-later")
                }
            }
            .card(palette)
            .asGroup("care-tonight")
        }
    }
}
