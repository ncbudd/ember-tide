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
        }
        .onOpenURL { url in
            address = url.absoluteString
            submit()
        }
    }

    private func submit() {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, trimmed.count >= 4 else { return }
        busy = true
        error = nil
        Task {
            FirstRunPendingLink.shared.setupCode = nil
            FirstRunPendingLink.shared.inviteCode = nil
            FirstRunPendingLink.shared.capture(from: trimmed)
            do {
                try await model.chooseServer(trimmed)
            } catch {
                FirstRunPendingLink.shared.setupCode = nil
                FirstRunPendingLink.shared.inviteCode = nil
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
                 : model.down && model.downLong ? "Can't reach your server. Retrying…" : "Connecting…")
                .foregroundStyle(palette.mute)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityIdentifier("connecting")
            if model.unreadable != nil {
                ChangeServerButton()
            } else if model.down && model.downLong {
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
            FirstRunPendingLink.shared.setupCode = nil
            FirstRunPendingLink.shared.inviteCode = nil
            model.changeServer()
        }
        .buttonStyle(LinkButtonStyle())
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
                ForgotPasswordView(initialUsername: username, onBack: { mode = .login }) {
                    mode = .login
                    await model.probe()
                }
            case .join:
                JoinView(initialCode: FirstRunPendingLink.shared.inviteCode ?? "", onBack: {
                    FirstRunPendingLink.shared.inviteCode = nil
                    mode = .login
                }) {
                    FirstRunPendingLink.shared.inviteCode = nil
                    mode = .login
                    await model.probe()
                }
            }
        }
        .onAppear {
            if let code = FirstRunPendingLink.shared.inviteCode, !code.isEmpty {
                mode = .join
            }
        }
        .onOpenURL { url in
            FirstRunPendingLink.shared.capture(from: url.absoluteString)
            if let code = FirstRunPendingLink.shared.inviteCode, !code.isEmpty {
                mode = .join
            }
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

/// An account without a side, or an install without sign-in: whose phone is this?
/// Uses `BedSidePickerView` so left/right labels and drawing order respect `GET /api/bed-orientation`.
/// When the chosen person has not finished first-time setup yet (`needsWelcome`), opens `WelcomeView` before entering
/// the tabs.
struct WhoAmIView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @State private var welcomingId: String?

    var body: some View {
        if let wid = welcomingId, let person = model.snapshot?.person(wid) {
            WelcomeView(me: person) {
                welcomingId = nil
                model.setMe(wid)
            }
        } else {
            pickerBody
                .task { await BedOrientationStore.shared.refresh(using: model.api) }
                .onChange(of: scenePhase) { _, now in
                    if now == .active { Task { await BedOrientationStore.shared.refresh(using: model.api) } }
                }
        }
    }

    private var pickerBody: some View {
        let people = model.snapshot?.people ?? []
        let halves = BedSidePickerView.peopleHalves(people, palette: palette, includePersona: true)
        let extras = people.filter { $0.zone != "left" && $0.zone != "right" }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Who's using this phone?")
                    .font(.largeTitle)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("who-title")
                Text("Tap your side of the bed. You can change this later in Settings.")
                    .foregroundStyle(palette.mute)

                if !halves.isEmpty {
                    BedSidePickerView(
                        value: nil,
                        halves: halves,
                        caption: "As you lie in bed, which side is yours? Tap it.",
                        groupLabel: "Whose phone is this"
                    ) { zone in
                        if let p = people.first(where: { $0.zone == zone.rawValue }) {
                            pick(p)
                        }
                    }
                }

                ForEach(extras) { p in
                    Button { pick(p) } label: {
                        Text(p.name).font(.title3.weight(.semibold))
                    }
                    .buttonStyle(SoftButtonStyle(tint: palette.person(p)))
                    .accessibilityIdentifier("who-\(p.id)")
                }
            }
            .padding(22)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func pick(_ person: PersonView) {
        if FirstRunRules.needsWelcome(person, auth: model.auth) {
            welcomingId = person.id
        } else {
            model.setMe(person.id)
        }
    }
}
