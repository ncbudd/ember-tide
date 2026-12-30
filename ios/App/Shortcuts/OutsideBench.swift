#if DEBUG
import SwiftUI
import AppIntents
import Security
import EmberKit

// Only in a test build, and only when the app is started with --et-outside: a page that runs the very intents Siri,
// the widgets and Control Center run (their `perform()`), shows the sentence each gives back, and says what the
// widget extension is allowed to know. The UI tests press its buttons and then look at the bed on the server.

struct OutsideBenchDoor: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var open = false
    private static let asked = ProcessInfo.processInfo.arguments.contains("--et-outside")

    func body(content: Content) -> some View {
        if Self.asked {
            content
                .overlay(alignment: .top) {
                    Button("Bench") { open = true }
                        .font(.caption).foregroundStyle(palette.faint)
                        .frame(minWidth: 60, minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("open-bench")
                }
                .fullScreenCover(isPresented: $open) {
                    OutsideBench { open = false }
                        .environment(model)
                        .environment(\.palette, palette)
                        .foregroundStyle(palette.text)
                        .tint(palette.acc)
                }
        } else {
            content
        }
    }
}

private struct Bit: Identifiable {
    let id: String
    let name: String
    let run: () async throws -> String
    init(_ id: String, _ name: String, _ run: @escaping () async throws -> String) {
        self.id = id
        self.name = name
        self.run = run
    }
}

struct OutsideBench: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let close: () -> Void
    @State private var side = SideChoice.mine
    @State private var result = ""
    @State private var kind = "idle"
    /// Counted with every press, and shown: a test waits for the answer to its own press, not the one before.
    @State private var presses = 0
    @State private var gallery = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 6) {
                // what the last press gave back: always on the screen, whatever is scrolled
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.isEmpty ? " " : result).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("bench-result")
                    Text("\(kind) \(presses)").font(.caption).foregroundStyle(palette.mute).accessibilityIdentifier("bench-kind")
                }
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                .card(palette)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach([SideChoice.mine, .other, .both], id: \.rawValue) { choice in
                                Button(choice.rawValue) { side = choice }
                                    .buttonStyle(SoftButtonStyle(tint: side == choice ? palette.acc : nil))
                                    .accessibilityIdentifier("bench-side-\(choice.rawValue)")
                                    .accessibilityAddTraits(side == choice ? .isSelected : [])
                            }
                        }
                        grid("Siri and Shortcuts (the app's sign-in)", siri)
                        grid("Widgets, Control Center, Lock Screen card (one side's key)", buttons)
                        grid("What the widgets may know", checks)
                    }
                    .padding(.bottom, 20)
                }
            }
            .padding(.horizontal, 14)
            .background(palette.bg)
            .navigationTitle("Bench")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", action: close).accessibilityIdentifier("bench-close") }
                ToolbarItem(placement: .confirmationAction) { Button("Gallery") { gallery = true }.accessibilityIdentifier("bench-gallery") }
            }
            .navigationDestination(isPresented: $gallery) { WidgetGallery() }
        }
    }

    private func grid(_ title: String, _ bits: [Bit]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(palette.mute)
            // not a lazy grid: a test must find every button, also the ones further down
            ForEach(Array(stride(from: 0, to: bits.count, by: 5)), id: \.self) { start in
                HStack(spacing: 6) {
                    ForEach(bits[start..<min(start + 5, bits.count)]) { bit in
                        Button { press(bit) } label: {
                            Text(bit.name).font(.caption).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(palette.raise, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("bench-\(bit.id)")
                    }
                }
            }
        }
    }

    private func press(_ bit: Bit) {
        result = ""
        kind = "busy"
        presses += 1
        Task {
            do {
                result = try await bit.run()
                kind = "said"
            } catch let no as BedIntentError {
                result = no.line
                kind = "failed"
            } catch {
                result = String(describing: error)
                kind = "failed"
            }
        }
    }

    // MARK: The intents themselves

    private var siri: [Bit] {
        let whose = side
        return [
            Bit("hot", "Hot flash") { let i = HotFlashIntent(); i.side = whose; return try await i.perform().value ?? "" },
            Bit("cold", "Cold flash") { let i = ColdFlashIntent(); i.side = whose; return try await i.perform().value ?? "" },
            Bit("extend", "More time") { let i = MoreFlashTimeIntent(); i.side = whose; return try await i.perform().value ?? "" },
            Bit("stop", "Stop flash") { let i = StopFlashIntent(); i.side = whose; return try await i.perform().value ?? "" },
            Bit("warmer", "Warmer") { let i = WarmerIntent(); i.side = whose; return try await i.perform().value ?? "" },
            Bit("cooler", "Cooler") { let i = CoolerIntent(); i.side = whose; return try await i.perform().value ?? "" },
            Bit("off", "Off tonight") { let i = OffTonightIntent(); i.side = whose; return try await i.perform().value ?? "" },
            Bit("offnow", "Turn off") { let i = TurnOffIntent(); i.side = whose; return try await i.perform().value ?? "" },
            Bit("on", "Back on") { let i = TurnOnIntent(); i.side = whose; return try await i.perform().value ?? "" },
            Bit("pause", "Pause") { let i = PauseIntent(); i.side = whose; return try await i.perform().value ?? "" },
            Bit("status", "How is my bed") { let i = BedStatusIntent(); i.side = whose; return try await i.perform().value ?? "" },
            Bit("open", "Open Tonight") {
                _ = try await OpenTonightIntent().perform()
                close()
                return "opened"
            },
        ]
    }

    private var buttons: [Bit] {
        let pressed: [(id: String, name: String, action: BedAction, from: String)] = [
            ("w-hot", "Hot flash", .hot, "widget"), ("w-cold", "Cold flash", .cold, "widget"),
            ("w-cooler", "Cooler", .cooler, "widget"), ("w-warmer", "Warmer", .warmer, "widget"),
            ("w-off", "Off tonight", .off, "widget"), ("w-offnow", "Turn off", .offNow, "widget"), ("w-on", "On", .on, "widget"),
            ("c-hot", "Control: hot", .hot, "tile"), ("c-cold", "Control: cold", .cold, "tile"),
            ("l-extend", "Card: more", .extend, "notification"), ("l-stop", "Card: stop", .stop, "notification"),
        ]
        var bits: [Bit] = []
        for one in pressed {
            bits.append(Bit(one.id, one.name) { try await BedButtonIntent(one.action, from: one.from).perform().value ?? "" })
        }
        bits.append(Bit("c-on", "Control: on") { let i = SetSidePowerIntent(); i.value = true; return try await i.perform().value ?? "" })
        bits.append(Bit("c-off", "Control: off") { let i = SetSidePowerIntent(); i.value = false; return try await i.perform().value ?? "" })
        return bits
    }

    // MARK: What the widget extension is allowed to know

    private var checks: [Bit] {
        let app = model
        return [
            Bit("keychain", "Keychain") { Self.keychain() },
            Bit("access", "Kept for widgets") { await Self.kept(app) },
            Bit("widget", "Widget reads") {
                // the same call the widget's timeline makes, with the same stores
                let board = await WidgetFeed(access: Outside.access(), cache: Outside.cache).load()
                guard let s = board.status else { return board.trouble?.note ?? "nothing" }
                return [s.name, s.temp, s.state, s.short, s.next].joined(separator: " | ")
            },
            Bit("key-other", "Key: other side") { await Self.keyReach(app, settings: false) },
            Bit("key-settings", "Key: settings") { await Self.keyReach(app, settings: true) },
            Bit("card", "Lock Screen card") { await FlashActivityDesk.shared.summary() },
            Bit("built", "What was built") { Self.built() },
        ]
    }

    /// What the build put into the app: the widget extension, and what Apple's App Intents processor wrote down for
    /// Siri and Shortcuts (it only does so for intents and phrases it accepts).
    private static func built() -> String {
        var parts: [String] = []
        let plugIns = (try? FileManager.default.contentsOfDirectory(at: Bundle.main.builtInPlugInsURL ?? URL(fileURLWithPath: "/nowhere"),
                                                                     includingPropertiesForKeys: nil)) ?? []
        if let widgets = plugIns.first(where: { $0.lastPathComponent == "EmberTideWidgets.appex" }), let bundle = Bundle(url: widgets) {
            let point = (bundle.infoDictionary?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String ?? "no extension point"
            let group = bundle.infoDictionary?["ETSharedKeychainGroup"] as? String
            parts.append("extension \(bundle.bundleIdentifier ?? "?") for \(point), \(group == Outside.group ? "same" : "another") keychain group, \(metadata(in: bundle))")
        } else {
            parts.append("no widget extension")
        }
        parts.append("app \(metadata(in: .main))")
        return parts.joined(separator: " · ")
    }

    /// "14 actions, 10 shortcuts, 27 phrases" from the App Intents metadata in a bundle.
    private static func metadata(in bundle: Bundle) -> String {
        guard let file = bundle.url(forResource: "extract", withExtension: "actionsdata", subdirectory: "Metadata.appintents"),
              let data = try? Data(contentsOf: file), let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "no intents metadata" }
        let actions = (all["actions"] as? [String: Any])?.count ?? -1
        let shortcuts = all["autoShortcuts"] as? [[String: Any]] ?? []
        let phrases = shortcuts.reduce(0) { $0 + (($1["phraseTemplates"] as? [Any])?.count ?? 0) }
        return "\(actions) actions, \(shortcuts.count) shortcuts, \(phrases) phrases"
    }

    /// Writes one item and reads it back, in the group shared with the widget extension and in the app's own, and
    /// says where the app's sign-in is kept. Shows what a build without a signing team really does.
    private static func keychain() -> String {
        func place(_ service: String, _ account: String) -> String? {
            let find: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                       kSecAttrAccount as String: account, kSecReturnAttributes as String: true,
                                       kSecMatchLimit as String: kSecMatchLimitOne]
            var out: CFTypeRef?
            guard SecItemCopyMatching(find as CFDictionary, &out) == errSecSuccess else { return nil }
            return (out as? [String: Any])?[kSecAttrAccessGroup as String] as? String ?? "?"
        }
        func roundTrip(_ group: String?) -> String {
            var item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.embertide.bench",
                                       kSecAttrAccount as String: group == nil ? "own" : "shared"]
            if let group { item[kSecAttrAccessGroup as String] = group }
            SecItemDelete(item as CFDictionary)
            var add = item
            add[kSecValueData as String] = Data("ok".utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(add as CFDictionary, nil)
            let landed = place("app.embertide.bench", group == nil ? "own" : "shared")
            SecItemDelete(item as CFDictionary)
            return added == errSecSuccess && landed != nil ? "works, kept in \(landed ?? "?")" : "refused (\(added))"
        }
        let signIn = place("app.embertide", "token").map { "kept in \($0)" } ?? "none"
        return "shared group \(Outside.group ?? "missing"): \(roundTrip(Outside.group)) · own: \(roundTrip(nil)) · sign-in: \(signIn)"
    }

    /// What is kept for the widgets, without ever showing the key; and that the app's own sign-in is not in it.
    private static func kept(_ model: AppModel) async -> String {
        guard let access = Outside.access() else { return "nothing kept" }
        let raw = KeychainStore(service: "app.embertide.widgets", accessGroup: Outside.group).string(SharedAccessStore.item) ?? ""
        let token = model.session.token
        let apart = token.isEmpty || !raw.contains(token)
        let key = access.key ?? ""
        return ["server \(access.server == model.session.server ? "same" : "other")", "sign-in \(access.signIn ? "yes" : "no")",
                "key \(key.isEmpty ? "no" : key.hasPrefix("et_d_") ? "device" : "other")", "side \(access.side ?? "none")",
                apart ? "app sign-in kept apart" : "APP SIGN-IN IN THE SHARED ITEM"].joined(separator: " · ")
    }

    /// Tries, with the widgets' key, what it must not be able to do: the other side, and a setting. The server's
    /// answer is the result.
    private static func keyReach(_ model: AppModel, settings: Bool) async -> String {
        guard let access = Outside.access(), access.signIn, let mine = access.side, !(access.key ?? "").isEmpty else { return "no key" }
        let api = APIClient(session: access.session())
        do {
            if settings {
                let units = await MainActor.run { model.snapshot?.person(mine)?.settings.units ?? "F" }
                _ = try await api.patch("/api/people/\(mine)/settings", ["units": .string(units)], as: Snapshot.self)
                return "THE KEY CHANGED A SETTING"
            }
            let other = await MainActor.run { model.snapshot?.people.first { $0.id != mine }?.id }
            guard let other else { return "nobody else" }
            _ = try await api.post("/api/people/\(other)/flash", ["kind": "hot", "source": "widget"], as: Snapshot.self)
            await model.act("/api/people/\(other)/flash/stop?source=app")
            return "THE KEY REACHED THE OTHER SIDE"
        } catch let no as APIError {
            return "\(no.status.map(String.init) ?? "unreachable"): \(no.message)"
        } catch {
            return String(describing: error)
        }
    }
}
#endif
