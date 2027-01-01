import SwiftUI
import EmberKit

/// The Settings tab: the same groups, sections, words and order as the web app's Settings page. Here every section is
/// a row that says where it stands, and opens its own page.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    var body: some View { SettingsHome(model: model) }
}

private struct SettingsHome: View {
    let model: AppModel
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @State private var desk: SettingsDesk
    @State private var query = ""
    @State private var found = SettingsSearch.Answer()
    @State private var opened: SettingsPlace?
    @FocusState private var typing: Bool

    init(model: AppModel) {
        self.model = model
        _desk = State(initialValue: SettingsDesk(model))
    }

    var body: some View {
        Screen(title: "Settings") {
            if let me = desk.me {
                whose(me)
                if desk.looksOnly { SettingsLookOnly() }
                search
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if !desk.looksOnly { SettingsSuggested(person: me).id(me.id) }
                    ForEach(SettingsCatalog.groups) { group in groupCard(group, me) }
                    StudioLink(label: "Devices, your data and more tools are in Studio.", path: "/studio", id: "studio-home")
                        .frame(maxWidth: .infinity)
                } else {
                    SettingsFound(query: query, found: found, correct: { query = $0 }, pick: pick)
                }
            }
            thisPhone
        }
        .scrollDismissesKeyboard(.interactively)
        .environment(desk)
        .navigationDestination(item: $opened) { place in
            SettingsSectionPage(place: place).environment(desk).id(place.id)
                .task(id: model.settingJump) { follow() }
        }
        .onChange(of: query) { _, now in found = SettingsSearch.answer(now, owner: desk.owner) }
        // what the rows say besides the snapshot: when Settings opens, and again after every page
        .task(id: [model.meId ?? "", opened == nil ? "here" : "away"]) { if opened == nil { await desk.look() } }
        // (a task on this screen does not run while one of its pages covers it, so the pages look for one as well)
        .onChange(of: model.settingJump, initial: true) { follow() }
    }

    // MARK: The parts

    /// "● For Anna · left side"
    private func whose(_ me: PersonView) -> some View {
        HStack(spacing: 8) {
            Circle().fill(palette.person(me)).frame(width: 9, height: 9).accessibilityHidden(true)
            Text(["For \(me.name)", model.partner == nil ? nil : desk.side(me.zone)].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(palette.mute)
                .accessibilityIdentifier("settings-for")
        }
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.mute).accessibilityHidden(true)
            TextField("Search settings", text: $query, prompt: Text("Search, e.g. alarm or dark mode").foregroundStyle(palette.mute))
                .font(.body).foregroundStyle(palette.text)
                .focused($typing)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { if let best = found.hits.first { pick(best) } }
                .frame(minHeight: 50)
                .accessibilityIdentifier("settings-search")
            if !query.isEmpty {
                Button {
                    query = ""
                    typing = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(palette.mute)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier("settings-search-clear")
            }
        }
        .padding(.leading, 14).padding(.trailing, query.isEmpty ? 14 : 2)
        .background(palette.surf, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { typing = true }
    }

    @ViewBuilder private func groupCard(_ group: SettingsCatalog.Group, _ me: PersonView) -> some View {
        let sections = SettingsCatalog.sections.filter { $0.group == group.id && isHere($0) }
        if !sections.isEmpty {
            SectionHeader(group.title)
            SettingsCard {
                ForEach(sections) { section in
                    if section.id != sections.first?.id { RowLine() }
                    Button { open(section.id, nil) } label: { SettingsSectionRow(section: section, me: me) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings-\(section.id)")
                }
            }
        }
    }

    /// Some sections are only there for the person who set this home up, or for a bed that has them.
    private func isHere(_ section: SettingsCatalog.Section) -> Bool {
        if section.owner && !desk.owner { return false }
        switch section.id {
        case "layout": return model.snapshot?.layout != nil
        case "hub": return model.snapshot?.system?.hub != nil || desk.owner
        case "care": return desk.care != nil
        default: return true
        }
    }

    private var thisPhone: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("This phone").font(.footnote.weight(.semibold)).foregroundStyle(palette.mute)
                Text("Server: \(model.serverHost)").accessibilityIdentifier("settings-server")
                Text("App version \(SettingsWords.appVersion)").foregroundStyle(palette.mute).accessibilityIdentifier("app-version")
                Link("Privacy", destination: SettingsWords.privacy).buttonStyle(LinkButtonStyle())
                    .accessibilityHint("Opens the page in the browser")
                    .accessibilityIdentifier("privacy")
            }
            .card(palette)
            if model.auth?.enabled == true {
                Button("Sign out") { Task { await model.signOut() } }
                    .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("sign-out")
            } else {
                ChangeServerButton()
            }
        }
    }

    // MARK: Going somewhere

    private func pick(_ s: SettingsCatalog.Setting) {
        typing = false
        query = ""
        go(s.id)
    }

    /// Another screen asked for a setting.
    private func follow() {
        guard let id = model.settingJump else { return }
        model.settingJump = nil
        query = ""
        typing = false
        go(id)
    }

    private func go(_ id: String) {
        switch SettingsCatalog.resolve(id) {
        case .page(let section, let setting)?: open(section, setting)
        case .elsewhere("/rhythm")?: model.tab = .rhythm
        case .elsewhere(let path)?: if let url = URL(string: model.session.server + path) { openURL(url) }
        case nil: opened = nil
        }
    }

    private func open(_ section: String, _ setting: String?) {
        if section == "rhythm" { model.tab = .rhythm; return }
        if let setting, let fold = SettingsCatalog.fold(of: setting) { FoldMemory.write(fold, true) }
        opened = SettingsPlace(section: section, setting: setting)
    }
}

/// One section on the first screen: its name, and where it stands.
private struct SettingsSectionRow: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(HealthSync.self) private var health
    @Environment(\.palette) private var palette
    let section: SettingsCatalog.Section
    let me: PersonView

    var body: some View {
        let watch = section.id == "watch"
        let look = watch ? health.needsALook : SettingsSummary.needsALook(section.id, model: model, desk: desk)
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(section.title).font(.body).foregroundStyle(palette.text)
                if let text = watch ? health.row : SettingsSummary.text(section.id, me, model: model, desk: desk) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if section.id == "you" {
                            Circle().fill(palette.person(me)).frame(width: 8, height: 8).accessibilityHidden(true)
                        }
                        Text(text).font(.footnote).foregroundStyle(look ? palette.warn : palette.mute)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.faint)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

/// What a search found: up to six settings, a corrected spelling, and a few related ones.
private struct SettingsFound: View {
    @Environment(\.palette) private var palette
    let query: String
    let found: SettingsSearch.Answer
    let correct: (String) -> Void
    let pick: (SettingsCatalog.Setting) -> Void

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 0) {
            if let fix = found.fix {
                if found.usedFix {
                    Text("Nothing for \"\(typed)\". Showing \(Text(fix).fontWeight(.semibold)).")
                        .font(.subheadline).foregroundStyle(palette.mute).padding(.bottom, 6)
                        .accessibilityIdentifier("search-note")
                } else {
                    Button { correct(fix) } label: {
                        Text("Did you mean \(Text(fix).fontWeight(.semibold))?").font(.subheadline).foregroundStyle(palette.acc)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("search-fix")
                }
            }
            if found.hits.isEmpty {
                Text("Nothing in Settings matches \"\(typed)\". Try another word, like \"cooler\", \"partner\" or \"watch\".")
                    .font(.subheadline).foregroundStyle(palette.mute)
                    .accessibilityIdentifier("search-note")
            }
            list(found.hits)
            if !found.related.isEmpty {
                SectionHeader("Related").padding(.top, 8)
                list(found.related)
            }
        }
        .card(palette)
    }

    private func list(_ settings: [SettingsCatalog.Setting]) -> some View {
        ForEach(settings) { s in
            if s.id != settings.first?.id { RowLine() }
            let crumb = SettingsSearch.crumb(s)
            Button { pick(s) } label: {
                OpenRow(title: s.label ?? s.title, detail: s.route == nil ? crumb : "\(crumb) · opens its page")
                    .multilineTextAlignment(.leading).padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("found-\(s.id)")
        }
    }
}

/// "Suggested for you": up to two recommended settings this person hasn't got yet. "Not now" hides one on this phone.
private struct SettingsSuggested: View {
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    let person: PersonView
    @State private var hidden: [String]?

    private struct Idea: Identifiable {
        let id: String
        let text: String
        let why: String
        let label: String
        let edit: SettingsDesk.Edit
    }
    private var key: String { "et.suggested.\(person.id)" }
    private var putAway: [String] { hidden ?? UserDefaults.standard.stringArray(forKey: key) ?? [] }

    var body: some View {
        let shown = Array(ideas.filter { !putAway.contains($0.id) }.prefix(2))
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Suggested for you")
                ForEach(shown) { idea in
                    if idea.id != shown.first?.id { RowLine() }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(idea.text).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        Note(idea.why)
                        Button(idea.label) { desk.change(idea.edit) }
                            .buttonStyle(SoftButtonStyle(tint: palette.acc)).padding(.top, 6)
                            .accessibilityIdentifier("suggested-\(idea.id)")
                        Button("Not now") {
                            let now = putAway + [idea.id]
                            hidden = now
                            UserDefaults.standard.set(now, forKey: key)
                        }
                        .buttonStyle(LinkButtonStyle())
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Not now: \(idea.text)")
                        .accessibilityIdentifier("suggested-\(idea.id)-hide")
                    }
                }
            }
            .card(palette)
            .sensoryFeedback(.selection, trigger: hidden)
        }
    }

    /// The recommended settings someone hasn't got yet, most useful first.
    private var ideas: [Idea] {
        let s = person.settings
        var out: [Idea] = []
        if ["problems", "left_on", "target"].contains(where: { s.notify?[$0] == false }) {
            out.append(Idea(id: "alerts", text: "Turn on alerts for problems",
                            why: "So you hear if the bed can't be reached, a side is left on empty, or it isn't reaching its temperature.",
                            label: "Turn on") { $0.setNotify(["problems", "left_on", "target"], true) })
        }
        if s.notify?["quiet_hours"] == false {
            out.append(Idea(id: "quiet", text: "Keep notifications quiet while you sleep",
                            why: "Nothing between bedtime and wake; it all waits for the morning summary.",
                            label: "Turn on") { $0.setNotify(["quiet_hours"], true) })
        }
        if s.autopilot?.mode == "off" {
            out.append(Idea(id: "autopilot", text: "Let Autopilot suggest small changes",
                            why: "It only suggests: nothing changes overnight until you say so.",
                            label: "Turn on suggestions") { $0.autopilot?.mode = "suggest" })
        }
        return out
    }
}

extension PersonSettings {
    /// Notifications by the server's names, on or off together.
    mutating func setNotify(_ names: [String], _ on: Bool) {
        var all = notify ?? Switches()
        for name in names { all.on[name] = on }
        notify = all
    }
}
