import AppIntents
import EmberKit
import SwiftUI

/// In-app reference page listing the Siri phrases, Shortcuts actions, and a button to open them in the Shortcuts
/// app. Lives in `ios/Intents/` so it stays in sync with `EmberTideShortcuts`; wire it into Settings as described
/// in `ios/Intents/SETUP.md`.
public struct SiriShortcutsGuideView: View {
    public struct PhraseItem: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        public let phrase: String
        public let detail: String
        public let symbol: String
    }

    public static let phrases: [PhraseItem] = [
        PhraseItem(id: "hot-flash", title: "Hot flash", phrase: "Hey Siri, hot flash in Ember & Tide",
                   detail: QuickAction.hotFlash.subtitle, symbol: QuickAction.hotFlash.symbolName),
        PhraseItem(id: "cold-flash", title: "Cold flash", phrase: "Hey Siri, cold flash in Ember & Tide",
                   detail: QuickAction.coldFlash.subtitle, symbol: QuickAction.coldFlash.symbolName),
        PhraseItem(id: "extend-flash", title: "More time", phrase: "Hey Siri, extend the flash in Ember & Tide",
                   detail: QuickAction.extendFlash.subtitle, symbol: QuickAction.extendFlash.symbolName),
        PhraseItem(id: "stop-flash", title: "Stop the flash", phrase: "Hey Siri, stop the flash in Ember & Tide",
                   detail: QuickAction.stopFlash.subtitle, symbol: QuickAction.stopFlash.symbolName),
        PhraseItem(id: "warmer", title: "Warmer", phrase: "Hey Siri, make my bed warmer in Ember & Tide",
                   detail: QuickAction.warmer.subtitle, symbol: QuickAction.warmer.symbolName),
        PhraseItem(id: "cooler", title: "Cooler", phrase: "Hey Siri, make my bed cooler in Ember & Tide",
                   detail: QuickAction.cooler.subtitle, symbol: QuickAction.cooler.symbolName),
        PhraseItem(id: "off-tonight", title: "Off tonight", phrase: "Hey Siri, bed off tonight in Ember & Tide",
                   detail: QuickAction.offTonight.subtitle, symbol: QuickAction.offTonight.symbolName),
        PhraseItem(id: "turn-on", title: "Turn back on", phrase: "Hey Siri, bed back on in Ember & Tide",
                   detail: QuickAction.turnOn.subtitle, symbol: QuickAction.turnOn.symbolName),
        PhraseItem(id: "status", title: "How is my bed", phrase: "Hey Siri, how is my bed in Ember & Tide",
                   detail: "Hear your side's temperature, state, and next change", symbol: "bed.double"),
        PhraseItem(id: "night-screen", title: "Night screen", phrase: "Hey Siri, open night screen in Ember & Tide",
                   detail: "Open the dim 3 AM screen with large buttons", symbol: "moon.stars"),
        PhraseItem(id: "pause", title: "Pause for an hour", phrase: "In Shortcuts: Pause Bed for an Hour",
                   detail: QuickAction.pause.subtitle, symbol: QuickAction.pause.symbolName),
    ]

    @Environment(\.colorScheme) private var scheme

    public init() {}

    public var body: some View {
        let isLight = scheme == .light
        let bg = isLight ? Color(red: 0.953, green: 0.925, blue: 0.890) : Color(red: 0.063, green: 0.055, blue: 0.071)
        let surf = isLight ? Color(red: 0.922, green: 0.890, blue: 0.847) : Color(red: 0.098, green: 0.086, blue: 0.110)
        let text = isLight ? Color(red: 0.086, green: 0.078, blue: 0.110) : Color(red: 0.949, green: 0.918, blue: 0.875)
        let mute = isLight ? Color(red: 0.251, green: 0.235, blue: 0.286) : Color(red: 0.639, green: 0.604, blue: 0.643)
        let acc = isLight ? Color(red: 0.090, green: 0.412, blue: 0.388) : Color(red: 0.373, green: 0.722, blue: 0.690)
        let line = isLight ? Color(red: 0.122, green: 0.114, blue: 0.153).opacity(0.12) : text.opacity(0.08)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Say any of these to Siri, run them from Spotlight, or assign them to the Action button. They work without opening the app.")
                    .font(.subheadline)
                    .foregroundStyle(mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("siri-guide-intro")

                ShortcutsLink()
                    .shortcutsLinkStyle(isLight ? .light : .dark)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("shortcuts-app-link")

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.phrases) { item in
                        if item.id != Self.phrases.first?.id {
                            Rectangle().fill(line).frame(height: 1)
                        }
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: item.symbol)
                                .font(.body.weight(.medium))
                                .foregroundStyle(acc)
                                .frame(width: 24, height: 24)
                                .padding(.top, 2)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(text)
                                Text(item.phrase)
                                    .font(.subheadline)
                                    .foregroundStyle(acc)
                                Text(item.detail)
                                    .font(.footnote)
                                    .foregroundStyle(mute)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 10)
                        .frame(minHeight: 52, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("siri-phrase-\(item.id)")
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(line, lineWidth: 1))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("siri-phrases-list")

                Text("In the Shortcuts app you can also pick which side each action runs on (my side, the other side, or both).")
                    .font(.footnote)
                    .foregroundStyle(mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("siri-guide-sides-note")
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(bg)
        .navigationTitle("Siri & Shortcuts")
        .navigationBarTitleDisplayMode(.inline)
    }
}
