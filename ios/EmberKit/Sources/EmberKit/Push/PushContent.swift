#if os(iOS) || os(macOS)
import Foundation
import UserNotifications

/// From the decrypted message to what iOS shows. The notification extension uses this for every push; the app uses
/// it to read a notification again when it is tapped.
public enum PushContent {
    /// Where the encrypted message is in a push, and the only thing a shown notification carries with it. What a tap
    /// or a button does is always read from it again with the phone's own keys, so nobody who could send this phone a
    /// push can make a button of their own.
    static let field = "e"
    /// The app's own short answers to a button, which carry no message.
    public static let answerPrefix = "et.answer."

    public static func sealed(_ content: UNNotificationContent) -> String? { content.userInfo[field] as? String }

    public static func message(_ content: UNNotificationContent, _ mailbox: PushMailbox?, now: Date = Date()) -> PushMessage? {
        guard let e = sealed(content), let mailbox else { return nil }
        return try? PushMessage.open(e, with: mailbox.keys, now: now)
    }

    /// The notification as it came, with the real words put in. What can't be read keeps the neutral words it came
    /// with ("Ember & Tide", "New message"), as does one for someone else, which then also keeps quiet.
    public static func filled(_ original: UNNotificationContent, _ message: PushMessage?, for person: String?, now: Date = Date())
        -> (content: UNMutableNotificationContent, buttons: PushButtons?) {
        let content = original.mutableCopy() as? UNMutableNotificationContent ?? UNMutableNotificationContent()
        content.userInfo = sealed(original).map { [field: $0] } ?? [:]
        content.categoryIdentifier = ""
        guard let message else { return (content, nil) }
        guard let person, let look = PushLook.of(message, for: person, now: now) else {
            content.sound = nil
            content.interruptionLevel = .passive
            return (content, nil)
        }
        content.title = look.title
        content.body = look.body
        content.threadIdentifier = look.thread
        content.relevanceScore = look.relevance
        content.sound = look.sound ? .default : nil
        switch look.level {
        case .passive: content.interruptionLevel = .passive
        case .active: content.interruptionLevel = .active
        case .timeSensitive: content.interruptionLevel = .timeSensitive
        }
        content.categoryIdentifier = look.buttons?.id ?? ""
        return (content, look.buttons)
    }

    public static func category(_ buttons: PushButtons) -> UNNotificationCategory {
        // no unlocking first, as on Android: turning the bed off from the Lock Screen is what these are for
        let actions = buttons.all.map { UNNotificationAction(identifier: $0.id, title: $0.label, options: $0.opens ? [.foreground] : []) }
        #if os(iOS)
        return UNNotificationCategory(identifier: buttons.id, actions: actions, intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: "New message", options: [])
        #else
        return UNNotificationCategory(identifier: buttons.id, actions: actions, intentIdentifiers: [], options: [])
        #endif
    }

    /// What iOS should know when the app starts: the usual sets, and the others it knows already. Once there are many
    /// (every pet's name makes one), only those that a notification still on the phone uses are kept.
    public static func categories(had: Set<UNNotificationCategory>, used: Set<String>, most: Int = 40) -> Set<UNNotificationCategory> {
        let usual = PushButtons.known.map(category)
        let names = Set(usual.map(\.identifier))
        return Set(usual).union(had.filter { set in
            !names.contains(set.identifier) && (had.count <= most || used.contains(set.identifier) || !set.identifier.hasPrefix(PushButtons.prefix))
        })
    }

    public static func item(_ n: UNNotification, _ mailbox: PushMailbox?) -> PushTray.Item {
        let answer = n.request.identifier.hasPrefix(answerPrefix)
        return PushTray.Item(id: n.request.identifier, shown: n.date,
                             message: answer ? nil : message(n.request.content, mailbox, now: n.date), answer: answer)
    }
}
#endif

#if os(iOS)
/// What the app and its notification extension both ask of iOS. (In the extension this is the app's own notification
/// centre: the same sets of buttons, and the same notifications.)
public enum PushCentre {
    /// Has iOS know a set of buttons before a notification that uses it is shown. Sets are kept as one list, so it is
    /// looked at again afterwards: two pushes at the same moment could each write a list without the other's.
    public static func learn(_ buttons: PushButtons) async {
        let centre = UNUserNotificationCenter.current()
        for _ in 0..<3 {
            let had = await centre.notificationCategories()
            if had.contains(where: { $0.identifier == buttons.id }) { return }
            centre.setNotificationCategories(had.union([PushContent.category(buttons)]))
        }
    }

    /// When the app starts.
    public static func learnUsual() async {
        let centre = UNUserNotificationCenter.current()
        let used = Set(await centre.deliveredNotifications().map(\.request.content.categoryIdentifier))
        centre.setNotificationCategories(PushContent.categories(had: await centre.notificationCategories(), used: used))
    }

    /// Takes away the notifications that have had their time. `arriving`: the message about to be shown.
    public static func sweep(_ mailbox: PushMailbox?, arriving: PushMessage? = nil) async {
        let centre = UNUserNotificationCenter.current()
        let items = await centre.deliveredNotifications().map { PushContent.item($0, mailbox) }
        let done = PushTray.sweep(items, arriving: arriving, now: Date())
        if !done.isEmpty { centre.removeDeliveredNotifications(withIdentifiers: done) }
    }

    /// Takes away those about something that was answered in the app meanwhile.
    public static func clear(_ kinds: Set<String>, _ mailbox: PushMailbox?) async {
        guard let mailbox else { return }
        let centre = UNUserNotificationCenter.current()
        let done = PushTray.about(kinds, await centre.deliveredNotifications().map { PushContent.item($0, mailbox) })
        if !done.isEmpty { centre.removeDeliveredNotifications(withIdentifiers: done) }
    }
}
#endif
