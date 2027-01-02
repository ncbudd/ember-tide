import SwiftUI
import EmberKit

/// The one way to pick a side of the bed (web/src/components/BedSidePicker.tsx): a drawing of the bed from above,
/// headboard and pillows at the top, and you tap the half that's yours.
///
/// Left and right are always as you lie in bed. Seen from the foot of the bed that is mirrored: the side on your left
/// as you lie is on the right of the drawing. Which of the bed's own zones that is, the server says
/// (`BedOrientationStore`); nothing is drawn on the bed before it has.
struct BedSidePickerView: View {
    /// What a half shows of who sleeps there.
    struct Half {
        var name: String
        var color: Color
        var detail: String?
        var id: String?
    }

    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    let value: BedSide?
    let halves: [BedSide: Half]
    var label = "Your side of the bed"
    /// The line above the drawing; nil leaves it out.
    var caption: String? = "As you lie in bed, which side is yours? Tap it."
    let pick: (BedSide) -> Void

    private var orientation: BedOrientationStore { BedOrientationStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let caption {
                Text(caption)
                    .font(.subheadline).foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 6) {
                Text("Headboard")
                    .font(.caption2).foregroundStyle(palette.mute)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, minHeight: 26)
                    .background(palette.raise, in: headboard)
                    .overlay(headboard.strokeBorder(palette.line2, lineWidth: 1))
                    .accessibilityHidden(true)
                HStack(alignment: .top, spacing: 6) {
                    if orientation.known {
                        ForEach(orientation.screenZones, id: \.self) { half($0) }
                    } else {
                        Color.clear.frame(maxWidth: .infinity, minHeight: 148)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
            }
            .padding(.bottom, 10)
            .background(palette.bg, in: bed)
            .overlay(bed.strokeBorder(palette.line2, lineWidth: 2))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
            Text("Seen from the foot of the bed")
                .font(.caption2).foregroundStyle(palette.faint)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: 440)
        .task(id: scenePhase) { if scenePhase == .active { await orientation.refresh(model) } }
    }

    private var bed: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 12, style: .continuous)
    }
    private var headboard: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 4, bottomTrailingRadius: 4, topTrailingRadius: 12, style: .continuous)
    }

    private func half(_ zone: BedSide) -> some View {
        let who = halves[zone]
        let on = value == zone
        let color = who?.color ?? palette.acc
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let edge = on ? color : who == nil ? palette.line2 : color.opacity(0.55)
        return Button { pick(zone) } label: {
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.raise)
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
                    .frame(height: 22)
                    .padding(.bottom, 6)
                Text(orientation.sideTitle(zone)).font(.subheadline.weight(.semibold))
                Text("as you lie").font(.caption).foregroundStyle(on ? palette.text : palette.mute)
                if let who {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle().fill(color).frame(width: 10, height: 10)
                        Text(who.name).font(.subheadline.weight(.medium))
                    }
                    .padding(.top, 6)
                    if let detail = who.detail { Text(detail).font(.caption).foregroundStyle(palette.mute) }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(palette.text)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 148, maxHeight: .infinity, alignment: .topLeading)
            .background(color.opacity(on ? 0.24 : who == nil ? 0 : 0.09), in: shape)
            .background(palette.surf, in: shape)
            .overlay(shape.strokeBorder(edge, style: StrokeStyle(lineWidth: on ? 2 : 1.5, dash: who == nil && !on ? [5, 4] : [])))
            .overlay(alignment: .bottomTrailing) {
                if on { Image(systemName: "checkmark").font(.subheadline.weight(.bold)).foregroundStyle(palette.text).padding(10) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(orientation.sideAria(zone) + (who.map { ", \($0.name)" } ?? ""))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(who?.id ?? "bed-side-\(zone.rawValue)")
    }
}
