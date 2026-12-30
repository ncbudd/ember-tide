import SwiftUI
import AppIntents
import ActivityKit
import EmberKit

/// Settings → Siri & Shortcuts: what can be said to Siri, where the widgets and buttons are found, and what they are
/// allowed to reach.
struct SettingsShortcuts: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var phase
    @State private var widgets = ""
    @State private var cardAllowed = true

    /// What Siri knows without any setting up: the same phrases as `EmberTideShortcuts`.
    private struct Phrase: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let say: String
        init(_ id: String, _ symbol: String, _ title: String, _ say: String) {
            self.id = id
            self.symbol = symbol
            self.title = title
            self.say = say
        }
    }

    private static let phrases = [
        Phrase("hot", "snowflake", "Hot flash", "Hot flash in Ember & Tide"),
        Phrase("cold", "sun.max", "Cold flash", "Cold flash in Ember & Tide"),
        Phrase("more", "plus.circle", "More time", "More time in Ember & Tide"),
        Phrase("stop", "stop.circle", "Stop the flash", "Stop the flash in Ember & Tide"),
        Phrase("warmer", "plus", "Warmer", "Warmer in Ember & Tide"),
        Phrase("cooler", "minus", "Cooler", "Cooler in Ember & Tide"),
        Phrase("off", "moon.zzz", "Off tonight", "Off tonight in Ember & Tide"),
        Phrase("on", "power", "Back on", "Back on in Ember & Tide"),
        Phrase("pause", "pause.circle", "Pause for an hour", "Pause for an hour in Ember & Tide"),
        Phrase("status", "bed.double", "How is my bed", "How is my bed in Ember & Tide"),
    ]

    var body: some View {
        SectionHeader("Say it to Siri")
        SettingsCard {
            ForEach(Self.phrases) { phrase in
                if phrase.id != Self.phrases.first?.id { RowLine() }
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: phrase.symbol).font(.body.weight(.medium)).foregroundStyle(palette.acc)
                        .frame(width: 28).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(phrase.title).font(.body).foregroundStyle(palette.text)
                        Text("“\(phrase.say)”").font(.footnote).foregroundStyle(palette.mute)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 52)
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("siri-\(phrase.id)")
            }
        }
        Note("For the other side or both, say “Hot flash on both sides in Ember & Tide”, or pick the side in the Shortcuts app. Your partner's side only does what they share with you.")
        ShortcutsLink()
            .shortcutsLinkStyle(palette.isLight ? .lightOutline : .darkOutline)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("shortcuts-open")

        SectionHeader("Widgets and buttons")
        SettingsCard {
            Row("On the Home Screen", detail: Self.homeSteps)
                .padding(.vertical, 8).accessibilityElement(children: .combine).accessibilityIdentifier("where-home")
            RowLine()
            Row("On the Lock Screen", detail: "Touch and hold the Lock Screen, tap Customize, then add a widget under the clock and pick Ember & Tide.")
                .padding(.vertical, 8).accessibilityElement(children: .combine).accessibilityIdentifier("where-lock")
            if #available(iOS 18.0, *) {
                RowLine()
                Row("In Control Center", detail: "Open Control Center, touch and hold an empty spot, tap Add a Control, and search for Ember & Tide: Hot flash, Cold flash, and a switch for your side.")
                    .padding(.vertical, 8).accessibilityElement(children: .combine).accessibilityIdentifier("where-control")
            }
            RowLine()
            Row("While a flash runs", detail: cardAllowed
                ? "The Lock Screen shows the time left, with a few minutes more and Stop."
                : "The Lock Screen can show the time left, with a few minutes more and Stop. Live Activities are turned off for Ember & Tide in the Settings app, so it does not show now.")
                .padding(.vertical, 8).accessibilityElement(children: .combine).accessibilityIdentifier("where-card")
        }

        SectionHeader("What they can reach")
        SettingsCard {
            Row("Widgets on this phone", detail: widgets)
                .padding(.vertical, 8).accessibilityElement(children: .combine).accessibilityIdentifier("widgets-state")
        }
        Note(model.auth?.enabled == true
             ? "Widgets and Control Center buttons carry a key that only reaches your own side: flashes, warmer and cooler, off and on. It cannot change settings, the other side or a guest side, and it stops working when you sign out. Siri and Shortcuts run in the app with your sign-in, as if you had tapped the button yourself."
             : "Widgets and Control Center buttons only act on your own side. Siri and Shortcuts run in the app, as if you had tapped the button yourself.")
            .task(id: Look(front: phase == .active, me: model.meId, signedIn: model.auth?.me != nil)) { await look() }
    }

    private static var homeSteps: String {
        if #available(iOS 18.0, *) {
            return "Touch and hold an empty spot on the Home Screen, tap Edit, then Add Widget, and pick Ember & Tide."
        }
        return "Touch and hold an empty spot on the Home Screen, tap the + at the top, and pick Ember & Tide."
    }

    private struct Look: Equatable {
        let front: Bool
        let me: String?
        let signedIn: Bool
    }

    /// What the widgets have right now (the key is made a moment after the app opens, so look twice).
    private func look() async {
        cardAllowed = ActivityAuthorizationInfo().areActivitiesEnabled
        for wait in [0.0, 1.5, 4] {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            if Task.isCancelled { return }
            let access = Outside.access()
            if let trouble = SharedAccess.trouble(access) {
                widgets = trouble == .signIn || trouble == .connect ? "Not set up yet. They are ready a moment after you open the app signed in." : trouble.note
            } else if let name = model.snapshot?.person(access?.side)?.name {
                widgets = "Ready. They show and change \(name)'s side."
                return
            } else {
                widgets = "Ready."
                return
            }
        }
    }
}
