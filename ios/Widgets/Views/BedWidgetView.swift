import SwiftUI
import WidgetKit
import AppIntents
import EmberKit

// What the widgets look like. Compiled into the widget extension, and into the app so its test gallery can draw the
// very same views at the sizes iOS gives them. Colours come from the app's own palette (App/Core/Theme.swift, which
// the extension compiles too); the Lock Screen sizes use the system's own styles, as iOS tints those itself.

/// The places a widget can be: two on the Home Screen, three on the Lock Screen.
enum BedWidgetSize: String, CaseIterable {
    case small, medium, circular, rectangular, inline
}

struct BedWidgetView: View {
    @Environment(\.colorScheme) private var scheme
    let board: WidgetBoard
    let size: BedWidgetSize
    /// The moment this was drawn for: where a flash's countdown starts.
    let now: Date

    private var palette: Palette { scheme == .light ? .light : .dark }
    private var status: BedStatus? { board.status }
    private var tint: Color { status.map { palette.person($0.swatch) } ?? palette.acc }
    /// A flash that is still running at `now`.
    private var ends: Date? { board.flashEnds.flatMap { $0 > now ? $0 : nil } }

    var body: some View {
        Group {
            switch size {
            case .small: small
            case .medium: medium
            case .circular: circular
            case .rectangular: rectangular
            case .inline: inline
            }
        }
        // a widget has a fixed size, so its text does not grow past the standard size: larger, a line would be cut off
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    // MARK: Home Screen

    /// 126 points of height on the smaller phones: a name, the temperature, one line of words, one button.
    private var small: some View {
        let pressable = status.map { !$0.lookOnly && !$0.stale } ?? false
        return VStack(alignment: .leading, spacing: 2) {
            whose
            if status != nil { temperature }
            if let ends {
                HStack(spacing: 5) {
                    Text(status?.flash?.title ?? "").font(.footnote.weight(.medium)).foregroundStyle(palette.text)
                        .lineLimit(1).fixedSize()
                    countdown(to: ends).font(.footnote)
                }
            } else {
                Text(status?.state ?? board.trouble?.note ?? "")
                    .font(.footnote).foregroundStyle(status == nil ? palette.text : palette.mute)
                    .lineLimit(status == nil ? 6 : pressable ? 1 : 4).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 4)
            if pressable {
                if ends != nil {
                    press(.stop, "Stop", symbol: nil, says: "Stop the flash")
                } else {
                    press(.hot, "Hot flash", symbol: BedAction.hot.symbol, says: "Hot flash", tint: palette.cool)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The words on the left; on the right, three buttons of 44 points and their gaps.
    private var medium: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                whose
                if status != nil { temperature }
                Text(status?.state ?? board.trouble?.note ?? "")
                    .font(.footnote.weight(.medium)).foregroundStyle(palette.text)
                    .lineLimit(status == nil ? 5 : 2).minimumScaleFactor(0.8)
                    .layoutPriority(1)
                if let next = status?.next, !next.isEmpty {
                    Text(next).font(.caption).foregroundStyle(palette.mute)
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let status, !status.lookOnly, !status.stale {
                controls(status)
                    .frame(width: 150)
                    .frame(maxHeight: .infinity, alignment: .center)
            }
        }
    }

    @ViewBuilder private func controls(_ status: BedStatus) -> some View {
        if let ends, let flash = status.flash {
            VStack(spacing: 8) {
                countdown(to: ends).font(.title2.weight(.medium))
                HStack(spacing: 8) {
                    press(.extend, flash.more, symbol: nil, says: "More time for the flash")
                    press(.stop, "Stop", symbol: nil, says: "Stop the flash")
                }
            }
        } else {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    press(.cooler, nil, symbol: BedAction.cooler.symbol, says: "Cooler").disabled(!status.canNudge).opacity(status.canNudge ? 1 : 0.4)
                    press(.warmer, nil, symbol: BedAction.warmer.symbol, says: "Warmer").disabled(!status.canNudge).opacity(status.canNudge ? 1 : 0.4)
                    if let power = status.powerAction, let title = status.powerTitle {
                        press(power, nil, symbol: "power", says: title, tint: status.on ? tint : nil)
                    }
                }
                HStack(spacing: 8) {
                    press(.hot, "Hot", symbol: BedAction.hot.symbol, says: "Hot flash", tint: palette.cool)
                    press(.cold, "Cold", symbol: BedAction.cold.symbol, says: "Cold flash", tint: palette.warm)
                }
            }
        }
    }

    /// "● Left"
    private var whose: some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(status?.name ?? "Ember & Tide").font(.caption.weight(.medium)).foregroundStyle(palette.mute).lineLimit(1)
        }
    }

    private var temperature: some View {
        Text(status?.temp ?? "–")
            .font(.system(.title, design: .rounded).weight(.semibold)).monospacedDigit()
            .foregroundStyle(status?.on == true ? tint : palette.mute)
            .lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityLabel(status?.on == true ? (status?.temp ?? "") : "Off")
    }

    /// The time a flash has left, counting down by itself.
    private func countdown(to end: Date) -> some View {
        Text(timerInterval: min(now, end)...end, countsDown: true)
            .monospacedDigit().foregroundStyle(palette.text)
            .multilineTextAlignment(.leading)
    }

    /// One button: at least 44 points tall, says what it does.
    private func press(_ action: BedAction, _ words: String?, symbol: String?, says: String, tint: Color? = nil) -> some View {
        Button(intent: BedButtonIntent(action, from: "widget")) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint ?? palette.text) }
                if let words { Text(words).font(.subheadline.weight(.medium)).foregroundStyle(palette.text).lineLimit(1).minimumScaleFactor(0.8) }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(says)
    }

    // MARK: Lock Screen

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: glyph).font(.caption2.weight(.semibold)).accessibilityHidden(true)
                Text(status.map { $0.on ? $0.temp : "Off" } ?? "–").font(.headline).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            }
            .padding(6)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spoken)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: glyph).font(.caption.weight(.semibold)).accessibilityHidden(true)
                Text(status?.name ?? "Ember & Tide").font(.headline).lineLimit(1)
            }
            if let status {
                if let ends {
                    HStack(spacing: 4) {
                        Text(status.short).font(.subheadline).lineLimit(1)
                        Text(timerInterval: min(now, ends)...ends, countsDown: true).font(.subheadline).monospacedDigit()
                    }
                } else {
                    Text(status.on ? "\(status.temp) · \(status.short)" : status.short).font(.subheadline).lineLimit(1)
                }
                // two lines where one is not enough ("Starts pre-conditioning at 9:30 PM · bedtime 10:15 PM")
                Text(ends != nil ? status.next : (status.next.isEmpty ? status.state : status.next))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.85)
            } else {
                Text(board.trouble?.note ?? "").font(.footnote).lineLimit(3).minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inline: some View {
        Label(spoken, systemImage: glyph)
    }

    private var glyph: String {
        if let flash = status?.flash, ends != nil { return flash.symbol }
        return status?.on == true ? "bed.double.fill" : "bed.double"
    }

    /// One short line for the smallest places: "66° · Cooling", "Off", "Sign in".
    private var spoken: String {
        guard let status else { return board.trouble?.short ?? "" }
        return status.on ? "\(status.temp) · \(status.short)" : status.short
    }
}
