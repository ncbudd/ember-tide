import SwiftUI
import WidgetKit
import AppIntents
import EmberKit

// What the Smart Stack widget and the complications draw. Compiled into the widget extension and into the watch app
// (whose test builds show them on a page of their own). Every word comes from `WatchFace` in EmberKit: the Wear OS
// tile's and complication's own.

/// The Smart Stack widget (and the wide slot of a watch face): the side's name, its temperature and what it is
/// doing, with Hot flash and the power button; while a flash runs these become "+N" (minutes) and stop.
struct BedStackView: View {
    let face: WatchFace
    /// The few words after a press.
    var note: String?

    var body: some View {
        let flashing = face.flashLeftMs > 0
        let accent = face.flashKind == "cold" ? WatchInk.ember : WatchInk.tide
        HStack(alignment: .center, spacing: 5) {
            VStack(alignment: .leading, spacing: 0) {
                Text(face.name)
                    .font(.caption2)
                    .foregroundStyle(WatchInk.mute)
                    .lineLimit(1)
                Text(face.temp)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(face.on ? accent : WatchInk.mute)
                    .widgetAccentable()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(note ?? face.state)
                    .font(.caption2)
                    .foregroundStyle(note != nil || flashing ? accent : WatchInk.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(note.map { "\(face.described). \($0)" } ?? face.described)
            // signed in and the bed answered: the two buttons (a widget can have buttons from watchOS 11 on)
            if face.ok, BedStackView.buttonsWork {
                if flashing {
                    press(.extend, spoken: WatchLogic.moreTime(face.extendMin)) {
                        Text("+" + (face.extendMin.map { "\($0)" } ?? "")).font(.footnote.weight(.bold)).foregroundStyle(accent).lineLimit(1)
                    }
                    press(.stop, spoken: BedAction.stop.title) {
                        Image(systemName: BedAction.stop.symbol).foregroundStyle(WatchInk.text)
                    }
                } else {
                    press(.hot, spoken: BedAction.hot.title) {
                        Image(systemName: BedAction.hot.symbol).foregroundStyle(WatchInk.tide)
                    }
                    // what the power button does depends on what the side is doing: not offered on an old reading
                    if !face.old {
                        press(.power, spoken: face.on ? "Turn off for tonight" : BedAction.on.title) {
                            Image(systemName: BedAction.on.symbol).foregroundStyle(WatchInk.text)
                        }
                    }
                }
            }
        }
    }

    static var buttonsWork: Bool {
        if #available(watchOS 11.0, *) { return true }
        return false
    }

    private func press(_ button: WatchPress, spoken: String, @ViewBuilder _ label: () -> some View) -> some View {
        Button(intent: WatchPressIntent(button)) {
            label()
                .font(.footnote.weight(.semibold))
                .frame(width: 32, height: 32)
                .background(WatchInk.card, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("watch-widget-\(button.rawValue)")
    }
}

/// A round slot on a watch face: the temperature ("64°", "Off"), or "Hot 12m" while a flash runs.
struct BedCircularView: View {
    let face: WatchFace

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: -1) {
                Image(systemName: "bed.double.fill").font(.caption2).widgetAccentable()
                Text(face.main).font(.headline).lineLimit(1).minimumScaleFactor(0.4)
            }
            .padding(.horizontal, 3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(face.described)
    }
}

/// A corner of a watch face: the same, with what the side is doing along the edge.
struct BedCornerView: View {
    let face: WatchFace

    /// Along the edge: what it is doing in a word ("Cooling", "Off"); the temperature while the corner counts a flash.
    /// An old reading says how old it is.
    static func edge(_ face: WatchFace) -> String { face.old ? face.state : face.flashLeftMs > 0 ? face.temp : face.short }

    var body: some View {
        Text(face.main)
            .font(.title3.weight(.medium))
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .widgetAccentable()
            .widgetCurvesContent()
            .widgetLabel(BedCornerView.edge(face))
            .accessibilityLabel(face.described)
    }
}

/// The one line above the time: "64° · Cooling".
struct BedInlineView: View {
    let face: WatchFace

    var body: some View {
        Text(face.long).accessibilityLabel(face.described)
    }
}
