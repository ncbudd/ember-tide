import CryptoKit
import Foundation

/// The keys a phone's notifications are encrypted for: the server encrypts each message for this phone alone, and
/// neither the push relay nor Apple can read it (RFC 8291, the encryption browsers use for their notifications).
///
/// The private half never leaves the phone. It is kept where the app's notification extension can read it too, and
/// also while the phone is locked.
public struct PushKeys: Codable, Equatable, Sendable {
    /// The P-256 private key, 32 bytes.
    let secret: Data
    /// The 16 secret bytes both ends mix in.
    let auth: Data

    init(secret: Data, auth: Data) {
        self.secret = secret
        self.auth = auth
    }

    public static func fresh() -> PushKeys {
        PushKeys(secret: P256.KeyAgreement.PrivateKey().rawRepresentation,
                 auth: SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) })
    }

    func privateKey() throws -> P256.KeyAgreement.PrivateKey { try P256.KeyAgreement.PrivateKey(rawRepresentation: secret) }

    /// What the server is given: the public key (65 bytes) and the shared secret, both base64url. Empty when the
    /// stored key is damaged.
    public var p256dh: String { (try? privateKey()).map { Base64URL.text($0.publicKey.x963Representation) } ?? "" }
    public var authText: String { Base64URL.text(auth) }
}

/// What the notification extension may know: the keys, and whose messages this phone is registered for. Nothing that
/// signs in anywhere.
public struct PushMailbox: Codable, Equatable, Sendable {
    public let keys: PushKeys
    /// The person (a person id) this phone gets notifications for.
    public let person: String

    public init(keys: PushKeys, person: String) {
        self.keys = keys
        self.person = person
    }
}

/// Where the mailbox is kept: one item in the Keychain group the app shares with its own extensions, readable after
/// the first unlock, on this device only.
public final class PushMailboxStore: @unchecked Sendable {
    static let item = "mailbox"
    private let store: KeyValueStore

    public init(_ store: KeyValueStore) { self.store = store }

    /// nil when there is none, and also while the phone has not been unlocked since it was started.
    public func read() -> PushMailbox? {
        store.string(Self.item).flatMap { try? JSONDecoder().decode(PushMailbox.self, from: Data($0.utf8)) }
    }

    /// Keeps it (nil forgets it). False when it could not be read back: the Keychain refused.
    @discardableResult
    public func write(_ mailbox: PushMailbox?) -> Bool {
        store.set(mailbox.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }, for: Self.item)
        return read() == mailbox
    }

    #if canImport(Security)
    /// The one the app and its notification extension share. `group` is the Keychain group from the Info.plist.
    public static func shared(group: String?) -> PushMailboxStore {
        PushMailboxStore(KeychainStore(service: "app.embertide.push", accessGroup: group))
    }
    #endif
}

/// Opens what the server sealed for this phone: one aes128gcm record (RFC 8188), as Web Push wants it (RFC 8291).
public enum PushSeal {
    public enum Problem: Error, Equatable { case malformed, notForThisPhone }

    /// salt (16) | record size (4) | length of the sender's key (1) | the sender's key (65) | the encrypted record
    private static let head = 16 + 4 + 1 + 65
    private static let tag = 16

    public static func open(_ sealed: Data, with keys: PushKeys) throws -> Data {
        let all = [UInt8](sealed)
        guard all.count > head + tag, all[20] == 65 else { throw Problem.malformed }
        let salt = Data(all[0..<16])
        let size = all[16..<20].reduce(0) { $0 << 8 | Int($1) }
        let senderKey = Data(all[21..<head])
        let record = Data(all[head...])
        guard record.count <= size, let sender = try? P256.KeyAgreement.PublicKey(x963Representation: senderKey) else { throw Problem.malformed }

        let mine = try keys.privateKey()
        let secret = try mine.sharedSecretFromKeyAgreement(with: sender)
        let info = Data("WebPush: info\0".utf8) + mine.publicKey.x963Representation + senderKey
        let material = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: keys.auth, sharedInfo: info, outputByteCount: 32)
        func derive(_ what: String, _ bytes: Int) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: material, salt: salt, info: Data("Content-Encoding: \(what)\0".utf8), outputByteCount: bytes)
        }
        let nonce = try AES.GCM.Nonce(data: derive("nonce", 12).withUnsafeBytes { Data($0) })
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: record.dropLast(tag), tag: record.suffix(tag))
        guard let padded = try? AES.GCM.open(box, using: derive("aes128gcm", 16)) else { throw Problem.notForThisPhone }
        // the text, a 2 (this record is the last one), then any number of zeros
        guard let end = padded.lastIndex(where: { $0 != 0 }), padded[end] == 2 else { throw Problem.malformed }
        return Data(padded[..<end])
    }
}

/// Base64 as it is written in addresses and in Web Push: "-" and "_", and no "=" at the end.
enum Base64URL {
    static func text(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func data(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/").replacingOccurrences(of: "=", with: "")
        s += String(repeating: "=", count: (4 - s.count % 4) % 4)
        return Data(base64Encoded: s)
    }
}
