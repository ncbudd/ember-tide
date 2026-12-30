import SwiftUI
import EmberKit

// Optional welcome steps and shared pickers: WearableCatalog + WearablePickerView (with CloudConnect / KeyConnect),
// TrustPickerView, and PetsEditorView (plus non-owner read-only pets list).
// Mirrors web/src/wearables.ts, WearablePicker.tsx, Oura.tsx, KeyConnect.tsx, SettingsSleep.tsx (TrustPicker),
// and PetsEditor.tsx.

// MARK: Wearable catalog (web/src/wearables.ts)

struct WearableBrand: Identifiable, Hashable {
    enum Level { case yes, some, no }
    enum Field: CaseIterable { case stages, hr, hrv, temp, resp }

    let id: String
    let name: String
    let icon: String
    let ah: [Field: Level]?
    let cloud: [Field: Level]?
    let cloudId: String?
    let ahHow: String?

    var cloudDisplayName: String {
        name.hasSuffix(" ring") ? String(name.dropLast(" ring".count)) : name
    }

    static func fieldName(_ f: Field) -> String {
        switch f {
        case .stages: return "sleep stages"
        case .hr: return "heart rate"
        case .hrv: return "heart rate variability"
        case .temp: return "skin temperature"
        case .resp: return "breathing rate"
        }
    }

    static func gives(_ table: [Field: Level]?, level: Level = .yes) -> String {
        guard let table else { return "" }
        let items = Field.allCases.filter { table[$0] == level }.map(fieldName)
        if items.count <= 1 { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + (items.last ?? "")
    }

    static let all: [WearableBrand] = [
        WearableBrand(
            id: "oura", name: "Oura ring", icon: "◯",
            ah: [.stages: .yes, .hr: .yes, .hrv: .yes, .temp: .some, .resp: .yes],
            cloud: [.stages: .yes, .hr: .yes, .hrv: .yes, .temp: .yes, .resp: .no],
            cloudId: "oura",
            ahHow: "In the Oura app: Settings → Apple Health → turn it on and allow everything."
        ),
        WearableBrand(
            id: "apple", name: "Apple Watch", icon: "⌚",
            ah: [.stages: .yes, .hr: .yes, .hrv: .yes, .temp: .yes, .resp: .yes],
            cloud: nil,
            cloudId: nil,
            ahHow: "Nothing to do in another app: the watch saves to Apple Health. Turn on Sleep tracking in the Watch app (wrist temperature needs Series 8 or later)."
        ),
        WearableBrand(
            id: "pixel", name: "Pixel Watch / Fitbit", icon: "◐",
            ah: nil, cloud: nil, cloudId: nil, ahHow: nil
        ),
        WearableBrand(
            id: "samsung", name: "Galaxy Watch", icon: "◑",
            ah: nil, cloud: nil, cloudId: nil, ahHow: nil
        ),
        WearableBrand(
            id: "garmin", name: "Garmin", icon: "△",
            ah: [.stages: .some, .hr: .yes, .hrv: .no, .temp: .no, .resp: .some],
            cloud: [.stages: .some, .hr: .yes, .hrv: .yes, .temp: .no, .resp: .some],
            cloudId: "garmin",
            ahHow: "In Garmin Connect: More → Settings → Connected Apps → Apple Health → turn it on."
        ),
        WearableBrand(
            id: "whoop", name: "Whoop", icon: "▭",
            ah: [.stages: .some, .hr: .yes, .hrv: .no, .temp: .no, .resp: .some],
            cloud: [.stages: .some, .hr: .no, .hrv: .yes, .temp: .yes, .resp: .yes],
            cloudId: "whoop",
            ahHow: "In the Whoop app: Profile → Settings → Integrations → Apple Health."
        ),
        WearableBrand(
            id: "withings", name: "Withings", icon: "◇",
            ah: [.stages: .some, .hr: .yes, .hrv: .no, .temp: .some, .resp: .some],
            cloud: [.stages: .yes, .hr: .yes, .hrv: .no, .temp: .no, .resp: .yes],
            cloudId: "withings",
            ahHow: "In Withings Health Mate: Profile → Apple Health → turn it on."
        ),
        WearableBrand(
            id: "polar", name: "Polar", icon: "◎",
            ah: [.stages: .some, .hr: .yes, .hrv: .no, .temp: .no, .resp: .no],
            cloud: [.stages: .yes, .hr: .yes, .hrv: .yes, .temp: .no, .resp: .yes],
            cloudId: "polar",
            ahHow: "In Polar Flow: Settings → General settings → Apple Health → turn it on."
        ),
        WearableBrand(
            id: "other", name: "Other / none", icon: "·",
            ah: nil, cloud: nil, cloudId: nil, ahHow: nil
        ),
    ]

    static func find(_ id: String) -> WearableBrand? {
        all.first { $0.id == id }
    }
}

// MARK: WearablePickerView (web/src/screens/WearablePicker.tsx, iOS native app platform)

struct WearablePickerView: View {
    @Environment(\.palette) private var palette
    let person: String
    @Binding var value: String
    var collapsible: Bool = true

    @State private var open = true
    @State private var showDirectCloud = false

    private var chosen: WearableBrand? { WearableBrand.find(value) }
    private var folded: Bool { collapsible && chosen != nil && !open }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if folded, let brand = chosen {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { open = true }
                } label: {
                    HStack(spacing: 12) {
                        brandBadge(brand.icon)
                        Text(brand.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(palette.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("Change")
                            .font(.subheadline)
                            .underline()
                            .foregroundStyle(palette.text)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 60)
                    .background(palette.acc.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.acc, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(brand.name), chosen. Change")
                .accessibilityIdentifier("wearable-change")
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(WearableBrand.all) { brand in
                        let on = value == brand.id
                        Button {
                            value = brand.id
                            showDirectCloud = false
                            if collapsible { withAnimation(.easeOut(duration: 0.2)) { open = false } }
                        } label: {
                            HStack(spacing: 10) {
                                brandBadge(brand.icon)
                                Text(brand.name)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.text)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minHeight: 56)
                            .background(on ? palette.acc.opacity(0.09) : palette.surf, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? palette.acc : palette.line2, lineWidth: on ? 1.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityIdentifier("wearable-\(brand.id)")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Your watch or ring")
            }

            if let brand = chosen, !collapsible || folded {
                howCard(brand)
            }
        }
        .onAppear {
            open = chosen == nil
        }
    }

    private func brandBadge(_ icon: String) -> some View {
        Text(icon)
            .font(.subheadline)
            .foregroundStyle(palette.acc)
            .frame(width: 28, height: 28)
            .overlay(Circle().strokeBorder(palette.line2, lineWidth: 1))
            .accessibilityHidden(true)
    }

    private func howCard(_ brand: WearableBrand) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if brand.id == "other" {
                Text("No problem. The bed's own sensors know when you're in bed, your heart rate and how restless you are. A watch or ring just adds skin temperature and sleep stages.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            } else if brand.ah == nil {
                Text("\(brand.name) doesn't share with iPhone. The bed's own sensors still work well.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if let ahHow = brand.ahHow {
                    numberedStep(1, ahHow)
                }
                numberedStep(brand.ahHow != nil ? 2 : 1, "Then let Ember & Tide read Apple Health:")
                // TODO(health): Connect Apple Health button (HealthKit authorization + initial sync)
                givesText(brand.ah)
                if let cloudId = brand.cloudId {
                    DisclosureGroup("Or connect \(brand.name) directly", isExpanded: $showDirectCloud) {
                        CloudConnectView(provider: cloudId, name: brand.cloudDisplayName, person: person, compact: true)
                            .padding(.top, 8)
                    }
                    .font(.subheadline)
                    .foregroundStyle(palette.mute)
                    .tint(palette.acc)
                    .accessibilityIdentifier("wearable-cloud-disclosure")
                }
            }
        }
        .card(palette)
        .accessibilityIdentifier("wearable-how")
    }

    private func numberedStep(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.text)
                .frame(width: 24, height: 24)
                .background(palette.raise, in: Circle())
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func givesText(_ table: [WearableBrand.Field: WearableBrand.Level]?) -> some View {
        let yes = WearableBrand.gives(table, level: .yes)
        let some = WearableBrand.gives(table, level: .some)
        if !yes.isEmpty || !some.isEmpty {
            let line = (yes.isEmpty ? Text("") : Text("Usually gives \(Text(yes).fontWeight(.medium).foregroundStyle(palette.text))."))
                + (some.isEmpty ? Text("") : Text("\(yes.isEmpty ? "" : " ")Sometimes \(some), depending on the model."))
            line
                .font(.footnote)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: CloudConnectView + KeyConnectView (web/src/screens/Oura.tsx & KeyConnect.tsx)

private struct CloudConnectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    let provider: String
    let name: String
    let person: String
    var compact: Bool = true

    @State private var status: CloudAccountStatus?
    @State private var busy: String?
    @State private var message: String?

    private var isMine: Bool {
        model.auth?.enabled != true || model.auth?.me?.person == person
    }

    var body: some View {
        Group {
            if !isMine {
                Note("\(name) is connected by that person, signed in on their own phone.")
            } else if let st = status {
                if st.connect == "key" {
                    KeyConnectView(provider: provider, name: name, person: person, status: st) {
                        Task { await load() }
                    }
                } else if st.available != true {
                    Note("\(name)'s direct connection isn't switched on for this home yet. The person who set up Ember & Tide turns it on once in Studio → Integrations.")
                } else {
                    oauthBody(st)
                }
            }
        }
        .task(id: "\(person)-\(provider)") { await load() }
        .onChange(of: scenePhase) { _, now in
            if now == .active && isMine { Task { await load() } }
        }
    }

    private func oauthBody(_ st: CloudAccountStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if st.connected == true && st.needsReconnect != true {
                Row(
                    title: "\(name) connected",
                    detail: "\(st.lastSync.map { "Last looked \(Fmt.ago(Date().timeIntervalSince1970 - $0))" } ?? "First look in a moment"). It checks after you wake, then every hour."
                ) {
                    Button(busy == "sync" ? "Looking…" : "Look now") {
                        run("sync") { _ = try await model.api.json("POST", "/api/cloud/me/\(provider)/sync", body: ["person": .string(person)]) }
                    }
                    .buttonStyle(SoftButtonStyle())
                    .frame(width: 110)
                    .disabled(busy != nil)
                }
                if let err = st.lastError, !err.isEmpty {
                    Text(err).font(.footnote).foregroundStyle(palette.warn)
                }
                if !compact {
                    Button("Disconnect \(name)") {
                        run("off") { _ = try await model.api.json("POST", "/api/cloud/me/\(provider)/disconnect", body: ["person": .string(person)]) }
                    }
                    .buttonStyle(LinkButtonStyle())
                    .disabled(busy != nil)
                }
            } else {
                if st.needsReconnect == true {
                    Text("\(name)'s sign-in ran out. Connect again to keep your nights coming in.")
                        .font(.footnote).foregroundStyle(palette.warn)
                }
                Button(busy == "connect" ? "Opening \(name)…" : st.needsReconnect == true ? "Connect \(name) again" : "Connect \(name)") {
                    run("connect") {
                        let r = try await model.api.post("/api/cloud/me/\(provider)/connect", ["person": .string(person)], as: CloudConnectAnswer.self)
                        guard let raw = r.url, let url = URL(string: raw), url.scheme?.lowercased() == "https" else {
                            throw Say("Unexpected sign-in address.")
                        }
                        openURL(url)
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy != nil)
                Note("Opens \(name)'s page to sign in and allow sleep and heart-rate data. Then come back here.")
            }
            if let message { Text(message).font(.footnote).foregroundStyle(palette.warn) }
        }
    }

    private func load() async {
        guard isMine else { return }
        let encoded = person.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? person
        status = try? await model.api.get("/api/cloud/me/\(provider)?person=\(encoded)", as: CloudAccountStatus.self)
    }

    private func run(_ label: String, _ work: @escaping @MainActor () async throws -> Void) {
        busy = label
        message = nil
        Task {
            do { try await work() } catch { message = error.localizedDescription }
            busy = nil
            await load()
        }
    }
}

private struct KeyConnectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let provider: String
    let name: String
    let person: String
    let status: CloudAccountStatus
    let reload: () -> Void

    @State private var key = ""
    @State private var life = ""
    @State private var busy: String?
    @State private var message: String?
    @State private var replacing = false

    private static let keyPage = URL(string: "https://connect.garmin.com/app/settings/personalApiToken")!
    private static let lifetimes: [(value: String, label: String)] = [
        ("30", "30 days"), ("90", "90 days"), ("180", "180 days"), ("365", "1 year"),
    ]

    var body: some View {
        let connected = status.connected == true && status.needsReconnect != true
        let showForm = !connected || replacing
        VStack(alignment: .leading, spacing: 10) {
            if connected {
                Row(
                    title: "\(name) connected",
                    detail: "\(status.lastSync.map { "Last looked \(Fmt.ago(Date().timeIntervalSince1970 - $0))" } ?? "First look in a moment"). It checks after you wake, then every hour."
                ) {
                    Button(busy == "sync" ? "Looking…" : "Look now") {
                        run("sync") { _ = try await model.api.json("POST", "/api/cloud/me/\(provider)/sync", body: ["person": .string(person)]) }
                    }
                    .buttonStyle(SoftButtonStyle())
                    .frame(width: 110)
                    .disabled(busy != nil)
                }
                if let err = status.lastError, !err.isEmpty {
                    Text(err).font(.footnote).foregroundStyle(palette.warn)
                }
                if !replacing {
                    HStack(spacing: 12) {
                        Button("Replace key") { replacing = true; message = nil }
                            .buttonStyle(SoftButtonStyle())
                            .disabled(busy != nil)
                        Button(busy == "off" ? "Disconnecting…" : "Disconnect \(name)") {
                            run("off") { _ = try await model.api.json("POST", "/api/cloud/me/\(provider)/disconnect", body: ["person": .string(person)]) }
                        }
                        .buttonStyle(LinkButtonStyle())
                        .disabled(busy != nil)
                    }
                    Note("You can also delete the key at \(name) Connect.")
                }
            }
            if status.needsReconnect == true {
                Text(status.lastError ?? "Your \(name) key has run out or was deleted. Make a new one at \(name) Connect and paste it here.")
                    .font(.footnote).foregroundStyle(palette.warn)
            }
            if showForm {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Open \(name) Connect on the web and go to your Personal API key page.")
                    Link("Open \(name)'s key page", destination: Self.keyPage)
                        .font(.subheadline).foregroundStyle(palette.acc)
                        .frame(minHeight: 44, alignment: .leading)
                    Text("2. Choose Create Key and accept \(name)'s terms there.")
                    Text("3. Choose how long it lasts and copy the key. \(name) shows it only once.")
                    Text("4. Paste it here.")
                }
                .font(.footnote).foregroundStyle(palette.mute)

                LabeledField(label: "Your \(name) key", text: $key, secure: true, id: "cloud-key-\(provider)")
                    .textInputAutocapitalization(.never).autocorrectionDisabled()

                VStack(alignment: .leading, spacing: 4) {
                    Text("How long it lasts").font(.subheadline.weight(.medium)).foregroundStyle(palette.mute)
                    Picker("How long it lasts", selection: $life) {
                        Text("Choose").tag("")
                        Text("I'm not sure (no reminder)").tag("none")
                        ForEach(Self.lifetimes, id: \.value) { item in
                            Text(item.label).tag(item.value)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(minHeight: 44, alignment: .leading)
                    Note("The same choice you made at \(name). This card reminds you a week before it runs out.")
                }

                Note("Use only your own key. It stays on this home's server and is used only to read your sleep, heart rate and HRV from \(name).")

                HStack(spacing: 10) {
                    Button(busy == "connect" ? "Connecting…" : "Connect \(name)") { connectKey() }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(busy != nil || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if replacing {
                        Button("Cancel") { replacing = false; key = ""; life = ""; message = nil }
                            .buttonStyle(SoftButtonStyle())
                            .disabled(busy != nil)
                    }
                }
            }
            if let message { Text(message).font(.footnote).foregroundStyle(palette.warn) }
        }
    }

    private func runsOut() -> String? {
        guard !life.isEmpty, life != "none" else { return nil }
        let cal = Calendar.current
        let target: Date?
        if life == "365" {
            target = cal.date(byAdding: .year, value: 1, to: Date())
        } else if let days = Int(life) {
            target = cal.date(byAdding: .day, value: days, to: Date())
        } else {
            target = nil
        }
        guard let target else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: target)
    }

    private func connectKey() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        key = ""
        let expires = runsOut()
        var body: [String: JSONValue] = ["person": .string(person), "key": .string(trimmed)]
        body["expires"] = expires.map { .string($0) } ?? .null
        run("connect") {
            _ = try await model.api.json("POST", "/api/cloud/me/\(provider)/connect", body: .object(body))
            life = ""
            replacing = false
        }
    }

    private func run(_ label: String, _ work: @escaping @MainActor () async throws -> Void) {
        busy = label
        message = nil
        Task {
            do { try await work() } catch { message = error.localizedDescription }
            busy = nil
            reload()
        }
    }
}

// MARK: TrustPickerView (web/src/screens/SettingsSleep.tsx)

struct TrustPickerView: View {
    @Binding var value: String

    private static let options: [(value: String, label: String, why: String)] = [
        ("wearable", "Watch or ring", "Recommended. Most watches and rings measure sleep better than a strip in the bed."),
        ("balanced", "Balanced", "Both count the same."),
        ("bed", "The bed", "If your watch is often loose or off at night."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Choice(options: Self.options.map { ($0.value, $0.label) }, selection: $value)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Which to trust more")
                .accessibilityIdentifier("trust-picker")
            if let why = Self.options.first(where: { $0.value == value })?.why {
                Note(why).accessibilityIdentifier("trust-why")
            }
        }
    }
}

// MARK: PetsEditorView (web/src/components/PetsEditor.tsx)

struct PetsEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let weightUnit: Fmt.WeightUnit
    var onChanged: (([PetItem]) -> Void)?

    @State private var pets: [PetItem]?
    @State private var ignore = true
    @State private var failed = false
    @State private var editingIndex: Int?        // nil = new pet when formOpen == true
    @State private var formOpen = false
    @State private var draft = Draft()
    @State private var tried = false
    @State private var confirmRemove: Int?
    @State private var busy = false
    @State private var status: String?

    private struct Draft {
        var id: String?
        var name = ""
        var kind = "dog"
        var weight = ""
        var size: String?
        var sizeSet = false
        var sleepsOnBed = "sometimes"
        var side = "either"
    }

    private var isLb: Bool { weightUnit == .lb }
    private var orientation: BedOrientationStore { BedOrientationStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let pets {
                if formOpen { petForm(pets) }
                ForEach(Array(pets.enumerated()), id: \.element.stableId) { index, pet in
                    if !(formOpen && editingIndex == index) {
                        petSummaryCard(pet, index: index, pets: pets)
                    }
                }
                HStack(spacing: 12) {
                    if !formOpen {
                        Button(pets.isEmpty ? "+ Add a pet" : "+ Add another pet") {
                            openForm(index: nil, pets: pets)
                        }
                        .buttonStyle(SoftButtonStyle())
                        .accessibilityIdentifier("pet-add")
                    }
                    if let status {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(palette.mute)
                            .accessibilityIdentifier("pet-status")
                    }
                }
            } else if failed {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Couldn't load your pets.").font(.subheadline).foregroundStyle(palette.mute)
                    Button("Try again") { Task { await load() } }.buttonStyle(SoftButtonStyle())
                }
                .card(palette)
            } else {
                Text("Loading…").font(.subheadline).foregroundStyle(palette.mute)
            }
        }
        .task { await load() }
    }

    private func petForm(_ pets: [PetItem]) -> some View {
        let kg = kgOf(draft)
        let derivedSize: String? = draft.sizeSet ? draft.size : (kg.map(sizeOf))
        let problemText = tried ? problem(draft) : nil
        let title = editingIndex.flatMap { pets.indices.contains($0) ? "Edit \(pets[$0].name)" : nil }
            ?? (pets.isEmpty ? "A pet" : "Another pet")

        return VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).accessibilityIdentifier("pet-form-title")

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Name").font(.caption.weight(.semibold)).foregroundStyle(palette.faint)
                    TextField("e.g. Biscuit", text: $draft.name)
                        .font(.body).foregroundStyle(palette.text).tint(palette.acc)
                        .padding(.horizontal, 12).frame(minHeight: 46)
                        .background(palette.bg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                        .onChange(of: draft.name) { _, new in if new.count > 40 { draft.name = String(new.prefix(40)) } }
                        .accessibilityIdentifier("pet-name")
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Weight").font(.caption.weight(.semibold)).foregroundStyle(palette.faint)
                    HStack(spacing: 6) {
                        TextField(isLb ? "10" : "4.5", text: $draft.weight)
                            .keyboardType(.decimalPad)
                            .font(.body).foregroundStyle(palette.text).tint(palette.acc)
                            .padding(.horizontal, 10).frame(width: 82, height: 46)
                            .background(palette.bg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                            .accessibilityIdentifier("pet-weight")
                        Text(isLb ? "lb" : "kg").font(.footnote).foregroundStyle(palette.mute)
                    }
                }
            }

            Choice(options: [("dog", "Dog"), ("cat", "Cat"), ("other", "Other")], selection: $draft.kind)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Kind")

            HStack(spacing: 6) {
                ForEach(["small", "medium", "large"], id: \.self) { sz in
                    let on = derivedSize == sz
                    Button {
                        draft.size = sz
                        draft.sizeSet = true
                    } label: {
                        Text(sz.capitalized)
                            .font(.subheadline.weight(on ? .semibold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(on ? palette.bg : palette.text)
                            .background(on ? palette.acc : palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("pet-size-\(sz)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Size")

            VStack(alignment: .leading, spacing: 6) {
                Text("On the bed?").font(.footnote).foregroundStyle(palette.mute)
                Choice(options: [("yes", "Most nights"), ("sometimes", "Sometimes"), ("no", "Never")], selection: $draft.sleepsOnBed)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Gets on the bed")
            }

            HStack {
                Text("Which side").font(.subheadline).foregroundStyle(palette.mute)
                Spacer()
                Picker("Which side", selection: $draft.side) {
                    Text(sideText("either")).tag("either")
                    Text(sideText("left")).tag("left")
                    Text(sideText("right")).tag("right")
                    Text(sideText("both")).tag("both")
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                .accessibilityIdentifier("pet-side")
            }

            if let problemText {
                Text(problemText)
                    .font(.footnote)
                    .foregroundStyle(palette.bad)
                    .accessibilityIdentifier("pet-error")
            }

            HStack(spacing: 10) {
                Button("Cancel") {
                    formOpen = false
                    tried = false
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(busy)
                .accessibilityIdentifier("pet-cancel")

                Button(busy ? "Saving…" : "Save") {
                    Task { await saveForm(pets) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy)
                .accessibilityIdentifier("pet-save")
            }
        }
        .padding(14)
        .background(palette.surf, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.acc, lineWidth: 1.5))
    }

    private func petSummaryCard(_ pet: PetItem, index: Int, pets: [PetItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(pet.name).font(.body.weight(.medium)).foregroundStyle(palette.text)
                Text("\(kindText(pet.kind)) · \(weightText(pet.weightKg)) · \(sideText(pet.side)) · \(oftenText(pet.sleepsOnBed))")
                    .font(.footnote).foregroundStyle(palette.mute)
            }
            if confirmRemove == index {
                HStack(spacing: 10) {
                    Text("Remove \(pet.name)?").font(.subheadline).foregroundStyle(palette.mute)
                    Spacer()
                    Button("Keep") { confirmRemove = nil }
                        .buttonStyle(SoftButtonStyle())
                        .frame(width: 82)
                        .disabled(busy)
                        .accessibilityIdentifier("pet-keep-\(index)")
                    Button("Remove") { Task { await removePet(index, from: pets) } }
                        .buttonStyle(SoftButtonStyle(tint: palette.bad))
                        .frame(width: 96)
                        .disabled(busy)
                        .accessibilityIdentifier("pet-confirm-remove-\(index)")
                }
            } else {
                HStack(spacing: 10) {
                    Button("Remove") { confirmRemove = index }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(busy)
                        .accessibilityIdentifier("pet-remove-\(index)")
                    Button("Edit") { openForm(index: index, pets: pets) }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(busy)
                        .accessibilityLabel("Edit \(pet.name)")
                        .accessibilityIdentifier("pet-edit-\(index)")
                }
            }
        }
        .card(palette)
        .accessibilityIdentifier("pet-card-\(index)")
    }

    private func load() async {
        failed = false
        do {
            let r = try await model.api.get("/api/pets", as: PetsAnswer.self)
            let list = r.pets ?? []
            pets = list
            ignore = r.ignore ?? true
            onChanged?(list)
        } catch {
            failed = true
        }
    }

    private func openForm(index: Int?, pets: [PetItem]) {
        editingIndex = index
        if let index, pets.indices.contains(index) {
            let p = pets[index]
            let converted = (Fmt.kgTo(p.weightKg, weightUnit) * 10).rounded() / 10
            let weightStr = converted == converted.rounded() ? String(Int(converted)) : String(converted)
            draft = Draft(
                id: p.id, name: p.name, kind: p.kind, weight: weightStr,
                size: p.size, sizeSet: p.size != nil && p.size != sizeOf(p.weightKg),
                sleepsOnBed: p.sleepsOnBed, side: p.side
            )
        } else {
            draft = Draft()
        }
        tried = false
        confirmRemove = nil
        formOpen = true
    }

    private func saveForm(_ current: [PetItem]) async {
        tried = true
        guard problem(draft) == nil, let kg = kgOf(draft) else { return }
        let pet = PetItem(
            id: draft.id,
            name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: draft.kind,
            weightKg: (kg * 100).rounded() / 100,
            size: draft.sizeSet ? draft.size : nil,
            sleepsOnBed: draft.sleepsOnBed,
            side: draft.side
        )
        var next = current
        if let idx = editingIndex, next.indices.contains(idx) {
            next[idx] = pet
        } else {
            next.append(pet)
        }
        if await send(next) {
            formOpen = false
            tried = false
        }
    }

    private func removePet(_ index: Int, from current: [PetItem]) async {
        var next = current
        guard next.indices.contains(index) else { return }
        next.remove(at: index)
        if await send(next) {
            confirmRemove = nil
            if editingIndex == index { formOpen = false }
        }
    }

    private func send(_ next: [PetItem]) async -> Bool {
        busy = true
        status = "Saving…"
        defer { busy = false }
        do {
            let body: JSONValue = ["ignore": .bool(ignore), "pets": .array(next.map(\.json))]
            let r = try await model.api.put("/api/pets", body, as: PetsAnswer.self)
            let updated = r.pets ?? []
            pets = updated
            onChanged?(updated)
            status = "Saved"
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if status == "Saved" { status = nil }
            }
            return true
        } catch {
            status = "Couldn't save: \(error.localizedDescription)"
            return false
        }
    }

    private func sizeOf(_ kg: Double) -> String { kg < 10 ? "small" : kg < 25 ? "medium" : "large" }

    private func kgOf(_ d: Draft) -> Double? {
        let cleaned = d.weight.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let v = Double(cleaned), v.isFinite else { return nil }
        return Fmt.toKg(v, weightUnit)
    }

    private func problem(_ d: Draft) -> String? {
        if d.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give them a name" }
        guard let kg = kgOf(d) else { return "Add their weight (a guess is fine)" }
        if kg < 0.5 || kg > 90 { return isLb ? "Weight between 1 and 200 lb" : "Weight between 0.5 and 90 kg" }
        return nil
    }

    private func weightText(_ kg: Double) -> String {
        if isLb { return "\(Int(Fmt.kgTo(kg, .lb).rounded())) lb" }
        let v = (kg * 10).rounded() / 10
        return v == v.rounded() ? "\(Int(v)) kg" : "\(Fmt.fixed(v, 1)) kg"
    }

    private func kindText(_ k: String) -> String {
        k == "dog" ? "Dog" : k == "cat" ? "Cat" : "Other"
    }

    private func oftenText(_ s: String) -> String {
        s == "yes" ? "Most nights" : s == "no" ? "Never on the bed" : "Sometimes"
    }

    private func sideText(_ k: String) -> String {
        switch k {
        case "either": return "Either side"
        case "both": return "Both sides"
        case "left": return orientation.sideTitle(.left)
        case "right": return orientation.sideTitle(.right)
        default: return k
        }
    }
}

/// Non-owner read-only view of household pets in Welcome.
struct PetsReadOnlyView: View {
    @Environment(\.palette) private var palette
    let pets: [PetItem]
    let weightUnit: Fmt.WeightUnit

    private var orientation: BedOrientationStore { BedOrientationStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Already on the bed:").font(.subheadline).foregroundStyle(palette.mute)
            ForEach(pets, id: \.stableId) { pet in
                let kind = pet.kind == "dog" ? "Dog" : pet.kind == "cat" ? "Cat" : "Pet"
                let side = pet.side == "either" ? "either side" : pet.side == "both" ? "both sides" : orientation.sideLower(pet.side)
                Text("\(Text(pet.name).fontWeight(.medium))\(Text(" · \(kind) · \(Fmt.weight(pet.weightKg, weightUnit)) · \(side)").foregroundStyle(palette.mute))")
                    .font(.subheadline)
                    .card(palette)
            }
            Text("Ask the person who set this up to change them.")
                .font(.footnote)
                .foregroundStyle(palette.faint)
        }
    }
}
