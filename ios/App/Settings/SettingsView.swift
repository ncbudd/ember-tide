import SwiftUI
import EmberKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        Screen(title: "Settings") {
            VStack(alignment: .leading, spacing: 10) {
                Text("This phone").font(.footnote.weight(.semibold)).foregroundStyle(palette.mute)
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
