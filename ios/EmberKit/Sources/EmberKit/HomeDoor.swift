import CryptoKit
import Foundation

/// Who answers at a plain http address? Nothing about such an address says so: on another Wi-Fi, somebody else's
/// machine can have the same one. So before the sign-in, or anything else of the person's, goes there, it has to answer
/// `/healthz` with the id the person's server has. That question carries no credentials. A right answer holds for a
/// minute, or until `forget` (another network, a failure); any other is asked for again the next time.
actor HomeDoor {
    enum Who: Equatable, Sendable { case ours, stranger }

    static let holds: TimeInterval = 60
    /// The home network answers at once or not at all.
    static let patience: TimeInterval = 4

    private var known: (at: String, until: Date)?
    private var asking: (at: String, answer: Task<Who, Error>)?
    private var round = 0

    func forget() {
        known = nil
        asking = nil
        round += 1
    }

    /// Throws when nobody answers, or not with an id (a server that is still starting doesn't have it yet).
    func who(at base: String, id: String, ask: @escaping @Sendable () async throws -> Health) async throws -> Who {
        let door = base + " " + id
        if let known, known.at == door, known.until > Date() { return .ours }
        if let asking, asking.at == door { return try await asking.answer.value }
        let mine = round
        let task = Task { () throws -> Who in
            let health = try await ask()
            guard health.ok == true, let found = health.id, !found.isEmpty else { throw URLError(.badServerResponse) }
            return found == id ? .ours : .stranger
        }
        asking = (door, task)
        defer { if mine == round { asking = nil } }
        let who = try await task.value
        if who == .ours, mine == round { known = (door, Date().addingTimeInterval(HomeDoor.holds)) }     // not after a network change meanwhile
        return who
    }
}

/// The proof that a home address is the server this phone signed in to. The server's id is no secret (`/healthz` gives
/// it to anyone who asks the public address), so for the fallback from the encrypted address to the home one it is not
/// enough: a Wi-Fi that is out for it could answer with the right id. Only the person's own server knows their sign-in
/// (as a hash). It has to answer a number made up on the spot with something that takes that hash to work out, and it
/// does so for direct requests from the home network only, so the question can't be passed on to its public address.
enum HomeProof {
    static func hash(_ token: String) -> String { hex(SHA256.hash(data: Data(token.utf8))) }

    /// Which sign-in is meant: the first 16 characters of its hash, which open nothing.
    static func key(_ token: String) -> String { String(hash(token).prefix(16)) }

    static func nonce() -> String {
        var random = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &random)) }.joined()
    }

    static func answer(to nonce: String, token: String) -> String {
        let key = SymmetricKey(data: Data(hash(token).utf8))
        return hex(HMAC<SHA256>.authenticationCode(for: Data("ember-tide home \(nonce)".utf8), using: key))
    }

    private static func hex<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
