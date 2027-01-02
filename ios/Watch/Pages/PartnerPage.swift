import SwiftUI
import EmberKit

/// Page 3: the other side of the bed, to look at only. It is there only when the server sends that side.
struct PartnerPage: View {
    let bed: WatchBed
    @ScaledMetric(relativeTo: .title) private var big: CGFloat = 30

    var body: some View {
        if let snap = bed.snap, let other = snap.partner {
            let color = WatchInk.person(other.color)
            FixedPage { _ in
                VStack(spacing: 1) {
                    Circle().fill(color).frame(width: 9, height: 9).padding(.bottom, 2).accessibilityHidden(true)
                    Text(other.name)
                        .font(.headline)
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .accessibilityIdentifier("watch-partner-name")
                    Text(WatchLogic.stateLine(other, snap))
                        .font(.subheadline)
                        .foregroundStyle(WatchInk.text)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .accessibilityIdentifier("watch-partner-state")
                    if let target = other.targetC {
                        Text(WatchLogic.degrees(target, fahrenheit: other.fahrenheit))
                            .font(.system(size: big, weight: .medium, design: .rounded))
                            .foregroundStyle(color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .accessibilityIdentifier("watch-partner-temp")
                    }
                    if let next = WatchLogic.nextLine(other, snap) {
                        Text(next)
                            .font(.caption)
                            .foregroundStyle(WatchInk.mute)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .accessibilityIdentifier("watch-partner-next")
                    }
                    Text("Their side, view only")
                        .font(.caption)
                        .foregroundStyle(WatchInk.mute)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.top, 3)
                        .accessibilityIdentifier("watch-partner-note")
                }
            }
        }
    }
}
