import SwiftUI
import EmberKit

// The one way to pick a side of the bed: a drawing of the bed from above, headboard and pillows at the top, and you
// tap the half that's yours. Respects `GET /api/bed-orientation` (`BedOrientationStore.shared.fromFoot`).
// Mirrors web/src/components/BedSidePicker.tsx.

struct BedHalfContent {
    var name: String?
    var color: Color?
    var detail: String?
    var accessibilityId: String?
}

struct BedSidePickerView: View {
    @Environment(\.palette) private var palette
    let value: BedSide?
    var halves: [BedSide: BedHalfContent] = [:]
    var caption: String? = "As you lie in bed, which side is yours? Tap it."
    var groupLabel: String = "Your side of the bed"
    var showFoot: Bool = true
    var disabled: Bool = false
    var onSelect: ((BedSide) -> Void)?

    private var orientation: BedOrientationStore { BedOrientationStore.shared }

    var body: some View {
        let zones = orientation.screenZones
        VStack(alignment: .leading, spacing: 8) {
            if let caption {
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 6) {
                // Headboard bar at top
                Text("Headboard")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.mute)
                    .frame(maxWidth: .infinity, minHeight: 26)
                    .background(palette.raise, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                    .accessibilityHidden(true)

                HStack(alignment: .top, spacing: 8) {
                    ForEach(zones, id: \.self) { zone in
                        halfView(zone)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
            .padding(.top, 2)
            .background(palette.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.line2, lineWidth: 2))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(groupLabel)

            if showFoot {
                Text("Seen from the foot of the bed")
                    .font(.caption)
                    .foregroundStyle(palette.faint)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func halfView(_ zone: BedSide) -> some View {
        let h = halves[zone]
        let selected = value == zone
        let named = (h?.name?.isEmpty == false)
        let accent = h?.color ?? palette.acc
        let title = orientation.sideTitle(zone)
        let ariaLabel = orientation.sideAria(zone) + (h?.name.map { ", \($0)" } ?? "")
        let id = h?.accessibilityId ?? "bed-side-\(zone.rawValue)"

        let cardContent = ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.raise)
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
                    .frame(height: 22)
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.text)

                Text("as you lie")
                    .font(.caption)
                    .foregroundStyle(selected ? palette.text : palette.mute)

                if let name = h?.name, !name.isEmpty {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(accent)
                            .frame(width: 10, height: 10)
                            .accessibilityHidden(true)
                        Text(name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 6)
                }

                if let detail = h?.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(palette.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 136, alignment: .topLeading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            if selected && onSelect != nil {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.text)
                    .padding(.trailing, 10)
                    .padding(.bottom, 8)
                    .accessibilityHidden(true)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? accent.opacity(0.24) : named ? accent.opacity(0.09) : palette.surf)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    selected ? accent : (named ? accent.opacity(0.55) : palette.line2),
                    style: StrokeStyle(lineWidth: selected ? 2 : 1.5, dash: (!selected && !named) ? [5, 4] : [])
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

        if let onSelect {
            Button {
                if !disabled { onSelect(zone) }
            } label: {
                cardContent
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .accessibilityLabel(ariaLabel)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier(id)
        } else {
            cardContent
                .accessibilityElement(children: .combine)
                .accessibilityLabel(ariaLabel)
                .accessibilityIdentifier(id)
        }
    }
}

extension BedSidePickerView {
    /// What each half shows when a person picks their side: theirs where they tapped, the partner's on the other half.
    static func personHalves(
        selected: BedSide,
        meName: String,
        meColor: Color,
        partner: PersonView?,
        palette: Palette
    ) -> [BedSide: BedHalfContent] {
        var out: [BedSide: BedHalfContent] = [
            selected: BedHalfContent(name: meName, color: meColor),
        ]
        if let partner {
            out[selected.other] = BedHalfContent(name: partner.name, color: palette.person(partner))
        }
        return out
    }

    /// Each half shows whoever sleeps there now (used by WhoAmIView).
    static func peopleHalves(_ people: [PersonView], palette: Palette, includePersona: Bool = true) -> [BedSide: BedHalfContent] {
        var out: [BedSide: BedHalfContent] = [:]
        for p in people {
            guard let z = p.zone.flatMap(BedSide.init(rawValue:)) else { continue }
            let line: String?
            if includePersona, p.persona == "tide" || p.persona == "ember" {
                line = p.persona == "tide" ? "Tide, runs hot" : "Ember, runs cold"
            } else {
                line = nil
            }
            out[z] = BedHalfContent(name: p.name, color: palette.person(p), detail: line, accessibilityId: "who-\(p.id)")
        }
        return out
    }
}
