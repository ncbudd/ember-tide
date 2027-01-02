import Foundation

/// What the server says deleting this account would mean (GET /api/auth/me/delete).
public struct DeleteAccountInfo: Decodable, Equatable, Sendable {
    public var onlyAccount: Bool?
    /// Why it can't be done right now: the only owner, while there are other accounts.
    public var blocked: String?
    public var ownSide: Bool?
    /// Another account is on the same side of the bed: what is stored about it stays.
    public var sharedSide: Bool?

    public init(onlyAccount: Bool? = nil, blocked: String? = nil, ownSide: Bool? = nil, sharedSide: Bool? = nil) {
        self.onlyAccount = onlyAccount
        self.blocked = blocked
        self.ownSide = ownSide
        self.sharedSide = sharedSide
    }

    /// May this account take its nights with it?
    public var canErase: Bool { ownSide == true && sharedSide != true }
}

/// The words of Settings → Account → Delete account: those of `web/src/deleteAccount.ts`.
public enum AccountWords {
    /// An app that is newer than its server.
    public static let serverOld = "This server is too old to delete accounts. Update it, then try again."

    /// What is about to happen, a sentence or two each, following the switch ("Also delete my nights …").
    public static func deleting(_ info: DeleteAccountInfo, erase: Bool) -> [String] {
        var out = ["This deletes your sign-in on this server. You are signed out on every phone, watch and browser, and the keys and invites you made stop working."]
        if erase && info.canErase {
            out.append("Your nights, what was learned about you, your settings and your connected services are deleted too. This can't be undone. Your side of the bed is switched off until someone sets it up.")
        } else if info.ownSide == true {
            out.append("Your nights and your plan stay on the server, and the bed keeps following your plan.")
        }
        if info.ownSide == true, info.sharedSide == true {
            out.append("Another account uses your side of the bed too, so its nights can't be deleted from here.")
        }
        if info.onlyAccount == true {
            out.append("This is the only account, so the server goes back to its first-time setup. That works only from home, with the setup code from the server's log.")
        }
        return out
    }
}
