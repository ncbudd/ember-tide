import AppIntents

/// Siri, Shortcuts, Spotlight, and Action Button phrases for Ember & Tide.
///
/// iOS limits `AppShortcutsProvider` to at most 10 shortcuts. The 10 most frequent phrases are registered here;
/// `PauseBedIntent` remains available in the Shortcuts app, Spotlight, and custom automations as a standalone
/// `AppIntent`.
public struct EmberTideShortcuts: AppShortcutsProvider {
    public static var shortcutTileColor: ShortcutTileColor { .teal }

    @AppShortcutsBuilder
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: HotFlashIntent(),
            phrases: [
                "Hot flash in \(.applicationName)",
                "Start a hot flash in \(.applicationName)",
                "Cool my bed in \(.applicationName)",
                "I am hot in \(.applicationName)",
            ],
            shortTitle: "Hot Flash",
            systemImageName: "snowflake"
        )
        AppShortcut(
            intent: ColdFlashIntent(),
            phrases: [
                "Cold flash in \(.applicationName)",
                "Start a cold flash in \(.applicationName)",
                "Warm my bed in \(.applicationName)",
                "I am cold in \(.applicationName)",
            ],
            shortTitle: "Cold Flash",
            systemImageName: "sun.max"
        )
        AppShortcut(
            intent: StopFlashIntent(),
            phrases: [
                "Stop the flash in \(.applicationName)",
                "Stop my flash in \(.applicationName)",
            ],
            shortTitle: "Stop Flash",
            systemImageName: "stop.circle"
        )
        AppShortcut(
            intent: ExtendFlashIntent(),
            phrases: [
                "Extend the flash in \(.applicationName)",
                "More flash time in \(.applicationName)",
                "Five more minutes in \(.applicationName)",
            ],
            shortTitle: "Extend Flash",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: WarmerIntent(),
            phrases: [
                "Make my bed warmer in \(.applicationName)",
                "Bed warmer in \(.applicationName)",
                "Warm up my side in \(.applicationName)",
            ],
            shortTitle: "Warmer",
            systemImageName: "plus"
        )
        AppShortcut(
            intent: CoolerIntent(),
            phrases: [
                "Make my bed cooler in \(.applicationName)",
                "Bed cooler in \(.applicationName)",
                "Cool down my side in \(.applicationName)",
            ],
            shortTitle: "Cooler",
            systemImageName: "minus"
        )
        AppShortcut(
            intent: TurnSideOffIntent(),
            phrases: [
                "Turn off my side in \(.applicationName)",
                "Bed off tonight in \(.applicationName)",
                "Turn my bed off in \(.applicationName)",
            ],
            shortTitle: "Off Tonight",
            systemImageName: "moon.zzz"
        )
        AppShortcut(
            intent: TurnSideOnIntent(),
            phrases: [
                "Turn my side back on in \(.applicationName)",
                "Bed back on in \(.applicationName)",
                "Turn my bed on in \(.applicationName)",
            ],
            shortTitle: "Turn On",
            systemImageName: "power"
        )
        AppShortcut(
            intent: BedStatusIntent(),
            phrases: [
                "How is my bed in \(.applicationName)",
                "Check my bed in \(.applicationName)",
                "Bed status in \(.applicationName)",
            ],
            shortTitle: "How Is My Bed",
            systemImageName: "bed.double"
        )
        AppShortcut(
            intent: OpenNightScreenIntent(),
            phrases: [
                "Open night screen in \(.applicationName)",
                "Night screen in \(.applicationName)",
            ],
            shortTitle: "Night Screen",
            systemImageName: "moon.stars"
        )
    }
}
