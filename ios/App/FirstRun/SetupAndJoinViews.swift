import SwiftUI
import EmberKit

// First-time server setup (SetupNeededView), Forgot password (both steps), and Join with an invite link or code.
// Mirrors Setup, Forgot, and Join in web/src/auth.tsx.

private extension View {
    /// A field for a new password: iOS can suggest a strong one. Not in the UI tests, where its cover swallows what is typed.
    func newPassword() -> some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--et-reset") { return textContentType(.oneTimeCode) }
        #endif
        return textContentType(.newPassword)
    }
}

// MARK: Setup (first-time setup of a new server)

/// Two short screens: hello, then the owner account (setup code, username, password, time zone).
/// Entry point used by Shell/RootView when `model.stage == .setup`.
struct SetupNeededView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var step = 0
    @State private var fromLink = ""
    @State private var code = ""
    @State private var username = ""
    @State private var password = ""
    @State private var passwordAgain = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focus: Field?
    private enum Field { case code, username, password, passwordAgain }

    private var deviceZone: String? {
        model.auth?.tzMissing == true ? FirstRunRules.deviceZone() : nil
    }

    var body: some View {
        Group {
            if step == 0 {
                helloStep
            } else {
                accountStep
            }
        }
        .onAppear { prefillFromPendingLink() }
    }

    private func prefillFromPendingLink() {
        if let pending = FirstRunPendingLink.shared.setupCode, !pending.isEmpty, code.isEmpty {
            fromLink = pending
            code = pending
        }
    }

    private var helloStep: some View {
        FirstRunAuthFrame(hero: true) {
            VStack(spacing: 14) {
                Text("Two sides of the bed.\nOne calm night.")
                    .font(.title2.weight(.light))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("setup-tagline")

                Text("Each of you gets your own temperature through the night, starting when you get into bed.")
                    .font(.body)
                    .foregroundStyle(palette.mute)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Get started") {
                    withAnimation(.easeOut(duration: 0.25)) { step = 1 }
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 12)
                .accessibilityIdentifier("setup-start")

                Text("Runs on your own server at home.")
                    .font(.footnote)
                    .foregroundStyle(palette.faint)
                    .multilineTextAlignment(.center)

                ChangeServerButton()
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var accountStep: some View {
        FirstRunAuthFrame {
            AuthStepBar(at: 1, count: 2) {
                withAnimation(.easeOut(duration: 0.25)) { step = 0 }
            }

            Text("Make your account")
                .font(.title2.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("setup-title")

            Text("You'll be the owner: you can add devices and invite the other sleeper.")
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)

            LabeledField(
                label: "Setup code",
                text: $code,
                hint: fromLink.isEmpty
                    ? "The installer showed it at the end. It is also in the server's log: in Home Assistant, the app's Log tab; with Docker, docker compose logs embertide."
                    : "Filled in from your link.",
                id: "setup-code"
            )
            .textContentType(.oneTimeCode)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focus, equals: .code)
            .submitLabel(.next)
            .onSubmit { focus = .username }

            LabeledField(
                label: "Username",
                text: $username,
                hint: "Letters, numbers, dots or dashes.",
                id: "setup-username"
            )
            .textContentType(.username)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focus, equals: .username)
            .submitLabel(.next)
            .onSubmit { focus = .password }

            LabeledField(
                label: "Password",
                text: $password,
                hint: "At least 8 characters. A short sentence works well.",
                secure: true,
                id: "setup-password"
            )
            .newPassword()
            .focused($focus, equals: .password)
            .submitLabel(.next)
            .onSubmit { focus = .passwordAgain }

            LabeledField(
                label: "Password again",
                text: $passwordAgain,
                secure: true,
                id: "setup-password-again"
            )
            .newPassword()
            .focused($focus, equals: .passwordAgain)
            .submitLabel(.go)
            .onSubmit { submit() }

            if let error { AuthErrorBox(text: error) }

            if let zone = deviceZone {
                Text("Times will use \(zone.replacingOccurrences(of: "_", with: " ")), this device's time zone.")
                    .font(.footnote)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("setup-tz-note")
            }

            Button(busy ? "Setting up…" : "Create account") { submit() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || username.isEmpty || password.isEmpty || passwordAgain.isEmpty)
                .accessibilityIdentifier("setup-submit")

            ChangeServerButton()
        }
    }

    private func submit() {
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !cleanCode.isEmpty, !username.isEmpty, !password.isEmpty, !passwordAgain.isEmpty else { return }
        guard password == passwordAgain else {
            error = "The two passwords don't match."
            return
        }
        busy = true
        error = nil
        let personId = model.auth?.people?.first?.id
        var body: [String: JSONValue] = [
            "username": .string(username.trimmingCharacters(in: .whitespacesAndNewlines)),
            "password": .string(password),
            "person": personId.map { .string($0) } ?? .null,
            "setup_code": .string(cleanCode),
        ]
        if let zone = deviceZone {
            body["tz"] = .string(zone)
        }
        Task {
            do {
                let r = try await model.api.post("/api/auth/setup", .object(body), as: TokenAnswer.self)
                if let t = r.token, !t.isEmpty { model.session.token = t }
                FirstRunPendingLink.shared.forget()
                await model.probe()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

// MARK: Forgot password (both steps)

struct ForgotPasswordView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let initialUsername: String
    let onBack: () -> Void
    let onDone: @MainActor () async -> Void

    @State private var step = 0
    @State private var username: String
    @State private var logHint = ""
    @State private var code = ""
    @State private var password = ""
    @State private var passwordAgain = ""
    @State private var busy = false
    @State private var error: String?
    @State private var resending = false
    @State private var resendError: String?
    @State private var resent = false
    @FocusState private var focus: Field?
    private enum Field { case username, code, password, passwordAgain }

    init(initialUsername: String, onBack: @escaping () -> Void, onDone: @escaping @MainActor () async -> Void) {
        self.initialUsername = initialUsername
        self.onBack = onBack
        self.onDone = onDone
        _username = State(initialValue: initialUsername)
    }

    private var ownerNote: some View {
        Text("Not the owner? The owner can also send you a reset link from Studio, Settings, People and access.")
            .font(.footnote)
            .foregroundStyle(palette.faint)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        if step == 0 {
            requestStep
        } else {
            confirmStep
        }
    }

    private var requestStep: some View {
        FirstRunAuthFrame {
            AuthStepBar(at: 0, count: 2, onBack: onBack)

            Text("Reset your password")
                .font(.title2.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("forgot-title")

            Text("We'll write a one-time code to your server's log. Do this from home.")
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)

            LabeledField(label: "Username", text: $username, id: "forgot-username")
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .username)
                .submitLabel(.go)
                .onSubmit { requestCode() }

            if let error { AuthErrorBox(text: error) }

            Button(busy ? "Requesting…" : "Get a reset code") { requestCode() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("forgot-request")

            ownerNote
        }
    }

    private var confirmStep: some View {
        let shownError = error ?? resendError
        return FirstRunAuthFrame {
            AuthStepBar(at: 1, count: 2) {
                error = nil
                resendError = nil
                withAnimation(.easeOut(duration: 0.25)) { step = 0 }
            }

            Text("Reset your password")
                .font(.title2.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("forgot-title")

            Text("A reset code is in the server log now. It works for 30 minutes.")
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)

            if !logHint.isEmpty {
                Text(logHint)
                    .font(.footnote)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forgot-log-hint")
            }

            LabeledField(label: "Reset code", text: $code, hint: "Looks like ABCD-EFGH-JKLM", id: "forgot-code")
                .textContentType(.oneTimeCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .code)
                .submitLabel(.next)
                .onSubmit { focus = .password }

            LabeledField(label: "New password", text: $password, hint: "At least 8 characters.", secure: true, id: "forgot-password")
                .newPassword()
                .focused($focus, equals: .password)
                .submitLabel(.next)
                .onSubmit { focus = .passwordAgain }

            LabeledField(label: "New password again", text: $passwordAgain, secure: true, id: "forgot-password-again")
                .newPassword()
                .focused($focus, equals: .passwordAgain)
                .submitLabel(.go)
                .onSubmit { confirmReset() }

            if let shownError { AuthErrorBox(text: shownError) }

            Button(busy ? "Saving…" : "Set new password") { confirmReset() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty || passwordAgain.isEmpty)
                .accessibilityIdentifier("forgot-confirm")

            Button(resending ? "Sending…" : "Send a new code") { resendCode() }
                .buttonStyle(LinkButtonStyle())
                .disabled(resending)
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityIdentifier("forgot-resend")

            if resent {
                Text("A new code is in the server log now.")
                    .font(.footnote)
                    .foregroundStyle(palette.mute)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityIdentifier("forgot-resent")
            }

            ownerNote
        }
    }

    private func requestCode() {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !name.isEmpty else { return }
        busy = true
        error = nil
        Task {
            do {
                let r = try await model.api.post("/api/auth/forgot", ["username": .string(name)], as: ForgotAnswer.self)
                logHint = r.logHint ?? ""
                resendError = nil
                resent = false
                withAnimation(.easeOut(duration: 0.25)) { step = 1 }
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

    private func confirmReset() {
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !cleanCode.isEmpty, !password.isEmpty, !passwordAgain.isEmpty else { return }
        resendError = nil
        resent = false
        guard password == passwordAgain else {
            error = "The two passwords don't match."
            return
        }
        busy = true
        error = nil
        Task {
            do {
                let r = try await model.api.post(
                    "/api/auth/forgot/confirm",
                    ["code": .string(cleanCode), "password": .string(password)],
                    as: TokenAnswer.self
                )
                if let t = r.token, !t.isEmpty { model.session.token = t }
                await onDone()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

    private func resendCode() {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resending, !name.isEmpty else { return }
        resending = true
        resendError = nil
        resent = false
        Task {
            do {
                let r = try await model.api.post("/api/auth/forgot", ["username": .string(name)], as: ForgotAnswer.self)
                logHint = r.logHint ?? ""
                resent = true
            } catch {
                resendError = error.localizedDescription
            }
            resending = false
        }
    }
}

// MARK: Join (invite link or code, and owner-sent password reset link)

struct JoinView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let initialCode: String
    let onBack: () -> Void
    let onDone: @MainActor () async -> Void

    @State private var rawInput: String
    @State private var activeCode: String = ""
    @State private var checking = false
    @State private var invite: InviteInfo?
    @State private var checkError: String?
    @State private var username = ""
    @State private var password = ""
    @State private var passwordAgain = ""
    @State private var busy = false
    @State private var submitError: String?
    @FocusState private var focus: Field?
    private enum Field { case code, username, password, passwordAgain }

    init(initialCode: String, onBack: @escaping () -> Void, onDone: @escaping @MainActor () async -> Void) {
        self.initialCode = initialCode
        self.onBack = onBack
        self.onDone = onDone
        _rawInput = State(initialValue: initialCode)
    }

    var body: some View {
        FirstRunAuthFrame {
            if checking {
                Text("Checking your invite…")
                    .foregroundStyle(palette.mute)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityIdentifier("join-checking")
            } else if let checkError {
                AuthErrorBox(text: checkError)
                Button("Try another code") {
                    self.checkError = nil
                    self.invite = nil
                    self.activeCode = ""
                }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("join-retry")
                Button("Go to sign in", action: onBack)
                    .buttonStyle(LinkButtonStyle())
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityIdentifier("join-back-signin")
            } else if let invite {
                if let resetFor = invite.resetFor, !resetFor.isEmpty {
                    resetForm(resetFor)
                } else {
                    joinForm(invite)
                }
            } else {
                codeEntryForm
            }
        }
        .onAppear {
            if !initialCode.isEmpty {
                checkInvite(initialCode)
            }
        }
    }

    private var codeEntryForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            AuthStepBar(at: 0, count: 0, onBack: onBack)
            Text("Join with an invite")
                .font(.title2.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("join-title")
            Text("Paste the invite link or code the owner sent you.")
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
            LabeledField(label: "Invite link or code", text: $rawInput, id: "join-code")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .code)
                .submitLabel(.go)
                .onSubmit { checkInvite(rawInput) }
            Button("Continue") { checkInvite(rawInput) }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("join-check")
        }
    }

    private func resetForm(_ resetFor: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Set a new password for \(Text(resetFor).fontWeight(.semibold)). Every device signed in with the old one gets signed out.")
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("join-reset-copy")

            LabeledField(label: "New password", text: $password, hint: "At least 8 characters.", secure: true, id: "join-password")
                .newPassword()
                .focused($focus, equals: .password)
                .submitLabel(.next)
                .onSubmit { focus = .passwordAgain }

            LabeledField(label: "New password again", text: $passwordAgain, secure: true, id: "join-password-again")
                .newPassword()
                .focused($focus, equals: .passwordAgain)
                .submitLabel(.go)
                .onSubmit { acceptInvite(isReset: true) }

            if let submitError { AuthErrorBox(text: submitError) }

            Button(busy ? "Saving…" : "Set password and sign in") { acceptInvite(isReset: true) }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || password.isEmpty || passwordAgain.isEmpty)
                .accessibilityIdentifier("join-submit")

            Button("Go to sign in", action: onBack)
                .buttonStyle(LinkButtonStyle())
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityIdentifier("join-back-signin")
        }
    }

    private func joinForm(_ inv: InviteInfo) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            inviteIntro(inv)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("join-invite-copy")

            LabeledField(label: "Pick a username", text: $username, id: "join-username")
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .username)
                .submitLabel(.next)
                .onSubmit { focus = .password }

            LabeledField(label: "Password", text: $password, hint: "At least 8 characters.", secure: true, id: "join-password")
                .newPassword()
                .focused($focus, equals: .password)
                .submitLabel(.next)
                .onSubmit { focus = .passwordAgain }

            LabeledField(label: "Password again", text: $passwordAgain, secure: true, id: "join-password-again")
                .newPassword()
                .focused($focus, equals: .passwordAgain)
                .submitLabel(.go)
                .onSubmit { acceptInvite(isReset: false) }

            if let submitError { AuthErrorBox(text: submitError) }

            Button(busy ? "Joining…" : "Join") { acceptInvite(isReset: false) }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || username.isEmpty || password.isEmpty || passwordAgain.isEmpty)
                .accessibilityIdentifier("join-submit")

            Button("Go to sign in", action: onBack)
                .buttonStyle(LinkButtonStyle())
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityIdentifier("join-back-signin")
        }
    }

    private func inviteIntro(_ inv: InviteInfo) -> Text {
        if let personName = inv.personName, !personName.isEmpty {
            return Text("You're invited as \(Text(personName).fontWeight(.semibold)). Your side, your rhythm, your settings.")
        }
        if inv.role == "viewer" {
            return Text("You're invited to look in (no controls).")
        }
        return Text("You're invited.")
    }

    private func checkInvite(_ input: String) {
        let code = FirstRunPendingLink.extractInviteCode(input)
        guard !code.isEmpty else {
            checkError = "This link is missing its code. Ask for a new invite link."
            return
        }
        activeCode = code
        checking = true
        checkError = nil
        submitError = nil
        Task {
            do {
                invite = try await model.api.post("/api/auth/invite", ["code": .string(code)], as: InviteInfo.self)
            } catch {
                checkError = error.localizedDescription
            }
            checking = false
        }
    }

    private func acceptInvite(isReset: Bool) {
        guard !busy, !activeCode.isEmpty, !password.isEmpty, !passwordAgain.isEmpty else { return }
        if !isReset, username.isEmpty { return }
        guard password == passwordAgain else {
            submitError = "The two passwords don't match."
            return
        }
        busy = true
        submitError = nil
        let body: JSONValue = [
            "code": .string(activeCode),
            "username": .string(isReset ? "" : username.trimmingCharacters(in: .whitespacesAndNewlines)),
            "password": .string(password),
        ]
        Task {
            do {
                let r = try await model.api.post("/api/auth/accept", body, as: TokenAnswer.self)
                if let t = r.token, !t.isEmpty { model.session.token = t }
                await onDone()
            } catch {
                submitError = error.localizedDescription
            }
            busy = false
        }
    }
}
