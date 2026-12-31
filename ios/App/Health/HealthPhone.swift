import Foundation
import EmberKit

/// The health data of this phone: Apple Health, or made-up data in the simulator's tests.
protocol HealthPhone: HealthReader {
    var available: Bool { get }
    /// Apple's sheet for these kinds. It never tells what the person chose there.
    func ask(for kinds: [HealthKind]) async throws
    /// Hear about new samples of these kinds, instead of the ones watched until now. Every `done` has to be called.
    func watch(_ kinds: [HealthKind], _ changed: @escaping @Sendable (HealthKind, HealthDone) -> Void)
    /// Be woken for them in the background as well. False when iOS doesn't do that for this app.
    func wake(for kinds: [HealthKind]) async -> Bool
}

/// Tells Apple Health that its news has been dealt with.
struct HealthDone: @unchecked Sendable { let call: () -> Void }

/// The time as the Health part sees it; in the simulator's tests, the test server's.
enum HealthClock {
    static var now: Double { Date().timeIntervalSince1970 + ahead }

    #if DEBUG
    private static let ahead: Double = {
        let set = UserDefaults.standard.double(forKey: "et-health-now")          // from the test's launch arguments
        return set > 0 ? set - Date().timeIntervalSince1970 : 0
    }()
    #else
    private static let ahead: Double = 0
    #endif
}

/// What is remembered on this phone. Kept out of backups: it is health data in part, and the marks in it mean nothing
/// to another phone's Apple Health.
struct HealthFile {
    struct Contents: Codable {
        var choices = HealthChoices()
        var progress = HealthProgress()
    }
    enum Problem: Error { case sealed }

    private static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "Health", directoryHint: .isDirectory)
    }
    private static var file: URL { folder.appending(path: "health.json") }

    /// What was kept, or nothing yet. Throws while the phone has not been unlocked since it was switched on.
    static func read() throws -> Contents {
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return Contents() }
        guard let data = try? Data(contentsOf: file) else { throw Problem.sealed }
        return (try? JSONDecoder().decode(Contents.self, from: data)) ?? Contents()
    }

    static func write(_ contents: Contents) {
        do {
            var place = folder
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            var out = URLResourceValues()
            out.isExcludedFromBackup = true
            try place.setResourceValues(out)
            try JSONEncoder().encode(contents).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // nothing lost: the next sync starts from what was kept before, and the server knows what it already has
        }
    }

    static func erase() { try? FileManager.default.removeItem(at: folder) }
}

/// Beside it, in a file of its own: what the person chose to have written into Apple Health, and the list of what was.
extension HealthFile {
    private static var book: URL { folder.appending(path: "written.json") }

    /// What was kept, or nothing yet. Throws while the phone has not been unlocked since it was switched on.
    static func written() throws -> HealthWriteLedger {
        guard FileManager.default.fileExists(atPath: book.path(percentEncoded: false)) else { return HealthWriteLedger() }
        guard let data = try? Data(contentsOf: book) else { throw Problem.sealed }
        return (try? JSONDecoder().decode(HealthWriteLedger.self, from: data)) ?? HealthWriteLedger()
    }

    /// False when it could not be put on disk: then nothing may be done that relies on it.
    static func keep(_ ledger: HealthWriteLedger) -> Bool {
        do {
            var place = folder
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            var out = URLResourceValues()
            out.isExcludedFromBackup = true
            try place.setResourceValues(out)
            try JSONEncoder().encode(ledger).write(to: book, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }
}
