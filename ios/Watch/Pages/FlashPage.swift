import SwiftUI
import EmberKit

/// Page 2: hot and cold flash. Two buttons to start one; while one runs, how long it has left, more time and stop.
struct FlashPage: View {
    let bed: WatchBed
    let since: Int64
    let flashOn: Bool

    var body: some View {
        FixedPage { room in
            let h = room.height
            if let snap = bed.snap {
                if flashOn, let flash = snap.me.flash {
                    running(snap, flash, h)
                } else {
                    start(snap, h)
                }
            } else {
                VStack(spacing: 4) {
                    Text("Hot and cold flash")
                        .font(.headline)
                        .foregroundStyle(WatchInk.text)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("watch-flash-title")
                    Text("Needs your bed. See the first page.")
                        .font(.caption)
                        .foregroundStyle(WatchInk.mute)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("watch-flash-needs-bed")
                }
            }
        }
    }

    private func start(_ snap: WatchLogic.Snap, _ h: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text("Flash relief")
                .font(.caption)
                .foregroundStyle(WatchInk.mute)
                .frame(height: h * 0.14)
                .accessibilityIdentifier("watch-flash-title")
            WideButton(title: BedAction.hot.title, symbol: BedAction.hot.symbol) { bed.flash("hot") }
                .frame(height: h * 0.28)
                .accessibilityIdentifier("watch-flash-hot")
            Spacer().frame(height: h * 0.04)
            WideButton(title: BedAction.cold.title, symbol: BedAction.cold.symbol) { bed.flash("cold") }
                .frame(height: h * 0.28)
                .accessibilityIdentifier("watch-flash-cold")
            ZStack {
                if let toast = bed.toast {
                    Text(toast.text)
                        .font(.caption)
                        .foregroundStyle(toast.ok ? WatchInk.person(snap.me.color) : WatchInk.problem)
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .accessibilityIdentifier("watch-flash-toast")
                }
            }
            .frame(height: h * 0.16)
        }
        .disabled(bed.busy)
        .padding(.horizontal, 4)
    }

    private func running(_ snap: WatchLogic.Snap, _ flash: WatchLogic.Flash, _ h: CGFloat) -> some View {
        let hot = flash.kind == "hot"
        let left = WatchLogic.flashLeftMs(snap.me, nowS: snap.nowS, sinceFetchMs: since)
        return VStack(spacing: 0) {
            Image(systemName: (hot ? BedAction.hot : BedAction.cold).symbol)
                .font(.title3)
                .foregroundStyle(WatchInk.person(snap.me.color))
                .frame(height: h * 0.20)
                .accessibilityHidden(true)
            Text(WatchLogic.flashLabel(flash.kind, leftMs: left))
                .font(.headline)
                .foregroundStyle(WatchInk.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(height: h * 0.15)
                .accessibilityIdentifier("watch-flash-label")
            Text(hot ? "Cooling you down" : "Warming you up")
                .font(.caption)
                .foregroundStyle(WatchInk.mute)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(height: h * 0.12)
                .accessibilityIdentifier("watch-flash-doing")
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Button {
                    bed.extendFlash()
                } label: {
                    Text(flash.extendMin.map { "+\($0) min" } ?? "Longer").font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .buttonStyle(PillStyle())
                .accessibilityLabel(WatchLogic.moreTime(flash.extendMin))
                .accessibilityIdentifier("watch-flash-more")
                Button {
                    bed.stopFlash()
                } label: {
                    Text("Stop").font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .buttonStyle(PillStyle())
                .accessibilityLabel(BedAction.stop.title)
                .accessibilityIdentifier("watch-flash-stop")
            }
            .disabled(bed.busy)
            .frame(height: h * 0.30)
        }
    }
}
