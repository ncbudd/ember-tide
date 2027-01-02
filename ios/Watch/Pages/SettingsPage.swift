import SwiftUI
import EmberKit

/// Page 4: who is signed in, on which server, and the app's version. It scrolls, so its text follows the watch's
/// text size all the way.
struct SettingsPage: View {
    let bed: WatchBed

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return v.isEmpty ? WatchFace.appName : "Version \(v)"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text("Settings")
                    .font(.caption)
                    .foregroundStyle(WatchInk.mute)
                    .accessibilityIdentifier("watch-settings-title")
                VStack(spacing: 1) {
                    Text(bed.signedInLine)
                        .font(.footnote)
                        .foregroundStyle(WatchInk.text)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("watch-signed-in")
                    if let host = bed.hostLine {
                        Text(host)
                            .font(.caption)
                            .foregroundStyle(WatchInk.mute)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .accessibilityIdentifier("watch-host")
                    }
                }
                .padding(.top, 6)
                if let hint = bed.signInHint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(WatchInk.mute)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                        .accessibilityIdentifier("watch-sign-in-hint")
                }
                Text(version)
                    .font(.caption)
                    .foregroundStyle(WatchInk.mute)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 14)
                    .accessibilityIdentifier("watch-version")
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
        }
        .padding(.top, 1)                        // not touching the top edge, it does not scroll on under the clock
    }
}
