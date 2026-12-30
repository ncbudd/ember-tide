import AppIntents
import EmberKit
import SwiftUI
import WidgetKit

/// Home Screen (small & medium), StandBy, and Lock Screen (circular, rectangular, inline) widgets for Ember & Tide.
///
/// Button taps run `WidgetBedActionIntent` in the background without opening the app, then WidgetKit reloads the
/// timeline so the widget reflects what the server actually did.
struct BedStatusWidget: Widget {
    static let kind = "app.embertide.widget.status"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: BedTimelineProvider()) { entry in
            BedWidgetView(entry: entry)
        }
        .configurationDisplayName("Ember & Tide")
        .description("Your side at a glance, with quick buttons for flashes, temperature, and off.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
        ])
    }
}

private struct BedWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.colorScheme) private var scheme
    let entry: BedWidgetEntry

    private var palette: WidgetPalette {
        // StandBy renders small widgets without container background on a dark display: use the dark palette for contrast.
        if !showsBackground { return .dark }
        return WidgetPalette.forScheme(scheme)
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                if !showsBackground {
                    StandBySmallView(entry: entry, palette: palette)
                } else {
                    HomeSmallView(entry: entry, palette: palette)
                }
            case .systemMedium:
                HomeMediumView(entry: entry, palette: palette)
            case .accessoryCircular:
                AccessoryCircularView(entry: entry)
            case .accessoryRectangular:
                AccessoryRectangularView(entry: entry)
            case .accessoryInline:
                AccessoryInlineView(entry: entry)
            default:
                HomeSmallView(entry: entry, palette: palette)
            }
        }
        .containerBackground(for: .widget) {
            palette.bg
        }
    }
}

// MARK: - Home Screen Small

private struct HomeSmallView: View {
    let entry: BedWidgetEntry
    let palette: WidgetPalette

    var body: some View {
        if let status = entry.status {
            let accent = status.flash.map { $0.isHot ? palette.cool : palette.warm } ?? palette.person(colorKey: status.colorKey)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(status.bedOnline ? accent : palette.bad)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(status.name)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.mute)
                        .lineLimit(1)
                        .privacySensitive()
                }

                Text(status.tempText)
                    .font(.largeTitle.weight(.light))
                    .monospacedDigit()
                    .foregroundStyle(status.isOn ? accent : palette.mute)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .privacySensitive()
                    .accessibilityIdentifier("widget-temp")

                Text(status.shortStateText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(status.hasActiveFlash ? accent : palette.text)
                    .lineLimit(1)
                    .privacySensitive()
                    .accessibilityIdentifier("widget-state")

                Spacer(minLength: 4)

                smallActionButton(for: status, accent: accent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            MessageWidgetView(state: entry.state, palette: palette, compact: true)
        }
    }

    @ViewBuilder
    private func smallActionButton(for status: BedStatus, accent: Color) -> some View {
        if status.hasActiveFlash {
            Button(intent: WidgetBedActionIntent(action: .stopFlash, source: .widget)) {
                Label("Stop", systemImage: QuickAction.stopFlash.symbolName)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.text)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("widget-stop-flash")
        } else if status.isGuest {
            let nextAction: QuickAction = status.isOn ? .turnOff : .turnOn
            Button(intent: WidgetBedActionIntent(action: nextAction, source: .widget)) {
                Label(status.isOn ? "Guest off" : "Guest on", systemImage: nextAction.symbolName)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.text)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("widget-guest-power")
        } else {
            Button(intent: WidgetBedActionIntent(action: .hotFlash, source: .widget)) {
                Label("Hot flash", systemImage: QuickAction.hotFlash.symbolName)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.cool)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("widget-hot-flash")
        }
    }
}

// MARK: - StandBy (nightstand) layout

private struct StandBySmallView: View {
    let entry: BedWidgetEntry
    let palette: WidgetPalette

    var body: some View {
        if let status = entry.status {
            let accent = status.flash.map { $0.isHot ? palette.cool : palette.warm } ?? palette.person(colorKey: status.colorKey)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: status.flash?.symbolName ?? "bed.double.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                    Text(status.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.mute)
                        .lineLimit(1)
                        .privacySensitive()
                }

                Text(status.tempText)
                    .font(.largeTitle.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(status.isOn ? accent : palette.mute)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .privacySensitive()

                if let fl = status.flash {
                    let interval = fl.wallInterval(relativeTo: entry.date)
                    HStack(spacing: 4) {
                        Text(fl.shortPrefix)
                        Text(timerInterval: interval, countsDown: true)
                            .monospacedDigit()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                } else {
                    Text(status.shortStateText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                        .privacySensitive()
                }

                Spacer(minLength: 2)

                let action: QuickAction = status.hasActiveFlash ? .stopFlash : (status.isGuest ? (status.isOn ? .turnOff : .turnOn) : .hotFlash)
                Button(intent: WidgetBedActionIntent(action: action, source: .widget)) {
                    Label(action.shortTitle, systemImage: action.symbolName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(status.hasActiveFlash ? palette.text : palette.cool)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.raise, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            MessageWidgetView(state: entry.state, palette: palette, compact: true)
        }
    }
}

// MARK: - Home Screen Medium

private struct HomeMediumView: View {
    let entry: BedWidgetEntry
    let palette: WidgetPalette

    var body: some View {
        if let status = entry.status {
            let accent = status.flash.map { $0.isHot ? palette.cool : palette.warm } ?? palette.person(colorKey: status.colorKey)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Circle().fill(status.bedOnline ? accent : palette.bad)
                                .frame(width: 7, height: 7)
                                .accessibilityHidden(true)
                            Text(status.name)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(palette.mute)
                                .lineLimit(1)
                                .privacySensitive()
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(status.tempText)
                                .font(.largeTitle.weight(.light))
                                .monospacedDigit()
                                .foregroundStyle(status.isOn ? accent : palette.mute)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .privacySensitive()
                                .accessibilityIdentifier("widget-temp")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(status.stateText)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(status.hasActiveFlash ? accent : palette.text)
                                    .lineLimit(1)
                                    .privacySensitive()
                                    .accessibilityIdentifier("widget-state")
                                if let next = status.nextText, !next.isEmpty {
                                    Text(next)
                                        .font(.caption)
                                        .foregroundStyle(palette.mute)
                                        .lineLimit(1)
                                        .privacySensitive()
                                        .accessibilityIdentifier("widget-next")
                                }
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    powerButton(for: status)
                }

                Spacer(minLength: 0)

                actionBar(for: status, accent: accent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            MessageWidgetView(state: entry.state, palette: palette, compact: false)
        }
    }

    private func powerButton(for status: BedStatus) -> some View {
        // Explicit idempotent actions: when off or skipped/paused, offer On; when on, offer Off.
        let action: QuickAction = status.isOn ? .offTonight : .turnOn
        return Button(intent: WidgetBedActionIntent(action: action, source: .widget)) {
            Image(systemName: action.symbolName)
                .font(.callout.weight(.semibold))
                .foregroundStyle(status.isOn ? palette.text : palette.acc)
                .frame(width: 44, height: 44)
                .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.title)
        .accessibilityIdentifier("widget-power")
    }

    @ViewBuilder
    private func actionBar(for status: BedStatus, accent: Color) -> some View {
        if let fl = status.flash {
            HStack(spacing: 8) {
                Button(intent: WidgetBedActionIntent(action: .extendFlash, source: .widget)) {
                    Label(fl.extendLabel, systemImage: QuickAction.extendFlash.symbolName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("widget-extend-flash")

                Button(intent: WidgetBedActionIntent(action: .stopFlash, source: .widget)) {
                    Label("Stop", systemImage: QuickAction.stopFlash.symbolName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.text)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("widget-stop-flash")
            }
        } else if status.isGuest {
            HStack(spacing: 8) {
                widgetTile(.cooler, tint: palette.text, id: "widget-cooler")
                widgetTile(.warmer, tint: palette.text, id: "widget-warmer")
            }
        } else {
            HStack(spacing: 8) {
                widgetTile(.cooler, tint: palette.text, id: "widget-cooler")
                widgetTile(.warmer, tint: palette.text, id: "widget-warmer")
                widgetTile(.hotFlash, tint: palette.cool, id: "widget-hot-flash")
                widgetTile(.coldFlash, tint: palette.warm, id: "widget-cold-flash")
            }
        }
    }

    private func widgetTile(_ action: QuickAction, tint: Color, id: String) -> some View {
        Button(intent: WidgetBedActionIntent(action: action, source: .widget)) {
            Image(systemName: action.symbolName)
                .font(.callout.weight(.semibold))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.title)
        .accessibilityIdentifier(id)
    }
}

// MARK: - Lock Screen Accessories

private struct AccessoryCircularView: View {
    let entry: BedWidgetEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let status = entry.status {
                VStack(spacing: 1) {
                    if let fl = status.flash {
                        Image(systemName: fl.symbolName)
                            .font(.caption2.weight(.semibold))
                    }
                    Text(status.compactTempText)
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .privacySensitive()
                    Text(status.flash.map { "\($0.minutesLeft)m" } ?? status.shortStateText)
                        .font(.caption2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .privacySensitive()
                        .accessibilityIdentifier("accessory-circular-state")
                }
                .padding(4)
            } else {
                VStack(spacing: 2) {
                    Image(systemName: "bed.double")
                        .font(.callout)
                    Text(entry.state == .signedOut || entry.state == .needsServer ? "Sign in" : "Offline")
                        .font(.caption2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
    }
}

private struct AccessoryRectangularView: View {
    let entry: BedWidgetEntry

    var body: some View {
        if let status = entry.status {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: status.flash?.symbolName ?? "bed.double.fill")
                        .font(.caption.weight(.semibold))
                    Text(status.name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .privacySensitive()
                    Spacer(minLength: 2)
                    Text(status.tempText)
                        .font(.headline.weight(.semibold))
                        .monospacedDigit()
                        .privacySensitive()
                }
                if let fl = status.flash {
                    let interval = fl.wallInterval(relativeTo: entry.date)
                    HStack(spacing: 4) {
                        Text(fl.title)
                        Text("·")
                        Text(timerInterval: interval, countsDown: true)
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .lineLimit(1)
                } else {
                    Text(status.stateText)
                        .font(.caption)
                        .lineLimit(1)
                        .privacySensitive()
                }
                if let next = status.nextText, !next.isEmpty {
                    Text(next)
                        .font(.caption2)
                        .opacity(0.75)
                        .lineLimit(1)
                        .privacySensitive()
                        .accessibilityIdentifier("accessory-rectangular-next")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ember & Tide").font(.caption.weight(.semibold))
                Text(messageText(for: entry.state)).font(.caption2).opacity(0.75).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct AccessoryInlineView: View {
    let entry: BedWidgetEntry

    var body: some View {
        if let status = entry.status {
            let symbol = status.flash?.symbolName ?? (status.isOn ? "bed.double.fill" : "moon.zzz")
            Label {
                if status.isOn {
                    Text("\(status.tempText) · \(status.shortStateText)")
                        .privacySensitive()
                } else {
                    Text(status.stateText)
                        .privacySensitive()
                }
            } icon: {
                Image(systemName: symbol)
            }
        } else {
            Label(messageShortText(for: entry.state), systemImage: "bed.double")
        }
    }
}

// MARK: - Signed-out / First-run / Offline view

private struct MessageWidgetView: View {
    let state: BedWidgetEntry.State
    let palette: WidgetPalette
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "bed.double.fill")
                    .font(.footnote)
                    .foregroundStyle(palette.acc)
                Text("Ember & Tide")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.mute)
                    .lineLimit(1)
            }
            Text(messageText(for: state))
                .font(compact ? .subheadline.weight(.medium) : .body.weight(.medium))
                .foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("widget-message")
            if !compact {
                Text("Tap to open Ember & Tide")
                    .font(.caption)
                    .foregroundStyle(palette.mute)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private func messageText(for state: BedWidgetEntry.State) -> String {
    switch state {
    case .needsServer: return "Open the app to connect your server"
    case .signedOut: return "Open the app to sign in"
    case .needsPersonChoice: return "Open the app to choose your side"
    case .offline: return "Can't reach your server"
    case .status: return ""
    }
}

private func messageShortText(for state: BedWidgetEntry.State) -> String {
    switch state {
    case .needsServer: return "Connect server"
    case .signedOut: return "Sign in"
    case .needsPersonChoice: return "Choose side"
    case .offline: return "Offline"
    case .status: return "Ember & Tide"
    }
}
