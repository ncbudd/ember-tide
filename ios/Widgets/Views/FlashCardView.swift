import SwiftUI
import WidgetKit
import AppIntents
import EmberKit

// The Lock Screen card while a flash runs, and its small forms beside the camera. Compiled into the widget extension
// and into the app (for the test gallery). The same as the Android notification: which flash, the time left, a few
// minutes more, Stop, and what comes after.

/// The card on the Lock Screen and in the notification list.
struct FlashCardView: View {
    @Environment(\.colorScheme) private var scheme
    let name: String
    let card: FlashLive
    /// The flash has run out and nothing newer has arrived (the app was not running to take the card away).
    let over: Bool
    let now: Date

    private var palette: Palette { scheme == .light ? .light : .dark }
    private var tint: Color { card.hot ? palette.cool : palette.warm }
    private var running: Bool { !over && card.ends > now }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: card.symbol).foregroundStyle(tint).accessibilityHidden(true)
                    Text("\(card.title) · \(name)").lineLimit(1).minimumScaleFactor(0.8)
                }
                .font(.subheadline.weight(.medium)).foregroundStyle(palette.text)
                if running {
                    Text(timerInterval: min(now, card.ends)...card.ends, countsDown: true)
                        .font(.system(.title, design: .rounded).weight(.semibold)).monospacedDigit()
                        .foregroundStyle(palette.text)
                    Text("\(card.temp) · \(card.then)").font(.footnote).foregroundStyle(palette.mute)
                        .lineLimit(2).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Easing back after the flash").font(.footnote).foregroundStyle(palette.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if running {
                VStack(spacing: 8) {
                    FlashCardButton(action: .extend, words: card.more, says: "More time for the flash", palette: palette)
                    FlashCardButton(action: .stop, words: "Stop", says: "Stop the flash", palette: palette)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(16)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// A button on the card: the same request as in the app, marked as coming from a notification like Android's.
struct FlashCardButton: View {
    let action: BedAction
    let words: String
    let says: String
    let palette: Palette

    var body: some View {
        Button(intent: BedButtonIntent(action, from: "notification")) {
            Text(words).font(.subheadline.weight(.medium)).foregroundStyle(palette.text).lineLimit(1)
                .padding(.horizontal, 16)
                .frame(minWidth: 84, maxWidth: .infinity, minHeight: 44)          // two of them side by side or stacked: the same width
                .background(palette.raise, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.line2, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(says)
    }
}

/// The small forms beside the camera (always on black, so always the dark palette).
struct FlashIslandSymbol: View {
    let card: FlashLive
    var body: some View {
        Image(systemName: card.symbol)
            .foregroundStyle(card.hot ? Palette.dark.cool : Palette.dark.warm)
            .accessibilityLabel(card.title)
            .dynamicTypeSize(...DynamicTypeSize.large)                       // the space beside the camera does not grow
    }
}

struct FlashIslandTime: View {
    let card: FlashLive
    let now: Date
    var body: some View {
        Group {
            if card.ends > now {
                Text(timerInterval: min(now, card.ends)...card.ends, countsDown: true)
                    .monospacedDigit().foregroundStyle(Palette.dark.text)
                    .multilineTextAlignment(.trailing).lineLimit(1)
            } else {
                Image(systemName: "checkmark").foregroundStyle(Palette.dark.mute).accessibilityLabel("Flash over")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
}

/// Opened up, under the camera: the same as the card, without its own background.
struct FlashIslandWide: View {
    let name: String
    let card: FlashLive
    let now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(card.temp) · \(card.then)").font(.footnote).foregroundStyle(Palette.dark.mute)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if card.ends > now {
                HStack(spacing: 8) {
                    FlashCardButton(action: .extend, words: card.more, says: "More time for the flash", palette: .dark)
                    FlashCardButton(action: .stop, words: "Stop", says: "Stop the flash", palette: .dark)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
}
