import SwiftUI
import EmberKit

/// The bed next to the watch or ring for one night, and "Fix this night".
struct SleepFixCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let person: String
    let date: String
    let compare: NightCompare
    let tz: String?
    let clock: Fmt.Clock
    let pets: [SleepPet]
    let ups: [SleepMoment]
    /// The night was changed: read it again.
    let saved: () async -> Void
    @State private var fixing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(SleepWords.compareTitle(compare)).accessibilityIdentifier("fix-title")
            ForEach(Array((compare.lines ?? []).enumerated()), id: \.offset) { _, l in
                Text(l).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if let agree = compare.stageAgreement { Text("Asleep vs awake agree \(SleepWords.number(agree))% of the time").font(.subheadline) }
            if compare.hasWearable != true { Note("No watch or ring data for this night.") }
            if let differ = compare.disagree, !differ.isEmpty { Note("Where they differ: \(differ.joined(separator: " · "))") }
            if let using = compare.using, !using.isEmpty { Note(using.joined(separator: " · ")) }
            if compare.corrected == true {
                Label("You corrected this night", systemImage: "pencil").font(.footnote).accessibilityIdentifier("fix-corrected")
            }
            Button(compare.corrected == true ? "Change my fixes" : "Fix this night") { fixing = true }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("fix-open")
                .padding(.top, 6)
        }
        .card(palette)
        .sheet(isPresented: $fixing) {
            SleepFixSheet(person: person, date: date, compare: compare, tz: tz, clock: clock, pets: pets, ups: ups, saved: saved)
                .environment(model)
                .environment(\.palette, palette)
        }
    }
}

/// What the person says about their night, over what was recorded: when it began and ended, times they were not up,
/// and stretches that were the pet, themselves, or getting up. Saved as a whole.
private struct SleepFixSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let person: String
    let date: String
    let compare: NightCompare
    let tz: String?
    let clock: Fmt.Clock
    let pets: [SleepPet]
    let ups: [SleepMoment]
    let saved: () async -> Void

    @State private var edit: NightFixEdit
    @State private var kind = NightFixEdit.Kind.up
    @State private var pet: String
    @State private var from = ""
    @State private var to = ""
    @State private var error: String?
    @State private var busy = false

    init(person: String, date: String, compare: NightCompare, tz: String?, clock: Fmt.Clock, pets: [SleepPet], ups: [SleepMoment], saved: @escaping () async -> Void) {
        self.person = person
        self.date = date
        self.compare = compare
        self.tz = tz
        self.clock = clock
        self.pets = pets
        self.ups = ups
        self.saved = saved
        _edit = State(initialValue: NightFixEdit(compare, tz: tz))
        _pet = State(initialValue: pets.first?.id ?? "")
    }

    private func time(_ ts: Double?) -> String { Fmt.clock(ts, tz: tz, style: clock) }
    private func span(_ a: Double, _ b: Double) -> String { "\(time(a))–\(time(b))" }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Note("Nothing is erased: your fixes sit alongside what the bed and watch recorded, and your summaries and Autopilot use your fixes.")
                        times
                        if !ups.isEmpty || !edit.goneUps(ups).isEmpty { timesUp }
                        stretch
                        if let error { ErrorLine(text: error).id("error") }
                        if compare.corrected == true {
                            Button("Undo all my fixes for this night") { Task { await undoAll() } }
                                .buttonStyle(LinkButtonStyle())
                                .accessibilityIdentifier("fix-undo-all")
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 14)
                    .frame(maxWidth: 560, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: error) { _, now in if now != nil { withAnimation { scroll.scrollTo("error", anchor: .center) } } }
            }
            .disabled(busy)
            .background(palette.bg)
            .safeAreaInset(edge: .bottom) {
                Button(busy ? "Saving…" : "Save") { Task { await save() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("fix-save")
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                    .background(palette.bg)
            }
            .navigationTitle("Fix this night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(busy).accessibilityIdentifier("fix-cancel")
                }
            }
        }
        .foregroundStyle(palette.text)
        .tint(palette.acc)
        .interactiveDismissDisabled(busy)
    }

    // MARK: When the night began and ended

    private var times: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(NightFixEdit.Time.allCases.enumerated()), id: \.offset) { i, t in
                if i > 0 { RowLine() }
                SleepTimeRow(label: t.label, detail: edit.from(t), value: Binding(get: { edit.times[t] ?? "" }, set: { edit.times[t] = $0 }),
                             first: Self.usual[t] ?? "22:30", clock: clock, id: "fix-\(t.rawValue)",
                             clear: edit.isOwn(t) ? { edit.takeBack(t) } : nil)
            }
        }
        .card(palette)
    }

    /// Where the wheel starts for a time nobody knows.
    private static let usual: [NightFixEdit.Time: String] = [.inBed: "22:30", .asleep: "23:00", .woke: "06:30", .out: "07:00"]

    // MARK: Times up

    private var timesUp: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("Times you were up")
            // saved "I wasn't up" marks: those moments are gone from the night, so they are listed to undo one by one
            ForEach(edit.goneUps(ups), id: \.self) { w in
                Row(title: "\(time(w.start)) · \(max(1, Int(((w.end - w.start) / 60).rounded()))) min", detail: "You said you weren't up") {
                    small("I was up after all") { edit.wasUp(w) }.accessibilityIdentifier("fix-was-up")
                }
            }
            ForEach(Array(ups.enumerated()), id: \.offset) { i, u in
                ToggleRow(title: "\(time(u.ts)) · \(SleepWords.number(u.minutes ?? 0)) min", detail: "I wasn't up",
                          isOn: Binding(get: { edit.isWrong(u.ts ?? 0) }, set: { edit.setWrong(u, $0) }))
                    .accessibilityIdentifier("fix-not-up-\(i)")
            }
        }
        .card(palette)
    }

    // MARK: Adding a stretch

    private var stretch: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Add a stretch of time")
            SleepFlow {
                SleepChip(label: "I was up", on: kind == .up) { kind = .up }.accessibilityIdentifier("stretch-up")
                if !pets.isEmpty { SleepChip(label: "That was the pet", on: kind == .pet) { kind = .pet }.accessibilityIdentifier("stretch-pet") }
                SleepChip(label: "That was me", on: kind == .me) { kind = .me }.accessibilityIdentifier("stretch-me")
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("What happened")
            VStack(alignment: .leading, spacing: 0) {
                if kind == .pet && pets.count > 1 {
                    Row(title: "Which pet") {
                        Picker("Which pet", selection: $pet) { ForEach(pets) { Text($0.name ?? "The pet").tag($0.id) } }
                            .labelsHidden().accessibilityIdentifier("stretch-which-pet")
                    }
                    RowLine()
                }
                SleepTimeRow(label: "From", detail: nil, value: $from, first: "02:00", clock: clock, id: "stretch-from", clear: from.isEmpty ? nil : { from = "" })
                RowLine()
                SleepTimeRow(label: "To", detail: nil, value: $to, first: Self.after(from), clock: clock, id: "stretch-to", clear: to.isEmpty ? nil : { to = "" })
            }
            Button("Add") {
                error = edit.add(kind, from: from, to: to, pet: pet.isEmpty ? nil : pet, date: date)
                if error == nil {
                    from = ""
                    to = ""
                }
            }
            .buttonStyle(SoftButtonStyle())
            .accessibilityIdentifier("stretch-add")
            ForEach(edit.added, id: \.self) { s in
                Row(title: "Up · \(span(s.start, s.end))") { small("Remove") { edit.remove(s) } }
            }
            ForEach(edit.stretches, id: \.self) { s in
                Row(title: "\(who(s)) · \(span(s.start, s.end))") {
                    small("Remove") { edit.remove(s) }
                }
            }
        }
        .card(palette)
        .sensoryFeedback(.selection, trigger: kind)
    }

    private func who(_ s: NightStretch) -> String {
        guard s.who == "pet" else { return "Me" }
        return pets.first { $0.id == s.pet }?.name ?? "The pet"
    }

    /// Fifteen minutes later, for where the second wheel starts.
    private static func after(_ hm: String) -> String {
        let p = hm.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return "02:15" }
        let m = (p[0] * 60 + p[1] + 15) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    private func small(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.subheadline).multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 44)
                .background(palette.raise, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Saving

    private func save() async {
        await send { _ = try await model.api.json("PUT", "/api/people/\(person)/night-fix", body: edit.body(date: date)) }
    }
    private func undoAll() async {
        await send { _ = try await model.api.json("DELETE", "/api/people/\(person)/night-fix?date=\(date)") }
    }
    private func send(_ call: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        do {
            try await call()
            dismiss()
            await saved()
        } catch { self.error = error.localizedDescription }
        busy = false
    }
}

/// A time of day that may not be set: its label, where it is from, and the system's own time picker once there is one.
private struct SleepTimeRow: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    let label: String
    let detail: String?
    @Binding var value: String             // "HH:MM" or ""
    let first: String
    let clock: Fmt.Clock
    let id: String
    let clear: (() -> Void)?

    /// Its own calendar, with a day that has all 24 hours wherever the phone is.
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return c
    }()

    private var picked: Binding<Date> {
        Binding {
            let p = value.split(separator: ":").compactMap { Int($0) }
            return Date(timeIntervalSinceReferenceDate: p.count == 2 ? Double(p[0] * 60 + p[1]) * 60 : 0)
        } set: { now in
            let t = Self.calendar.dateComponents([.hour, .minute], from: now)
            value = String(format: "%02d:%02d", t.hour ?? 0, t.minute ?? 0)
        }
    }

    /// The phone's language, with the person's choice of 12 or 24 hours.
    private var locale: Locale {
        guard clock != .auto else { return .current }
        var parts = Locale.Components(locale: .current)
        parts.hourCycle = clock == .twelve ? .oneToTwelve : .zeroToTwentyThree
        return Locale(components: parts)
    }

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.body)
                if let detail { Text(detail).font(.footnote).foregroundStyle(palette.mute) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                if value.isEmpty {
                    Button { value = first } label: {
                        Text("--:--").font(.body).monospacedDigit().foregroundStyle(palette.text)
                            .padding(.horizontal, 14).frame(minWidth: 88, minHeight: 44)
                            .background(palette.raise, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(label): not set")
                    .accessibilityIdentifier("\(id)-set")
                } else {
                    DatePicker(label, selection: picked, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .environment(\.calendar, Self.calendar)
                        .environment(\.timeZone, Self.calendar.timeZone)
                        .environment(\.locale, locale)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier(id)
                    if let clear {
                        Button(action: clear) {
                            Image(systemName: "xmark.circle.fill").font(.body).foregroundStyle(palette.mute)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear \(label)")
                        .accessibilityIdentifier("\(id)-clear")
                    }
                }
            }
        }
        .padding(.vertical, size.isAccessibilitySize ? 10 : 0)
        .frame(minHeight: 56)
    }
}
