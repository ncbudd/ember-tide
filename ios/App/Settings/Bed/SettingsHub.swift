import SwiftUI
import EmberKit

// Settings → Bed hub. Everyone sees the hub's status line (`HubCard` in web/src/components/HubControls.tsx). The
// owner also gets the light and the quiet fan, and what the web app keeps on Studio → Bed hub
// (web/src/studio/Hub.tsx): restarting the hub, adding water, and the hub's details. The server refuses all of
// those to anyone else, so nobody else is shown them, and their phone never asks for the details.

struct SettingsHub: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk

    var body: some View {
        if let snap = model.snapshot {
            let system = snap.system
            let running = snap.people.contains { ["rhythm", "out_of_bed_hold"].contains($0.night.state ?? "") }
                || !(snap.guest ?? [:]).isEmpty                    // a guest's side is running too, the server says
            SettingsHubPage(owner: desk.owner, hub: system?.hub, capabilities: system?.capabilities ?? [],
                            brightness: system?.brightness, rgb: system?.rgb, quiet: system?.quiet,
                            firmware: system?.firmware, running: running)
        }
    }
}

/// What the owner may do to the hub, after being asked.
private enum HubAction: String, Identifiable {
    case restart, fill
    var id: String { rawValue }
}

private struct SettingsHubPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let owner: Bool
    let hub: HubSummary?
    let capabilities: [String]
    let brightness: Double?
    let rgb: [Int]?
    let quiet: Bool?
    let firmware: String?
    let running: Bool

    @State private var detail: HubDetail?
    @State private var failed = false
    @State private var guide: HubGuide?
    @State private var asking: HubAction?

    private func can(_ what: String) -> Bool { capabilities.contains(what) }

    /// Once is enough, but it has to have worked once: tried again every minute while the page is up, and when the
    /// connection comes back.
    private func loadGuide() async {
        while guide == nil, !Task.isCancelled {
            if let care = try? await model.api.json("GET", "/api/care") {
                guide = HubGuide(care["hub_guide"])
                return
            }
            try? await Task.sleep(nanoseconds: 60_000_000_000)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { parts }
            .task(id: owner) { await watch() }
            .task { await BedSideNaming.shared.refresh(model.api) }
            .task(id: model.connected) { await loadGuide() }
            .sheet(item: $asking) { action in
                HubAsk(action: action, running: running,
                       untried: detail?.untried.contains(action == .fill ? "water_fill" : "reboot") == true) {
                    await load()
                }
                .environment(model).environment(\.palette, palette)
            }
    }

    @ViewBuilder private var parts: some View {
        let controls = owner && (can("led_dim") || can("fan_quiet"))
        if let hub {
            SettingsCard {
                Row(title: "Status", detail: hub.ok == true ? "The hub reports no problems." : "Reported by the hub.") {
                    Text(hub.line ?? "").font(.body.weight(.semibold))
                        .foregroundStyle(hub.ok == true ? palette.good : palette.warn)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("hub-line")
                }
                .settingRow("hub")
                if owner, hub.ok != true {
                    ForEach(detail?.faults ?? []) { fault in
                        RowLine()
                        VStack(alignment: .leading, spacing: 3) {
                            Text(fault.name + (fault.zone.map { " · \(HubWords.side($0)) side" } ?? ""))
                                .font(.body.weight(.medium))
                            Text(fault.advice).font(.footnote).foregroundStyle(palette.mute)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 8)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("hub-fault-\(fault.code)")
                    }
                }
            }
        }
        if let guide { HubLightGuide(guide: guide, id: "settings.hub.lightguide") }
        if owner {
            SectionHeader("Light")
            if controls {
                SettingsCard {
                    if can("led_dim") {
                        HubLight(brightness: brightness, rgb: rgb, colours: can("led_rgb"))
                    }
                    if can("led_dim") && can("fan_quiet") { RowLine() }
                    if can("fan_quiet") { HubQuietFan(quiet: quiet == true) }
                }
            } else {
                Note("This bed has no hub light or fan setting.")
            }
            SectionHeader("Maintenance")
            if can("reboot") || can("water_fill") {
                SettingsCard {
                    if can("reboot") {
                        SettingRow(id: "hub-restart", title: "Restart the hub",
                                   detail: "Clears most small glitches. Temperatures resume afterwards.") {
                            SettingPill("Restart…", id: "hub-restart-open") { asking = .restart }
                        }
                    }
                    if can("reboot") && can("water_fill") { RowLine() }
                    if can("water_fill") {
                        if detail?.untried.contains("water_fill") == true {
                            // the button's longer name gets a line of its own
                            VStack(alignment: .leading, spacing: 8) {
                                SettingWords(title: "Add water", detail: "Starts the hub's fill mode. Not tried on this setup yet.")
                                SettingPill("Add water (not tried yet)…", id: "hub-fill-open") { asking = .fill }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                            .frame(minHeight: 56)
                            .settingRow("hub-fill")
                        } else {
                            SettingRow(id: "hub-fill", title: "Add water", detail: "Starts the hub's fill mode.") {
                                SettingPill("Add water…", id: "hub-fill-open") { asking = .fill }
                            }
                        }
                    }
                }
            } else {
                Note("This bed has no maintenance actions here.")
            }
            Fold(id: "settings.hub.detail", title: "More detail") {
                HubFacts(detail: detail, failed: failed, firmware: firmware)
            }
        }
    }

    /// The hub's details are the owner's: asked for now, and again every few seconds while this page is open.
    private func watch() async {
        guard owner else { return }
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(nanoseconds: 10_000_000_000)
        }
    }

    private func load() async {
        do {
            let answer = HubDetail(try await model.api.json("GET", "/api/hub"))
            guard !Task.isCancelled else { return }
            if answer != detail { detail = answer }
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

// MARK: The light

/// The calm colours the web app offers for the hub's light (`LIGHT_COLORS`). These are the light's own colours, not
/// the app's, so they are not from the palette.
private enum HubColours {
    static let all: [(name: String, rgb: [Int])] = [
        ("Warm", [255, 160, 80]), ("Amber", [255, 120, 30]), ("Rose", [235, 110, 140]),
        ("Moon blue", [110, 150, 255]), ("Sage", [130, 200, 150]), ("White", [255, 255, 255]),
    ]
    static func same(_ a: [Int]?, _ b: [Int]) -> Bool {
        guard let a, a.count == 3, b.count == 3 else { return false }
        return zip(a, b).allSatisfy { abs($0 - $1) <= 2 }
    }
    static func isLight(_ c: [Int]) -> Bool { 0.299 * Double(c[0]) + 0.587 * Double(c[1]) + 0.114 * Double(c[2]) > 170 }
    static func color(_ c: [Int]) -> Color {
        Color(.sRGB, red: Double(c[0]) / 255, green: Double(c[1]) / 255, blue: Double(c[2]) / 255, opacity: 1)
    }
}

/// After a change the bed's own word follows a moment later. Until it does (a few seconds at most) the page goes on
/// showing what was asked for, so nothing jumps back and forth.
@MainActor
private func hubSettled(_ model: AppModel, _ there: (SystemState?) -> Bool) async {
    for _ in 0..<8 {
        await model.refresh()
        if Task.isCancelled || there(model.snapshot?.system) { return }
        try? await Task.sleep(nanoseconds: 500_000_000)
    }
}

/// What was asked of the hub's light and is not yet the bed's own word. One request at a time and none taken back
/// half way, so the light ends as it was last asked for: a colour tapped right after the slider moved changes nothing
/// about the brightness on its way.
@MainActor @Observable
private final class HubLightAsk {
    private(set) var level: Double?
    private(set) var colour: [Int]?
    @ObservationIgnored private var waiting: [String: JSONValue] = [:]
    @ObservationIgnored private var sending = false
    @ObservationIgnored private var pause: Task<Void, Never>?
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// The slider sends where it stands a quarter of a second after it last moved.
    func dim(_ value: Double, _ model: AppModel) {
        level = value
        settling?.cancel()
        pause?.cancel()
        pause = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if !Task.isCancelled { send(["brightness": .number(value)], model) }
        }
    }

    func off(_ model: AppModel) {
        level = 0
        pause?.cancel()
        send(["brightness": 0], model)
    }

    /// A colour, and some light to see it by when the light was off.
    func pick(_ c: [Int], wake: Bool, _ model: AppModel) {
        colour = c
        var change = ["rgb": Self.json(c)]
        if wake {
            level = 30
            pause?.cancel()
            change["brightness"] = 30
        }
        send(change, model)
    }

    private static func json(_ c: [Int]) -> JSONValue { .array(c.map { .number(Double($0)) }) }

    private func send(_ change: [String: JSONValue], _ model: AppModel) {
        settling?.cancel()
        waiting.merge(change) { $1 }
        guard !sending else { return }                  // it goes with the next one
        sending = true
        Task {
            while !waiting.isEmpty {
                let change = waiting
                waiting = [:]
                do {
                    _ = try await model.api.json("PUT", "/api/hub/light", body: .object(change))
                } catch {
                    model.say(bedProblem(error))
                    // back to what the bed says, unless something else was asked for meanwhile
                    if let level, change["brightness"] == .number(level) { self.level = nil }
                    if let colour, change["rgb"] == Self.json(colour) { self.colour = nil }
                }
            }
            sending = false
            settle(model)
        }
    }

    private func settle(_ model: AppModel) {
        let level = self.level, colour = self.colour
        settling?.cancel()
        settling = Task {
            await hubSettled(model) { bed in
                (level == nil || bed?.brightness == level) && (colour.map { HubColours.same(bed?.rgb, $0) } ?? true)
            }
            guard !Task.isCancelled else { return }
            self.level = nil
            self.colour = nil
        }
    }
}

private struct HubLight: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let brightness: Double?
    let rgb: [Int]?
    let colours: Bool
    @State private var asked = HubLightAsk()

    var body: some View {
        let shown = asked.level ?? brightness ?? 0
        let colour = asked.colour ?? rgb
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Brightness").font(.body)
                Spacer(minLength: 8)
                Text(shown == 0 ? "Off" : "\(Fmt.fixed(shown))%").font(.body).monospacedDigit().foregroundStyle(palette.mute)
                    .accessibilityIdentifier("hub-brightness-value")
            }
            Slider(value: Binding(get: { shown }, set: { if $0 != shown { asked.dim($0, model) } }), in: 0...100, step: 5)
                .tint(palette.acc)
                .frame(minHeight: 44)
                .accessibilityLabel("Hub light brightness")
                .accessibilityIdentifier("hub-brightness")
        }
        .padding(.vertical, 8)
        .sensoryFeedback(.selection, trigger: shown)
        if colours {
            RowLine()
            VStack(alignment: .leading, spacing: 8) {
                Text("Colour").font(.body)
                FlowRow(spacing: 10, lineSpacing: 10) {
                    swatch("Off", id: "off", on: shown == 0, fill: palette.raise, mark: palette.text, words: true) { asked.off(model) }
                    ForEach(HubColours.all, id: \.name) { c in
                        swatch(c.name, id: c.name.lowercased().replacingOccurrences(of: " ", with: "-"),
                               on: shown != 0 && HubColours.same(colour, c.rgb), fill: HubColours.color(c.rgb),
                               mark: HubColours.isLight(c.rgb) ? Palette.dark.bg : Palette.dark.text, words: false) {
                            asked.pick(c.rgb, wake: shown < 5, model)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Hub light colour")
            }
            .padding(.vertical, 8)
            .sensoryFeedback(.selection, trigger: colour)
        }
    }

    private func swatch(_ name: String, id: String, on: Bool, fill: Color, mark: Color, words: Bool,
                        tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            ZStack {
                Circle().fill(fill)
                Circle().strokeBorder(on ? palette.text : palette.line2, lineWidth: on ? 3 : 1)
                if words {
                    Text(name).font(.caption.weight(.medium)).foregroundStyle(mark).lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 4)
                } else if on {
                    Image(systemName: "checkmark").font(.subheadline.weight(.bold)).foregroundStyle(mark)
                }
            }
            .frame(width: 48, height: 48)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("hub-colour-\(id)")
    }
}

private struct HubQuietFan: View {
    @Environment(AppModel.self) private var model
    let quiet: Bool
    @State private var asked: Bool?

    var body: some View {
        SettingToggle(id: "hub-quiet", title: "Quiet fan",
                      detail: "Slower and quieter. The topper may take a little longer to reach a temperature.",
                      isOn: asked ?? quiet) { on in
            asked = on
            Task {
                do {
                    _ = try await model.api.json("PUT", "/api/hub/fan", body: ["quiet": .bool(on)])
                    await hubSettled(model) { $0?.quiet == on }
                } catch { model.say(bedProblem(error)) }
                if asked == on { asked = nil }
            }
        }
    }
}

// MARK: Restart and add water

/// Asks before the hub is restarted or put into its fill mode, and says so when the server would rather wait.
private struct HubAsk: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let action: HubAction
    let running: Bool
    let untried: Bool
    let done: () async -> Void
    @State private var busy = false
    @State private var problem: String?
    @State private var refused = false               // the server said a night is running

    var body: some View {
        let anyway = running || refused
        BedAsk(id: "hub-ask", title: action == .restart ? "Restart the hub?" : "Add water", tall: action == .fill, problem: problem) {
            switch action {
            case .restart:
                BedAskText("The hub restarts and is back in about a minute. Temperatures resume afterwards.")
                if anyway { BedAskText("A night is running, so both sides pause heating and cooling for that minute.").accessibilityIdentifier("hub-ask-running") }
            case .fill:
                BedAskText("This puts the hub into its fill mode. Follow the maker's instructions for adding water.")
                VStack(alignment: .leading, spacing: 6) {
                    step(1, "Make sure nobody is on the topper.")
                    step(2, "Start fill mode here, then add water as the maker describes.")
                    step(3, "Stop when it's full, then check the status here.")
                }
                if untried {
                    Text("Not tried on this setup yet. Go slowly, and stop if anything looks wrong.")
                        .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("hub-ask-untried")
                }
                if anyway { BedAskText("A night is running. Filling now interrupts it.").accessibilityIdentifier("hub-ask-running") }
            }
        } buttons: {
            Button("Cancel") { dismiss() }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("hub-ask-cancel")
            Button(action == .restart ? (anyway ? "Restart anyway" : "Restart") : (anyway ? "Start anyway" : "Start fill mode")) {
                Task { await run(force: anyway) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityIdentifier("hub-ask-yes")
        }
        .disabled(busy)
        .interactiveDismissDisabled(busy)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n).").monospacedDigit()
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline).foregroundStyle(palette.mute)
        .accessibilityElement(children: .combine)
    }

    private func run(force: Bool) async {
        busy = true
        problem = nil
        do {
            _ = try await model.api.json("POST", "/api/hub/\(action.rawValue)", body: ["confirm": true, "force": .bool(force)])
            busy = false
            dismiss()
            model.say(action == .restart ? "Restarting the hub. It's back in about a minute." : "Fill mode started.")
            await model.refresh()
            await done()
        } catch {
            if (error as? APIError)?.status == 409 { refused = true }
            problem = bedProblem(error)
            busy = false
        }
    }
}

// MARK: The details

/// What the hub says about itself (`GET /api/hub`, the owner's), read leniently: what is missing is left out.
struct HubDetail: Equatable {
    struct Fault: Equatable, Identifiable {
        let code: String
        let name: String
        let advice: String
        let zone: String?
        var id: String { code + (zone ?? "") }
    }

    var available = false
    var line: String?
    var ok: Bool?
    var waterOk: Bool?
    var safetyOk: Bool?
    var faults: [Fault] = []
    var waterRaw: [String] = []                      // "reservoir 0"
    var wifiDbm: Double?
    var wifiWords: String?
    var wifiName: String?
    var wifiAddress: String?
    var uptimeS: Double?
    var version: String?
    var build: String?
    var panel: String?
    var lastCommand: String?
    var commandReceived: Bool?
    var fan: [String] = []                           // "Left 1800 rpm"
    var fanPower: Double?
    var humidity: Double?
    var untried: [String] = []

    init(_ j: JSONValue) {
        available = j["available"].bool == true
        line = j["line"].string
        ok = j["ok"].bool
        waterOk = j["water_ok"].bool
        safetyOk = j["safety_ok"].bool
        faults = (j["faults"].array ?? []).compactMap { f -> Fault? in
            guard let code = f["code"].string else { return nil }
            return Fault(code: code, name: f["name"].string ?? code, advice: f["advice"].string ?? "", zone: f["zone"].string)
        }
        waterRaw = (j["water_raw"].object ?? [:]).sorted { $0.key < $1.key }.compactMap { key, value in
            value.double.map { "\(HubWords.rawNames[key] ?? key.replacingOccurrences(of: "_", with: " ")) \(HubWords.number($0))" }
        }
        wifiDbm = j["wifi"]["dbm"].double
        wifiWords = j["wifi"]["words"].string
        wifiName = j["wifi"]["name"].string
        wifiAddress = j["wifi"]["address"].string
        uptimeS = j["uptime_s"].double
        version = j["firmware"]["version"].string
        build = j["firmware"]["build"].string
        panel = j["firmware"]["panel"].string
        lastCommand = j["last_command"].string
        commandReceived = j["command_received"].bool
        fan = (j["fan"]["rpm"].object ?? [:]).sorted { $0.key < $1.key }.compactMap { zone, rpm in
            rpm.double.map { "\(zone)|\(HubWords.number($0)) rpm" }
        }
        fanPower = j["fan"]["pwm"].double
        humidity = j["humidity"].double
        untried = (j["untried"].array ?? []).compactMap(\.string)
    }
}

enum HubWords {
    static let rawNames = ["reservoir": "reservoir", "ctank_left": "left tank", "ctank_right": "right tank"]

    /// "Left" or "Right", as you lie in bed (the web app's `sideWord`).
    @MainActor static func side(_ zone: String) -> String { BedSideNaming.shared.lower(zone) == "left side" ? "Left" : "Right" }

    /// A number as the web app writes it: whole when it is whole.
    static func number(_ v: Double) -> String {
        v.isFinite && v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : "\(v)"
    }

    /// How long ago the hub last started, from the seconds it has been up.
    static func ago(_ seconds: Double) -> String {
        func whole(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }          // a half goes up, as in the web app
        let m = whole(seconds / 60)
        if m < 2 { return "just now" }
        if m < 120 { return "\(m) minutes ago" }
        let h = whole(Double(m) / 60)
        return h < 48 ? "\(h) hours ago" : "\(whole(Double(h) / 24)) days ago"
    }
}

private struct HubFacts: View {
    @Environment(\.palette) private var palette
    let detail: HubDetail?
    let failed: Bool
    let firmware: String?

    var body: some View {
        if let d = detail, d.available {
            fact("water", "Water", d.waterOk == nil ? "—" : d.waterOk == true ? "OK" : "Check the water",
                 d.waterOk == false && !d.waterRaw.isEmpty
                    ? "The hub reports: \(d.waterRaw.joined(separator: ", ")). What these numbers mean isn't confirmed, so it's worth a look." : nil)
            fact("safety", "Safety check", d.safetyOk == nil ? "—" : d.safetyOk == true ? "OK" : "Not passing")
            fact("wifi", "Wi-Fi", d.wifiDbm.map { "\(d.wifiWords ?? "") · \(HubWords.number($0)) dBm" } ?? "—",
                 [d.wifiName, d.wifiAddress].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
            fact("restart", "Last restart", d.uptimeS.map { HubWords.ago($0) } ?? "—")
            fact("command", "Last command received", d.lastCommand ?? "—",
                 d.commandReceived.map { $0 ? "The hub confirmed our last command arrived." : "Waiting for the hub to confirm our last command." })
            fact("fan", "Fan", d.fan.isEmpty ? "—" : d.fan.map { fanWords($0) }.joined(separator: " · "),
                 d.fanPower.map { "Power \(HubWords.number($0))%" })
            if let humidity = d.humidity { fact("humidity", "Room humidity", "\(Fmt.fixed(humidity))%") }
        } else {
            Note(detail != nil ? "This bed doesn't report hub details." : failed ? "Couldn't reach the hub details. Trying again…" : "Loading…")
                .accessibilityIdentifier("hub-detail-none")
        }
        RowLine()
        CardKicker("Firmware")
        fact("firmware", "Installed", detail?.version ?? firmware ?? "—")
        if let build = detail?.build, !build.isEmpty { fact("build", "Build", build) }
        if let panel = detail?.panel, !panel.isEmpty { fact("panel", "Light panel", panel) }
        Note("Updates aren't installed automatically while the hub is kept on the home network, so it stays on the version it has. There's nothing to install from here.")
    }

    /// "left|1800 rpm" → "Left 1800 rpm"
    private func fanWords(_ entry: String) -> String {
        let parts = entry.split(separator: "|", maxSplits: 1).map(String.init)
        return parts.count == 2 ? "\(HubWords.side(parts[0])) \(parts[1])" : entry
    }

    private func fact(_ id: String, _ name: String, _ value: String, _ more: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.footnote).foregroundStyle(palette.mute)
            Text(value).font(.body).foregroundStyle(palette.text)
            if let more, !more.isEmpty { Text(more).font(.footnote).foregroundStyle(palette.faint) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hub-fact-\(id)")
    }
}

// MARK: What the hub's light colours mean

/// The maker's own guide to the hub's light, from the bed's hardware profile (`hub_guide` of `GET /api/care`); none
/// for a bed without one.
struct HubGuide: Equatable {
    struct Item: Equatable, Identifiable {
        let name: String
        let what: String
        var id: String { name }
    }
    let title: String
    let source: String
    let items: [Item]
    let note: String

    init?(_ j: JSONValue) {
        guard let title = j["title"].string else { return nil }
        self.title = title
        source = j["source"].string ?? ""
        note = j["note"].string ?? ""
        items = (j["items"].array ?? []).compactMap { row -> Item? in
            guard let name = row[0].string else { return nil }
            return Item(name: name, what: row[1].string ?? "")
        }
    }

}

private struct HubLightGuide: View {
    @Environment(\.palette) private var palette
    let guide: HubGuide
    let id: String

    /// The colour a line of the guide is about, when its last word names one: the light's own colour.
    private static let named: [String: [Int]] = [
        "white": [255, 255, 255], "blue": [60, 120, 255], "red": [230, 60, 50], "orange": [255, 150, 40],
        "purple": [150, 90, 220], "green": [70, 190, 110], "yellow": [245, 215, 70],
    ]

    var body: some View {
        Fold(id: id, title: guide.title) {
            ForEach(guide.items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let c = Self.named[item.name.lowercased().split(separator: " ").last.map(String.init) ?? ""] {
                            Circle().fill(HubColours.color(c)).frame(width: 12, height: 12)
                                .overlay(Circle().strokeBorder(palette.line2, lineWidth: 1))
                                .accessibilityHidden(true)
                        }
                        Text(item.name).font(.subheadline.weight(.semibold))
                    }
                    Text(item.what).font(.subheadline).foregroundStyle(palette.mute)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            Text([guide.source, guide.note].filter { !$0.isEmpty }.joined(separator: ". "))
                .font(.footnote).foregroundStyle(palette.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
