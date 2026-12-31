import SwiftUI
import WidgetKit
import EmberKit

// The watch's widget extension: the Smart Stack widget (the Wear OS tile) and the watch-face complications. What
// they show is read with the watch key the app keeps (Watch/Shared/WatchDesk.swift) and worded by `WatchFace` in
// EmberKit; a press goes through `WatchPressIntent`.

@main
struct WatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        BedStackWidget()
        BedComplication()
    }
}

struct BedEntry: TimelineEntry {
    let date: Date
    let face: WatchFace
    var note: String?
}

/// Asks the server once and lays the answer out over time: a running flash counts down by itself. It asks again just
/// after a flash ends or the side changes, every 10 minutes while a night runs and every 30 minutes otherwise; the
/// watch decides how often it really lets a widget ask, so a reading that got old says so by itself.
struct BedTimeline: TimelineProvider {
    func placeholder(in context: Context) -> BedEntry { BedEntry(date: Date(), face: .preview) }

    func getSnapshot(in context: Context, completion: @escaping (BedEntry) -> Void) {
        if context.isPreview {
            completion(BedEntry(date: Date(), face: .preview))
            return
        }
        Task {
            let face = await WatchFace.load(WatchDesk.api, access: WatchDesk.access())
            completion(BedEntry(date: Date(), face: face))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BedEntry>) -> Void) {
        Task {
            let face = await WatchFace.load(WatchDesk.api, access: WatchDesk.access())
            let now = Date()
            let entries = face.frames(note: WatchNote.current(now: now)).map {
                BedEntry(date: now.addingTimeInterval($0.afterS), face: $0.face, note: $0.note)
            }
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(face.freshForS))))
        }
    }
}

/// The Smart Stack widget, also for the wide slot of a watch face.
struct BedStackWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.embertide.watch.side", provider: BedTimeline()) { entry in
            BedStackView(face: entry.face, note: entry.note)
                .containerBackground(WatchInk.night, for: .widget)
        }
        .configurationDisplayName(WatchFace.appName)
        .description("Your side of the bed, with a hot flash one tap away.")
        .supportedFamilies([.accessoryRectangular])
    }
}

/// The watch-face complication: your side's temperature at a glance.
struct BedComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.embertide.watch.temperature", provider: BedTimeline()) { entry in
            BedComplicationView(face: entry.face)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Bed temperature")
        .description("Your side's temperature at a glance.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

private struct BedComplicationView: View {
    let face: WatchFace
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCorner: BedCornerView(face: face)
        case .accessoryInline: BedInlineView(face: face)
        default: BedCircularView(face: face)
        }
    }
}
