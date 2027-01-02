import Foundation

/// Working out which addresses to try from what the person typed on the first screen.
public enum ServerAddress {
    public enum Problem: Error, Equatable {
        case empty
        case notAnAddress
        /// Plain http outside the home network: a password and session would cross the internet unencrypted.
        case needsHTTPS
    }

    public struct Plan: Equatable {
        /// Addresses to try, in order, each without a trailing slash.
        public let tries: [String]
        /// A home-network address (private range, .local, .lan, .home.arpa, localhost).
        public let home: Bool
    }

    /// Plain http is only accepted for hosts inside the home.
    public static func isHome(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h == "::1" { return true }
        if let n = numbers(h) {
            return n[0] == 127 || n[0] == 10 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1]))
        }
        return h.hasSuffix(".local") || h.hasSuffix(".lan") || h.hasSuffix(".home.arpa")
    }

    /// The four numbers of an address like 192.168.1.20; nil for anything else, such as the name 10.example.com.
    private static func numbers(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let n = parts.compactMap { p in p.allSatisfy { ("0"..."9").contains($0) } && String(Int(p) ?? -1) == p ? Int(p) : nil }
        return parts.count == 4 && n.count == 4 && n.allSatisfy { $0 <= 255 } ? n : nil
    }

    /// The encrypted address a server says it has: only its host and port are taken over. Nil when it isn't one.
    static func secure(_ said: String) -> String? {
        guard said.lowercased().hasPrefix("https://"), let found = try? plan(for: said) else { return nil }
        return found.tries.first
    }

    /// Written as %2F and the like these can hide in a name, which then reads differently once it is put together again.
    private static let notInAHost = CharacterSet(charactersIn: "/\\?#@%<>\"'`^{}|").union(.whitespacesAndNewlines).union(.controlCharacters)

    public static func plan(for typed: String) throws -> Plan {
        var raw = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        while raw.hasSuffix("/") { raw.removeLast() }
        guard !raw.isEmpty else { throw Problem.empty }
        guard raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { throw Problem.notAnAddress }
        let lower = raw.lowercased()
        let bare = !(lower.hasPrefix("http://") || lower.hasPrefix("https://"))
        // some other kind of link (ftp://…, mailto:…): not a server address
        if bare && raw.contains("://") { throw Problem.notAnAddress }
        guard let parts = URLComponents(string: bare ? "http://" + raw : raw),
              let host = parts.host, !host.isEmpty,
              host.rangeOfCharacter(from: notInAHost) == nil else { throw Problem.notAnAddress }
        let scheme = (parts.scheme ?? "http").lowercased()
        guard scheme == "http" || scheme == "https" else { throw Problem.notAnAddress }
        // a pasted invite link has a path: keep only the server's scheme, host and port
        var hostPort = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        if let port = parts.port { hostPort += ":\(port)" }
        let home = isHome(host)
        if !bare && scheme == "http" && !home { throw Problem.needsHTTPS }
        // An address typed without http:// or https:// (or a home address typed with https://, which a plain home
        // server does not answer) is tried both ways: https first, then plain http for a home address.
        var tries: [String]
        if bare || (home && scheme == "https") {
            tries = home ? ["https://\(hostPort)", "http://\(hostPort)"] : ["https://\(hostPort)"]
        } else {
            tries = ["\(scheme)://\(hostPort)"]
        }
        // a home address without a port: the server's usual port is worth one more try
        if home && parts.port == nil { tries.append("http://\(hostPort):8790") }
        return Plan(tries: tries, home: home)
    }
}
