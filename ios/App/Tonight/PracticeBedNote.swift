import SwiftUI
import EmberKit

/// For the owner, in the daytime: this is still the practice bed (or the saved one can't be used).
struct PracticeBedNote: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let driver: String?
    @State private var movingIn = false

    private var sim: Bool { driver == "sim" }

    var body: some View {
        if model.auth?.demo != true, model.isOwner || model.auth?.enabled != true, sim || driver == "none" {
            VStack(alignment: .leading, spacing: 12) {
                Group {
                    if sim {
                        Text("This is a practice bed.").fontWeight(.medium) + Text(" Nothing here moves your real one yet.")
                    } else {
                        Text("Your bed needs connecting again.").fontWeight(.medium)
                    }
                }
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                FlowRow(spacing: 8, lineSpacing: 8) {
                    if sim {
                        Button("I'm moving from my phone") { movingIn = true }
                            .buttonStyle(PillButtonStyle())
                            .accessibilityIdentifier("practice-move-in")
                    }
                    if let studio = URL(string: model.session.server + "/studio/hub#bed") {
                        // Studio is a web page: it opens in the browser
                        Link("Connect your bed", destination: studio)
                            .buttonStyle(PillButtonStyle(filled: true))
                            .accessibilityHint("Opens Studio in the browser")
                            .accessibilityIdentifier("practice-connect")
                    }
                }
            }
            .card(palette)
            .asGroup("practice-bed-note")
            .sheet(isPresented: $movingIn) {
                MoveInSheet().environment(model).environment(\.palette, palette)
                    .presentationDetents([.fraction(0.68), .large])
            }
        }
    }
}

/// "I'm moving from my phone": the code that lets the app without a server hand its bed, plan and nights to this
/// server. The server starts again once everything is there; this waits for it and closes.
struct MoveInSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var move: MoveInState?
    @State private var problem: String?
    @State private var arrived = false
    /// The last move this server knew when the sheet opened.
    @State private var before: Double?
    @State private var asked = false

    var body: some View {
        SheetFrame(title: arrived ? "Everything arrived" : "Moving from your phone") {
            if arrived {
                Text("Your plan and nights are here. Opening with your bed…")
                    .font(.body).foregroundStyle(palette.mute)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    step(1, Text("On your phone, open the Ember & Tide app that you use without a server."))
                    step(2, Text("Go to ") + bold("Settings") + Text(", ") + bold("Your bed") + Text(", ") + bold("Move to a server") + Text("."))
                    step(3, Text("Type this code there:"))
                }
                if let move {
                    if let code = move.code, !code.isEmpty {
                        Text(code)
                            .font(.largeTitle.weight(.medium)).monospaced()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                            .background(palette.surf, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                            .textSelection(.enabled)
                            .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
                            .accessibilityIdentifier("move-in-code")
                        Note("Good for \(max(1, Int(((move.leftS ?? 0) / 60).rounded()))) minutes, once. "
                             + (homeAddress.map { "This server's address is \($0)." }
                                ?? "Your phone looks for this server by itself. Both have to be on your home network."))
                    } else {
                        Button("Show a new code") { Task { await ask() } }
                            .buttonStyle(PrimaryButtonStyle())
                            .accessibilityIdentifier("move-in-new-code")
                    }
                }
            }
            if let problem { ErrorLine(text: problem) }
            Button(arrived ? "Close" : "Not now") { dismiss() }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("move-in-close")
        }
        .presentationDragIndicator(.visible)
        .task { await ask() }
        .task(id: arrived) { if arrived { await openAgain() } else { await watch() } }
    }

    private func step(_ n: Int, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n).").monospacedDigit().foregroundStyle(palette.mute)
            text.fixedSize(horizontal: false, vertical: true)
        }
        .font(.body)
        .accessibilityElement(children: .combine)
    }
    private func bold(_ s: String) -> Text { Text(s).fontWeight(.semibold) }

    private func ask() async {
        problem = nil
        do {
            let x = try await model.api.post("/api/move/code", as: MoveInState.self)
            if !asked { before = x.done?.at; asked = true }
            move = x
        } catch { problem = error.localizedDescription }
    }

    private func watch() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            // while it starts again nothing answers; the next look finds it
            guard !Task.isCancelled, let x = try? await model.api.get("/api/move", as: MoveInState.self) else { continue }
            if asked, let at = x.done?.at, before != at { arrived = true; return }
            move = x
        }
    }

    private func openAgain() async {
        try? await Task.sleep(nanoseconds: 3_500_000_000)
        for _ in 0..<40 {
            if Task.isCancelled { return }
            if let h = try? await model.api.health(at: model.session.server), h.ok == true {
                await model.probe()
                await model.refresh()
                dismiss()
                return
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        if !Task.isCancelled { problem = "Everything arrived, but the server isn't back yet. Open the app again in a minute." }
    }

    /// The server's address when it is a home one (the port only when it isn't the usual).
    private var homeAddress: String? {
        guard let url = URL(string: model.session.server), let host = url.host else { return nil }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts[0] == 10 || (parts[0] == 192 && parts[1] == 168)
                || (parts[0] == 172 && (16...31).contains(parts[1])) else { return nil }
        return url.port.map { $0 == 8790 ? host : "\(host):\($0)" } ?? host
    }
}
