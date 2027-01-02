import EmberKit
import SwiftUI
import UIKit

// The screens' part in notifications on this phone: the page "On this phone" in Settings (the same card is on Me of
// the Simple app), the step of the welcome, and where a tap on a notification goes.

/// Turning notifications on and off here, a test, and whatever is in the way: the web app's "Notifications on this
/// phone" (`web/src/screens/PhoneNotifications.tsx`), in the same words where they apply.
struct PushCard: View {
    @Environment(\.palette) private var palette
    @State private var desk = PushDesk.shared

    private var phone: String { PushDesk.device == "iPad" ? "iPad" : "phone" }

    var body: some View {
        SettingsCard {
            switch desk.stand {
            case .checking:
                SettingRow(id: "push", title: "Notifications", detail: "Checking…") { ProgressView() }
            case .off, .settingUp:
                let busy = desk.busy == .turningOn || desk.stand == .settingUp
                SettingRow(id: "push", title: "Off", detail: busy ? "Setting up…" : "Alerts with buttons that work right from the notification") {
                    SettingPill(busy ? "Turning on…" : "Turn on", id: "push-on") { Task { await desk.turnOn() } }.disabled(desk.busy != nil)
                }
            case .on, .unreachable(on: true):
                if let why = desk.stand.trouble(on: PushDesk.device) {
                    trouble(why) { again }
                    RowLine()
                }
                SettingRow(id: "push", title: "On", detail: "Encrypted for this \(phone), and delivered by Apple") {
                    SettingPill(desk.busy == .testing ? "Sending…" : "Send a test", id: "push-test") { Task { await desk.sendTest() } }
                        .disabled(desk.busy != nil)
                }
                if let test = desk.test { result(test) }
                RowLine()
                SettingRow(id: "push-looks", title: "How they look and sound", detail: "Banners, sounds and Time Sensitive are set in the \(PushDesk.device)'s Settings") {
                    SettingPill("Open", id: "push-settings") { openSettings() }.accessibilityLabel("Open the \(PushDesk.device)'s Settings")
                }
                turnOff
            case .denied:
                trouble(desk.stand.trouble(on: PushDesk.device) ?? "") { SettingPill("Open Settings", id: "push-settings") { openSettings() } }
                turnOff
            case .relayOff, .old, .unreachable(on: false), .refused, .noAddress, .notKept:
                trouble(desk.stand.trouble(on: PushDesk.device) ?? "") { again }
                turnOff
            }
        }
        .asGroup("push-card")
        if !desk.homeScreenApps.isEmpty { webApp }
    }

    /// What is in the way, and what can be done about it.
    private func trouble<Way: View>(_ text: String, @ViewBuilder way: () -> Way) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text).font(.subheadline).foregroundStyle(palette.warn).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("push-trouble")
            way()
        }
        .padding(.vertical, 8)
        .settingRow("push")
    }

    private var again: some View {
        SettingPill(desk.busy == .turningOn ? "Checking…" : "Try again", id: "push-again") { Task { await desk.tryAgain() } }.disabled(desk.busy != nil)
    }

    private func result(_ test: PushDesk.Test) -> some View {
        let text = words(test)
        var bad = false
        if case .failed = test { bad = true }
        return Text(text).font(.footnote).foregroundStyle(bad ? palette.bad : palette.mute)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 10)
            .accessibilityIdentifier("push-result")
            .onAppear { UIAccessibility.post(notification: .announcement, argument: text) }
            .id(text)                                                  // new words are read out too
    }

    private func words(_ test: PushDesk.Test) -> String {
        switch test {
        case .sent: return "Sent. It should arrive in a moment."
        case .arrived: return "It arrived. Notifications work on this \(phone)."
        case .failed(let why): return why
        }
    }

    private var turnOff: some View {
        Button(desk.busy == .turningOff ? "Turning off…" : "Turn off on this \(phone)") { Task { await desk.turnOff() } }
            .buttonStyle(LinkButtonStyle())
            .disabled(desk.busy != nil)
            .accessibilityIdentifier("push-off")
    }

    /// The web app on the Home Screen has a place of its own on the server's list.
    private var webApp: some View {
        SettingsCard {
            SettingRow(id: "webpush", title: "The web app gets them too",
                       detail: "Ember & Tide is also on the Home Screen of an iPhone or iPad, as a web app. If that is this one, every notification comes twice.") {
                BusyButton { await desk.turnOffHomeScreenApps() } label: { busy in
                    Text(busy ? "Turning off…" : "Turn off there").font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                        .foregroundStyle(palette.acc)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .frame(minHeight: 44)
                        .background(palette.raise, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("push-web-off")
            }
        }
    }

    private func openSettings() {
        guard let here = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
        UIApplication.shared.open(here) { opened in
            if !opened, let app = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(app) }
        }
    }
}

/// Under the switches of the welcome's "What should it tell you?": asking iOS, and putting this phone on the list.
struct WelcomePush: View {
    @Environment(\.palette) private var palette
    @State private var desk = PushDesk.shared
    @State private var tried = false

    private var on: Bool { desk.stand == .on || desk.stand == .unreachable(on: true) }

    var body: some View {
        let busy = desk.busy != nil || desk.stand == .settingUp
        VStack(alignment: .leading, spacing: 8) {
            Button { Task { await desk.turnOn(); tried = true } } label: {
                Text(on ? "Notifications on ✓" : busy ? "Asking…" : "Turn on notifications").padding(.horizontal, 12).padding(.vertical, 8)
            }
            .buttonStyle(SoftButtonStyle(tint: palette.acc))
            .disabled(busy || on)
            .accessibilityIdentifier("welcome-push")
            if tried, !busy, !on {
                let why = desk.stand.trouble(on: PushDesk.device)
                Text([why ?? "Not on yet.", desk.stand == .denied ? nil : "You can try again in Settings → On this phone."].compactMap { $0 }.joined(separator: " "))
                    .font(.footnote).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("welcome-push-why")
            }
        }
    }
}

// MARK: Following the app

/// Whose notifications come here, as far as the app knows, and whether it is in front.
private struct PushFor: Equatable {
    let server: String
    let auth: AuthState?
    let me: String?
    let front: Bool
    /// The server has answered since then.
    let visit: Int
}

private struct PushGo: Equatable {
    let page: String?
    let choices: Bool
    let ready: Bool
}

private struct FollowsPush: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var desk = PushDesk.shared

    func body(content: Content) -> some View {
        content
            // each time the app comes to the front: allowed or not may have changed in the iPhone's Settings meanwhile
            .onChange(of: PushFor(server: model.session.server, auth: model.auth, me: model.meId, front: phase == .active, visit: model.visits), initial: true) { _, now in
                guard now.front else { return }
                Task {
                    await desk.sync()
                    await desk.sweep()
                }
            }
            // a tap while nobody is signed in waits until somebody is
            .onChange(of: PushGo(page: desk.page, choices: desk.choices, ready: model.stage == .main), initial: true) { _, now in
                guard now.ready else { return }
                if now.choices {
                    desk.choices = false
                    if !simple { model.openSetting("notify") }
                }
                if let page = now.page {
                    desk.page = nil
                    if !simple { go(PushPage.of(page, owner: model.isOwner || model.auth?.enabled != true)) }
                }
            }
    }

    /// The Simple app has none of these pages; it opens as it was.
    private var simple: Bool { model.me?.settings.appMode == "simple" }

    private func go(_ page: PushPage) {
        switch page {
        case .tonight: model.tab = .tonight
        case .rhythm: model.tab = .rhythm
        case .sleep(let review): if review { model.openSleep(.review) } else { model.tab = .sleep }
        case .settings(let id): if let id { model.openSetting(id) } else { model.tab = .settings }
        case .web(let path): if let url = URL(string: model.session.server + path) { openURL(url) }
        }
    }
}

extension View {
    /// Keeps this phone on the server's list for notifications, and opens the page a tapped one is about.
    func followsPush() -> some View { modifier(FollowsPush()) }
}
