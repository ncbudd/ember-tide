import EmberKit
import Foundation
import WidgetKit

/// One timeline snapshot rendered by the Home Screen, StandBy, and Lock Screen widgets.
struct BedWidgetEntry: TimelineEntry {
    enum State: Equatable {
        case status(BedStatus, partner: BedStatus?)
        case needsServer
        case signedOut
        case needsPersonChoice
        case offline(cached: BedStatus?)
    }

    let date: Date
    let state: State
    let isPlaceholder: Bool

    var status: BedStatus? {
        switch state {
        case .status(let s, _): return s
        case .offline(let cached): return cached
        case .needsServer, .signedOut, .needsPersonChoice: return nil
        }
    }

    /// Privacy-safe placeholder shown in the widget gallery and while the device is redacted on the Lock Screen.
    /// Contains no real person name, temperature, or schedule.
    static var placeholder: BedWidgetEntry {
        BedWidgetEntry(date: Date(), state: .status(.placeholder, partner: nil), isPlaceholder: true)
    }
}

/// Fetches the snapshot directly through `SharedSession` + `APIClient` (widgets cannot hold a live WebSocket).
struct BedTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> BedWidgetEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (BedWidgetEntry) -> Void) {
        if context.isPreview {
            completion(.placeholder)
            return
        }
        Task {
            let entry = await loadEntry(now: Date()).entry
            completion(entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BedWidgetEntry>) -> Void) {
        Task {
            let now = Date()
            let (entry, refreshAt) = await loadEntry(now: now)
            completion(Timeline(entries: [entry], policy: .after(refreshAt)))
        }
    }

    private func loadEntry(now: Date) async -> (entry: BedWidgetEntry, refreshAt: Date) {
        let runner = BedActionRunner(shared: SharedSession.shared())
        switch await runner.fetchWidgetStatus() {
        case .needsServer:
            return (
                BedWidgetEntry(date: now, state: .needsServer, isPlaceholder: false),
                now.addingTimeInterval(30 * 60)
            )
        case .signedOut:
            return (
                BedWidgetEntry(date: now, state: .signedOut, isPlaceholder: false),
                now.addingTimeInterval(30 * 60)
            )
        case .needsPersonChoice:
            return (
                BedWidgetEntry(date: now, state: .needsPersonChoice, isPlaceholder: false),
                now.addingTimeInterval(30 * 60)
            )
        case .loaded(let status, let partner):
            return (
                BedWidgetEntry(date: now, state: .status(status, partner: partner), isPlaceholder: false),
                status.nextRefreshDate(from: now)
            )
        case .offline(let cached):
            return (
                BedWidgetEntry(date: now, state: .offline(cached: cached), isPlaceholder: false),
                now.addingTimeInterval(10 * 60)
            )
        }
    }
}
