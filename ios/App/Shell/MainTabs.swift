import SwiftUI
import EmberKit

/// The four tabs, with one banner above them when something needs saying: no connection, the bed isn't answering,
/// or the bed's hub needs a look (the most urgent one only). For someone whose app style is "simple" the Simple app
/// is there instead of the tabs.
struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var phase
    @State private var lostSince: Date?
    @State private var lostLong = false
    private typealias Tab = AppModel.Tab

    var body: some View {
        VStack(spacing: 0) {
            if let banner { BannerView(text: banner) }
            if simple {
                SimpleAppView()
            } else {
                TabView(selection: Binding(get: { model.tab }, set: { model.tab = $0 })) {
                    root { TonightView() }.tabItem { Label("Tonight", systemImage: "moon.stars") }.tag(Tab.tonight)
                    root { RhythmView() }.tabItem { Label("Rhythm", systemImage: "waveform.path") }.tag(Tab.rhythm)
                    root { SleepView() }.tabItem { Label("Sleep", systemImage: "bed.double") }.tag(Tab.sleep)
                    root { SettingsView() }.tabItem { Label("Settings", systemImage: "gearshape") }.tag(Tab.settings)
                }
            }
        }
        .environment(\.connectionLost, lostLong)
        // into the Simple app and out of it always lands on the first screen: Home, or Tonight
        .onChange(of: simple) { model.tab = .tonight }
        .task(id: [model.connected, phase == .active]) {
            // only once the connection has been gone for 5 s: a blip of a reconnect shows nothing, and neither does
            // coming back to the app (in the background there is no connection on purpose)
            lostLong = false
            guard !model.connected, phase == .active else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled && !model.connected { lostLong = true }
        }
    }

    /// The person's app style is "simple": the Simple app, not the tabs.
    private var simple: Bool { model.me?.settings.appMode == "simple" }

    /// Each tab is its own stack: its first screen has no bar (the screen carries its own title), the pages opened
    /// from it get the usual bar with a back button.
    private func root<V: View>(@ViewBuilder _ view: () -> V) -> some View {
        NavigationStack { view().toolbar(.hidden, for: .navigationBar) }
    }

    private var banner: String? {
        guard let snap = model.snapshot else { return nil }
        if model.auth?.demo == true { return "Demo: changes reset every hour; nothing here controls a real bed" }
        if model.unreadable != nil { return "This app can't read what your server sends. Update the app, then the server. What you see may be out of date." }
        if !model.leftOut.isEmpty { return "This app can't read everything your server sends, so some things may be missing. Update the app." }
        if lostLong { return "Lost the connection. Trying again… What you see may be out of date." }
        if snap.system?.online == false { return "The bed isn't answering right now. What you see may be out of date." }
        if let hub = snap.system?.hub, hub.ok == false, simple || model.tab == .tonight {
            return hub.line == "Check the water" ? "The bed hub's water needs a look." : "Bed hub: \(hub.line ?? "something needs a look")."
        }
        return nil
    }
}

private struct ConnectionLostKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// The banner says "Lost the connection": gone for 5 s, so not while the app starts and not for the blink of a
    /// reconnect.
    var connectionLost: Bool {
        get { self[ConnectionLostKey.self] }
        set { self[ConnectionLostKey.self] = newValue }
    }
}

struct BannerView: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(palette.text)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(palette.raise)
            .accessibilityIdentifier("banner")
    }
}

/// The frame of a tab: its title, then its cards, scrolling.
struct Screen<Content: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.largeTitle).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("screen-title")
                content
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(palette.bg.ignoresSafeArea())        // behind the keyboard too: it is rounded, and can have a bar above it
        // a tab's first screen has no bar, so what scrolls up must not show through under the clock
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 0).background(palette.bg, ignoresSafeAreaEdges: .top)
        }
    }
}

/// The frame of a page opened from a tab (a Settings page, a night's details): the usual bar with its title and a
/// back button, then its cards, scrolling.
struct Page<Content: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 24)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .background(palette.bg.ignoresSafeArea())        // behind the keyboard too: it is rounded, and can have a bar above it
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}
