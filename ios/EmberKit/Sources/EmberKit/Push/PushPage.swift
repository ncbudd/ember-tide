import Foundation

/// The page a tapped notification (or its "Read review" button) opens. The server names it as the web app does; only
/// pages this app knows are opened, anything else is the front page (`resolveLink` in web/src/notifyLink.ts).
public enum PushPage: Equatable, Sendable {
    case tonight
    case rhythm
    case sleep(review: Bool)
    /// A page of Settings by its name there ("care"); nil: Settings itself.
    case settings(String?)
    /// A page this app has no screen for, in the browser on the person's own server.
    case web(String)

    /// Only a plain path inside the app: one "/" first, and nothing that could name another place.
    static func clean(_ raw: String?) -> String? {
        guard let p = raw?.trimmingCharacters(in: .whitespacesAndNewlines), p.hasPrefix("/"), p.utf8.count <= 200,
              !p.contains("//"), !p.contains("..") else { return nil }
        let fine = p.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value != 0x7f && !"\\:<>\"'".unicodeScalars.contains($0) }
        return fine ? p : nil
    }

    private static let studio: Set<String> = ["settings", "devices", "notifications", "integrations", "data", "hub", "access", "autopilot",
                                              "me", "nights", "insights", "rhythm", "help"]

    /// `owner`: signed in as an owner, or the server asks for no sign-in.
    public static func of(_ raw: String?, owner: Bool) -> PushPage {
        guard let link = clean(raw) else { return .tonight }
        let cut = link.firstIndex(of: "#") ?? link.endIndex
        let anchor = String(link[cut...].dropFirst())
        let known = anchor.range(of: "^[A-Za-z0-9_-]{1,40}$", options: .regularExpression) != nil ? anchor : nil
        var path = String(link[..<cut].prefix { $0 != "?" })
        while path.hasSuffix("/") { path.removeLast() }
        switch path {
        case "": return .tonight
        case "/rhythm": return .rhythm
        case "/sleep": return .sleep(review: known == "review")
        case "/settings": return .settings(known)
        default: break
        }
        guard path == "/studio" || path.hasPrefix("/studio/") else { return .tonight }
        let page = String(path.dropFirst("/studio/".count))
        if page == "hub" { return .settings("hub") }                 // the one Studio page this app has a screen of its own for
        guard owner else {
            switch page {
            case "devices": return .tonight
            case "notifications": return .settings("notify")
            default: return .settings(nil)
            }
        }
        return .web(studio.contains(page) ? path + (known.map { "#\($0)" } ?? "") : "/studio")
    }
}
