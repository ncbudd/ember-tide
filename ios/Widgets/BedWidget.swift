import SwiftUI
import WidgetKit
import EmberKit

/// One moment of the widget: what was read from the server then. No key or sign-in is ever part of it.
struct BedEntry: TimelineEntry {
    let date: Date
    let board: WidgetBoard
}

struct BedProvider: TimelineProvider {
    /// Before anything is known, and in the widget gallery: nobody's name, temperature or times.
    func placeholder(in context: Context) -> BedEntry {
        BedEntry(date: Date(), board: .placeholder())
    }

    func getSnapshot(in context: Context, completion: @escaping (BedEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        Task { completion(await BedProvider.read()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BedEntry>) -> Void) {
        Task {
            let entry = await BedProvider.read()
            completion(Timeline(entries: [entry], policy: .after(entry.board.refresh)))
        }
    }

    /// Asks the server with the key for this person's side (`WidgetFeed`), and says when to ask again.
    static func read() async -> BedEntry {
        let now = Date()
        let board = await WidgetFeed(access: Outside.access(), cache: Outside.cache).load(now: now)
        return BedEntry(date: now, board: board)
    }
}

/// Your side of the bed, on the Home Screen (small and medium) and the Lock Screen (round, rectangle, one line).
struct BedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.embertide.bed", provider: BedProvider()) { entry in
            BedWidgetFace(entry: entry)
        }
        .configurationDisplayName("Your side")
        .description("What your side of the bed is doing, with a hot flash one tap away.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct BedWidgetFace: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    let entry: BedEntry

    private var size: BedWidgetSize {
        switch family {
        case .systemMedium: return .medium
        case .accessoryCircular: return .circular
        case .accessoryRectangular: return .rectangular
        case .accessoryInline: return .inline
        default: return .small
        }
    }

    var body: some View {
        BedWidgetView(board: entry.board, size: size, now: entry.date)
            .containerBackground(for: .widget) { (scheme == .light ? Palette.light : Palette.dark).bg }
    }
}
