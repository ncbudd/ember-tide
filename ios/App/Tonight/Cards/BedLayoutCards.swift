import SwiftUI
import EmberKit

// A home where one person has the whole bed (Settings → Bed layouts). Like `web/src/components/BedLayout.tsx`.

/// The layout of such a home; nil in one with a side each, the usual two-person bed.
struct WholeBed {
    let layout: BedLayout
    /// The side nobody sleeps on, by the bed's own name.
    let otherZone: String

    init?(_ snap: Snapshot) {
        guard let layout = snap.layout, layout.usual == "whole", let sleeper = snap.person(layout.sleeper) else { return nil }
        self.layout = layout
        otherZone = sleeper.zone == "left" ? "right" : "left"
    }

    /// What Split does, in one line: "Right side: no heating or cooling, sleep still recorded. Back to …"
    @MainActor func splitText(fahrenheit: Bool, turnedOn: Bool) -> String {
        let what = turnedOn ? "turned on for tonight, at its own temperature"
            : layout.other == "off" ? "no heating or cooling, sleep still recorded"
            : "its own temperature, \(Fmt.temp(layout.splitTempC, fahrenheit: fahrenheit))"
        let back = layout.backToWhole == true
            ? " Back to Whole bed \(Fmt.fixed(layout.backAfterMin ?? 0)) min after it's empty in the morning." : ""
        return "\(BedSideNaming.shared.title(otherZone)): \(what).\(back)"
    }
}

/// Whole bed or Split, for tonight. Split does what is saved in Settings → Bed layouts.
struct LayoutSwitch: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let state: TonightState
    @State private var switches = 0

    var body: some View {
        if let bed = WholeBed(state.snap) {
            let live = bed.layout.live
            VStack(alignment: .leading, spacing: 6) {
                Segments(label: "Bed layout", options: [
                    .init(id: "layout-whole", label: "Whole bed", on: live == "whole") { pick("whole", live) },
                    .init(id: "layout-split", label: "Split", on: live == "split") { pick("split", live) },
                ], trough: palette.surf)
                if live == "split" {
                    let turnedOn = bed.layout.other == "off" && state.snap.guest?[bed.otherZone] != nil
                    VStack(alignment: .leading, spacing: 0) {
                        Note(bed.splitText(fahrenheit: state.fahrenheit, turnedOn: turnedOn))
                            .accessibilityIdentifier("layout-note")
                        if model.auth?.enabled != true || state.isOwner {
                            Button("Change") { model.openSetting("layout") }
                                .buttonStyle(LinkButtonStyle())
                                .accessibilityIdentifier("layout-change")
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
            .asGroup("layout-switch")
            .sensoryFeedback(.selection, trigger: switches)
        }
    }

    private func pick(_ wanted: String, _ live: String?) {
        guard wanted != live else { return }
        switches += 1
        Task { await model.act("/api/layout/live", ["live": .string(wanted)]) }
    }
}

/// Split with the other side off, in that side's place on Tonight: it isn't heated or cooled, its sleep is still
/// recorded, and one button turns it on for tonight at its own temperature.
struct SplitOffCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let state: TonightState
    /// Next to both sides, which already say "Off".
    let compact: Bool
    @State private var taps = 0

    var body: some View {
        let naming = BedSideNaming.shared, zone = state.target.zone
        VStack(alignment: .leading, spacing: 14) {
            CardKicker("\(naming.title(zone)) · split").accessibilityIdentifier("split-off-title")
            VStack(alignment: .leading, spacing: 6) {
                if !compact {
                    BigTempView(tempC: nil, fahrenheit: state.fahrenheit, tint: palette.mute, stale: !state.connected)
                        .accessibilityIdentifier("split-off-temp")
                }
                Text("No heating or cooling tonight. Sleep on this side is still recorded.")
                    .font(.subheadline).foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("split-off-line")
            }
            Button {
                taps += 1
                Task { await model.act("/api/layout/side-on") }
            } label: {
                PowerLabel(text: "Turn this side on" + (state.snap.layout.map { " · \(state.temp($0.splitTempC))" } ?? ""))
            }
            .buttonStyle(SideButtonStyle())
            .accessibilityIdentifier("split-side-on")
            Text("It runs at its own temperature until the bed goes back to Whole bed.")
                .font(.footnote).foregroundStyle(palette.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .asGroup("split-off-card")
        .accessibilityLabel("\(naming.lower(zone)) controls")
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
    }
}

/// The power sign and what a tap does.
struct PowerLabel: View {
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "power").font(.title3).accessibilityHidden(true)
            Text(text).font(.title3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The large plain buttons of a side without a rhythm: on or off, warmer, cooler.
struct SideButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        configuration.label
            .foregroundStyle(on ? palette.acc : palette.text)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity)
            .background(configuration.isPressed ? palette.edge : palette.surf, in: shape)
            .overlay(shape.strokeBorder(on ? palette.acc.opacity(0.5) : palette.line2, lineWidth: 1))
            .contentShape(shape)
    }
}
