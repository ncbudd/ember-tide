import SwiftUI
import EmberKit

/// "Any pets on the bed?": the owner adds them here; anyone else sees who is on the list.
struct WelcomePets: View {
    @Environment(\.palette) private var palette
    let owner: Bool
    let weightUnit: Fmt.WeightUnit
    @Binding var pets: [PetItem]?

    var body: some View {
        let there = pets?.isEmpty == false
        WelcomeTitle(text: there ? "Pets on the bed" : "Any pets on the bed?",
                     more: "A cat or dog on the bed can look like a person to the bed. Pets you add here are ignored.")
        if owner {
            PetsEditorView(weightUnit: weightUnit) { pets = $0 }
        } else {
            Text("Already on the bed:").font(.subheadline).foregroundStyle(palette.mute)
            ForEach(Array((pets ?? []).enumerated()), id: \.offset) { _, pet in
                Text("\(Text(pet.name).fontWeight(.medium))\(Text(" · \(about(pet))").foregroundStyle(palette.mute))")
                    .font(.subheadline)
                    .card(palette)
                    .accessibilityIdentifier("pet-listed")
            }
            Text("Ask the person who set this up to change them.").font(.footnote).foregroundStyle(palette.faint)
        }
    }

    private func about(_ pet: PetItem) -> String {
        let kind = pet.kind == "dog" ? "Dog" : pet.kind == "cat" ? "Cat" : "Pet"
        let side = pet.side == "either" ? "either side" : pet.side == "both" ? "both sides" : BedOrientationStore.shared.sideLower(pet.side)
        return "\(kind) · \(Fmt.weight(pet.weightKg, weightUnit)) · \(side)"
    }
}

/// Pets that get on the bed (web/src/components/PetsEditor.tsx), so a cat or dog isn't mistaken for a person. A form
/// with Save (nothing is sent while typing), and the saved pets as cards with Edit and Remove. Saving sends the whole
/// list, so nothing can be added until the saved one is here.
struct PetsEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let weightUnit: Fmt.WeightUnit
    /// The switch for leaving out readings that look like a pet (Settings; not the welcome).
    var showIgnore = false
    /// Under each pet, what the bed has learned about it, with a way to have it forgotten (Settings; not the welcome).
    var learned = false
    let changed: ([PetItem]) -> Void

    @State private var pets: Loaded<[PetItem]> = .waiting
    @State private var reports: [String: PetLearned] = [:]
    @State private var ignore = true
    @State private var form: Form?
    @State private var tried = false                 // show what is missing only after a try to save
    @State private var removing: Int?
    @State private var busy = false
    @State private var status: String?

    private struct Form {
        var index: Int?                              // nil: a new pet
        var id: String?
        var name = ""
        var kind = "dog"
        var weight = ""
        var size: String?                            // chosen by hand; otherwise it follows from the weight
        var onBed = "sometimes"
        var side = "either"
    }

    private var pounds: Bool { weightUnit == .lb }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch pets {
            case .waiting:
                Text("Loading…").font(.subheadline).foregroundStyle(palette.mute)
            case .failed:
                Text("Couldn't load your pets.").font(.subheadline).foregroundStyle(palette.mute)
                Button("Try again") { Task { await load() } }.buttonStyle(SoftButtonStyle())
            case .there(let list):
                if form != nil { editor(list) }
                ForEach(Array(list.enumerated()), id: \.offset) { k, pet in
                    if form == nil || form?.index != k { card(pet, k, list) }
                }
                if form == nil {
                    Button(list.isEmpty ? "+ Add a pet" : "+ Add another pet") { open(nil, list) }
                        .buttonStyle(SoftButtonStyle())
                        .accessibilityIdentifier("pet-add")
                }
                if let status { Note(status).accessibilityIdentifier("pet-status") }
                if showIgnore, !list.isEmpty { ignoring(list) }
            }
        }
        .task { await load() }
    }

    // MARK: The form

    private func editor(_ list: [PetItem]) -> some View {
        let now = form ?? Form()
        let editing = now.index.flatMap { list.indices.contains($0) ? list[$0].name : nil }
        let missing = tried ? problem(now) : nil
        return VStack(alignment: .leading, spacing: 14) {
            Text(editing.map { "Edit \($0)" } ?? (list.isEmpty ? "A pet" : "Another pet"))
                .font(.body.weight(.medium)).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("pet-form-title")
            LabeledField(label: "Name", text: field(\.name), hint: "e.g. Biscuit", id: "pet-name")
                .textInputAutocapitalization(.words).autocorrectionDisabled().submitLabel(.done)
                .onChange(of: now.name) { _, name in if name.count > 40 { form?.name = String(name.prefix(40)) } }
            LabeledField(label: "Weight, in \(pounds ? "lb" : "kg")", text: field(\.weight), hint: "e.g. \(pounds ? "10" : "4.5")", id: "pet-weight")
                .keyboardType(.decimalPad)
            Choice(options: [("dog", "Dog"), ("cat", "Cat"), ("other", "Other")], selection: field(\.kind)).asGroup("pet-kind")
            Choice(options: [("small", "Small"), ("medium", "Medium"), ("large", "Large")],
                   selection: Binding(get: { now.size ?? kilos(now).map(size) ?? "" }, set: { form?.size = $0 })).asGroup("pet-size")
            VStack(alignment: .leading, spacing: 6) {
                Text("On the bed?").font(.footnote).foregroundStyle(palette.mute)
                Choice(options: [("yes", "Most nights"), ("sometimes", "Sometimes"), ("no", "Never")], selection: field(\.onBed)).asGroup("pet-on-bed")
            }
            BesideOrBelow {
                Text("Which side").font(.subheadline)
            } control: {
                Picker("Which side", selection: field(\.side)) {
                    ForEach(["either", "left", "right", "both"], id: \.self) { Text(sideText($0)).tag($0) }
                }
                .pickerStyle(.menu).labelsHidden()
                .accessibilityIdentifier("pet-side")
            }
            if let missing { Text(missing).font(.footnote).foregroundStyle(palette.bad).accessibilityIdentifier("pet-error") }
            HStack(spacing: 10) {
                Button("Cancel") { form = nil; tried = false }.buttonStyle(SoftButtonStyle()).accessibilityIdentifier("pet-cancel")
                Button(busy ? "Saving…" : "Save") { Task { await save(list) } }.buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("pet-save")
            }
            .disabled(busy)
        }
        .padding(16)
        .background(palette.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.acc, lineWidth: 1.5))
    }

    private func field(_ part: WritableKeyPath<Form, String>) -> Binding<String> {
        Binding(get: { form?[keyPath: part] ?? "" }, set: { form?[keyPath: part] = $0 })
    }

    private func open(_ index: Int?, _ list: [PetItem]) {
        var next = Form()
        if let index, list.indices.contains(index) {
            let pet = list[index]
            let shown = (Fmt.kgTo(pet.weightKg, weightUnit) * 10).rounded() / 10
            next = Form(index: index, id: pet.id, name: pet.name, kind: pet.kind,
                        weight: shown.formatted(.number.grouping(.never).precision(.fractionLength(0...1))),
                        size: pet.size == size(pet.weightKg) ? nil : pet.size, onBed: pet.sleepsOnBed, side: pet.side)
        }
        form = next
        tried = false
        removing = nil
    }

    private func kilos(_ f: Form) -> Double? {
        let typed = f.weight.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        return Double(typed).flatMap { $0.isFinite ? Fmt.toKg($0, weightUnit) : nil }
    }
    private func size(_ kg: Double) -> String { kg < 10 ? "small" : kg < 25 ? "medium" : "large" }

    private func problem(_ f: Form) -> String? {
        if f.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give them a name" }
        guard let kg = kilos(f) else { return "Add their weight (a guess is fine)" }
        if kg < 0.5 || kg > 90 { return pounds ? "Weight between 1 and 200 lb" : "Weight between 0.5 and 90 kg" }
        return nil
    }

    // MARK: A saved pet

    private func card(_ pet: PetItem, _ k: Int, _ list: [PetItem]) -> some View {
        let kind = pet.kind == "dog" ? "Dog" : pet.kind == "cat" ? "Cat" : "Other"
        let often = pet.sleepsOnBed == "yes" ? "Most nights" : pet.sleepsOnBed == "no" ? "Never on the bed" : "Sometimes"
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(pet.name).font(.body.weight(.medium)).accessibilityIdentifier("pet-name-\(k)")
                Text("\(kind) · \(weightText(pet.weightKg)) · \(sideText(pet.side)) · \(often)")
                    .font(.footnote).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pet-about-\(k)")
            }
            FlowRow(spacing: 10, lineSpacing: 8) {
                if removing == k {
                    Text("Remove \(pet.name)?").font(.subheadline)
                    Button("Keep") { removing = nil }.buttonStyle(PillButtonStyle()).accessibilityIdentifier("pet-keep-\(k)")
                    Button { Task { await remove(k, list) } } label: { Text("Remove").padding(.horizontal, 18) }
                        .buttonStyle(SoftButtonStyle(tint: palette.bad)).fixedSize()
                        .accessibilityIdentifier("pet-remove-yes-\(k)")
                } else {
                    Button("Remove") { removing = k }.buttonStyle(PillButtonStyle())
                        .accessibilityLabel("Remove \(pet.name)").accessibilityIdentifier("pet-remove-\(k)")
                    Button("Edit") { open(k, list) }.buttonStyle(PillButtonStyle())
                        .accessibilityLabel("Edit \(pet.name)").accessibilityIdentifier("pet-edit-\(k)")
                }
            }
            .disabled(busy)
            if learned, let id = pet.id, let report = reports[id] {
                PetLearnedView(pet: report, canForget: true) { now in
                    reports = Dictionary(now.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
                    status = "Forgotten"
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if status == "Forgotten" { status = nil }
                    }
                }
            }
        }
        .card(palette)
    }

    /// "Ignore readings that look like a pet": saved with the list, as everything here is.
    private func ignoring(_ list: [PetItem]) -> some View {
        ToggleRow(title: "Ignore readings that look like a pet",
                  detail: "A light weight on the bed scale, or a cat's fast heart on the bed sensor, isn't counted as someone in bed and isn't used by Autopilot.",
                  isOn: Binding(get: { ignore }, set: { on in
                      ignore = on
                      Task { if !(await send(list)) { ignore = !on } }
                  }))
            .disabled(busy)
            .accessibilityIdentifier("set-pet-ignore")
            .sensoryFeedback(.selection, trigger: ignore)
            .card(palette)
    }

    private func weightText(_ kg: Double) -> String {
        pounds ? Fmt.weight(kg, .lb) : "\(kg.formatted(.number.precision(.fractionLength(0...1)))) kg"
    }

    private func sideText(_ side: String) -> String {
        switch side {
        case "either": return "Either side"
        case "both": return "Both sides"
        default: return BedOrientationStore.shared.sideTitle(side == "right" ? .right : .left)
        }
    }

    // MARK: The server's list

    private func load() async {
        do {
            let answer = try await model.api.get("/api/pets", as: PetsAnswer.self)
            pets = .there(answer.pets ?? [])
            ignore = answer.ignore ?? true
            changed(answer.pets ?? [])
        } catch {
            if pets.value == nil { pets = .failed(error.localizedDescription) }
        }
        await loadReports()
    }

    private func loadReports() async {
        guard learned, let all = try? await PetLearnedView.load(model.api) else { return }
        reports = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    private func save(_ list: [PetItem]) async {
        tried = true
        guard let now = form, problem(now) == nil, let kg = kilos(now) else { return }
        let pet = PetItem(id: now.id, name: now.name.trimmingCharacters(in: .whitespacesAndNewlines), kind: now.kind,
                          weightKg: (kg * 100).rounded() / 100, size: now.size, sleepsOnBed: now.onBed, side: now.side)
        var next = list
        if let k = now.index, next.indices.contains(k) { next[k] = pet } else { next.append(pet) }
        if await send(next) {
            form = nil
            tried = false
        }
    }

    private func remove(_ k: Int, _ list: [PetItem]) async {
        var next = list
        guard next.indices.contains(k) else { return }
        next.remove(at: k)
        if await send(next) {
            removing = nil
            if let open = form?.index {
                if open == k { form = nil } else if open > k { form?.index = open - 1 }
            }
        }
    }

    private func send(_ next: [PetItem]) async -> Bool {
        busy = true
        defer { busy = false }
        status = "Saving…"
        do {
            let answer = try await model.api.put("/api/pets", ["ignore": .bool(ignore), "pets": .array(next.map(\.json))], as: PetsAnswer.self)
            pets = .there(answer.pets ?? [])
            changed(answer.pets ?? [])
            status = "Saved"
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if status == "Saved" { status = nil }
            }
            Task { await loadReports() }
            return true
        } catch {
            status = "Couldn't save: \(error.localizedDescription)"
            return false
        }
    }
}
