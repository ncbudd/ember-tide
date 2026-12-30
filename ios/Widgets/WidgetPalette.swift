import SwiftUI

/// Ember & Tide's palette for widgets and Live Activities, matching `ios/App/Core/Theme.swift` (`theme.css`).
/// All widget and Live Activity colours come from here — never raw `.white`, `.black`, or system greys.
struct WidgetPalette: Equatable {
    var bg: Color
    var surf: Color
    var raise: Color
    var edge: Color
    var text: Color
    var mute: Color
    var faint: Color
    var cool: Color
    var warm: Color
    var acc: Color
    var good: Color
    var warn: Color
    var bad: Color
    var line: Color
    var line2: Color
    var isLight: Bool

    static let dark = WidgetPalette(
        bg: Color(widgetHex: 0x100e12),
        surf: Color(widgetHex: 0x19161c),
        raise: Color(widgetHex: 0x252029),
        edge: Color(widgetHex: 0x2e2832),
        text: Color(widgetHex: 0xf2eadf),
        mute: Color(widgetHex: 0xa39aa4),
        faint: Color(widgetHex: 0x948c97),
        cool: Color(widgetHex: 0x5fb8b0),
        warm: Color(widgetHex: 0xee8a55),
        acc: Color(widgetHex: 0x5fb8b0),
        good: Color(widgetHex: 0x8fbf9a),
        warn: Color(widgetHex: 0xe0b45c),
        bad: Color(widgetHex: 0xd9705f),
        line: Color(widgetHex: 0xf2eadf, opacity: 0.08),
        line2: Color(widgetHex: 0xf2eadf, opacity: 0.16),
        isLight: false
    )

    static let light = WidgetPalette(
        bg: Color(widgetHex: 0xf3ece3),
        surf: Color(widgetHex: 0xebe3d8),
        raise: Color(widgetHex: 0xe1d7ca),
        edge: Color(widgetHex: 0xcdbfae),
        text: Color(widgetHex: 0x16141c),
        mute: Color(widgetHex: 0x403c49),
        faint: Color(widgetHex: 0x534e5b),
        cool: Color(widgetHex: 0x176963),
        warm: Color(widgetHex: 0x9c4517),
        acc: Color(widgetHex: 0x176963),
        good: Color(widgetHex: 0x316b40),
        warn: Color(widgetHex: 0x7a580d),
        bad: Color(widgetHex: 0xa03b28),
        line: Color(widgetHex: 0x1f1d27, opacity: 0.12),
        line2: Color(widgetHex: 0x1f1d27, opacity: 0.24),
        isLight: true
    )

    static func forScheme(_ scheme: ColorScheme) -> WidgetPalette {
        scheme == .light ? .light : .dark
    }

    /// A person's own colour key (`Fmt.colorKey`), matching `Theme.swift`.
    func person(colorKey: String) -> Color {
        let darkMap: [String: UInt32] = [
            "teal": 0x5fb8b0, "orange": 0xee8a55, "blue": 0x79aee8, "violet": 0xae9af0,
            "rose": 0xec8fae, "green": 0x93c47e, "gold": 0xe0b45c,
        ]
        let lightMap: [String: UInt32] = [
            "teal": 0x176963, "orange": 0x9c4517, "blue": 0x1e5794, "violet": 0x5a4398,
            "rose": 0x9a2c52, "green": 0x386629, "gold": 0x76540c,
        ]
        let map = isLight ? lightMap : darkMap
        return Color(widgetHex: map[colorKey] ?? (isLight ? 0x176963 : 0x5fb8b0))
    }
}

private extension Color {
    init(widgetHex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((widgetHex >> 16) & 0xff) / 255,
            green: Double((widgetHex >> 8) & 0xff) / 255,
            blue: Double(widgetHex & 0xff) / 255,
            opacity: opacity
        )
    }
}
