import AppIntents
import EmberKit
import SwiftUI
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit

/// Lock Screen and Dynamic Island Live Activity for a running flash countdown (Apple's equivalent of Android's
/// ongoing `FlashNotifier`) and for a night in progress.
///
/// Interactive buttons use `WidgetBedActionIntent` (`LiveActivityIntent`) so `+N min`, `Stop`, flashes, and
/// temperature nudges run directly in the background without opening the app.
struct BedLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BedActivityAttributes.self) { context in
            LockScreenLiveActivityView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(WidgetPalette.dark.bg)
                .activitySystemActionForegroundColor(WidgetPalette.dark.text)
        } dynamicIsland: { context in
            let palette = WidgetPalette.dark
            let accent = accentColor(attributes: context.attributes, state: context.state, palette: palette)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Image(systemName: leadingSymbol(for: context.state))
                                .foregroundStyle(accent)
                            Text(context.state.mode == .flash ? context.state.stateText : context.attributes.personName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.text)
                                .lineLimit(1)
                        }
                        if context.state.mode == .flash {
                            Text(context.attributes.personName)
                                .font(.caption)
                                .foregroundStyle(palette.mute)
                                .lineLimit(1)
                        } else {
                            Text(context.state.stateText)
                                .font(.caption)
                                .foregroundStyle(palette.mute)
                                .lineLimit(1)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(context.state.tempText)
                            .font(.title2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(accent)
                        if let interval = flashInterval(for: context.state) {
                            Text(timerInterval: interval, countsDown: true)
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(palette.text)
                        } else if let measured = context.state.measuredText {
                            Text("Bed \(measured)")
                                .font(.caption2)
                                .foregroundStyle(palette.mute)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    expandedBottom(state: context.state, accent: accent, palette: palette)
                }
            } compactLeading: {
                Image(systemName: leadingSymbol(for: context.state))
                    .foregroundStyle(accent)
            } compactTrailing: {
                if let interval = flashInterval(for: context.state) {
                    Text(timerInterval: interval, countsDown: true)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                        .frame(maxWidth: 48)
                } else {
                    Text(context.state.tempText)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                }
            } minimal: {
                Image(systemName: leadingSymbol(for: context.state))
                    .foregroundStyle(accent)
            }
            .keylineTint(accent)
        }
    }

    @ViewBuilder
    private func expandedBottom(
        state: BedActivityAttributes.ContentState,
        accent: Color,
        palette: WidgetPalette
    ) -> some View {
        if state.mode == .flash {
            VStack(alignment: .leading, spacing: 8) {
                if let interval = flashInterval(for: state) {
                    ProgressView(timerInterval: interval, countsDown: true) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .tint(accent)
                }
                HStack(spacing: 8) {
                    Button(intent: WidgetBedActionIntent(action: .extendFlash, source: .notification)) {
                        Label(state.extendLabel, systemImage: QuickAction.extendFlash.symbolName)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.raise, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button(intent: WidgetBedActionIntent(action: .stopFlash, source: .notification)) {
                        Label("Stop", systemImage: QuickAction.stopFlash.symbolName)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(palette.text)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.raise, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if let detail = state.detailText, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(palette.mute)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    islandButton(.cooler, tint: palette.text, palette: palette)
                    islandButton(.warmer, tint: palette.text, palette: palette)
                    islandButton(.hotFlash, tint: palette.cool, palette: palette)
                    islandButton(.coldFlash, tint: palette.warm, palette: palette)
                }
            }
        }
    }

    private func islandButton(_ action: QuickAction, tint: Color, palette: WidgetPalette) -> some View {
        Button(intent: WidgetBedActionIntent(action: action, source: .notification)) {
            Image(systemName: action.symbolName)
                .font(.callout.weight(.semibold))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(palette.raise, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.title)
    }
}

// MARK: - Lock Screen / Banner View

private struct LockScreenLiveActivityView: View {
    let attributes: BedActivityAttributes
    let state: BedActivityAttributes.ContentState

    private let palette = WidgetPalette.dark

    var body: some View {
        let accent = accentColor(attributes: attributes, state: state, palette: palette)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: leadingSymbol(for: state))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(state.mode == .flash ? state.stateText : "\(attributes.personName) · \(state.stateText)")
                        .font(.headline)
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    if let detail = state.detailText, !detail.isEmpty {
                        Text(state.mode == .flash ? "\(attributes.personName) · \(detail)" : detail)
                            .font(.caption)
                            .foregroundStyle(palette.mute)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 1) {
                    Text(state.tempText)
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                    if let interval = flashInterval(for: state) {
                        Text(timerInterval: interval, countsDown: true)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(palette.text)
                    } else if let measured = state.measuredText {
                        Text("Bed \(measured)")
                            .font(.caption2)
                            .foregroundStyle(palette.mute)
                    }
                }
            }

            if state.mode == .flash {
                if let interval = flashInterval(for: state) {
                    ProgressView(timerInterval: interval, countsDown: true) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .tint(accent)
                }

                HStack(spacing: 10) {
                    Button(intent: WidgetBedActionIntent(action: .extendFlash, source: .notification)) {
                        Label(state.extendLabel, systemImage: QuickAction.extendFlash.symbolName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("live-activity-extend")

                    Button(intent: WidgetBedActionIntent(action: .stopFlash, source: .notification)) {
                        Label("Stop", systemImage: QuickAction.stopFlash.symbolName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.text)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("live-activity-stop")
                }
            } else {
                HStack(spacing: 8) {
                    lockButton(.cooler, tint: palette.text)
                    lockButton(.warmer, tint: palette.text)
                    lockButton(.hotFlash, tint: palette.cool)
                    lockButton(.coldFlash, tint: palette.warm)
                }
            }
        }
        .padding(14)
    }

    private func lockButton(_ action: QuickAction, tint: Color) -> some View {
        Button(intent: WidgetBedActionIntent(action: action, source: .notification)) {
            Image(systemName: action.symbolName)
                .font(.callout.weight(.semibold))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.title)
    }
}

// MARK: - Helpers

private func accentColor(
    attributes: BedActivityAttributes,
    state: BedActivityAttributes.ContentState,
    palette: WidgetPalette
) -> Color {
    if state.mode == .flash {
        return state.isHotFlash ? palette.cool : palette.warm
    }
    return palette.person(colorKey: attributes.colorKey)
}

private func leadingSymbol(for state: BedActivityAttributes.ContentState) -> String {
    if state.mode == .flash {
        return state.isHotFlash ? QuickAction.hotFlash.symbolName : QuickAction.coldFlash.symbolName
    }
    return "bed.double.fill"
}

private func flashInterval(for state: BedActivityAttributes.ContentState) -> ClosedRange<Date>? {
    guard state.mode == .flash, let start = state.flashStartDate, let end = state.flashEndDate, end > start else {
        return nil
    }
    return start...end
}
#endif
