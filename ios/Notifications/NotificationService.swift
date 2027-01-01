import EmberKit
import Foundation
import UserNotifications

/// iOS runs this for each push before it shows anything. What arrives says only "Ember & Tide: New message", with the
/// real message encrypted beside it: here it is decrypted with this phone's own keys, and its words, urgency and
/// buttons are put in. Everything that decides anything is in EmberKit (Push), where it is tested.
///
/// There are about 30 seconds and little memory for this, and no screen. It asks nothing of the network, and it can't
/// sign in anywhere: it reads the keys, not the app's sign-in.
final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    private let lock = NSLock()
    private var show: ((UNNotificationContent) -> Void)?
    private var content: UNNotificationContent?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        let group = Bundle.main.object(forInfoDictionaryKey: "ETSharedKeychainGroup") as? String
        // none while the phone has not been unlocked since it was started: the neutral words stay
        let mailbox = PushMailboxStore.shared(group: group).read()
        let message = PushContent.message(request.content, mailbox)
        let (filled, buttons) = PushContent.filled(request.content, message, for: mailbox?.person)
        lock.withLock {
            show = contentHandler
            content = filled
        }
        Task {
            if let buttons { await PushCentre.learn(buttons) }
            // an earlier one this takes the place of, and any whose night is over
            if let mailbox { await PushCentre.sweep(mailbox, arriving: message?.person == nil || message?.person == mailbox.person ? message : nil) }
            finish()
        }
    }

    /// iOS is about to stop this: show what there is. The words are in already.
    override func serviceExtensionTimeWillExpire() { finish() }

    private func finish() {
        let ready = lock.withLock {
            defer { show = nil }
            return show.flatMap { show in content.map { (show, $0) } }
        }
        if let (show, content) = ready { show(content) }
    }
}
