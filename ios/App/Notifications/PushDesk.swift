import EmberKit
import Observation
import OSLog
import UIKit
import UserNotifications

/// Notifications on this phone: turning them on and off, keeping the server's list in step, and what happens when one
/// is tapped or one of its buttons is pressed. What they say is put in by the extension (Notifications), and nearly
/// every decision is made in EmberKit (Push); this is the part that talks to iOS and to the screens.
@MainActor @Observable
final class PushDesk {
    static let shared = PushDesk()

    enum Busy: Equatable { case turningOn, turningOff, testing }
    /// What became of the test message.
    enum Test: Equatable { case sent, arrived, failed(String) }

    private(set) var stand = PushStand.checking
    private(set) var busy: Busy?
    private(set) var test: Test?
    /// This person also gets them in the web app on an iPhone's or iPad's Home Screen: each message would come twice.
    private(set) var homeScreenApps: [PushDoor.Device] = []
    /// The page a tapped notification asked for, until somebody is signed in to see it.
    var page: String?
    /// "Notification settings in Ember & Tide", from the iPhone's own Settings or from a notification.
    var choices = false

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private let memory = PushMemory(DefaultsStore())
    @ObservationIgnored private let mailbox = PushMailboxStore.shared(group: Outside.group)
    @ObservationIgnored private let done = PushDone(DefaultsStore())
    @ObservationIgnored private let ear = PushEar()
    @ObservationIgnored private var inLine: Task<Void, Never>?
    /// What Apple said the last time it was asked for this phone's address; nil while it hasn't answered.
    @ObservationIgnored private var answered: String??

    /// "iPhone" or "iPad": what the server lists this phone as, and what the sentences call it.
    static var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    private static let sandbox: Bool = {
        #if targetEnvironment(simulator)
        return true
        #else
        return PushService.isSandbox(profile: Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision").flatMap { try? Data(contentsOf: $0) })
        #endif
    }()

    private init() {}

    /// Before the app has finished starting: a button may be why iOS started it, and it is told only once.
    func start(_ model: AppModel) {
        self.model = model
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--et-reset") {
            memory.wanted = false
            memory.record = nil
            mailbox.write(nil)
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        }
        #endif
        UNUserNotificationCenter.current().delegate = ear
        model.onLeaving = { [weak self] session in await self?.leave(session) }
        if memory.record != nil { stand = .on }              // until it has been looked at
        Task { await PushCentre.learnUsual() }
    }

    // MARK: Keeping in step

    /// Whose notifications come to this phone: with a sign-in the account's own person, else whoever it is used as.
    static func person(_ auth: AuthState?, me: String?) -> String? { auth?.enabled == true ? auth?.me?.person : me }

    /// One after the other: each time starts from what the last one left behind.
    private func queue(_ work: @escaping @MainActor () async -> Void) async {
        let before = inLine
        let mine = Task { @MainActor in
            await before?.value
            await work()
        }
        inLine = mine
        await mine.value
    }

    /// Brings the server's list in line with this phone.
    func sync() async { await queue { await self.step() } }

    private func step() async {
        guard let model, !model.session.server.isEmpty, let auth = model.auth, auth.setupNeeded != true else { return }
        let person = Self.person(auth, me: model.meId)
        let signedOut = auth.enabled == true && auth.me == nil
        if person == nil, auth.enabled != true { return }     // nobody has said whose phone this is yet
        let had = mailbox.read()
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        let allowed: PushKeep.Allowed = status == .notDetermined ? .notAsked : status == .denied ? .no : .yes
        let next = await PushKeep(session: model.session, api: model.api, memory: memory, mailbox: mailbox)
            .step(person: person, allowed: allowed, name: Self.device, sandbox: Self.sandbox) { await self.address() }
        if let had, mailbox.read()?.keys != had.keys { forgetShown() }
        stand = signedOut ? .checking : next
        if next == .on, let person { await lookForDoubles(person) } else { homeScreenApps = [] }
    }

    /// The keys are gone, or are new ones: what is still on the phone can't be read or answered any more, and may be
    /// somebody else's business now.
    private func forgetShown() {
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        if mailbox.read() == nil { UIApplication.shared.unregisterForRemoteNotifications() }
    }

    private func lookForDoubles(_ person: String) async {
        guard let model, let found = try? await PushDoor(api: model.api, person: person).homeScreenApps() else { return }
        if homeScreenApps != found { homeScreenApps = found }
    }

    /// The server is about to be left (signing out, another server): `session` still counts there.
    private func leave(_ session: Session) async {
        await queue { [self] in
            guard memory.record != nil || mailbox.read() != nil, let model else { return }
            await PushKeep(session: model.session, api: model.api, memory: memory, mailbox: mailbox).leave(through: APIClient(session: session))
            forgetShown()
            stand = .checking
            homeScreenApps = []
            test = nil
        }
    }

    // MARK: Apple

    /// This phone's address. iOS gives it again each time it is asked, and a new one when it has changed.
    private func address() async -> String? {
        #if DEBUG
        // a simulator without Apple's service: the tests bring an address of their own
        let given = ProcessInfo.processInfo.arguments
        if let at = given.firstIndex(of: "--et-push-token"), given.indices.contains(at + 1) { return given[at + 1] }
        #endif
        answered = nil
        UIApplication.shared.registerForRemoteNotifications()
        for _ in 0..<100 where answered == nil { try? await Task.sleep(nanoseconds: 150_000_000) }
        return answered ?? nil
    }

    /// From the app delegate: an address, or nil when Apple has none for this phone. A phone that was offline gets it
    /// once it is online again, long after the screen has said that there was none.
    func apple(_ token: Data?) {
        answered = .some(token.map { $0.map { String(format: "%02x", $0) }.joined() })
        if token != nil, stand == .noAddress, busy == nil { Task { await sync() } }
    }

    // MARK: What the person does

    func turnOn() async {
        guard busy == nil else { return }
        busy = .turningOn
        test = nil
        stand = .settingUp
        // the one place where iOS asks the person, and only the first time
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .providesAppNotificationSettings])
        memory.wanted = true
        await sync()
        if stand == .settingUp { stand = .off }
        busy = nil
    }

    func turnOff() async {
        guard busy == nil else { return }
        busy = .turningOff
        test = nil
        memory.wanted = false
        await sync()
        busy = nil
    }

    func tryAgain() async {
        guard busy == nil else { return }
        busy = .turningOn
        await sync()
        busy = nil
    }

    func sendTest() async {
        guard busy == nil, let model, let person = Self.person(model.auth, me: model.meId) else { return }
        busy = .testing
        test = nil
        do {
            try await PushDoor(api: model.api, person: person).test()
            if test == nil { test = .sent }                  // it can be here before the server has answered
        } catch {
            test = .failed((error as? APIError)?.status == nil ? "Couldn't send it: \(error.localizedDescription)" : error.localizedDescription)
            await sync()                                     // Apple may have said that this phone's address is gone
        }
        busy = nil
    }

    func turnOffHomeScreenApps() async {
        guard let model, let person = Self.person(model.auth, me: model.meId) else { return }
        do {
            for app in homeScreenApps { try await PushDoor(api: model.api, person: person).removeHomeScreenApp(app.id) }
            homeScreenApps = []
        } catch { model.say("Couldn't do that: \(error.localizedDescription)") }
    }

    /// Something a notification was about has been dealt with in the app.
    func clear(_ kinds: Set<String>) { Task { await PushCentre.clear(kinds, mailbox.read()) } }

    /// Takes away what has had its time. iOS has no timer for that: it happens whenever the app gets a moment.
    func sweep() async { if let box = mailbox.read() { await PushCentre.sweep(box) } }

    // MARK: From iOS

    /// One arrives while the app is open: it is shown all the same.
    fileprivate func arrives(_ n: UNNotification) -> UNNotificationPresentationOptions {
        #if DEBUG
        if let wait = Self.standsIn, n.request.trigger is UNPushNotificationTrigger {
            standIn(n.request, wait)
            return []
        }
        #endif
        if PushContent.message(n.request.content, mailbox.read())?.kind == "test" { test = .arrived }
        return n.request.content.interruptionLevel == .passive ? [.list] : [.banner, .list, .sound]
    }

    /// A tap, or a button. Comes back when what had to be sent has been sent and answered.
    fileprivate func pressed(_ response: UNNotificationResponse) async {
        let content = response.notification.request.content
        guard response.actionIdentifier != UNNotificationDismissActionIdentifier else { return }
        let box = mailbox.read()
        let message = PushContent.message(content, box)
        guard response.actionIdentifier != UNNotificationDefaultActionIdentifier else {
            page = message?.link ?? "/"
            return
        }
        let name = PushContent.sealed(content).map(PushMessage.name) ?? response.notification.request.identifier
        guard let model, let message, let box else {
            await tell(.init("That button didn't work", "Open the app to do it there.", failed: true), name, nil)
            return
        }
        switch await PushAnswer(api: model.api, done: done).press(response.actionIdentifier, in: message, name: name, person: box.person) {
        case .open(let link): page = link
        case .nothing: break
        case .told(let said, let snapshot):
            await tell(said, name, PushContent.sealed(content))
            if let snapshot {
                if model.snapshot != nil { model.show(snapshot) }
                await Outside.changed(snapshot.person(box.person).map { BedStatus(snapshot: snapshot, person: $0) })
            } else if !said.failed, UIApplication.shared.applicationState == .active { await model.refresh() }
        }
    }

    #if DEBUG
    /// "--et-push-stand-in 4", for the UI tests: a simulator does not start the notification extension for a push. While
    /// the app is in front it does the extension's work in its place, with the extension's own class, and iOS shows the
    /// result after that many seconds, as a notification like any other.
    private static let standsIn: TimeInterval? = {
        let given = ProcessInfo.processInfo.arguments
        guard let at = given.firstIndex(of: "--et-push-stand-in"), given.indices.contains(at + 1) else { return nil }
        return TimeInterval(given[at + 1])
    }()
    @ObservationIgnored private var stoodIn = 0

    private func standIn(_ push: UNNotificationRequest, _ wait: TimeInterval) {
        stoodIn += 1
        model?.say("push \(stoodIn)")
        NotificationService().didReceive(push) { content in
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content,
                                                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
        }
    }
    #endif

    /// The notification itself went away with the press, so the answer is a small one of its own, gone after a few
    /// seconds; one that says it did not work makes a sound and stays. With the app open it is a line at the bottom.
    private func tell(_ said: PushAnswer.Said, _ name: String, _ sealed: String?) async {
        if UIApplication.shared.applicationState == .active {
            model?.say(said.body.isEmpty || !said.failed ? said.title : "\(said.title). \(said.body)")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = said.title
        content.body = said.body
        content.sound = said.failed ? .default : nil
        if let sealed { content.userInfo = ["e": sealed] }   // a tap on it opens the page the message was about
        let id = PushContent.answerPrefix + name
        let centre = UNUserNotificationCenter.current()
        try? await centre.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        guard !said.failed else { return }
        let hold = UIApplication.shared.beginBackgroundTask(withName: "notification answer")
        Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            centre.removeDeliveredNotifications(withIdentifiers: [id])
            UIApplication.shared.endBackgroundTask(hold)
        }
    }
}

/// What iOS tells about notifications, handed to the desk on the main thread. (The versions of these methods with a
/// completion handler: iOS wants to be told on the main thread that a button has been dealt with.)
private final class PushEar: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        Task { @MainActor in completionHandler(PushDesk.shared.arrives(notification)) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            await PushDesk.shared.pressed(response)
            completionHandler()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?) {
        Task { @MainActor in PushDesk.shared.choices = true }
    }
}

/// Only for what SwiftUI has no words for: this phone's address from Apple.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushDesk.shared.apple(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Logger(subsystem: "app.embertide", category: "push").error("no address from Apple: \(error.localizedDescription, privacy: .public)")
        PushDesk.shared.apple(nil)
    }
}
