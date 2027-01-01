import SwiftUI
import EmberKit

/// The app's colours: the same palette as the web app (theme.css), in its dark, light and black (night screen) forms.
struct Palette: Equatable {
    var bg: Color, surf: Color, raise: Color, edge: Color
    var text: Color, mute: Color, faint: Color
    var cool: Color, warm: Color, acc: Color
    var good: Color, warn: Color, bad: Color
    var line: Color, line2: Color
    var isLight: Bool

    static let dark = Palette(
        bg: Color(hex: 0x100e12), surf: Color(hex: 0x19161c), raise: Color(hex: 0x252029), edge: Color(hex: 0x2e2832),
        text: Color(hex: 0xf2eadf), mute: Color(hex: 0xa39aa4), faint: Color(hex: 0x948c97),
        cool: Color(hex: 0x5fb8b0), warm: Color(hex: 0xee8a55), acc: Color(hex: 0x5fb8b0),
        good: Color(hex: 0x8fbf9a), warn: Color(hex: 0xe0b45c), bad: Color(hex: 0xd9705f),
        line: Color(hex: 0xf2eadf, opacity: 0.08), line2: Color(hex: 0xf2eadf, opacity: 0.16), isLight: false)

    static let light = Palette(
        bg: Color(hex: 0xf3ece3), surf: Color(hex: 0xebe3d8), raise: Color(hex: 0xe1d7ca), edge: Color(hex: 0xcdbfae),
        text: Color(hex: 0x16141c), mute: Color(hex: 0x403c49), faint: Color(hex: 0x534e5b),
        cool: Color(hex: 0x176963), warm: Color(hex: 0x9c4517), acc: Color(hex: 0x176963),
        good: Color(hex: 0x316b40), warn: Color(hex: 0x7a580d), bad: Color(hex: 0xa03b28),
        line: Color(hex: 0x1f1d27, opacity: 0.12), line2: Color(hex: 0x1f1d27, opacity: 0.24), isLight: true)

    /// A person's own colour (Settings, "Your colour"), or the colour of their side when they have not picked one.
    func person(_ p: PersonView?) -> Color {
        let key = (p?.settings.color).flatMap { $0.isEmpty ? nil : $0 } ?? (p?.zone == "right" ? "orange" : "teal")
        let d: [String: UInt32] = ["teal": 0x5fb8b0, "orange": 0xee8a55, "blue": 0x79aee8, "violet": 0xae9af0,
                                    "rose": 0xec8fae, "green": 0x93c47e, "gold": 0xe0b45c]
        let l: [String: UInt32] = ["teal": 0x176963, "orange": 0x9c4517, "blue": 0x1e5794, "violet": 0x5a4398,
                                    "rose": 0x9a2c52, "green": 0x386629, "gold": 0x76540c]
        return Color(hex: (isLight ? l : d)[key] ?? (isLight ? 0x176963 : 0x5fb8b0))
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255, opacity: opacity)
    }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette.dark }
extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// Light or dark, decided only by the phone's setting, the person's choice, or their schedule.
enum Appearance {
    /// The look the settings ask for; nil when it is the phone's own.
    static func chosen(settings: PersonSettings?, now: Date = Date(), calendar: Calendar = .current) -> ColorScheme? {
        guard let s = settings else { return nil }
        switch s.appearance {
        case "light": return .light
        case "dark": return .dark
        case "schedule":
            func mins(_ hm: String?) -> Int? {
                let parts = (hm ?? "").split(separator: ":").compactMap { Int($0) }
                return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
            }
            guard let lf = mins(s.lightFrom), let df = mins(s.darkFrom) else { return nil }
            let c = calendar.dateComponents([.hour, .minute], from: now)
            let cur = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            return (lf < df ? (cur >= lf && cur < df) : (cur >= lf || cur < df)) ? .light : .dark
        default: return nil
        }
    }
}

// MARK: Shared pieces

/// The main button of a screen: full width, tall enough for a thumb.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    var tint: Color?                             // for a button that deletes something
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(palette.bg)
            .background((tint ?? palette.acc).opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// A quieter button on a raised surface.
struct SoftButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    var tint: Color?
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle((tint ?? palette.text).opacity(enabled ? 1 : 0.45))
            .background(configuration.isPressed ? palette.edge : palette.raise, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// A text-only button, for the small choices under a form ("Forgot password?").
struct LinkButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline)
            .underline()
            .foregroundStyle(palette.acc.opacity(configuration.isPressed ? 0.6 : 1))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

extension View {
    /// A card: the raised surface everything on a screen sits on.
    func card(_ palette: Palette) -> some View {
        self.padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
    }
}

/// A labelled text field in the app's style.
struct LabeledField: View {
    @Environment(\.palette) private var palette
    let label: String
    @Binding var text: String
    var hint: String?
    var secure = false
    var id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.medium)).foregroundStyle(palette.mute)
            Group {
                if secure { SecureField("", text: $text) } else { TextField("", text: $text) }
            }
            .font(.body)
            .foregroundStyle(palette.text)
            .tint(palette.acc)
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(palette.surf, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
            if let hint { Text(hint).font(.footnote).foregroundStyle(palette.faint) }
        }
    }
}
