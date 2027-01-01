import SwiftUI
import UIKit
import EmberKit

/// Decides which screen is up: choosing a server, signing in, saying whose phone this is, or the app itself.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var system

    var body: some View {
        let chosen = Appearance.chosen(settings: model.me?.settings ?? model.snapshot?.people.first?.settings)
        // the night screen is black whatever the look, with everything around it (the banner, a toast, the clock)
        let night = model.nightScreen && model.stage == .main
        let palette = night ? Palette.night(model.me?.settings) : (chosen ?? system) == .light ? Palette.light : Palette.dark
        ZStack(alignment: .bottom) {
            palette.bg.ignoresSafeArea()
            Group {
                switch model.stage {
                case .needServer: ServerPickView()
                case .connecting: ConnectingView()
                case .setup: SetupNeededView()
                case .signIn: SignInView()
                case .whoAmI: WhoAmIView()
                case .main: WelcomeGate { MainTabs() }
                }
            }
            if let toast = model.toast { ToastView(text: toast) }
        }
        .followsOutside()                       // widgets, Control Center, the Lock Screen card (App/Shortcuts)
        .followsPush()                          // notifications: this phone on the server's list, and where a tap goes (App/Notifications)
        .followsWatch()                         // the Apple Watch app is signed in and out with the phone (App/Core/WatchLink.swift)
        .environment(\.palette, palette)
        .foregroundStyle(palette.text)
        .tint(palette.acc)
        .preferredColorScheme(night ? .dark : chosen)     // nil follows the phone: asking for a look here would hide the phone's own
        .animation(.easeOut(duration: 0.2), value: model.toast)
        .sheet(item: Binding(get: { model.secureOffer.map(SecureAddress.init) }, set: { if $0 == nil { model.secureOffer = nil } })) { offer in
            SecureOfferView(address: offer.id).environment(\.palette, palette)
        }
    }
}

struct SecureAddress: Identifiable { let id: String }

/// One short line at the bottom of the screen; read out by VoiceOver when it appears.
struct ToastView: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(palette.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(palette.raise, in: Capsule())
            .overlay(Capsule().strokeBorder(palette.line2, lineWidth: 1))
            .padding(.horizontal, 20).padding(.bottom, 70)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .allowsHitTesting(false)                                  // never in the way of the button under it
            .accessibilityIdentifier("toast")
            .accessibilityAddTraits(.isStaticText)
            .onAppear { UIAccessibility.post(notification: .announcement, argument: text) }
    }
}

/// The frame of the screens before the app proper: the name, then a short form.
struct AuthShell<Content: View>: View {
    @Environment(\.palette) private var palette
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Ember & Tide")
                    .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 48).padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
                content
            }
            .padding(.horizontal, 22)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

struct ErrorLine: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(palette.bad)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("form-error")
    }
}
