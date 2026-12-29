import SwiftUI
import EmberKit

// MARK: The plan

/// What is still to come tonight, one line per phase, with a line above it when something is being waited for.
struct PlanList: View {
    @Environment(\.palette) private var palette
    let state: TonightState
    @ScaledMetric(relativeTo: .subheadline) private var timeWidth: CGFloat = 72

    var body: some View {
        let n = state.night
        VStack(alignment: .leading, spacing: 0) {
            RowLine()
            if n.state == "waiting" { note(waiting, id: "plan-waiting") }
            if state.mode == .both {
                note("\(state.others ? "\(state.target.name)'s" : "Your") plan · tap a side above to switch", id: "plan-whose")
            }
            if n.away == nil && n.state == "away" {
                note("Waiting until \(state.others ? "\(state.target.name) is" : "you're") home", id: "plan-not-home")
            }
            let ahead = state.phasesAhead
            ForEach(ahead) { phase in
                row(phase, current: phase.id == n.phaseId)
                    .showWhole(ahead.prefix(2).contains { $0.id == phase.id })       // two rows, as on the web
                RowLine()
            }
            if let end = state.target.schedule?.end {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    time(state.clock(end))
                    Text("Off").font(.callout).foregroundStyle(palette.mute)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 11)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("plan-off")
                RowLine()
            }
        }
        .asGroup("tonight-plan")
    }

    private var waiting: String {
        let who = state.target
        if state.held { return "Waiting until \(state.others ? "\(who.name) has" : "you've") settled in." }
        if let s = who.presence?.startsInS {
            return "\(state.others ? "\(who.name)'s" : "You're") in bed. The night starts in about \(max(1, Int((s / 60).rounded(.up)))) min."
        }
        if who.schedule?.onPresence == false { return "The night starts at \(state.clock(who.schedule?.bedtime))." }
        var from = ""
        if let opens = who.schedule?.windowStart, state.snap.now < opens { from = ", from \(state.clock(opens))" }
        return "The night starts when \(state.others ? "\(who.name) gets" : "you get") into bed\(from)."
    }

    private func note(_ text: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text).font(.subheadline).foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 11)
                .accessibilityIdentifier(id)
            RowLine()
        }
    }

    private func time(_ text: String) -> some View {
        Text(text).font(.subheadline).monospacedDigit().foregroundStyle(palette.faint)
            .frame(width: timeWidth, alignment: .leading)
    }

    private func row(_ phase: PhaseView, current: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if current {
                Text("Now").font(.subheadline.weight(.medium)).foregroundStyle(palette.acc)
                    .frame(width: timeWidth, alignment: .leading)
            } else if phase.whenSettled == true {
                Text("When you settle").font(.caption).foregroundStyle(palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: timeWidth, alignment: .leading)
            } else {
                time(state.clock(phase.start))
            }
            Text(phase.name ?? "").font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let changed = phase.adjustedC {
                (Text(state.temp(changed)).font(.callout)
                    + Text("  usually \(state.temp(phase.tempC))").font(.caption).foregroundStyle(palette.mute))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
            } else {
                Text(state.temp(phase.tempC)).font(.callout).monospacedDigit()
            }
        }
        .foregroundStyle(current ? palette.text : palette.mute)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plan-\(phase.id)")
    }
}

// MARK: Getting up

/// In the morning (the wake phase, or lying in past the end): one big button to end the night, which asks once.
struct GettingUp: View {
    @Environment(\.palette) private var palette
    let state: TonightState
    @Binding var asking: Bool
    let onEnd: () -> Void

    var body: some View {
        if asking {
            EndNightQuestion(state: state, asking: $asking, onEnd: onEnd).card(palette)
        } else {
            Button("I'm up. End the night") { asking = true }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!state.connected)
                .accessibilityIdentifier("end-night")
        }
    }
}

struct EndNightQuestion: View {
    @Environment(\.palette) private var palette
    let state: TonightState
    @Binding var asking: Bool
    let onEnd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("End the night now?").font(.body)
                Text("\(state.others ? "\(state.target.name)'s" : "Your") side turns off.")
                    .font(.footnote).foregroundStyle(palette.mute)
            }
            HStack(spacing: 10) {
                Button("Cancel") { asking = false }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityIdentifier("end-cancel")
                Button("End the night", action: onEnd)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!state.connected)
                    .accessibilityIdentifier("end-confirm")
            }
        }
        .asGroup("end-question")
    }
}

// MARK: Tonight ⋯

/// Everything else you may want tonight, opened from the dock.
struct TonightSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let state: TonightState
    @Binding var askingEnd: Bool
    let onEnd: () -> Void

    /// One line of the sheet.
    private struct Item: Identifiable {
        let id: String
        let title: String
        let detail: String
        let action: () -> Void
    }

    var body: some View {
        let now = nowItems, notHere = notHereItems
        SheetFrame(title: "Tonight · \(state.target.name)") {
            if !state.others { feel }

            if !state.canAdjust {
                Note("\(state.target.name) hasn't shared control of their side. They can change that in Settings → Sharing.")
                    .accessibilityIdentifier("sheet-not-shared")
            }
            if askingEnd && state.canEnd && !state.morning {
                EndNightQuestion(state: state, asking: $askingEnd, onEnd: onEnd).card(palette)
            }
            if !now.isEmpty { rows(now) }

            if !notHere.isEmpty {
                SectionHeader("Not sleeping here?")
                rows(notHere)
            }

            // TODO(tonight-cards): GuestStart ("Guest mode · lend a side, or the whole bed", owner only)

            if !state.others {
                // TODO(settings-link): the Settings tab opens the page itself once it follows `settingJump`
                rows([Item(id: "sheet-settings", title: "Flash and Autopilot settings",
                           detail: "what the flash buttons do, and what Autopilot may change") {
                    dismiss()
                    model.openSetting("flash")
                }])
            }

            Button("Cancel") { dismiss() }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("sheet-cancel")
        }
        .presentationDragIndicator(.visible)
    }

    // MARK: How it feels

    private var feel: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("How does it feel right now?").font(.body)
                Text("This changes nothing now. Autopilot learns from it.")
                    .font(.footnote).foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
            FlowRow(spacing: 8, lineSpacing: 8) {
                feelButton("too_cold", "Too cold")
                feelButton("just_right", "Just right")
                feelButton("too_hot", "Too warm")
            }
        }
        .card(palette)
    }

    private func feelButton(_ key: String, _ label: String) -> some View {
        Button(label) {
            dismiss()
            let person = state.me.id
            Task {
                do {
                    _ = try await model.api.json("POST", "/api/people/\(person)/feel", body: ["feel": .string(key)])
                    model.say(key == "just_right" ? "Noted"
                              : "Noted. \(key == "too_hot" ? "Cooler" : "Warmer") is one tap away if you want it now.")
                } catch {
                    model.say("Couldn't save that")
                }
            }
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityIdentifier("feel-\(key)")
    }

    // MARK: The lines

    private var nowItems: [Item] {
        let n = state.night
        var items: [Item] = []
        if state.canAdjust && n.override != nil && n.targetC != nil {
            items.append(Item(id: "sheet-undo", title: "Undo the change", detail: "back to the rhythm") {
                run("adjust/clear")
            })
        }
        if state.canEnd && !state.morning && !askingEnd {
            items.append(Item(id: "sheet-end", title: "I'm up. End the night", detail: "\(state.whose) side turns off now") {
                askingEnd = true
            })
        }
        if state.canAdjust && n.started != true && (n.state == "waiting" || n.state == "away") {
            items.append(Item(id: "sheet-start", title: "Start the night now", detail: "for reading in bed") {
                run("tonight", ["action": "start_now"])
            })
        }
        if let early = state.earlyWake {
            items.append(Item(id: "sheet-wake-earlier", title: "Wake up earlier tonight",
                              detail: "early start at \(state.clock(early.start)) · warm wake from \(state.clock(early.wake - 30 * 60))") {
                run("context", ["wake": .number(early.wake), "wake_source": "calendar"])
            })
        }
        return items
    }

    /// Shortest to longest: an hour, tonight, a few days.
    private var notHereItems: [Item] {
        let n = state.night, name = state.target.name, whose = state.whose
        var items: [Item] = []
        if state.canAdjust {
            if n.state == "paused" {
                items.append(Item(id: "sheet-resume", title: "Resume now", detail: "paused until \(state.clock(n.pauseUntil))") {
                    run("tonight", ["action": "resume"])
                })
            } else {
                items.append(Item(id: "sheet-pause", title: "Pause for an hour",
                                  detail: "\(whose) side turns off, then back on by itself") {
                    run("tonight", ["action": "pause", "minutes": 60])
                })
            }
            if state.offNext {
                items.append(Item(id: "tonight-resume", title: "Undo off tonight", detail: "\(whose) side runs tonight as usual") {
                    run("tonight", ["action": "resume"],
                        saying: state.others ? "\(name)'s side runs tonight as usual." : "Your side runs tonight as usual.")
                })
            } else if n.skip == true {
                items.append(Item(id: "tonight-resume", title: "Turn \(whose) side back on", detail: "it's off for tonight") {
                    run("tonight", ["action": "resume"])
                })
            } else {
                items.append(Item(id: "tonight-skip", title: "Off tonight",
                                  detail: "\(whose) side stays off until tomorrow evening") {
                    run("tonight", ["action": "skip"],
                        saying: state.others ? "\(name)'s side stays off tonight." : "Your side stays off tonight.")
                })
            }
        }
        if !state.others || state.isOwner {
            if n.away != nil {
                items.append(Item(id: "sheet-back", title: state.others ? "\(name) is back" : "I'm back",
                                  detail: "\(whose) nights run again from now") {
                    run("away", ["away": false])
                })
            } else {
                items.append(Item(id: "sheet-away", title: "Away for a few days",
                                  detail: "\(whose) side stays off until \(state.others ? "marked back" : "you tap I'm back")") {
                    run("away", ["away": true], saying: state.others
                        ? "\(name) is marked away. Their side stays off until they're back."
                        : "You're marked away. Your side stays off until you're back.")
                })
            }
        }
        return items
    }

    private func rows(_ items: [Item]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                if i > 0 { RowLine() }
                Button(action: item.action) {
                    Row(item.title, detail: item.detail).padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(item.id)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(palette.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
    }

    /// Close the sheet and tell the server; a refusal replaces what was said.
    private func run(_ path: String, _ body: JSONValue = [:], saying: String? = nil) {
        dismiss()
        if let saying { model.say(saying) }
        let full = "\(state.basePath)/\(path)"
        Task { await model.act(full, body) }
    }
}
