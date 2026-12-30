import SwiftUI
import EmberKit

/// The Simple app (`app_mode == "simple"`): for someone who just wants their side of the bed to be right.
/// Three tabs (Home, Schedule, Me), big buttons, plain words, no charts. Matches `web/src/screens/SimpleApp.tsx`.
struct SimpleAppView: View {
    enum Tab: Hashable { case home, schedule, me }
    @State private var tab = Tab.home

    var body: some View {
        TabView(selection: $tab) {
            root { SimpleHomeView() }
                .tabItem { Label("Home", systemImage: "house") }
                .tag(Tab.home)
            root { SimpleScheduleView() }
                .tabItem { Label("Schedule", systemImage: "clock") }
                .tag(Tab.schedule)
            root { SimpleMeView() }
                .tabItem { Label("Me", systemImage: "person") }
                .tag(Tab.me)
        }
    }

    private func root<V: View>(@ViewBuilder _ view: () -> V) -> some View {
        NavigationStack { view().toolbar(.hidden, for: .navigationBar) }
    }
}

// MARK: Shared big controls for Simple Home and the black night screen

/// Two big flash buttons on the left (or extend + stop while a flash is running) and two tall + / − buttons on the
/// right under a right thumb. Reused by both `SimpleHomeView` and `SimpleNightView`.
struct SimpleBigControls: View {
    @Environment(\.palette) private var palette
    let activeFlash: FlashState?
    let extendLabel: String
    let stopLabel: String
    let flashesDisabled: Bool
    let stepsDisabled: Bool
    let showStepLabels: Bool
    let stepWidth: CGFloat
    let idPrefix: String
    let onHotFlash: () -> Void
    let onColdFlash: () -> Void
    let onExtend: () -> Void
    let onStop: () -> Void
    let onWarmer: () -> Void
    let onCooler: () -> Void

    @ScaledMetric(relativeTo: .body) private var scaledStepWidth: CGFloat = 104

    private var effectiveStepWidth: CGFloat {
        min(max(stepWidth, scaledStepWidth * (stepWidth / 104)), 140)
    }

    var body: some View {
        VStack(spacing: 12) {
            if activeFlash != nil {
                row(
                    left: plainButton(extendLabel, id: "\(idPrefix)flash-extend", action: onExtend),
                    right: stepButton("plus", "Warmer", id: "\(idPrefix)warmer", action: onWarmer)
                )
                row(
                    left: plainButton(stopLabel, id: "\(idPrefix)flash-stop", action: onStop),
                    right: stepButton("minus", "Cooler", id: "\(idPrefix)cooler", action: onCooler)
                )
            } else {
                row(
                    left: flashButton(title: "Hot flash", detail: "Cool down fast", symbol: "snowflake",
                                      tint: palette.cool, id: "\(idPrefix)hot-flash", action: onHotFlash),
                    right: stepButton("plus", "Warmer", id: "\(idPrefix)warmer", action: onWarmer)
                )
                row(
                    left: flashButton(title: "Cold flash", detail: "Warm up fast", symbol: "sun.max",
                                      tint: palette.warm, id: "\(idPrefix)cold-flash", action: onColdFlash),
                    right: stepButton("minus", "Cooler", id: "\(idPrefix)cooler", action: onCooler)
                )
            }
        }
    }

    private func row<L: View, R: View>(left: L, right: R) -> some View {
        HStack(spacing: 12) {
            left
            right.frame(width: effectiveStepWidth)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func flashButton(title: String, detail: String, symbol: String, tint: Color, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(palette.mute)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(SimpleBigButtonStyle(tint: tint, tintedFill: !palette.bgIsPureBlack))
        .disabled(flashesDisabled)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityIdentifier(id)
    }

    private func plainButton(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(SimpleBigButtonStyle(tint: nil, tintedFill: false))
        .accessibilityIdentifier(id)
    }

    private func stepButton(_ symbol: String, _ name: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.title2.weight(.light))
                    .frame(minHeight: 24)
                if showStepLabels {
                    Text(name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.mute)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .buttonStyle(SimpleBigButtonStyle(tint: nil, tintedFill: false))
        .disabled(stepsDisabled)
        .accessibilityLabel(name)
        .accessibilityIdentifier(id)
    }
}

private extension Palette {
    /// On the pure-black night screen, flash buttons use a tinted border on the dark surface (no tinted fill).
    var bgIsPureBlack: Bool { self == .amoled || self == .amoledRed }
}

/// Big rounded control button (`--r-lg` = 22pt radius, at least 76pt tall) for Simple Home and the night screen.
struct SimpleBigButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    let tint: Color?
    let tintedFill: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let fill: Color = {
            if let tint, tintedFill {
                return tint.opacity(configuration.isPressed ? 0.18 : 0.10)
            }
            return configuration.isPressed ? palette.raise : palette.surf
        }()
        let border: Color = tint?.opacity(0.45) ?? palette.line2

        configuration.label
            .foregroundStyle(tint ?? palette.text)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 76, maxHeight: .infinity)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: 1))
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.35)
    }
}
