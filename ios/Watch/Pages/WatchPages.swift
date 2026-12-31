import SwiftUI
import EmberKit

/// The watch app's pages (swipe sideways): 1 the bed, 2 flashes, 3 the other side (only if the server shares it),
/// 4 settings.
struct WatchPages: View {
    let bed: WatchBed
    @Environment(\.scenePhase) private var phase
    @State private var page = 0
    /// The watch's clock, moved on only while something on the screen counts down.
    @State private var tick: Int64 = WatchClock.ms()

    private struct Counting: Equatable {
        let flashOn: Bool
        let fetchedAt: Int64
        /// Back on the screen after a while: how old the reading is counts from now, not from when it was last seen.
        let front: Bool
    }

    var body: some View {
        let snap = bed.snap
        let since = snap == nil ? Int64(0) : max(0, tick - bed.fetchedAt)
        let flashOn = snap.map { WatchLogic.flashing($0.me, nowS: $0.nowS, sinceFetchMs: since) } ?? false
        ZStack {
            if crownTry != "no-night" { WatchInk.night.ignoresSafeArea() }
            TabView(selection: $page) {
                // page 1 has two layouts: the in-bed one while the server says you are in bed
                ZStack {
                    if bed.bedMode {
                        InBedPage(bed: bed, since: since, flashOn: flashOn, front: page == 0).transition(.opacity)
                    } else {
                        MainPage(bed: bed, since: since, front: page == 0).transition(.opacity)
                    }
                }
                .animation(crownTry == "no-animation" ? nil : .easeInOut(duration: 0.4), value: bed.bedMode)
                .tag(0)
                if crownTry != "first-only" { FlashPage(bed: bed, since: since, flashOn: flashOn).tag(1) }
                if crownTry != "first-only", snap?.partner != nil { PartnerPage(bed: bed).tag(2) }
                if crownTry != "first-only" { SettingsPage(bed: bed).tag(3) }
            }
            .tabViewStyle(.page)
        }
        .crownSteps(crownTry == "root" && page == 0 && bed.bedMode) { bed.nudge($0) }
        .task(id: Counting(flashOn: flashOn, fetchedAt: bed.fetchedAt, front: phase == .active)) {
            tick = WatchClock.ms()
            while !Task.isCancelled {
                var wait: Int64 = 20_000
                if flashOn, let snap = bed.snap {
                    // just after the minute changes, and not less often than every 15 seconds
                    let left = WatchLogic.flashLeftMs(snap.me, nowS: snap.nowS, sinceFetchMs: tick - bed.fetchedAt)
                    if left > 0 { wait = min(15_000, (left - 1) % 60_000 + 20) }
                }
                try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000)
                if Task.isCancelled { return }
                tick = WatchClock.ms()
            }
        }
        #if DEBUG
        .modifier(BenchLook())
        #endif
    }
}
