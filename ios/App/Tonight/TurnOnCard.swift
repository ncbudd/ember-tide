import SwiftUI
import EmberKit

/// The rhythm has the side off (daytime, or done for the night): turn it on by hand, for a nap or an early night. The
/// temperature is set with the dock's Cooler and Warmer (one set of controls).
struct TurnOnCard: View {
    @Environment(\.palette) private var palette
    let state: TonightState
    let tempC: Double
    @Binding var minutes: Int?
    let onStart: () -> Void

    private static let lengths: [(minutes: Int?, label: String, spoken: String, id: String)] = [
        (30, "30 min", "30 minutes", "30"), (60, "1 h", "1 hour", "60"), (90, "1½ h", "1½ hours", "90"),
        (120, "2 h", "2 hours", "120"), (nil, "Bedtime", "until bedtime", "bedtime"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Segments(label: "For how long", options: Self.lengths.map { option in
                .init(id: "turnon-len-\(option.id)", label: option.label, spoken: option.spoken, on: minutes == option.minutes) {
                    minutes = option.minutes
                }
            }, trough: palette.bg)
            SayAndDo {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(state.temp(tempC)).font(.title2).monospacedDigit()
                            .accessibilityIdentifier("turnon-temp")
                        Text(minutes.map { "until \(state.clock(state.snap.now + Double($0) * 60))" } ?? "until bedtime")
                            .font(.subheadline).foregroundStyle(palette.mute)
                            .accessibilityIdentifier("turnon-ends")
                    }
                    Text("Set it with Cooler and Warmer")
                        .font(.footnote).foregroundStyle(palette.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } buttons: {
                Button("Turn on", action: onStart)
                    .buttonStyle(GoButtonStyle())
                    .disabled(!state.connected)
                    .accessibilityIdentifier("turnon-start")
            }
        }
        .card(palette)
        .asGroup("turnon-card")
    }
}

/// The night is on, but the side went off after the out-of-bed hold (or the bed lost whoever was there): carrying on
/// here means "carry on with my night", not a by-hand session the night would cancel at once.
struct OnHoldCard: View {
    @Environment(\.palette) private var palette
    let state: TonightState
    let onResume: () -> Void

    var body: some View {
        SayAndDo {
            VStack(alignment: .leading, spacing: 3) {
                Text("Your night is on hold").font(.body)
                Text("The bed hasn't seen anyone on \(state.whose) side for a while")
                    .font(.footnote).foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            Button("Resume", action: onResume)
                .buttonStyle(GoButtonStyle())
                .disabled(!state.connected)
                .accessibilityIdentifier("on-hold-resume")
        }
        .card(palette)
        .asGroup("on-hold-card")
    }
}

/// Two to five choices in one capsule, one of them chosen. They wrap onto more lines at the very large text sizes.
struct Segments: View {
    struct Option: Identifiable {
        let id: String
        let label: String
        var spoken: String?
        let on: Bool
        var enabled = true
        let choose: () -> Void
    }

    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let label: String
    let options: [Option]
    /// The colour of the trough the choices sit in.
    let trough: Color

    var body: some View {
        Group {
            if textSize.isAccessibilitySize {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 4)], spacing: 4) { choices }
            } else {
                HStack(spacing: 2) { choices }
            }
        }
        .padding(3)
        .background(trough, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 25, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private var choices: some View {
        ForEach(options) { option in
            Button(action: option.choose) {
                Text(option.label)
                    .font(.subheadline.weight(option.on ? .medium : .regular))
                    .lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(option.on ? palette.text : palette.mute)
                    .background(option.on ? palette.raise : .clear, in: Capsule())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!option.enabled)
            .opacity(option.enabled ? 1 : 0.4)
            .accessibilityLabel(option.spoken ?? option.label)
            .accessibilityAddTraits(option.on ? .isSelected : [])
            .accessibilityIdentifier(option.id)
        }
    }
}
