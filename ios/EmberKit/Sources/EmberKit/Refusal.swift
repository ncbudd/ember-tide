import Foundation

/// The server's own sentence when it refused to show something (403, "That's their own sleep and phone data."), else
/// nil. A refusal is not a failure: asking again gives the same answer, so a screen says why and offers no
/// "Try again". A 403 without a sentence did not come from the server (a proxy in between) and counts as a failure.
/// The same rule as `web/src/refused.ts`.
public enum Refusal {
    public static func sentence(_ error: Error) -> String? {
        guard let e = error as? APIError, e.status == 403, !e.message.isEmpty, e.message != "403" else { return nil }
        return e.message
    }
}
