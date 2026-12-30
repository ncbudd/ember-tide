import SwiftUI
import EmberKit

/// From this phone: what it tells the bed.
struct SettingsPhone: View {
    @Environment(SettingsDesk.self) private var desk
    let me: PersonView
    var body: some View {
        // TODO(health): PhoneSources
        SettingsComingSoon()
        SettingsCard {
            SettingToggle(id: "wifi-away", title: "Off the home Wi-Fi means away",
                          detail: "After 30 minutes off your home Wi-Fi, your side waits at pre-cool time and asks you, unless your location says you're home.",
                          isOn: me.settings.wifiOffAway ?? true) { v in desk.change { $0.wifiOffAway = v } }
        }
    }
}

/// Watch or ring: the phone's own health data, and two makers' clouds beside it.
struct SettingsWatch: View {
    let me: PersonView
    var body: some View {
        // TODO(health): HealthConnect
        SettingsComingSoon()
        Fold(id: "settings.oura", title: "Oura ring, direct", summary: "Through Oura's cloud") {
            Note("Only needed if Apple Health doesn't bring your ring's temperature or HRV. Readings that arrive both ways are counted once.")
            CloudConnect(provider: "oura", name: "Oura", person: me.id)
        }
        .settingRow("oura")
        Fold(id: "settings.garmin", title: "Garmin, direct", summary: "With your own Garmin key") {
            Note("Only needed if Apple Health doesn't bring your Garmin's HRV. Readings that arrive both ways are counted once.")
            CloudConnect(provider: "garmin", name: "Garmin", person: me.id)
        }
        .settingRow("garmin")
    }
}

/// How one maker's cloud is connected. The server holds the sign-in or key; nothing of it is kept on this phone.
struct CloudStatus: Decodable, Equatable {
    let available: Bool?
    let connected: Bool?
    let needsReconnect: Bool?
    let lastSync: Double?
    let lastError: String?
    let connect: String?                         // "signin" | "key"
    let keyExpires: String?                      // "2026-11-30": the date the person said their key runs out
    let keyExpiresSoon: Bool?

    var working: Bool { connected == true && needsReconnect != true }
}

/// Connect this person's account at a maker: by signing in on the maker's page, or with a key the person makes there.
private struct CloudConnect: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    let provider: String
    let name: String
    let person: String
    @State private var status: Loaded<CloudStatus> = .waiting
    @State private var busy: String?
    @State private var problem: String?

    private var mine: Bool { model.auth?.enabled != true || model.auth?.me?.person == person }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !mine {
                Note("\(name) is connected by that person, signed in on their own phone.")
            } else {
                LoadedView(state: status, retry: { Task { await load() } }) { s in
                    if s.connect == "key" {
                        KeyConnect(name: name, status: s, busy: busy, run: run)
                    } else if s.available != true {
                        Note("\(name)'s direct connection isn't switched on for this home yet. The person who set up Ember & Tide turns it on once in Studio → Integrations.")
                            .accessibilityIdentifier("\(provider)-unavailable")
                    } else {
                        signIn(s)
                    }
                }
                if let problem { CloudWarning(text: problem).accessibilityIdentifier("cloud-problem") }
            }
        }
        .task(id: person) { await load() }
        // back from the maker's sign-in page in the browser: look again
        .onChange(of: phase) { _, now in if now == .active { Task { await load() } } }
    }

    @ViewBuilder private func signIn(_ s: CloudStatus) -> some View {
        if s.working {
            CloudConnected(name: name, status: s, busy: busy, run: run)
            if let error = s.lastError { CloudWarning(text: error) }
            Button("Disconnect \(name)") { Task { await run("disconnect", [:]) } }
                .buttonStyle(LinkButtonStyle()).disabled(busy != nil)
                .accessibilityIdentifier("cloud-disconnect")
        } else {
            if s.needsReconnect == true { CloudWarning(text: "\(name)'s sign-in ran out. Connect again to keep your nights coming in.") }
            Button(busy == "connect" ? "Opening \(name)…" : s.needsReconnect == true ? "Connect \(name) again" : "Connect \(name)") {
                Task { await run("connect", [:]) }
            }
            .buttonStyle(PrimaryButtonStyle()).disabled(busy != nil)
            .accessibilityIdentifier("cloud-connect")
            Note("Opens \(name)'s page to sign in and allow sleep and heart-rate data. Then come back here.")
        }
    }

    private func load() async {
        guard mine else { return }
        do {
            status = .there(try await model.api.get("/api/cloud/me/\(provider)?person=\(SettingsWords.escaped(person))", as: CloudStatus.self))
        } catch {
            if status.value == nil { status = .failed(error.localizedDescription) }
        }
    }

    /// One of the server's three verbs for a connection. True when it worked.
    @discardableResult
    private func run(_ what: String, _ more: [String: JSONValue]) async -> Bool {
        guard busy == nil else { return false }
        busy = what
        problem = nil
        var worked = false
        do {
            let body = more.merging(["person": .string(person)]) { mine, _ in mine }
            let answer = try await model.api.json("POST", "/api/cloud/me/\(provider)/\(what)", body: .object(body), limit: 60)
            if what == "connect", let page = answer["url"].string {
                guard let url = URL(string: page), url.scheme == "https" else { throw Say("Unexpected sign-in address.") }
                openURL(url)
            }
            worked = true
        } catch { problem = error.localizedDescription }
        busy = nil
        await load()
        return worked
    }
}

private struct CloudWarning: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(palette.warn).fixedSize(horizontal: false, vertical: true)
    }
}

/// "Oura connected", when it last looked, and a button to look now.
private struct CloudConnected: View {
    let name: String
    let status: CloudStatus
    let busy: String?
    let run: (String, [String: JSONValue]) async -> Bool
    var body: some View {
        let looked = status.lastSync.map { "Last looked \(SettingsWords.ago($0))" } ?? "First look in a moment"
        SettingRow(id: "cloud", title: "\(name) connected", detail: "\(looked). It checks after you wake, then every hour.") {
            SettingPill(busy == "sync" ? "Looking…" : "Look now", id: "cloud-look") { Task { await run("sync", [:]) } }
                .disabled(busy != nil)
        }
    }
}

/// Connect with a key the person makes themselves (Garmin's Personal API key). It goes to this home's server once,
/// which checks it with the maker and keeps it encrypted; it never comes back. The field is emptied after every try.
private struct KeyConnect: View {
    @Environment(\.palette) private var palette
    let name: String
    let status: CloudStatus
    let busy: String?
    let run: (String, [String: JSONValue]) async -> Bool
    @State private var key = ""
    @State private var life = ""                 // days, "none" when not sure, "" when not chosen yet
    @State private var replacing = false

    private static let lives: [(value: String, label: String)] = [
        ("", "Choose"), ("none", "I'm not sure (no reminder)"), ("30", "30 days"), ("90", "90 days"), ("180", "180 days"), ("365", "1 year"),
    ]

    var body: some View {
        if status.working {
            CloudConnected(name: name, status: status, busy: busy, run: run)
            if let soon { CloudWarning(text: soon) }
            if let error = status.lastError { CloudWarning(text: error) }
            if !replacing {
                Button("Replace key") { replacing = true }
                    .buttonStyle(SoftButtonStyle()).disabled(busy != nil).accessibilityIdentifier("key-replace")
                disconnect
                Note("You can also delete the key at \(name) Connect.")
            }
        }
        if status.needsReconnect == true {
            CloudWarning(text: status.lastError ?? "Your \(name) key has run out or was deleted. Make a new one at \(name) Connect and paste it here.")
        }
        if !status.working || replacing { form }
    }

    private var disconnect: some View {
        Button(busy == "disconnect" ? "Disconnecting…" : "Disconnect \(name)") { Task { await run("disconnect", [:]) } }
            .buttonStyle(LinkButtonStyle()).disabled(busy != nil)
            .accessibilityIdentifier("cloud-disconnect")
    }

    @ViewBuilder private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            step(1, "Open \(name) Connect on the web and go to your Personal API key page.")
            if let page = URL(string: "https://connect.garmin.com/app/settings/personalApiToken") {
                Link("Open \(name)'s key page", destination: page).buttonStyle(LinkButtonStyle())
                    .padding(.leading, 26).accessibilityIdentifier("key-page")
            }
            step(2, "Choose Create Key and accept \(name)'s terms there.")
            step(3, "Choose how long it lasts and copy the key. \(name) shows it only once.")
            step(4, "Paste it here.")
        }
        LabeledField(label: "Your \(name) key", text: $key, secure: true, id: "key-field")
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .disabled(busy != nil)
        SettingRow(id: "key-life", title: "How long it lasts",
                   detail: "The same choice you made at \(name). This card reminds you a week before it runs out.") {
            SettingMenu(id: "key-life", about: "How long it lasts", options: Self.lives, selected: life) { life = $0 }
        }
        Note("Use only your own key. It stays on this home's server and is used only to read your sleep, heart rate and HRV from \(name).")
        Button(busy == "connect" ? "Connecting…" : "Connect \(name)") { Task { await connect() } }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(busy != nil || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("cloud-connect")
        if replacing {
            Button("Cancel") {
                replacing = false
                key = ""
                life = ""
            }
            .buttonStyle(SoftButtonStyle()).disabled(busy != nil).accessibilityIdentifier("key-cancel")
        }
        if status.connected == true && status.needsReconnect == true { disconnect }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n).").monospacedDigit().frame(minWidth: 18, alignment: .leading)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline).foregroundStyle(palette.mute)
        .accessibilityElement(children: .combine)
    }

    private func connect() async {
        let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        key = ""                                 // whether or not it works
        if await run("connect", ["key": .string(typed), "expires": runsOut.map { JSONValue.string($0) } ?? JSONValue.null]) {
            life = ""
            replacing = false
        }
    }

    /// The day the key ends, worked out from today.
    private var runsOut: String? {
        guard let days = Int(life) else { return nil }
        let end = days == 365 ? Calendar.current.date(byAdding: .year, value: 1, to: Date()) : Calendar.current.date(byAdding: .day, value: days, to: Date())
        return end.map(Self.day)
    }

    private var soon: String? {
        guard status.keyExpiresSoon == true, let end = status.keyExpires else { return nil }
        let when = Self.dayMonth(end)
        return end >= Self.day(Date())
            ? "Your \(name) key runs out on \(when). Make a new one at \(name) Connect and paste it here."
            : "Your \(name) key was due to run out on \(when). If nights stop arriving, make a new one at \(name) Connect and paste it here."
    }

    /// "2026-11-30", in the phone's own time zone.
    private static func day(_ date: Date) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        let d = c.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }
    /// "2026-11-30" → "30 November", the way this phone writes a day.
    private static func dayMonth(_ day: String) -> String {
        let p = day.split(separator: "-").compactMap { Int($0) }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        guard p.count == 3, let date = c.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) else { return day }
        return date.formatted(.dateTime.day().month(.wide))
    }
}
