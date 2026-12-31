import SwiftUI
import EmberKit

// What the Settings pages about the bed and the household share: a sheet that asks before something is done.

/// A sheet that asks first: its title, what will happen, and the choices at the bottom, where the thumb is. The
/// choices stay in view while the words above them scroll.
struct BedAsk<Content: View, Buttons: View>: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.dismiss) private var dismiss
    let id: String
    let title: String
    /// Long enough to want the whole screen.
    var tall = false
    /// With a way to close it at the top, where none of the choices at the bottom is "leave it".
    var closes = false
    /// What went wrong when a choice was made. It stays in view above the choices, also with the keyboard up.
    var problem: String?
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        let big = textSize.isAccessibilitySize
        let row = big ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, closes ? 48 : 0)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("\(id)-title")
                content
            }
            .padding(.horizontal, 22).padding(.top, 26).padding(.bottom, 12)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .overlay(alignment: .topTrailing) {
            // stays put while the words scroll under it
            if closes {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(palette.mute)
                        .frame(width: 44, height: 44)
                        .background(palette.raise, in: Circle())
                        .overlay(Circle().strokeBorder(palette.line2, lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.top, 16).padding(.trailing, 16)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("\(id)-close")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let problem {
                    Text(problem).font(.subheadline).foregroundStyle(palette.bad)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("\(id)-problem")
                }
                row { buttons }
            }
            .padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 12)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .background(palette.bg)
        }
        .foregroundStyle(palette.text)
        .tint(palette.acc)
        .background(palette.bg)
        .presentationDetents(tall || big ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// A paragraph in a sheet that asks.
struct BedAskText: View {
    @Environment(\.palette) private var palette
    let text: String
    var quiet = false
    init(_ text: String, quiet: Bool = false) {
        self.text = text
        self.quiet = quiet
    }
    var body: some View {
        Text(text).font(quiet ? .footnote : .subheadline).foregroundStyle(quiet ? palette.faint : palette.mute)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What the server said when it refused, or the web app's own words when it said nothing.
func bedProblem(_ error: Error) -> String {
    let said = error.localizedDescription
    return said.isEmpty ? "That didn't work." : said
}
