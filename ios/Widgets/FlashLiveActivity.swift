import SwiftUI
import WidgetKit
import ActivityKit
import EmberKit

/// The Lock Screen card while a hot or cold flash runs, and its forms beside the camera.
struct FlashLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlashActivityAttributes.self) { context in
            FlashLockScreen(name: context.attributes.name, card: context.state, over: context.isStale)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        FlashIslandSymbol(card: context.state)
                        Text(context.state.title).font(.subheadline.weight(.medium)).foregroundStyle(Palette.dark.text).lineLimit(1)
                            .dynamicTypeSize(...DynamicTypeSize.large)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    FlashIslandTime(card: context.state, now: Date()).font(.title3.weight(.medium))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    FlashIslandWide(name: context.attributes.name, card: context.state, now: Date())
                }
            } compactLeading: {
                FlashIslandSymbol(card: context.state)
            } compactTrailing: {
                FlashIslandTime(card: context.state, now: Date()).frame(maxWidth: 48)
            } minimal: {
                FlashIslandSymbol(card: context.state)
            }
        }
    }
}

/// The card with the app's own colours behind it, light or dark as the phone is.
private struct FlashLockScreen: View {
    @Environment(\.colorScheme) private var scheme
    let name: String
    let card: FlashLive
    let over: Bool

    var body: some View {
        let palette = scheme == .light ? Palette.light : Palette.dark
        FlashCardView(name: name, card: card, over: over, now: Date())
            .activityBackgroundTint(palette.surf)
            .activitySystemActionForegroundColor(palette.text)
    }
}
