import Foundation

/// Which morning cards ("night-<date>", "review-<date>", "sugg-<date>", or one suggestion on the last) are put away.
/// Like `web/src/components/morningAway.ts`.
///
/// At home the server keeps this, for every device: a card hides here at once, and comes back when the server did not
/// take it. The public demo is one server that many people look at, so nothing is sent there. What was put away is kept
/// on this device until the demo starts over: `demo_run` comes with the demo's cards (and only there), new after each reset.
public struct MorningAway: Sendable {
    private static let key = "demo-away"
    private let box: any KeyValueStore
    private var here: Set<String> = []

    public init(_ box: any KeyValueStore = DefaultsStore()) { self.box = box }

    /// One suggestion on a card. With another time or temperature it is a new suggestion, as on the server.
    public static func suggestion(_ s: ReviewSuggestion, on card: String) -> String {
        "\(card) \(s.id) \(SleepWords.signature(s.proposal))"
    }

    public func isAway(_ what: String, _ person: String, run: String?) -> Bool {
        let name = Self.name(what, person, run)
        return here.contains(name) || (run.map { kept($0).contains(name) } ?? false)
    }

    public mutating func putAway(_ what: [String], _ person: String, run: String?) {
        let names = what.map { Self.name($0, person, run) }
        here.formUnion(names)
        // what earlier runs of the demo left behind is forgotten here
        if let run, let data = try? JSONEncoder().encode(kept(run) + names) {
            box.set(String(decoding: data, as: UTF8.self), for: Self.key)
        }
    }

    /// The server did not take it.
    public mutating func bringBack(_ what: [String], _ person: String) {
        here.subtract(what.map { Self.name($0, person, nil) })
    }

    private static func name(_ what: String, _ person: String, _ run: String?) -> String { "\(run ?? "") \(person) \(what)" }

    /// On this device, from this run of the demo.
    private func kept(_ run: String) -> [String] {
        let all = box.string(Self.key).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
        return all.filter { $0.hasPrefix("\(run) ") }
    }
}
