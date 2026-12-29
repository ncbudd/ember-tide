import SwiftUI
import EmberKit

/// The four tabs, with one banner above them when something needs saying: no connection, the bed isn't answering,
/// or the bed's hub needs a look (the most urgent one only).
struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var tab = Tab.tonight
    @State private var lostSince: Date?
    @State private var lostLong = false
    enum Tab: Hashable { case tonight, rhythm, sleep, settings }

    var body: some View {
        VStack(spacing: 0) {
            if let banner { BannerView(text: banner) }
            TabView(selection: $tab) {
                TonightView().tabItem { Label("Tonight", systemImage: "moon.stars") }.tag(Tab.tonight)
                RhythmView().tabItem { Label("Rhythm", systemImage: "waveform.path") }.tag(Tab.rhythm)
                SleepView().tabItem { Label("Sleep", systemImage: "bed.double") }.tag(Tab.sleep)
                SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }.tag(Tab.settings)
            }
        }
        .task(id: model.connected) {
            // only once the connection has been gone for 5 s: a blip of a reconnect shows nothing
            lostLong = false
            guard !model.connected else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled && !model.connected { lostLong = true }
        }
    }

    private var banner: String? {
        guard let snap = model.snapshot else { return nil }
        if model.auth?.demo == true { return "Demo: changes reset every hour; nothing here controls a real bed" }
        if lostLong { return "Lost the connection. Trying again… What you see may be out of date." }
        if snap.system?.online == false { return "The bed isn't answering right now. What you see may be out of date." }
        if let hub = snap.system?.hub, hub.ok == false, tab == .tonight {
            return hub.line == "Check the water" ? "The bed hub's water needs a look." : "Bed hub: \(hub.line ?? "something needs a look")."
        }
        return nil
    }
}

struct BannerView: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .medium))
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
                Text(title).font(.system(size: 30, weight: .regular)).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("screen-title")
                content
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(palette.bg)
    }
}

struct RhythmView: View {
    var body: some View { Screen(title: "Rhythm") { EmptyView() } }
}

struct SleepView: View {
    var body: some View { Screen(title: "Sleep") { EmptyView() } }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        Screen(title: "Settings") {
            VStack(alignment: .leading, spacing: 10) {
                Text("This phone").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.mute)
                Text("Server: \(model.serverHost)").accessibilityIdentifier("settings-server")
                if let me = model.me { Text("Signed in on \(me.name)'s side").foregroundStyle(palette.mute) }
                Text("App version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                    .foregroundStyle(palette.mute).accessibilityIdentifier("app-version")
            }
            .card(palette)
            if model.auth?.enabled == true {
                Button("Sign out") { Task { await model.signOut() } }
                    .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("sign-out")
            } else {
                ChangeServerButton()
            }
        }
    }
}
