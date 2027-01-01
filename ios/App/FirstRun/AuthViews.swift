import SwiftUI
import EmberKit

// The entry-point screens used by Shell/RootView: ServerPickView, ConnectingView, SignInView, SecureOfferView,
// WhoAmIView, plus the shared chrome (FirstRunAuthFrame, AuthStepBar, AuthErrorBox, ChangeServerButton).
// SetupNeededView, ForgotPasswordView and JoinView live in SetupAndJoinViews.swift.

/// Frame for the pre-app auth screens: the calm background scene, BrandMark, "Ember & Tide", then the form.
struct FirstRunAuthFrame<Content: View>: View {
    @Environment(\.palette) private var palette
    var hero = false
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            PersonaSceneView(persona: .neutral, mode: .brand)
            ScrollView {
                VStack(alignment: .leading, spacing: hero ? 18 : 16) {
                    VStack(spacing: 10) {
                        BrandMarkView(size: hero ? .lg : .md)
                        Text("Ember & Tide")
                            .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, hero ? 56 : 44)
                    .padding(.bottom, 6)

                    content
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 32)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 0).background(palette.bg) }     // not under the clock
        }
    }
}

/// Step dots and a Back button for a short run of auth screens (Setup, Forgot password).
struct AuthStepBar: View {
    @Environment(\.palette) private var palette
    let at: Int
    let count: Int
    let onBack: (() -> Void)?

    var body: some View {
        HStack {
            if let onBack {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.subheadline.weight(.semibold))
                        Text("Back").font(.subheadline)
                    }
                    .foregroundStyle(palette.mute)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("auth-back")
            } else {
                Spacer().frame(width: 1, height: 1)
            }
            Spacer()
            if count > 0 {
                HStack(spacing: 6) {
                    ForEach(0..<count, id: \.self) { k in
                        Capsule()
                            .fill(k == at ? palette.acc : k < at ? palette.acc.opacity(0.45) : palette.line2)
                            .frame(width: k == at ? 22 : 8, height: 8)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Step \(at + 1) of \(count)")
                .accessibilityIdentifier("auth-steps")
            }
        }
        .frame(minHeight: 44)
    }
}

/// A calm, clearly-marked error note matching `.authapp .err` in firstrun.css.
/// Keeps `accessibilityIdentifier("form-error")` on the message text itself so UI tests read the exact wording.
struct AuthErrorBox: View {
    @Environment(\.palette) private var palette
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("!")
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.bg)
                .frame(width: 22, height: 22)
                .background(palette.bad, in: Circle())
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("form-error")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bad.opacity(0.13), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.bad.opacity(0.45), lineWidth: 1))
    }
}

/// The app's first screen: where is your Ember & Tide server?
struct ServerPickView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var address = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        FirstRunAuthFrame {
            Text("Connect to your home's Ember & Tide. Ask whoever set it up for the address, or open the invite link they sent you.")
                .foregroundStyle(palette.mute)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            LabeledField(label: "Server address", text: $address,
                         hint: "For example 192.168.1.20:8790 at home, or https://sleep.example.com", id: "server-address")
                .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go).onSubmit { submit() }
            if let error { AuthErrorBox(text: error) }
            Button(busy ? "Checking…" : "Continue") { submit() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || address.trimmingCharacters(in: .whitespaces).count < 4)
                .accessibilityIdentifier("server-continue")
            VStack(spacing: 6) {
                Button("Look around in the demo") { go(to: Self.demo) }
                    .buttonStyle(LinkButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("server-demo")
                Text("No server needed. The bed and the nights in it are made up, and it starts over every hour.")
                    .font(.footnote).foregroundStyle(palette.mute)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
        }
    }

    /// The public demo (docs/demo.md): a server like any other, with a made-up bed and no sign-in.
    private static let demo: String = {
        #if DEBUG
        let given = ProcessInfo.processInfo.arguments
        if let at = given.firstIndex(of: "--et-demo"), given.indices.contains(at + 1) { return given[at + 1] }
        #endif
        return "https://embertide-demo.homepush.dev"
    }()

    private func submit() { go(to: address) }

    private func go(to place: String) {
        let trimmed = place.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, trimmed.count >= 4 else { return }
        busy = true
        error = nil
        Task {
            FirstRunPendingLink.shared.forget()
            FirstRunPendingLink.shared.capture(from: trimmed)          // before: the next screen opens with it
            do {
                try await model.chooseServer(trimmed)
            } catch {
                FirstRunPendingLink.shared.forget()
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

/// Waiting for the server's first answer; says so only once it has been silent for a few seconds.
struct ConnectingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var retrying = false

    var body: some View {
        FirstRunAuthFrame {
            Text(model.unreadable != nil ? "This app can't read what your server sends. Update the app, then the server."
                 : model.down && model.stranger ? "A different Ember & Tide server answers at this address. If you set yours up again, tap the address below and choose it once more."
                 : model.down && model.downLong ? "Can't reach your server. Retrying…" : "Connecting…")
                .foregroundStyle(palette.mute)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityIdentifier("connecting")
            if model.unreadable != nil {
                ChangeServerButton()
            } else if model.down && (model.downLong || model.stranger) {
                Button(retrying ? "Trying…" : "Try again now") {
                    retrying = true
                    Task { await model.retryNow(); retrying = false }
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(retrying)
                .accessibilityIdentifier("retry-now")
                ChangeServerButton()
            }
        }
    }
}

struct ChangeServerButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button("Server: \(model.serverHost) · change") {
            FirstRunPendingLink.shared.forget()
            model.changeServer()
        }
        .buttonStyle(LinkButtonStyle())
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityIdentifier("change-server")
    }
}

/// Sign in, Forgot password (both steps), and Join with an invite link or code.
struct SignInView: View {
    private enum Mode: Equatable { case login, forgot, join }

    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var mode: Mode = .login
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focus: Field?
    private enum Field { case username, password }

    var body: some View {
        Group {
            switch mode {
            case .login:
                loginForm
            case .forgot:
                ForgotPasswordView(initialUsername: username, onBack: { mode = .login }) { await model.probe() }
            case .join:
                JoinView(initialCode: FirstRunPendingLink.shared.inviteCode ?? "", onBack: {
                    FirstRunPendingLink.shared.forget()
                    mode = .login
                }) {
                    FirstRunPendingLink.shared.forget()
                    await model.probe()
                }
            }
        }
        .onAppear {
            if FirstRunPendingLink.shared.inviteCode?.isEmpty == false { mode = .join }
        }
    }

    private var loginForm: some View {
        FirstRunAuthFrame {
            if let denied = model.auth?.proxyDenied, !denied.isEmpty {
                AuthErrorBox(text: denied)
            }
            Text("Sign in to your bed.")
                .foregroundStyle(palette.mute)
                .frame(maxWidth: .infinity, alignment: .center)
            LabeledField(label: "Username", text: $username, id: "username")
                .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($focus, equals: .username).submitLabel(.next).onSubmit { focus = .password }
            LabeledField(label: "Password", text: $password, secure: true, id: "password")
                .textContentType(.password)
                .focused($focus, equals: .password).submitLabel(.go).onSubmit { submit() }
            if let error { AuthErrorBox(text: error) }
            Button(busy ? "Signing in…" : "Sign in") { submit() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || username.isEmpty || password.isEmpty)
                .accessibilityIdentifier("sign-in")
            VStack(spacing: 2) {
                ChangeServerButton()
                Button("Forgot password?") { mode = .forgot }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("forgot-password")
                Button("Have an invite link or code?") { mode = .join }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("open-join")
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func submit() {
        guard !busy, !username.isEmpty, !password.isEmpty else { return }
        busy = true
        error = nil
        Task {
            do { try await model.signIn(username: username, password: password) } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

/// Asked once, calmly: the server says it also has an encrypted address. Only the person can tell it is really
/// theirs (a plain-http answer on the home Wi-Fi could be faked), so the app never moves there on its own.
struct SecureOfferView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let address: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Use the secure address?").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(address.replacingOccurrences(of: "https://", with: ""))
                .font(.headline)
                .accessibilityIdentifier("secure-offer-address")
            Text("Your server says it can also be reached here, encrypted, at home and away. Say yes only if you recognise this address. Your home address stays as a backup.")
                .font(.subheadline).foregroundStyle(palette.mute)
            HStack(spacing: 10) {
                Button("No thanks") { Task { await model.answerSecureOffer(false) } }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityIdentifier("secure-offer-no")
                Button("Use it") { Task { await model.answerSecureOffer(true) } }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("secure-offer-yes")
            }
            .padding(.top, 6)
        }
        .padding(22)
        .foregroundStyle(palette.text)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(palette.bg)
        .presentationDetents([.height(300)])
    }
}

/// An account without a side, or an install without sign-in: whose phone is this? Drawn the way this bed names its
/// sides. Someone who has not been through the welcome gets it next (`WelcomeGate`).
struct WhoAmIView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        let people = model.snapshot?.people ?? []
        GeometryReader { space in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Who's using this phone?")
                        .font(.largeTitle)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("who-title")
                    Text("Tap your side of the bed. You can change this later in Settings.")
                        .foregroundStyle(palette.mute)
                        .fixedSize(horizontal: false, vertical: true)
                    let halves = sides(people)
                    if !halves.isEmpty {
                        BedSidePickerView(value: nil, halves: halves, label: "Whose phone is this") { side in
                            if let p = people.first(where: { $0.zone == side.rawValue }) { model.setMe(p.id) }
                        }
                    }
                    ForEach(people.filter { BedSide(rawValue: $0.zone ?? "") == nil }) { p in
                        Button(p.name) { model.setMe(p.id) }
                            .buttonStyle(SoftButtonStyle(tint: palette.person(p)))
                            .accessibilityIdentifier("who-\(p.id)")
                    }
                }
                .padding(22)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity, minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func sides(_ people: [PersonView]) -> [BedSide: BedSidePickerView.Half] {
        var out: [BedSide: BedSidePickerView.Half] = [:]
        for p in people {
            guard let side = BedSide(rawValue: p.zone ?? "") else { continue }
            let runs = p.persona == "tide" ? "Tide, runs hot" : p.persona == "ember" ? "Ember, runs cold" : nil
            out[side] = BedSidePickerView.Half(name: p.name, color: palette.person(p), detail: runs, id: "who-\(p.id)")
        }
        return out
    }
}
