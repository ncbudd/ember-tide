import Accessibility
import SwiftUI
import UIKit
import EmberKit

/// Who is signed in here: signing out, inviting the partner, the password, the devices that are signed in, and deleting
/// the account.
struct SettingsAccount: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    private enum Part { case password, devices, delete }
    @State private var open: Part?
    @State private var invited: String?
    @State private var message: String?

    var body: some View {
        if model.auth?.enabled == true, let me = model.auth?.me { signedIn(me) } else {
            SettingsCard {
                Text("Sign-in is turned off on this server, so anyone on your home network can use it. Turn it on before opening it to the internet (Studio → Settings → People and access says how).")
                    .font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sign-in-off")
            }
            .settingRow("account")
        }
    }

    @ViewBuilder private func signedIn(_ me: AuthMe) -> some View {
        SettingsCard {
            SettingRow(id: "account", title: "Signed in as \(me.name ?? "")", detail: Self.role(me.role)) {
                SettingPill("Sign out", id: "account-sign-out") { Task { await model.signOut() } }
            }
            if me.role == "owner", let partner = model.snapshot?.people.first(where: { $0.id != me.person }) {
                RowLine()
                invitation(partner)
            }
        }
        if me.kind == "user" {
            SettingsCard {
                part(.password, "Change password", "password")
                if open == .password {
                    PasswordForm { said in
                        message = said
                        open = nil
                    }
                }
                RowLine()
                part(.devices, "Signed-in devices", "signed-in-devices")
                if open == .devices { SignedInDevices { message = $0 } }
                RowLine()
                part(.delete, "Delete account", "delete-account")
                if open == .delete { DeleteAccountForm() }
            }
        }
        if let message {
            Text(message).font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("account-message")
        }
    }

    private static func role(_ role: String?) -> String {
        switch role {
        case "owner": return "Owner · can set up devices and invite people"
        case "viewer": return "Can look, can't change anything"
        default: return "Your side, plus whatever your partner shares"
        }
    }

    /// A row that opens what is under it.
    private func part(_ which: Part, _ title: String, _ id: String) -> some View {
        let isOpen = open == which
        return Button {
            message = nil
            withAnimation(.easeOut(duration: 0.18)) { open = isOpen ? nil : which }
        } label: {
            Row(title: title) {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.faint)
                    .rotationEffect(.degrees(isOpen ? 90 : 0)).accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "open" : "closed")
        .accessibilityIdentifier("account-\(id)")
        .settingRow(id)
    }

    // MARK: Inviting

    @ViewBuilder private func invitation(_ partner: PersonView) -> some View {
        BusyButton { await invite(partner) } label: { _ in
            OpenRow(title: "Invite \(partner.name)", detail: "Sends a one-time sign-up link. Only people you invite can make an account.")
                .multilineTextAlignment(.leading).padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("account-invite")
        if let link = invited {
            VStack(alignment: .leading, spacing: 10) {
                Text(link).font(.footnote).monospaced().textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("invite-link")
                HStack(spacing: 10) {
                    Button("Copy link") {
                        UIPasteboard.general.string = link
                        message = "Link copied. Paste it into a message."
                    }
                    .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("invite-copy")
                    ShareLink(item: "Here's your link for Ember & Tide (our bed). Open it, pick a username and password, and you're in: \(link)") { Text("Share…") }
                        .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("invite-share")
                }
                Note("Works once, for 7 days. Their account then stays until you remove it in Studio → Settings → People and access.")
            }
            .padding(.vertical, 8)
        }
    }

    private func invite(_ partner: PersonView) async {
        do {
            let answer = try await model.api.json("POST", "/api/auth/invites", body: ["person": .string(partner.id), "role": "sleeper"])
            guard let path = answer["path"].string else { throw APIError("the server's answer couldn't be read", write: true) }
            message = nil
            invited = model.session.server + path
        } catch { message = error.localizedDescription }
    }
}

// MARK: Password

private struct PasswordForm: View {
    @Environment(AppModel.self) private var model
    let done: (String) -> Void
    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledField(label: "Current password", text: $current, secure: true, id: "password-current").textContentType(.password)
            LabeledField(label: "New password", text: $new, secure: true, id: "password-new")
            LabeledField(label: "New password again", text: $again, secure: true, id: "password-again")
            if let problem { ErrorLine(text: problem) }
            BusyButton(action: change) { _ in Text("Change password") }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(current.isEmpty || new.isEmpty || again.isEmpty)
                .accessibilityIdentifier("password-change")
            Note("Changing it signs out your other devices.")
        }
        .padding(.top, 4).padding(.bottom, 14)
    }

    private func change() async {
        problem = nil
        guard new == again else {
            problem = "The two new passwords don't match."
            return
        }
        do {
            let answer = try await model.api.json("POST", "/api/auth/me/password", body: ["current": .string(current), "new": .string(new)])
            let others = answer["signed_out_elsewhere"].int ?? 0
            done("Password changed." + (others > 0 ? " Signed out \(others) other device\(others > 1 ? "s" : "")." : ""))
        } catch { problem = error.localizedDescription }
    }
}

// MARK: Deleting the account

/// What it means here, the choice about the nights, and the password. Also in the Simple app, on Me.
struct DeleteAccountForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var info: Loaded<DeleteAccountInfo> = .waiting
    @State private var erase = false
    @State private var password = ""
    @State private var problem: String?

    var body: some View {
        LoadedView(state: info, retry: { Task { await load() } }) { info in
            if let blocked = info.blocked, !blocked.isEmpty { words([blocked]) } else { form(info) }
        }
        .padding(.top, 4).padding(.bottom, 14)
        .task { await load() }
    }

    private func form(_ info: DeleteAccountInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            words(AccountWords.deleting(info, erase: erase))
            if info.canErase {
                SettingToggle(id: "delete-erase", title: "Also delete my nights and what was learned about me", isOn: erase) { on in
                    erase = on
                    // the sentences above have changed: VoiceOver says the one that did
                    AccessibilityNotification.Announcement(AccountWords.deleting(info, erase: on).dropFirst().first ?? "").post()
                }
            }
            LabeledField(label: "Your password", text: $password, secure: true, id: "delete-password").textContentType(.password)
            if let problem { ErrorLine(text: problem) }
            BusyButton { await delete(info) } label: { busy in Text(busy ? "Deleting…" : "Delete my account") }
                .buttonStyle(PrimaryButtonStyle(tint: palette.bad))
                .disabled(password.isEmpty)
                .accessibilityIdentifier("delete-my-account")
        }
    }

    private func words(_ sentences: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(sentences, id: \.self) { Text($0).font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("delete-words")
    }

    private func load() async {
        do { info = .there(try await model.api.get("/api/auth/me/delete", as: DeleteAccountInfo.self)) } catch let e as APIError where e.status == 404 {
            info = .there(DeleteAccountInfo(blocked: AccountWords.serverOld))
        } catch { info = .failed(error.localizedDescription) }
    }

    private func delete(_ info: DeleteAccountInfo) async {
        problem = nil
        do { try await model.deleteAccount(password: password, erase: erase && info.canErase) } catch { problem = error.localizedDescription }
    }
}

// MARK: Devices

/// A phone, computer or browser that is signed in as this person.
private struct SignedInDevice: Decodable, Identifiable {
    let id: String
    let seen: Double?
    let agent: String?
    let ip: String?
    let current: Bool?

    /// "iPhone · Safari", from what it says it is: good enough to recognise your own devices.
    var name: String {
        guard let a = agent, !a.isEmpty else { return "Unknown device" }
        if a.contains("CFNetwork") || a.contains("EmberTide/") { return "iPhone · Ember & Tide" }       // this app, not a browser
        func first(_ marks: [(String, String)], _ otherwise: String) -> String { marks.first { a.contains($0.0) }?.1 ?? otherwise }
        let system = first([("iPad", "iPad"), ("iPhone", "iPhone"), ("Android", "Android"), ("Windows", "Windows"), ("Mac OS X", "Mac"), ("Linux", "Linux")], "Device")
        let script = ["python", "curl", "httpx"].contains { a.lowercased().contains($0) }
        let browser = first([("Firefox/", "Firefox"), ("Edg/", "Edge"), ("Chrome/", "Chrome"), ("Safari/", "Safari")], script ? "script" : "browser")
        return "\(system) · \(browser)"
    }
}

/// A limited key a phone made for its widget and tile, or for the watch (never the sign-in itself).
private struct SignedInKey: Decodable, Identifiable {
    let id: String
    let scope: String?
    let lastUsed: Double?
    let thisDevice: Bool?
    var name: String { scope == "watch" ? "Watch" : "Phone widget and tile" }
}

private struct SignedInDevices: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let say: (String) -> Void
    @State private var devices: Loaded<[SignedInDevice]> = .waiting
    @State private var keys: [SignedInKey] = []
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LoadedView(state: devices, retry: { Task { await load() } }) { list in
                ForEach(list) { d in
                    SettingRow(id: "session-\(d.id)", title: d.name + (d.current == true ? " · this one" : ""),
                               detail: "last used \(SettingsWords.ago(d.seen))\((d.ip ?? "").isEmpty ? "" : " · \(d.ip ?? "")")") {
                        if d.current != true {
                            SettingPill("Sign out", id: "session-out-\(d.id)") { act("DELETE", "/api/auth/me/sessions/\(d.id)") }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("session")
                }
                if list.count > 1 {
                    Button("Sign out everywhere else") { act("POST", "/api/auth/me/sessions/others") }
                        .buttonStyle(SoftButtonStyle()).padding(.vertical, 8).accessibilityIdentifier("sessions-out-others")
                }
            }
            if !keys.isEmpty {
                Note("Your watch and home-screen widget. They can only show your side and change its temperature, flashes and tonight. Signing out of the phone that set one up ends it.")
                    .padding(.top, 10)
                ForEach(keys) { k in
                    SettingRow(id: "key-\(k.id)", title: k.name + (k.thisDevice == true ? " · from this phone" : ""),
                               detail: k.lastUsed.map { "last used \(SettingsWords.ago($0))" } ?? "not used yet") {
                        SettingPill("Revoke", id: "key-revoke-\(k.id)") {
                            act("DELETE", "/api/auth/me/device-tokens/\(k.id)",
                                said: "\(k.name) key revoked. Opening the app on that phone makes a new one.")
                        }
                    }
                }
            }
        }
        .disabled(busy)
        .padding(.bottom, 6)
        .task { await load() }
    }

    private func load() async {
        do { devices = .there(try await model.api.get("/api/auth/me/sessions", as: [SignedInDevice].self)) } catch {
            if devices.value == nil { devices = .failed(error.localizedDescription) }
        }
        keys = (try? await model.api.get("/api/auth/me/device-tokens", as: [SignedInKey].self)) ?? []
    }

    private func act(_ method: String, _ path: String, said: String? = nil) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                if method == "POST" { _ = try await model.api.json(method, path, body: [:]) } else { _ = try await model.api.json(method, path) }
                if let said { say(said) }
            } catch { say(error.localizedDescription) }
            await load()
            busy = false
        }
    }
}
