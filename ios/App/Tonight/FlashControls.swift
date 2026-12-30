import SwiftUI
import EmberKit

/// A hot or cold flash that is running: how long is left, a few minutes more, and Stop.
struct FlashCard: View {
    @Environment(\.palette) private var palette
    let state: TonightState
    let flash: FlashState
    let onExtend: () -> Void
    let onStop: () -> Void

    var body: some View {
        let hot = flash.kind == "hot"
        let tint = hot ? palette.cool : palette.warm
        let more = (hot ? state.target.settings.hotFlash : state.target.settings.coldFlash)?.extendMin ?? 5
        SayAndDo {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Image(systemName: hot ? "snowflake" : "sun.max").foregroundStyle(tint).accessibilityHidden(true)
                    Text("\(hot ? "Hot flash" : "Cold flash")\(state.others ? " · \(state.target.name)" : "")")
                }
                .font(.body.weight(.medium))
                Text("\(Fmt.mmss((flash.end ?? state.snap.now) - state.snap.now)) left")
                    .font(.callout).monospacedDigit()
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("flash-countdown")
            }
            .foregroundStyle(palette.text)
        } buttons: {
            HStack(spacing: 8) {
                Button("+\(Fmt.fixed(more)) min", action: onExtend)
                    .accessibilityLabel("\(Fmt.fixed(more)) minutes more")
                    .accessibilityIdentifier("flash-extend")
                Button("Stop", action: onStop)
                    .accessibilityLabel("Stop the flash")
                    .accessibilityIdentifier("flash-stop")
            }
            .buttonStyle(PillButtonStyle())
            .fixedSize()
        }
        .strip(palette, edge: tint)
        .asGroup("flash-card")
    }
}

/// A side that was turned on by hand: how long it stays on, half an hour more, and Turn off.
struct ManualOnCard: View {
    @Environment(\.palette) private var palette
    let state: TonightState
    let onExtend: (Double) -> Void
    let onTurnOff: () -> Void

    var body: some View {
        let end = state.night.override?.endTs
        SayAndDo {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(state.doing)\(state.others ? " · \(state.target.name)" : "")")
                    .font(.body.weight(.medium)).foregroundStyle(palette.text)
                Text(end.map { "\(Fmt.mins($0 - state.snap.now)) left, then off" } ?? "Until your rhythm starts tonight")
                    .font(.footnote).monospacedDigit().foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("manual-remaining")
            }
        } buttons: {
            HStack(spacing: 8) {
                if let end {
                    Button("+30 min") { onExtend(end) }
                        .accessibilityLabel("30 minutes more")
                        .accessibilityIdentifier("manual-extend")
                }
                Button("Turn off", action: onTurnOff).accessibilityIdentifier("manual-off")
            }
            .buttonStyle(PillButtonStyle())
            .fixedSize()
        }
        .strip(palette, edge: palette.person(state.target))
        .asGroup("manual-card")
    }
}

private extension View {
    /// A flat card with a coloured edge: something is running.
    func strip(_ palette: Palette, edge: Color) -> some View {
        self.padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surf, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(edge, lineWidth: 1))
    }
}

/// The controls at the bottom of Tonight. Right-handed: the temperature (used most) sits under the thumb on the right,
/// the flashes on the left.
struct TonightDock: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let state: TonightState
    /// What Warmer and Cooler change: the target, or the temperature "Turn on" will start with.
    let shownC: Double?
    @Binding var until: AdjustUntil
    let onFlash: (_ kind: String) -> Void
    let onNudge: (_ sign: Double) -> Void
    let onMenu: () -> Void

    @ScaledMetric(relativeTo: .caption) private var stepWidth: CGFloat = 96

    var body: some View {
        VStack(spacing: 10) {
            row(flash("Hot flash", "Cool down fast", "snowflake", palette.cool, kind: "hot"),
                step("plus", "Warmer", 1, stopped: state.bedRange.atMax(shownC)))
            row(flash("Cold flash", "Warm up fast", "sun.max", palette.warm, kind: "cold"),
                step("minus", "Cooler", -1, stopped: state.bedRange.atMin(shownC)))

            if state.others {
                quiet(state.canAdjust ? "These change \(state.target.name)'s side"
                      : state.canFlash ? "Flashes only: \(state.target.name) hasn't shared the temperature"
                      : "\(state.target.name) hasn't shared their side")
                    .accessibilityIdentifier("for-whom")
            }
            if let note = state.night.roomNote?.text, !note.isEmpty {
                quiet("\(note).").accessibilityIdentifier("room-note")
            }

            HStack(spacing: 10) {
                if !state.showTurnOn && !state.manualOn {
                    let whole = until == .night
                    Button { until = whole ? .nextPhase : .night } label: {
                        HStack(spacing: 6) {
                            Text("Changes last \(whole ? "the rest of the night" : "until the next phase")").underline()
                            Image(systemName: "arrow.left.arrow.right").imageScale(.small)
                        }
                        .font(.footnote)
                        .foregroundStyle(palette.mute)
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Changes last \(whole ? "the rest of the night" : "until the next phase")")
                    .accessibilityHint("Switches between the next phase and the rest of the night")
                    .accessibilityIdentifier("adjust-until")
                }
                Spacer(minLength: 0)
                Button(action: onMenu) {
                    HStack(spacing: 6) {
                        Text("Tonight")
                        Image(systemName: "ellipsis")
                    }
                    .lineLimit(1)
                }
                .buttonStyle(PillButtonStyle())
                .fixedSize()
                .accessibilityLabel("More for tonight")
                .accessibilityIdentifier("tonight-menu")
            }
        }
    }

    /// A flash and the step next to it, as tall as the taller one.
    private func row(_ flash: some View, _ step: some View) -> some View {
        HStack(spacing: 10) {
            flash
            step.frame(width: min(stepWidth, 132))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(palette.mute)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    private func flash(_ title: String, _ detail: String, _ symbol: String, _ tint: Color, kind: String) -> some View {
        Button { onFlash(kind) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.caption).foregroundStyle(palette.mute)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(DockButtonStyle(tint: tint))
        .disabled(!state.canFlash || !state.connected || state.sideOff)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityIdentifier("\(kind)-flash")
    }

    private func step(_ symbol: String, _ name: String, _ sign: Double, stopped: Bool) -> some View {
        Button { onNudge(sign) } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.title3.weight(.regular)).frame(minHeight: 20)
                Text(name).font(.caption).foregroundStyle(palette.mute).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .buttonStyle(DockButtonStyle(tint: nil))
        .disabled(!state.canNudge || stopped)
        .accessibilityLabel(name)
        .accessibilityIdentifier(name.lowercased())
    }
}

/// The big buttons of the dock.
private struct DockButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    let tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        configuration.label
            .foregroundStyle(tint ?? palette.text)
            .padding(.horizontal, 8).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity)
            .background(tint?.opacity(configuration.isPressed ? 0.2 : 0.1) ?? (configuration.isPressed ? palette.raise : palette.surf), in: shape)
            .overlay(shape.strokeBorder(tint?.opacity(0.45) ?? palette.line2, lineWidth: 1))
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.35)
    }
}
