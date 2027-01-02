import Foundation

/// Asking for Apple's sheet. Apple Health can take so long to open it that iOS gives up ("Authorization session timed
/// out", seen on a phone that had just started); a moment later it opens at once. So a question that failed is asked
/// once more by itself, and only then does the person hear of it, in words that say what to do.
public enum HealthAsking {
    public struct NoAnswer: LocalizedError, Equatable {
        public let why: String
        public init(why: String) { self.why = why }
        public var errorDescription: String? { "Apple Health didn't answer. Try again in a moment. (\(why))" }
    }

    /// `closed`: the person closed the sheet themselves; then it does not come back.
    public static func patiently(pause: Duration = .seconds(1), closed: (Error) -> Bool, _ ask: () async throws -> Void) async throws {
        do {
            return try await ask()
        } catch where error is CancellationError || closed(error) {
            throw error
        } catch {
            try await Task.sleep(for: pause)
        }
        do { try await ask() } catch where error is CancellationError || closed(error) { throw error } catch {
            throw NoAnswer(why: error.localizedDescription)
        }
    }
}
