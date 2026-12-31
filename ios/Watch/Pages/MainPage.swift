import SwiftUI
import EmberKit

/// Page 1: your side. Its name, what it is doing, one line for whatever matters most, the temperature with − and +,
/// and the power button. While there is no bed to show it says why.
struct MainPage: View {
    let bed: WatchBed
    let since: Int64
    /// This page is the one on the screen (the crown belongs to it).
    let front: Bool

    /// Tapping the number lets the crown change it for ten seconds.
    @State private var crown = false
    @State private var confirmOff = false
    @ScaledMetric(relativeTo: .title) private var big: CGFloat = 30

    var body: some View {
        if let snap = bed.snap {
            side(snap)
        } else {
            StandIn(bed: bed)
        }
    }

    private func side(_ snap: WatchLogic.Snap) -> some View {
        let me = snap.me
        let accent = WatchInk.person(me.color)
        let on = WatchLogic.isOn(me)
        let canDown = !bed.busy && (on ? WatchLogic.canStep(me, snap, pendingSteps: bed.pending, dir: -1)
                                       : WatchLogic.canPresetStep(me, snap, presetSteps: bed.preset, dir: -1))
        let canUp = !bed.busy && (on ? WatchLogic.canStep(me, snap, pendingSteps: bed.pending, dir: 1)
                                     : WatchLogic.canPresetStep(me, snap, presetSteps: bed.preset, dir: 1))
        let plan = WatchLogic.powerAction(me)
        let info = bed.infoLine(since: since)
        let shown = WatchLogic.shownTemp(me, pendingSteps: bed.pending, presetSteps: bed.preset, snap)
        return FixedPage { room in
            let h = room.height
            let round = min(h * 0.32, room.width * 0.27)
            VStack(spacing: 0) {
                Text(me.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .frame(height: h * 0.10)
                    .accessibilityIdentifier("watch-name")
                Text(WatchLogic.stateLine(me, snap, sinceFetchMs: since))
                    .font(.subheadline)
                    .foregroundStyle(WatchInk.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(height: h * 0.12)
                    .accessibilityIdentifier("watch-state")
                // one line for whatever matters most: a result, a problem, or the times (two short lines)
                ZStack {
                    if let info {
                        Text(info.text)
                            .font(.caption)
                            .foregroundStyle(info.tone == .accent ? accent : info.tone == .problem ? WatchInk.problem : WatchInk.mute)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)
                            .accessibilityIdentifier("watch-info")
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: h * 0.20)
                // the temperature: a big number, − and +; tap the number to use the crown (only while the side is on)
                HStack(spacing: 2) {
                    StepButton(sign: "−", spoken: BedAction.cooler.title, side: round) { bed.nudge(-1) }
                        .disabled(!canDown)
                        .accessibilityIdentifier("watch-cooler")
                    Button {
                        crown.toggle()
                    } label: {
                        VStack(spacing: -2) {
                            Text(shown)
                                .font(.system(size: big, weight: .medium, design: .rounded))
                                .foregroundStyle(on ? accent : WatchInk.mute.opacity(0.8))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            if !on {
                                Text("Off").font(.caption).foregroundStyle(WatchInk.mute).lineLimit(1)
                            } else if crown {
                                Text("Turn the crown").font(.caption).foregroundStyle(WatchInk.mute).lineLimit(1)
                                    .fixedSize()
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!on)
                    .crownSteps(crown && on && front) { bed.nudge($0) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(on ? shown : "\(shown), Off")
                    .accessibilityValue(on && crown ? "Turn the crown" : "")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("watch-temp")
                    StepButton(sign: "+", spoken: BedAction.warmer.title, side: round) { bed.nudge(1) }
                        .disabled(!canUp)
                        .accessibilityIdentifier("watch-warmer")
                }
                .frame(height: h * 0.32)
                Spacer(minLength: 0)
                Group {
                    if confirmOff {
                        WideButton(title: "Tap to confirm", symbol: BedAction.on.symbol) {
                            confirmOff = false
                            bed.power()
                        }
                    } else {
                        WideButton(title: WatchLogic.powerLabel(me), symbol: BedAction.on.symbol) {
                            if plan == .offTonight { confirmOff = true } else { bed.power() }
                        }
                    }
                }
                .disabled(bed.busy)
                .frame(height: h * 0.23)
                .padding(.horizontal, 10)
                .accessibilityIdentifier("watch-power")
            }
        }
        // "Tap to confirm" goes back by itself, and so does the crown
        .task(id: confirmOff) {
            guard confirmOff else { return }
            try? await Task.sleep(nanoseconds: WatchPace.confirm)
            if !Task.isCancelled { confirmOff = false }
        }
        .task(id: crown) {
            guard crown else { return }
            try? await Task.sleep(nanoseconds: WatchPace.crown)
            if !Task.isCancelled { crown = false }
        }
    }
}

/// Page 1 while there is no bed to show: loading, not signed in, signed out, no side, or out of reach.
struct StandIn: View {
    let bed: WatchBed

    var body: some View {
        let words = bed.standIn
        FixedPage { _ in
            VStack(spacing: 4) {
                Text(words.title)
                    .font(.headline)
                    .foregroundStyle(WatchInk.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier("watch-standin-title")
                Text(words.body)
                    .font(.caption)
                    .foregroundStyle(WatchInk.mute)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier("watch-standin-body")
                if words.retry {
                    WideButton(title: "Try again") { bed.refresh(opened: true) }
                        .frame(height: 40)
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                        .accessibilityIdentifier("watch-try-again")
                }
            }
        }
    }
}
