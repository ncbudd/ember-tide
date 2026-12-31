import SwiftUI
import WatchKit
import EmberKit

// The Apple Watch app: your side of the bed on your wrist. The same pages, words and requests as the Wear OS app
// (web/android/wear). What it shows and sends is decided in EmberKit (Sources/EmberKit/Watch), which is where the
// tests are; the files here only draw it. The phone signs the watch in (PhoneLink.swift); see SETUP.md.

@main
struct EmberTideWatchApp: App {
    @State private var bed: WatchBed
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        WatchBench.prepare()
        #endif
        #if DEBUG
        let bed = WatchBench.on ? WatchBed(api: WatchDesk.api, access: { WatchDesk.access() }, pause: WatchBench.pause)
                                : WatchBed(api: WatchDesk.api, access: { WatchDesk.access() })
        #else
        let bed = WatchBed(api: WatchDesk.api, access: { WatchDesk.access() })
        #endif
        // a short tick when it worked, a different one when it didn't (you're probably not looking at the screen)
        bed.onBuzz = { ok in WKInterfaceDevice.current().play(ok ? .click : .failure) }
        bed.onChanged = { WatchDesk.redraw() }
        _bed = State(initialValue: bed)
        PhoneLink.shared.start(bed)
    }

    var body: some Scene {
        WindowGroup {
            root
                // on opening and every 30 seconds while the app is on the screen
                .task(id: phase) {
                    guard phase == .active else { return }
                    var opened = true
                    while !Task.isCancelled {
                        bed.refresh(opened: opened)
                        opened = false
                        try? await Task.sleep(nanoseconds: 30_000_000_000)
                    }
                }
                .onChange(of: bed.problem) { _, _ in PhoneLink.shared.sayIfLost() }
        }
        // the phone handed something over while the app was closed: the watch wakes it for a moment to take it
        .backgroundTask(.watchConnectivity) { await PhoneLink.shared.settle() }
    }

    @ViewBuilder private var root: some View {
        #if DEBUG
        if CrownBench.on { CrownBench() } else if WatchBench.gallery { WidgetGallery() } else if crownTry == "no-hand-over" { WatchPages(bed: bed) } else { WatchPages(bed: bed).modifier(BenchHandOver()) }
        #else
        WatchPages(bed: bed)
        #endif
    }
}
