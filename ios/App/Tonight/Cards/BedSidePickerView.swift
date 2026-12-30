import SwiftUI
import EmberKit

/// A drawing of the bed from above (headboard and pillows at the top) to pick a side or the whole bed.
/// Matches `web/src/components/BedSidePicker.tsx`.
struct BedSidePickerView: View {
    struct Half {
        var name: String?
        var color: Color?
    }

    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase

    @Binding var value: String
    var halves: [String: Half] = [:]
    var whole: String?
    var caption: String? = "As you lie in bed, which side is yours? Tap it."
    var label = "Your side of the bed"
    var disabled = false
    var foot = true

    private let naming = BedSideNaming.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let caption {
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 6) {
                Text("Headboard")
                    .font(.caption2)
                    .foregroundStyle(palette.mute)
                    .frame(maxWidth: .infinity, minHeight: 26)
                    .background(palette.raise, in: UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 4, bottomTrailingRadius: 4, topTrailingRadius: 12, style: .continuous))
                    .overlay(
                        UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 4, bottomTrailingRadius: 4, topTrailingRadius: 12, style: .continuous)
                            .strokeBorder(palette.line2, lineWidth: 1)
                    )
                    .accessibilityHidden(true)

                HStack(alignment: .top, spacing: 6) {
                    ForEach(naming.screenZones, id: \.self) { zone in
                        halfButton(zone)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
            .background(palette.bg, in: UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 16, bottomTrailingRadius: 16, topTrailingRadius: 6, style: .continuous))
            .overlay(
                UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 16, bottomTrailingRadius: 16, topTrailingRadius: 6, style: .continuous)
                    .strokeBorder(palette.line2, lineWidth: 2)
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)

            if foot {
                Text("Seen from the foot of the bed")
                    .font(.caption2)
                    .foregroundStyle(palette.faint)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityHidden(true)
            }

            if let whole {
                let on = value == "both"
                Button {
                    if !disabled { value = "both" }
                } label: {
                    Text(whole)
                        .font(.subheadline.weight(on ? .medium : .regular))
                        .foregroundStyle(palette.text)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(on ? palette.acc.opacity(0.22) : palette.surf, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            if on {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(palette.acc, lineWidth: 2)
                            } else {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(palette.line2, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("bed-side-both")
            }
        }
        .task { await naming.refresh(using: model.api) }
        .onChange(of: scenePhase) { _, now in
            if now == .active { Task { await naming.refresh(using: model.api) } }
        }
    }

    private func halfButton(_ zone: String) -> some View {
        let half = halves[zone]
        let on = value == zone || value == "both"
        let named = (half?.name ?? "").isEmpty == false
        let tint = half?.color ?? palette.acc
        let title = naming.sideTitle(zone)

        return Button {
            if !disabled { value = zone }
        } label: {
            ZStack(alignment: .bottomTrailing) {
                VStack(alignment: .leading, spacing: 3) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(palette.raise)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
                        .frame(height: 22)
                        .padding(.bottom, 5)
                        .accessibilityHidden(true)

                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.text)
                    Text("as you lie")
                        .font(.caption)
                        .foregroundStyle(on ? palette.text : palette.mute)

                    if let name = half?.name, !name.isEmpty {
                        HStack(spacing: 6) {
                            Circle().fill(tint).frame(width: 10, height: 10).accessibilityHidden(true)
                            Text(name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 5)
                    }
                    Spacer(minLength: 8)
                }
                .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)

                if on {
                    Text("✓")
                        .font(.headline)
                        .foregroundStyle(palette.text)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(
                on ? tint.opacity(0.24) : (named ? tint.opacity(0.09) : palette.surf),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                if on {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(tint, lineWidth: 2)
                } else if named {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(tint.opacity(0.55), lineWidth: 1.5)
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(palette.line2, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel("\(title) as you lie in bed" + (half?.name.map { ", \($0)" } ?? ""))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("bed-side-\(zone)")
    }
}
