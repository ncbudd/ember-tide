import SwiftUI
import EmberKit

// "Do you wear a watch or ring to bed?": the brands (web/src/wearables.ts), the picker with its short how-to
// (WearablePicker.tsx, as it is in the iPhone app), which to trust (TrustPicker), and connecting an account at the
// maker directly (Oura.tsx and KeyConnect.tsx).

struct WelcomeWearable: View {
    @Environment(\.palette) private var palette
    let person: String
    @Binding var wearable: String
    @Binding var trust: String

    var body: some View {
        WelcomeTitle(text: "Do you wear a watch or ring to bed?",
                     more: "It's not needed: the bed can tell when you're asleep by itself. A watch or ring adds a little more.")
        WearablePickerView(person: person, value: $wearable)
        if !["", "none", "other"].contains(wearable) {
            VStack(alignment: .leading, spacing: 8) {
                Text("If it and the bed disagree, trust").font(.subheadline.weight(.medium))
                TrustPickerView(value: $trust)
            }
        }
    }
}

// MARK: The brands

struct WearableBrand: Identifiable, Hashable {
    enum Level { case yes, some, no }

    let id: String
    let name: String
    let symbol: String
    /// What its app writes to Apple Health: sleep stages, heart rate, heart rate variability, skin temperature,
    /// breathing rate. Nil when it doesn't share with an iPhone.
    var health: [Level]?
    /// Where to switch that on in the brand's own app.
    var how = ""
    /// Our direct connection to the maker's cloud, when there is one.
    var cloud: String?

    private static let given = ["sleep stages", "heart rate", "heart rate variability", "skin temperature", "breathing rate"]

    /// "sleep stages, heart rate and breathing rate": what it gives at this level.
    func gives(_ level: Level) -> String {
        let list = zip(Self.given, health ?? []).filter { $0.1 == level }.map { $0.0 }
        return list.count < 2 ? list.joined() : list.dropLast().joined(separator: ", ") + " and " + list[list.count - 1]
    }

    static func find(_ id: String) -> WearableBrand? { all.first { $0.id == id } }

    static let all: [WearableBrand] = [
        WearableBrand(id: "oura", name: "Oura ring", symbol: "circle", health: [.yes, .yes, .yes, .some, .yes],
                      how: "In the Oura app: Settings → Apple Health → turn it on and allow everything.", cloud: "oura"),
        WearableBrand(id: "apple", name: "Apple Watch", symbol: "applewatch", health: [.yes, .yes, .yes, .yes, .yes],
                      how: "Nothing to do in another app: the watch saves to Apple Health. Turn on Sleep tracking in the Watch app (wrist temperature needs Series 8 or later)."),
        WearableBrand(id: "pixel", name: "Pixel Watch / Fitbit", symbol: "circle.lefthalf.filled"),
        WearableBrand(id: "samsung", name: "Galaxy Watch", symbol: "circle.righthalf.filled"),
        WearableBrand(id: "garmin", name: "Garmin", symbol: "triangle", health: [.some, .yes, .no, .no, .some],
                      how: "In Garmin Connect: More → Settings → Connected Apps → Apple Health → turn it on.", cloud: "garmin"),
        WearableBrand(id: "whoop", name: "Whoop", symbol: "rectangle", health: [.some, .yes, .no, .no, .some],
                      how: "In the Whoop app: Profile → Settings → Integrations → Apple Health.", cloud: "whoop"),
        WearableBrand(id: "withings", name: "Withings", symbol: "diamond", health: [.some, .yes, .no, .some, .some],
                      how: "In Withings Health Mate: Profile → Apple Health → turn it on.", cloud: "withings"),
        WearableBrand(id: "polar", name: "Polar", symbol: "circle.circle", health: [.some, .yes, .no, .no, .no],
                      how: "In Polar Flow: Settings → General settings → Apple Health → turn it on.", cloud: "polar"),
        WearableBrand(id: "other", name: "Other / none", symbol: "minus"),
    ]
}

// MARK: The picker

/// The brands as tiles. Once one is picked the others fold away, leaving it with its how-to under it; tapping it
/// brings them all back.
struct WearablePickerView: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let person: String
    @Binding var value: String
    @State private var open: Bool

    init(person: String, value: Binding<String>) {
        self.person = person
        _value = value
        _open = State(initialValue: WearableBrand.find(value.wrappedValue) == nil)
    }

    var body: some View {
        if let brand = WearableBrand.find(value), !open {
            Button { open = true } label: {
                tile(brand, on: true) { Text("Change").font(.subheadline).underline() }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(brand.name), chosen. Change")
            .accessibilityIdentifier("wearable-change")
            how(brand)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: textSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                ForEach(WearableBrand.all) { brand in
                    Button {
                        value = brand.id
                        open = false
                    } label: { tile(brand, on: value == brand.id) { EmptyView() } }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(value == brand.id ? .isSelected : [])
                        .accessibilityIdentifier("wearable-\(brand.id)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Your watch or ring")
        }
    }

    private func tile<End: View>(_ brand: WearableBrand, on: Bool, @ViewBuilder end: () -> End) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return HStack(spacing: 10) {
            Image(systemName: brand.symbol)
                .font(.footnote).foregroundStyle(palette.acc)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .frame(width: 28, height: 28)
                .overlay(Circle().strokeBorder(palette.line2, lineWidth: 1))
                .accessibilityHidden(true)
            Text(brand.name).font(.subheadline).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            end()
        }
        .foregroundStyle(palette.text)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxHeight: .infinity)
        .frame(minHeight: 56)
        .background(palette.acc.opacity(on ? 0.09 : 0), in: shape)
        .background(palette.surf, in: shape)
        .overlay(shape.strokeBorder(on ? palette.acc : palette.line2, lineWidth: on ? 2 : 1))
        .contentShape(shape)
    }

    private func how(_ brand: WearableBrand) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if brand.id == "other" {
                Text("No problem. The bed's own sensors know when you're in bed, your heart rate and how restless you are. A watch or ring just adds skin temperature and sleep stages.")
                    .accessibilityIdentifier("wearable-how")
            } else if brand.health == nil {
                Text("\(brand.name) doesn't share with iPhone. The bed's own sensors still work well.")
                    .accessibilityIdentifier("wearable-how")
            } else {
                Text(brand.how).accessibilityIdentifier("wearable-how")
                // TODO(health): number the line above 1, then "2 Then let Ember & Tide read Apple Health:" and the
                // "Connect Apple Health" button
                gives(brand)
                if let cloud = brand.cloud { CloudFold(provider: cloud, brand: brand, person: person).id(cloud) }
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .card(palette)
    }

    private func gives(_ brand: WearableBrand) -> some View {
        let sure = brand.gives(.yes), maybe = brand.gives(.some)
        let first = Text("Usually gives \(Text(sure).fontWeight(.medium).foregroundStyle(palette.text)).")
        return (maybe.isEmpty ? first : Text("\(first) Sometimes \(maybe), depending on the model."))
            .font(.footnote).foregroundStyle(palette.mute)
            .accessibilityIdentifier("wearable-gives")
    }
}

/// "Or connect Garmin directly", closed until asked for.
private struct CloudFold: View {
    @Environment(\.palette) private var palette
    let provider: String
    let brand: WearableBrand
    let person: String
    @State private var open = false

    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.18)) { open.toggle() } } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).rotationEffect(.degrees(open ? 90 : 0))
                Text("Or connect \(brand.name) directly").multilineTextAlignment(.leading)
            }
            .foregroundStyle(palette.mute)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? "open" : "closed")
        .accessibilityIdentifier("wearable-direct")
        if open {
            CloudLink(provider: provider, name: brand.name.replacingOccurrences(of: " ring", with: ""), person: person)
        }
    }
}

// MARK: Which to trust

struct TrustPickerView: View {
    @Binding var value: String

    private static let ways: [(value: String, label: String, why: String)] = [
        ("wearable", "Watch or ring", "Recommended. Most watches and rings measure sleep better than a strip in the bed."),
        ("balanced", "Balanced", "Both count the same."),
        ("bed", "The bed", "If your watch is often loose or off at night."),
    ]

    var body: some View {
        Choice(options: Self.ways.map { (value: $0.value, label: $0.label) }, selection: $value)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Which to trust more")
        Note(Self.ways.first { $0.value == value }?.why ?? "").accessibilityIdentifier("trust-why")
    }
}

// MARK: An account at the maker

/// Connect this person's account at a maker through its cloud: by signing in on the maker's page, or (Garmin) with a
/// key the person makes there. The server keeps the sign-in or key; nothing of it stays on this phone.
private struct CloudLink: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    let provider: String
    let name: String
    let person: String

    @State private var status: CloudAccountStatus?
    @State private var busy: String?
    @State private var problem: String?
    // connecting with a key
    @State private var key = ""
    @State private var life = ""                    // days; "none": not sure; "": not chosen yet
    @State private var replacing = false

    private var mine: Bool { model.auth?.enabled != true || model.auth?.me?.person == person }
    private var works: Bool { status?.connected == true && status?.needsReconnect != true }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !mine {
                Note("\(name) is connected by that person, signed in on their own phone.")
            } else if let status {
                if status.connect == "key" {
                    byKey(status)
                } else if status.available != true {
                    Note("\(name)'s direct connection isn't switched on for this home yet. The person who set up Ember & Tide turns it on once in Studio → Integrations.")
                        .accessibilityIdentifier("cloud-unavailable")
                } else {
                    bySigningIn(status)
                }
            }
            if let problem { warning(problem).accessibilityIdentifier("cloud-problem") }
        }
        // also when coming back from the maker's page in the browser
        .task(id: scenePhase) { if scenePhase == .active { await load() } }
    }

    private func warning(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(palette.warn) }

    @ViewBuilder private func bySigningIn(_ status: CloudAccountStatus) -> some View {
        if works {
            connected(status)
        } else {
            if status.needsReconnect == true { warning("\(name)'s sign-in ran out. Connect again to keep your nights coming in.") }
            Button(busy == "connect" ? "Opening \(name)…" : status.needsReconnect == true ? "Connect \(name) again" : "Connect \(name)") {
                Task { await run("connect") }
            }
            .buttonStyle(PrimaryButtonStyle()).disabled(busy != nil)
            .accessibilityIdentifier("cloud-connect")
            Note("Opens \(name)'s page to sign in and allow sleep and heart-rate data. Then come back here.")
        }
    }

    @ViewBuilder private func connected(_ status: CloudAccountStatus) -> some View {
        BesideOrBelow {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(name) connected").font(.body.weight(.medium))
                Note("\(status.lastSync.map { "Last looked \(Self.ago($0))" } ?? "First look in a moment"). It checks after you wake, then every hour.")
            }
        } control: {
            Button(busy == "sync" ? "Looking…" : "Look now") { Task { await run("sync") } }
                .buttonStyle(PillButtonStyle()).disabled(busy != nil)
        }
        if let soon = runsOutSoon(status) { warning(soon) }
        if let error = status.lastError, !error.isEmpty { warning(error) }
    }

    @ViewBuilder private func byKey(_ status: CloudAccountStatus) -> some View {
        if works {
            connected(status)
            if !replacing {
                HStack(spacing: 14) {
                    Button("Replace key") { replacing = true; problem = nil }.buttonStyle(PillButtonStyle()).disabled(busy != nil)
                    disconnect
                }
                Note("You can also delete the key at \(name) Connect.")
            }
        }
        if status.needsReconnect == true {
            let why = status.lastError ?? ""
            warning(why.isEmpty ? "Your \(name) key has run out or was deleted. Make a new one at \(name) Connect and paste it here." : why)
        }
        if !works || replacing {
            VStack(alignment: .leading, spacing: 6) {
                Text("1. Open \(name) Connect on the web and go to your Personal API key page.")
                if let page = URL(string: "https://connect.garmin.com/app/settings/personalApiToken") {
                    Link("Open \(name)'s key page", destination: page).buttonStyle(LinkButtonStyle()).accessibilityIdentifier("cloud-key-page")
                }
                Text("2. Choose Create Key and accept \(name)'s terms there.")
                Text("3. Choose how long it lasts and copy the key. \(name) shows it only once.")
                Text("4. Paste it here.")
            }
            .font(.footnote).foregroundStyle(palette.mute)
            LabeledField(label: "Your \(name) key", text: $key, secure: true, id: "cloud-key")
                .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy != nil)
            BesideOrBelow {
                Text("How long it lasts").font(.subheadline)
            } control: {
                Picker("How long it lasts", selection: $life) {
                    Text("Choose").tag("")
                    Text("I'm not sure (no reminder)").tag("none")
                    Text("30 days").tag("30")
                    Text("90 days").tag("90")
                    Text("180 days").tag("180")
                    Text("1 year").tag("365")
                }
                .pickerStyle(.menu).labelsHidden().disabled(busy != nil)
                .accessibilityIdentifier("cloud-key-life")
            }
            Note("The same choice you made at \(name). This card reminds you a week before it runs out.")
            Note("Use only your own key. It stays on this home's server and is used only to read your sleep, heart rate and HRV from \(name).")
            Button(busy == "connect" ? "Connecting…" : "Connect \(name)") { Task { await connectWithKey() } }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy != nil || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("cloud-connect")
            if replacing {
                Button("Cancel") {
                    replacing = false
                    key = ""
                    life = ""
                    problem = nil
                }
                .buttonStyle(SoftButtonStyle()).disabled(busy != nil)
            }
            if status.connected == true && !works { disconnect }
        }
    }

    private var disconnect: some View {
        Button(busy == "disconnect" ? "Disconnecting…" : "Disconnect \(name)") { Task { await run("disconnect") } }
            .buttonStyle(LinkButtonStyle()).disabled(busy != nil)
    }

    private func load() async {
        guard mine else { return }
        let who = person.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? person
        status = try? await model.api.get("/api/cloud/me/\(provider)?person=\(who)", as: CloudAccountStatus.self)
    }

    @discardableResult
    private func run(_ what: String, _ more: [String: JSONValue] = [:]) async -> Bool {
        busy = what
        problem = nil
        var worked = true
        do {
            let body = JSONValue.object(more.merging(["person": .string(person)]) { mine, _ in mine })
            let answer = try await model.api.json("POST", "/api/cloud/me/\(provider)/\(what)", body: body, limit: 60)
            if what == "connect", let page = answer["url"].string {
                guard let url = URL(string: page), url.scheme == "https" else { throw Say("Unexpected sign-in address.") }
                openURL(url)
            }
        } catch {
            problem = error.localizedDescription
            worked = false
        }
        busy = nil
        await load()
        return worked
    }

    private func connectWithKey() async {
        let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        key = ""                                    // emptied whether or not it works
        var ends: JSONValue = .null
        if let days = Int(life) {
            let day = days == 365 ? Calendar.current.date(byAdding: .year, value: 1, to: Date()) : Calendar.current.date(byAdding: .day, value: days, to: Date())
            if let day { ends = .string(Self.iso(day)) }
        }
        if await run("connect", ["key": .string(typed), "expires": ends]) {
            life = ""
            replacing = false
        }
    }

    private func runsOutSoon(_ status: CloudAccountStatus) -> String? {
        guard status.keyExpiresSoon == true, let end = status.keyExpires else { return nil }
        let day = Self.dayMonth(end)
        return end >= Self.iso(Date())
            ? "Your \(name) key runs out on \(day). Make a new one at \(name) Connect and paste it here."
            : "Your \(name) key was due to run out on \(day). If nights stop arriving, make a new one at \(name) Connect and paste it here."
    }

    private static func ago(_ at: Double) -> String {
        let s = Date().timeIntervalSince1970 - at
        if s < 120 { return "just now" }
        if s < 3600 { return "\(Int((s / 60).rounded())) min ago" }
        if s < 86400 { return "\(Int((s / 3600).rounded())) h ago" }
        return "\(Int((s / 86400).rounded())) days ago"
    }

    /// "2026-11-30", in the phone's own time zone.
    private static func iso(_ date: Date) -> String {
        let d = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }
    /// "2026-11-30" → "30 November", the way this phone writes a day.
    private static func dayMonth(_ day: String) -> String {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3,
              let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) else { return day }
        return date.formatted(.dateTime.day().month(.wide))
    }
}
