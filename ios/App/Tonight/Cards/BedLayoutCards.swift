import SwiftUI
import EmberKit

// Whole-bed / Split controls on Tonight, matching `web/src/components/BedLayout.tsx` (`wholeBed`, `splitText`,
// `LayoutSwitch`, `SplitOffCard`).

struct WholeBedInfo: Equatable {
    let layout: BedLayout
    let sleeperZone: String
    let otherZone: String
}

/// The bed's layout when one person has the whole bed, else nil (a side each: the usual two-person bed).
func wholeBed(_ snap: Snapshot?) -> WholeBedInfo? {
    guard let snap, let layout = snap.layout, layout.usual == "whole",
          let sleeper = snap.person(layout.sleeper),
          let zone = sleeper.zone, zone == "left" || zone == "right" else { return nil }
    return WholeBedInfo(layout: layout, sleeperZone: zone, otherZone: zone == "left" ? "right" : "left")
}

/// What Split does, in one line: "Right side: no heating or cooling, sleep still recorded. Back to …"
@MainActor
func splitText(_ layout: BedLayout, otherZone: String, fahrenheit: Bool, turnedOn: Bool = false,
               naming: BedSideNaming = .shared) -> String {
    let side = naming.sideLower(otherZone)
    let lead = side.prefix(1).uppercased() + side.dropFirst()
    let what: String
    if turnedOn {
        what = "turned on for tonight, at its own temperature"
    } else if layout.other == "off" {
        what = "no heating or cooling, sleep still recorded"
    } else {
        what = "its own temperature, \(Fmt.temp(layout.splitTempC, fahrenheit: fahrenheit))"
    }
    let back: String
    if layout.backToWhole == true, let mins = layout.backAfterMin {
        back = " Back to Whole bed \(Fmt.fixed(mins, 0)) min after it's empty in the morning."
    } else {
        back = ""
    }
    return "\(lead): \(what).\(back)"
}

/// Tonight, in a whole-bed home: Whole bed / Split. Split uses what's saved in Settings → Bed layouts.
struct LayoutSwitchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    let state: TonightState
    @State private var switches = 0

    private let naming = BedSideNaming.shared

    private var isOwner: Bool { model.auth?.enabled != true || model.isOwner }

    var body: some View {
        if let wb = wholeBed(state.snap) {
            let layout = wb.layout
            VStack(alignment: .leading, spacing: 6) {
                Segments(label: "Bed layout", options: [
                    .init(id: "layout-whole", label: "Whole bed", on: layout.live == "whole") {
                        pick("whole", current: layout.live)
                    },
                    .init(id: "layout-split", label: "Split", on: layout.live == "split") {
                        pick("split", current: layout.live)
                    },
                ], trough: palette.surf)

                if layout.live == "split" {
                    let turnedOn = layout.other == "off" && state.snap.guest?[wb.otherZone] != nil
                    VStack(alignment: .leading, spacing: 0) {
                        Text(splitText(layout, otherZone: wb.otherZone, fahrenheit: state.fahrenheit,
                                       turnedOn: turnedOn, naming: naming))
                            .font(.footnote)
                            .foregroundStyle(palette.mute)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("layout-split-note")
                        if isOwner {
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
            .task { await naming.refresh(using: model.api) }
            .onChange(of: scenePhase) { _, now in
                if now == .active { Task { await naming.refresh(using: model.api) } }
            }
        }
    }

    private func pick(_ live: String, current: String?) {
        guard live != current else { return }
        switches += 1
        Task { await model.act("/api/layout/live", ["live": .string(live)]) }
    }
}

/// Split with the other side off: that side's tab on Tonight. It isn't heated or cooled, its sleep is still recorded,
/// and one button turns it on for tonight at its own temperature (Settings → Bed layouts).
struct SplitOffCardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    let person: PersonView
    var compact = false
    @State private var taps = 0

    private let naming = BedSideNaming.shared

    private var fahrenheit: Bool { model.me?.settings.fahrenheit ?? true }

    var body: some View {
        let side = naming.sideLower(person.zone ?? "left")
        let title = side.prefix(1).uppercased() + side.dropFirst()
        let splitC = model.snapshot?.layout?.splitTempC

        VStack(alignment: .leading, spacing: 14) {
            Text("\(title) · split")
                .font(.caption.weight(.medium))
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(palette.faint)
                .accessibilityIdentifier("split-off-kicker")

            VStack(alignment: .leading, spacing: 6) {
                if !compact {
                    BigTempView(tempC: nil, fahrenheit: fahrenheit, tint: palette.mute, size: 88, stale: !model.connected)
                        .accessibilityIdentifier("split-off-temp")
                }
                Text("No heating or cooling tonight. Sleep on this side is still recorded.")
                    .font(.subheadline)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("split-off-line")
            }

            Button {
                taps += 1
                Task { await model.act("/api/layout/side-on") }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "power").font(.title3).accessibilityHidden(true)
                    Text("Turn this side on" + (splitC.map { " · \(Fmt.temp($0, fahrenheit: fahrenheit))" } ?? ""))
                        .font(.headline.weight(.regular))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(palette.text)
                .frame(maxWidth: .infinity, minHeight: 64)
                .padding(.horizontal, 16)
                .background(palette.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!model.connected)
            .opacity(model.connected ? 1 : 0.4)
            .accessibilityIdentifier("split-side-on")

            Text("It runs at its own temperature until the bed goes back to Whole bed.")
                .font(.footnote)
                .foregroundStyle(palette.faint)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("split-off-note")
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .asGroup("split-off-card")
        .accessibilityLabel("\(side) controls")
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
        .task { await naming.refresh(using: model.api) }
        .onChange(of: scenePhase) { _, now in
            if now == .active { Task { await naming.refresh(using: model.api) } }
        }
    }
}
