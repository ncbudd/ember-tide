import SwiftUI
import EmberKit

/// The Simple app, shown instead of the four tabs when a person's app style is "simple": for someone who just wants
/// their side of the bed to be right. Home, Schedule and Me, big buttons, plain words, no charts. Everything else stays
/// in Studio for whoever set it up. The same as the web app's `web/src/screens/SimpleApp.tsx`.
struct SimpleAppView: View {
    private enum Tab: Hashable { case home, schedule, me }
    @State private var tab = Tab.home

    var body: some View {
        // TODO(tonight-cards): the keys of a hardware keyboard (1, 2 and 3 for the tabs)
        TabView(selection: $tab) {
            root { SimpleHomeView() }.tabItem { Label("Home", systemImage: "house") }.tag(Tab.home)
            root { SimpleScheduleView() }.tabItem { Label("Schedule", systemImage: "clock") }.tag(Tab.schedule)
            root { SimpleMeView() }.tabItem { Label("Me", systemImage: "person") }.tag(Tab.me)
        }
    }

    /// As in the full app: each tab's first screen carries its own title and has no bar.
    private func root<V: View>(@ViewBuilder _ view: () -> V) -> some View {
        NavigationStack { view().toolbar(.hidden, for: .navigationBar) }
    }
}

// MARK: The big controls of Simple Home and of the night screen

/// Right-handed, as on Tonight: the temperature (used most) under the thumb on the right, the two flashes on the left.
/// While a flash runs, its place is taken by "more minutes" and "stop".
struct SimpleBigControls: View {
    @Environment(\.palette) private var palette
    @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1

    /// The flash that is running, if one is.
    let flash: FlashState?
    let moreLabel: String
    let stopLabel: String
    var flashesOff = false
    var stepsOff = false
    /// "Warmer" and "Cooler" written under the plus and the minus.
    var stepNames = true
    var stepWidth: CGFloat = 104
    /// Before every identifier, so the night screen's controls are told from Tonight's ("night-").
    var prefix = ""
    let onFlash: (_ kind: String) -> Void
    let onMore: () -> Void
    let onStop: () -> Void
    let onStep: (_ sign: Double) -> Void

    var body: some View {
        VStack(spacing: 12) {
            row(first, step("plus", "Warmer", 1))
            row(second, step("minus", "Cooler", -1))
        }
    }

    @ViewBuilder private var first: some View {
        if flash != nil {
            plain(moreLabel, id: "flash-extend", action: onMore)
        } else {
            flashButton("Hot flash", "Cool down fast", "snowflake", palette.cool, kind: "hot")
        }
    }

    @ViewBuilder private var second: some View {
        if flash != nil {
            plain(stopLabel, id: "flash-stop", action: onStop)
        } else {
            flashButton("Cold flash", "Warm up fast", "sun.max", palette.warm, kind: "cold")
        }
    }

    /// A flash and the step next to it, as tall as the taller one.
    private func row(_ left: some View, _ right: some View) -> some View {
        HStack(spacing: 12) {
            left
            right.frame(width: min(stepWidth * scale, 140))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func flashButton(_ title: String, _ detail: String, _ symbol: String, _ tint: Color, kind: String) -> some View {
        Button { onFlash(kind) } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title3)
                    Text(detail).font(.caption).foregroundStyle(palette.mute)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        // on black only the edge and the words carry the colour
        .buttonStyle(SimpleBigButtonStyle(tint: tint, filled: !palette.isNight))
        .disabled(flashesOff)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityIdentifier("\(prefix)\(kind)-flash")
    }

    private func plain(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.title3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(SimpleBigButtonStyle())
        .accessibilityIdentifier("\(prefix)\(id)")
    }

    private func step(_ symbol: String, _ name: String, _ sign: Double) -> some View {
        Button { onStep(sign) } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title.weight(.light)).frame(minHeight: 28)
                if stepNames {
                    Text(name).font(.caption.weight(.medium)).foregroundStyle(palette.mute)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
        }
        .buttonStyle(SimpleBigButtonStyle())
        .disabled(stepsOff)
        .accessibilityLabel(name)
        .accessibilityIdentifier("\(prefix)\(name.lowercased())")
    }
}

/// The big buttons of the Simple app and the night screen: at least 76 points tall.
struct SimpleBigButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    var tint: Color?
    /// A wash of the tint behind the words.
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let wash = tint.flatMap { filled ? $0.opacity(configuration.isPressed ? 0.2 : 0.1) : nil }
        configuration.label
            .foregroundStyle(tint ?? palette.text)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 76, maxHeight: .infinity)
            .background(wash ?? .clear, in: shape)
            .background(configuration.isPressed && wash == nil ? palette.raise : palette.surf, in: shape)
            .overlay(shape.strokeBorder(tint?.opacity(0.45) ?? palette.line2, lineWidth: 1))
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.35)
    }
}
