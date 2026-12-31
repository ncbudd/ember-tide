import SwiftUI
import EmberKit

/// Page 1 while you are in bed: a big temperature, − and +, one on/off. Dark buttons, soft text (dim red with "Red
/// text on the night screen"), and the crown turns the temperature straight away.
struct InBedPage: View {
    let bed: WatchBed
    let since: Int64
    let flashOn: Bool
    let front: Bool

    @State private var confirmOff = false
    @ScaledMetric(relativeTo: .largeTitle) private var big: CGFloat = 40

    var body: some View {
        if let snap = bed.snap {
            side(snap)
        }
    }

    private func side(_ snap: WatchLogic.Snap) -> some View {
        let me = snap.me
        let ink = me.simpleRed ? WatchInk.bedRed : WatchInk.bedText
        let dim = me.simpleRed ? WatchInk.bedRed.opacity(0.55) : WatchInk.bedDim
        let on = WatchLogic.isOn(me)
        let canDown = !bed.busy && (on ? WatchLogic.canStep(me, snap, pendingSteps: bed.pending, dir: -1)
                                       : WatchLogic.canPresetStep(me, snap, presetSteps: bed.preset, dir: -1))
        let canUp = !bed.busy && (on ? WatchLogic.canStep(me, snap, pendingSteps: bed.pending, dir: 1)
                                     : WatchLogic.canPresetStep(me, snap, presetSteps: bed.preset, dir: 1))
        let status = bed.bedLine(since: since)
        let shown = WatchLogic.shownTemp(me, pendingSteps: bed.pending, presetSteps: bed.preset, snap)
        let label = confirmOff ? "Tap again" : WatchLogic.bedPowerLabel(me)
        return Group { if crownTry == "only-number" { Text(shown).accessibilityIdentifier("watch-bed-temp") } else { FixedPage { room in
            let h = room.height
            let round = min(h * 0.34, room.width * 0.29)
            VStack(spacing: 0) {
                // only when something is wrong or old
                ZStack {
                    if let status {
                        Text(status.text)
                            .font(.caption)
                            .foregroundStyle(status.tone == .problem ? WatchInk.problem.opacity(0.6) : dim)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .accessibilityIdentifier("watch-bed-status")
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: h * 0.10)
                // a flash that is running: how long it has left; tap to stop it
                ZStack {
                    if flashOn, let flash = me.flash {
                        Button {
                            bed.stopFlash()
                        } label: {
                            Text(WatchLogic.flashLabel(flash.kind, leftMs: WatchLogic.flashLeftMs(me, nowS: snap.nowS, sinceFetchMs: since)))
                                .font(.caption)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 12)
                        }
                        .buttonStyle(PillStyle(fill: WatchInk.bedButton, ink: ink))
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(bed.busy)
                        .accessibilityHint(BedAction.stop.title)
                        .accessibilityIdentifier("watch-bed-flash")
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: h * 0.17)
                HStack(spacing: 2) {
                    StepButton(sign: "−", spoken: BedAction.cooler.title, side: round, fill: WatchInk.bedButton, ink: ink) { bed.nudge(-1) }
                        .disabled(!canDown)
                        .accessibilityIdentifier("watch-bed-cooler")
                    Text(shown)
                        .font(.system(size: big, weight: .medium, design: .rounded))
                        .foregroundStyle(on ? ink : dim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("watch-bed-temp")
                        .crownSteps(front && crownTry == "number") { bed.nudge($0) }
                    StepButton(sign: "+", spoken: BedAction.warmer.title, side: round, fill: WatchInk.bedButton, ink: ink) { bed.nudge(1) }
                        .disabled(!canUp)
                        .accessibilityIdentifier("watch-bed-warmer")
                }
                .frame(height: h * 0.34)
                Spacer(minLength: 0)
                Button {
                    if WatchLogic.needsOffConfirm(me) && !confirmOff {
                        confirmOff = true
                    } else {
                        confirmOff = false
                        bed.power()
                    }
                } label: {
                    Text(label).font(.title3.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .buttonStyle(PillStyle(fill: WatchInk.bedButton, ink: ink))
                .disabled(bed.busy)
                .frame(height: h * 0.30)
                .padding(.horizontal, 28)
                .accessibilityIdentifier("watch-bed-power")
            }
        } } }
        .crownSteps(front && crownTry != "root" && crownTry != "number") { bed.nudge($0) }
        .task(id: confirmOff) {
            guard confirmOff else { return }
            try? await Task.sleep(nanoseconds: WatchPace.confirm)
            if !Task.isCancelled { confirmOff = false }
        }
    }
}
