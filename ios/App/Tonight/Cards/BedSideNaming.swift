import Foundation
import Observation
import EmberKit

/// Which way the bed names its sides (`GET /api/bed-orientation`). Most name them as you lie; some from the foot of the
/// bed, so the bed's "left" is the right side as you lie. A zone always keeps the bed's own name ("left", "right"); only
/// what is written on the screen follows this. Remembered on this phone, so the words are right from the first moment.
@MainActor @Observable
final class BedSideNaming {
    static let shared = BedSideNaming()
    private static let key = "et.bedFromFoot"

    private(set) var fromFoot: Bool

    private init() { fromFoot = UserDefaults.standard.bool(forKey: Self.key) }

    func refresh(_ api: APIClient) async {
        guard let now = try? await api.json("GET", "/api/bed-orientation")["from_foot"].bool, now != fromFoot else { return }
        fromFoot = now
        UserDefaults.standard.set(now, forKey: Self.key)
    }

    private func other(_ zone: String) -> String { zone == "left" ? "right" : "left" }

    private func isLeft(_ zone: String?) -> Bool {
        let named = zone == "right" ? "right" : "left"
        return (fromFoot ? other(named) : named) == "left"
    }

    /// The zones from left to right in a drawing seen from the foot of the bed: the right side as you lie comes first.
    var screenZones: [String] { fromFoot ? ["left", "right"] : ["right", "left"] }

    /// "Left side", as you lie in bed.
    func title(_ zone: String?) -> String { isLeft(zone) ? "Left side" : "Right side" }
    /// The same in the middle of a sentence.
    func lower(_ zone: String?) -> String { isLeft(zone) ? "left side" : "right side" }
}
