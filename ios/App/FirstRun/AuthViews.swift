import SwiftUI
import EmberKit

/// The app's first screen: where is your Ember & Tide server?
struct ServerPickView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var address = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        AuthShell {
            Text("Connect to your home's Ember & Tide. Ask whoever set it up for the address, or open the invite link they sent you.")
                .foregroundStyle(palette.mute)
            LabeledField(label: "Server address", text: $address,
                         hint: "For example 192.168.1.20:8790 at home, or https://sleep.example.com", id: "server-address")
                .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go).onSubmit { submit() }
            if let error { ErrorLine(text: error) }
            Button(busy ? "Checking…" : "Continue") { submit() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || address.trimmingCharacters(in: .whitespaces).count < 4)
                .accessibilityIdentifier("server-continue")
        }
    }

    private func submit() {
        guard !busy, address.trimmingCharacters(in: .whitespaces).count >= 4 else { return }
        busy = true
        error = nil
        Task {
            do { try await model.chooseServer(address) } catch { self.error = error.localizedDescription }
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
        AuthShell {
            Text(model.unreadable != nil ? "This app can't read what your server sends. Update the app, then the server."
                 : model.down && model.downLong ? "Can't reach your server. Retrying…" : "Connecting…")
                .foregroundStyle(palette.mute)
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityIdentifier("connecting")
            if model.unreadable != nil {
                ChangeServerButton()
            } else if model.down && model.downLong {
                Button(retrying ? "Trying…" : "Try again now") {
                    retrying = true
                    Task { await model.retryNow(); retrying = false }
                }
                .buttonStyle(SoftButtonStyle()).disabled(retrying)
                ChangeServerButton()
            }
        }
    }
}

struct ChangeServerButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button("Server: \(model.serverHost) · change") { model.changeServer() }
            .buttonStyle(LinkButtonStyle())
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityIdentifier("change-server")
    }
}

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focus: Field?
    private enum Field { case username, password }

    var body: some View {
        AuthShell {
            Text("Sign in to your bed.").foregroundStyle(palette.mute)
            LabeledField(label: "Username", text: $username, id: "username")
                .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($focus, equals: .username).submitLabel(.next).onSubmit { focus = .password }
            LabeledField(label: "Password", text: $password, secure: true, id: "password")
                .textContentType(.password)
                .focused($focus, equals: .password).submitLabel(.go).onSubmit { submit() }
            if let error { ErrorLine(text: error) }
            Button(busy ? "Signing in…" : "Sign in") { submit() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || username.isEmpty || password.isEmpty)
                .accessibilityIdentifier("sign-in")
            ChangeServerButton()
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

/// A server nobody has set up yet. First-time setup itself comes with the setup screens.
struct SetupNeededView: View {
    @Environment(\.palette) private var palette
    var body: some View {
        AuthShell {
            Text("This server hasn't been set up yet.").foregroundStyle(palette.mute)
            ChangeServerButton()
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
            Text(address.replacingOccurrences(of: "https://", with: "")).font(.headline)
            Text("Your server says it can also be reached here, encrypted, at home and away. Say yes only if you recognise this address. Your home address stays as a backup.")
                .font(.subheadline).foregroundStyle(palette.mute)
            HStack(spacing: 10) {
                Button("No thanks") { Task { await model.answerSecureOffer(false) } }.buttonStyle(SoftButtonStyle())
                Button("Use it") { Task { await model.answerSecureOffer(true) } }.buttonStyle(PrimaryButtonStyle())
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
struct WhoAmIView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Who's using this phone?").font(.largeTitle).accessibilityAddTraits(.isHeader)
                Text("Tap your side of the bed. You can change this later in Settings.").foregroundStyle(palette.mute)
                ForEach(model.snapshot?.people ?? []) { p in
                    Button { model.setMe(p.id) } label: {
                        VStack(spacing: 4) {
                            Text(p.name).font(.title3.weight(.semibold))
                            if p.zone == "left" || p.zone == "right" {
                                Text(p.zone == "left" ? "Left side" : "Right side").font(.subheadline).foregroundStyle(palette.mute)
                            }
                        }
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(SoftButtonStyle(tint: palette.person(p)))
                    .accessibilityIdentifier("who-\(p.id)")
                }
            }
            .padding(22)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }
}
