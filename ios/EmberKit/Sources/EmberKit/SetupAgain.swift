import Foundation

/// First-time setup run again from Settings starts on the person's own answers. The temperature unit is the one answer
/// that cannot simply be read back: a new person starts on their region's unit, because the saved one is only the
/// server's default until they have chosen. So a second run is told apart from a first one by a mark in
/// `settings.setup_steps`, which travels with the person to every device. The same rules as `web/src/welcomeUnits.ts`.
public enum SetupAgain {
    /// Left in `setup_steps` by "Run first-time setup again". No step has this name, so every step is asked again.
    public static let mark = "again"

    /// The unit setup starts on: the person's own once they have been through setup, else their region's.
    public static func startUnits(welcomed: Bool?, units: String?, steps: [String]?, region: String) -> String {
        welcomed == true || (steps ?? []).contains(mark) ? (units ?? "F") : region
    }

    /// The steps already done, without the mark of a second run.
    public static func stepsDone(_ steps: [String]?) -> [String] {
        (steps ?? []).filter { $0 != mark }
    }
}
