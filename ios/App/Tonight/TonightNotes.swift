import SwiftUI
import EmberKit

/// A water sensor turned the bed off: which one, what to check, and the way to turn the bed back on.
struct LeakNote: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let state: TonightState
    let hold: LeakHold

    private var whatToDo: String {
        hold.wet == true
            ? "It is still reading wet. Check around the mattress cover, hoses and hub for leaks, then dry the sensor before clearing this."
            : "Check around the mattress cover, hoses and hub to make sure everything is dry before turning the bed back on."
    }
    private var canClear: Bool { model.auth?.enabled != true || model.auth?.me?.role != "viewer" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Possible leak: both sides turned off").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text("\(hold.sensor ?? "") reported water at \(state.clock(hold.since)). \(whatToDo)")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("leak-text")
            }
            if canClear {
                BusyButton { await model.act("/api/leak/clear") } label: { busy in
                    Text(busy ? "Clearing…" : "I've checked, turn the bed back on")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!model.connected)
                .accessibilityIdentifier("leak-clear")
            } else {
                Note("An owner or sleeper needs to check the bed and clear this alert.")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bad.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.bad.opacity(0.55), lineWidth: 1))
        .asGroup("leak-note")
    }
}

/// At most one calm note at a time, the most important first: two phones sending for you, away (the morning's question
/// before the note), then the ones that are still to come here.
struct TonightNotes: View {
    let state: TonightState
    let phones: PhonesInfo?
    let reloadPhones: () async -> Void

    static func showsPhones(_ info: PhonesInfo?) -> Bool { info?.multiple == true && info?.priority == nil }

    var body: some View {
        // TODO(tonight-cards): SoloNote (first, above every other note)
        if let phones, state.mode == .me, TonightNotes.showsPhones(phones) {
            TwoPhonesNote(person: state.me.id, info: phones, now: state.snap.now, reload: reloadPhones).showWhole()
        } else if !state.others, let question = state.night.awayCheck {
            AwayQuestion(state: state, question: question)
        } else if let away = state.night.away {
            AwayNote(state: state, away: away).showWhole()
        }
        // TODO(tonight-cards): PetQuestion (else, on "Me" and out of bed)
        // TODO(tonight-cards): CareTonight (else)
    }
}

/// Two or more phones reported for you in the last day, and none was picked to listen to.
struct TwoPhonesNote: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let person: String
    let info: PhonesInfo
    let now: Double
    let reload: () async -> Void
    @State private var busy = false

    var body: some View {
        let phones = info.phones ?? []
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(phones.count == 2 ? "Two phones are sending for you" : "\(phones.count) phones are sending for you")
                    .font(.body.weight(.medium))
                Text("They can disagree about whether you're home. Sign one out, or pick the one to listen to.")
                    .font(.subheadline).foregroundStyle(palette.mute)
            }
            .fixedSize(horizontal: false, vertical: true)
            ForEach(phones) { phone in
                RowLine()
                VStack(alignment: .leading, spacing: 8) {
                    (Text(name(phone) ?? "Phone")
                        + Text(" · \(phone.id == info.this ? "this phone · " : "")last seen \(Fmt.ago(max(0, now - (phone.seen ?? now))))")
                            .foregroundStyle(palette.mute))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    FlowRow(spacing: 8, lineSpacing: 8) {
                        Button("Use this one") {
                            doing("Listening to \(name(phone) ?? "that phone").") {
                                _ = try await model.api.json("PUT", "/api/people/\(person)/phone-priority", body: ["id": .string(phone.id)])
                            }
                        }
                        .accessibilityLabel("Use this one, \(name(phone) ?? "Phone")")
                        .accessibilityIdentifier("phone-use-\(phone.id)")
                        if phone.id != info.this && !phone.id.hasPrefix("dev:") {
                            Button("Sign out") {
                                doing("Signed out \(name(phone) ?? "that phone").") {
                                    _ = try await model.api.json("DELETE", "/api/auth/me/sessions/\(phone.id)")
                                }
                            }
                            .accessibilityLabel("Sign out, \(name(phone) ?? "Phone")")
                            .accessibilityIdentifier("phone-out-\(phone.id)")
                        }
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(busy)
                }
            }
        }
        .card(palette)
        .asGroup("two-phones-note")
    }

    private func name(_ phone: ReportedPhone) -> String? { phone.device.flatMap { $0.isEmpty ? nil : $0 } }

    private func doing(_ done: String, _ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                try await work()
                model.say(done)
                await reload()
            } catch {
                model.say(error.localizedDescription)
            }
            busy = false
        }
    }
}

/// The morning question, when the bed saw nobody on your side (or you are marked away and it saw you).
struct AwayQuestion: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let state: TonightState
    let question: AwayCheck

    var body: some View {
        let away = question.kind == "away"
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 4) {
                Text(away ? "Were you away \(day) night? Your side looked empty."
                     : "Welcome back? You're marked away, but it looks like you slept on your side \(day) night.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                Tip(text: away
                    ? "\(question.why ?? ""). If you were away, that night won't be used when Autopilot works out your best temperatures."
                    : "\(question.why ?? "").", label: "Why are you asking?")
            }
            FlowRow(spacing: 8, lineSpacing: 8) {
                if away {
                    choice("Away a few days", "away")
                    choice("Just that night", "night")
                    choice("I was home", "home")
                } else {
                    choice("Yes, I'm back", "back")
                    choice("Still away", "still")
                }
            }
            .buttonStyle(PillButtonStyle())
        }
        .card(palette)
        .asGroup("away-question")
    }

    private func choice(_ label: String, _ answer: String) -> some View {
        Button(label) {
            let path = "\(state.basePath)/away-check", night = question.night ?? ""
            Task { await model.act(path, ["night": .string(night), "answer": .string(answer)]) }
        }
        .accessibilityIdentifier("away-answer-\(answer)")
    }

    /// "Tuesday", from the night's date.
    private var day: String {
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = "yyyy-MM-dd"
        guard let date = question.night.flatMap(parse.date(from:)) else { return "that" }
        let out = DateFormatter()
        out.setLocalizedDateFormatFromTemplate("EEEE")
        return out.string(from: date)
    }
}

/// "You're away until …" with the way back.
struct AwayNote: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let state: TonightState
    let away: AwayState

    var body: some View {
        let name = state.target.name, others = state.others
        VStack(alignment: .leading, spacing: 12) {
            Text("\(others ? "\(name) is" : "You're") away\(until). \(others ? "Their" : "Your") side stays off and Autopilot's learning waits. Getting into bed (or using the dial) counts as back.")
                .font(.subheadline).foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("away-text")
            if !others || state.isOwner {
                Button(others ? "\(name)'s back" : "I'm back") {
                    let path = "\(state.basePath)/away"
                    Task { await model.act(path, ["away": false]) }
                }
                .buttonStyle(PillButtonStyle())
                .accessibilityIdentifier("away-back")
            }
        }
        .card(palette)
        .asGroup("away-note")
    }

    private var until: String {
        guard let ts = away.until, ts != 0 else { return "" }
        let f = DateFormatter()
        f.timeZone = state.snap.tz.flatMap { TimeZone(identifier: $0) } ?? .current
        f.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return " until \(f.string(from: Date(timeIntervalSince1970: ts)))"
    }
}
