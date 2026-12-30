import SwiftUI
import EmberKit

/// A drawing of the bed from above, headboard and pillows at the top, to pick a side of it or the whole bed. Left and
/// right are as you lie in bed, so seen from the foot of the bed the right side is drawn on the left. Like
/// `web/src/components/BedSidePicker.tsx`; the first setup has one of its own, for picking your side.
struct LayoutSidePicker: View {
    struct Half {
        var name: String?
        var color: Color?
    }

    @Environment(\.palette) private var palette
    /// The bed's own name of a side ("left", "right"), or "both".
    @Binding var value: String
    let halves: [String: Half]
    /// What the choice for the whole bed is called.
    let whole: String
    let caption: String
    let label: String

    var body: some View {
        let bed = UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 12, style: .continuous)
        let headboard = UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 4, bottomTrailingRadius: 4, topTrailingRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Text(caption).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                Text("Headboard").font(.caption2).foregroundStyle(palette.mute)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, minHeight: 26)
                    .background(palette.raise, in: headboard)
                    .overlay(headboard.strokeBorder(palette.line2, lineWidth: 1))
                    .accessibilityHidden(true)
                HStack(spacing: 6) {
                    ForEach(BedSideNaming.shared.screenZones, id: \.self) { half($0) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
            }
            .padding(.bottom, 10)
            .background(palette.bg, in: bed)
            .overlay(bed.strokeBorder(palette.line2, lineWidth: 2))
            Text("Seen from the foot of the bed").font(.caption2).foregroundStyle(palette.faint)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            wholeBed
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .sensoryFeedback(.selection, trigger: value)
    }

    private func half(_ zone: String) -> some View {
        let who = halves[zone], on = value == zone || value == "both"
        let color = who?.color ?? palette.acc
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let title = BedSideNaming.shared.title(zone)
        return Button { value = zone } label: {
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raise)
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
                    .frame(height: 22).padding(.bottom, 5)
                Text(title).font(.subheadline.weight(.semibold))
                Text("as you lie").font(.caption).foregroundStyle(on ? palette.text : palette.mute)
                if let name = who?.name {
                    HStack(spacing: 6) {
                        Circle().fill(color).frame(width: 10, height: 10)
                        Text(name).font(.subheadline.weight(.medium))
                    }
                    .padding(.top, 5)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(palette.text)
            .multilineTextAlignment(.leading)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 148, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .bottomTrailing) {
                if on { Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(palette.text).padding(12) }
            }
            .background(on ? color.opacity(0.24) : who?.name != nil ? color.opacity(0.09) : palette.surf, in: shape)
            .overlay(shape.strokeBorder(on ? color : who?.name != nil ? color.opacity(0.55) : palette.line2, lineWidth: on ? 2 : 1.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) as you lie in bed\(who?.name.map { ", \($0)" } ?? "")")
        .accessibilityAddTraits(value == zone ? .isSelected : [])
        .accessibilityIdentifier("bed-\(zone)")
    }

    private var wholeBed: some View {
        let on = value == "both"
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { value = "both" } label: {
            Text(whole).font(.subheadline.weight(on ? .medium : .regular))
                .foregroundStyle(palette.text)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(on ? palette.acc.opacity(0.22) : palette.surf, in: shape)
                .overlay(shape.strokeBorder(on ? palette.acc : palette.line2, lineWidth: on ? 2 : 1.5))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("bed-both")
    }
}
