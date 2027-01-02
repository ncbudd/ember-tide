import SwiftUI
import Observation
import EmberKit

// The app's part in what happens outside it. Whenever the server, the sign-in or the person this phone is for
// changes, the widgets get what they may know (a key for that person's own side, never the sign-in); whenever that
// side does something else, the widgets are drawn again and the Lock Screen card is brought in line.

@MainActor @Observable
final class OutsideDesk {
    static let shared = OutsideDesk()

    /// Counted up by the "Open Tonight" shortcut: the app shows the Tonight tab.
    var openTonight = 0

    @ObservationIgnored private var keeping: Task<Void, Never>?

    /// One after the other: two keys asked for at the same moment would leave the widgets with the one the server
    /// has already replaced.
    func keep(_ model: AppModel) {
        let session = model.session, api = model.api, auth = model.auth, me = model.meId
        let before = keeping
        keeping = Task {
            await before?.value
            if await WidgetAccess.keep(session: session, api: api, auth: auth, me: me, in: Outside.store) { Outside.redraw() }
        }
    }

    func show(_ status: BedStatus?) {
        Outside.redraw()
        Task { await FlashActivityDesk.shared.sync(status) }
    }
}

/// Who the widgets are for, as far as the app knows: when any of it changes, what they may know is brought up to date.
private struct WidgetsFor: Equatable {
    let server: String
    let auth: AuthState?
    let me: String?
    let front: Bool
    let visit: Int
}

/// This person's side as the widgets show it, once the app knows it (or knows there is nothing to show).
private struct Seen: Equatable {
    let known: Bool
    let face: String?
}

struct FollowsOutside: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var desk = OutsideDesk.shared

    func body(content: Content) -> some View {
        let mine = model.me.flatMap { me in model.snapshot.map { BedStatus(snapshot: $0, person: me) } }
        let known = model.snapshot != nil || model.stage == .needServer || model.stage == .signIn
        content
            // also each time the app comes to the front, and once the server has answered then: a key revoked elsewhere
            // is made again
            .onChange(of: WidgetsFor(server: model.session.server, auth: model.auth, me: model.meId, front: phase == .active, visit: model.visits),
                      initial: true) { _, _ in
                desk.keep(model)
            }
            // while the app does not know yet (it is still asking the server), the card on the Lock Screen is left alone
            .onChange(of: Seen(known: known, face: mine?.face), initial: true) { _, seen in
                if seen.known { desk.show(mine) }
            }
            .onChange(of: desk.openTonight) { _, _ in model.tab = .tonight }
            #if DEBUG
            .modifier(OutsideBenchDoor())
            #endif
    }
}

extension View {
    /// Keeps the widgets, the Control Center buttons and the Lock Screen card in step with the app.
    func followsOutside() -> some View { modifier(FollowsOutside()) }
}
