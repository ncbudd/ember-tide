import SwiftUI
import EmberKit

// Settings → Care (web/src/components/Care.tsx): the household's short list of jobs for the bed. Everyone who can
// change things marks a job done or puts it off (`CareCompact`). The owner also changes how often, the date it was
// last done and whether to be reminded, and adds or removes jobs of their own: what the web app keeps on
// Studio → Bed hub (`CareCard`, `AddSheet`). The server holds the list, the dates and the words.

// MARK: What the server sends

/// One job on the care list (`GET /api/care`), read leniently: only its id is needed.
struct CareJob: Identifiable, Equatable {
    let id: String
    var title = ""
    var why = ""
    var steps: [String] = []
    var supplies: String?
    var note: String?
    var intervalDays: Int?
    var source = ""
    var sourceLabel = ""
    var url: String?
    var custom = false
    var trigger = "interval"
    var enabled = true
    var lastDone: String?
    var countingFrom: String?
    var status = "ok"
    var statusText = ""
    var dueNow = false
    var snoozedUntil: String?

    init?(_ j: JSONValue) {
        guard let id = j["id"].string else { return nil }
        self.id = id
        title = j["title"].string ?? ""
        why = j["why"].string ?? ""
        steps = (j["steps"].array ?? []).compactMap(\.string)
        supplies = j["supplies"].string.flatMap { $0.isEmpty ? nil : $0 }
        note = j["note"].string.flatMap { $0.isEmpty ? nil : $0 }
        intervalDays = j["interval_days"].int
        source = j["source"].string ?? ""
        sourceLabel = j["source_label"].string ?? ""
        url = j["url"].string.flatMap { $0.isEmpty ? nil : $0 }
        custom = j["custom"].bool == true
        trigger = j["trigger"].string ?? "interval"
        enabled = j["enabled"].bool != false
        lastDone = j["last_done"].string
        countingFrom = j["counting_from"].string
        status = j["status"].string ?? "ok"
        statusText = j["status_text"].string ?? ""
        dueNow = j["due_now"].bool == true
        snoozedUntil = j["snoozed_until"].string
    }

    var scheduled: Bool { trigger == "interval" }

    /// "Due in 3 days · later"
    var statusLine: String { statusText + (snoozedUntil != nil ? " · later" : "") }

    /// "Last done Dec 1, 2026 · put off until Dec 8, 2026"
    var history: String {
        let done = lastDone.map { "Last done \(CareDay.text($0))" }
            ?? (scheduled ? countingFrom.map { "Not marked as done yet, counting from \(CareDay.text($0))" } : nil)
            ?? "Not marked as done yet"
        return done + (snoozedUntil.map { " · put off until \(CareDay.text($0))" } ?? "")
    }

    /// Late or out of water in the colour for trouble, due or nearly due in the one for a warning.
    func tone(_ palette: Palette) -> Color {
        switch status {
        case "overdue", "water": return palette.bad
        case "due", "soon": return palette.warn
        default: return palette.mute
        }
    }
}

struct CareList: Equatable {
    var jobs: [CareJob]
    /// The server's day, "2026-12-30": nothing can have been done after it.
    var today: String?
    var canAdd: Bool

    init(_ j: JSONValue) {
        jobs = (j["tasks"].array ?? []).compactMap { CareJob($0) }
        today = j["today"].string
        canAdd = j["can_add"].bool == true
    }
}

/// The server's days ("2026-12-30") in words and on a date wheel.
enum CareDay {
    private static func parts(_ iso: String) -> DateComponents? {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        return p.count == 3 ? DateComponents(year: p[0], month: p[1], day: p[2], hour: 12) : nil
    }

    /// "Dec 30, 2026", as the web app writes a day.
    static func text(_ iso: String, locale: Locale = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let day = parts(iso), let noon = calendar.date(from: day) else { return iso }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("dMMMy")
        return f.string(from: noon)
    }

    /// The server's days are Gregorian ones, whatever calendar this phone keeps: a wheel may show the year 2569.
    private static let calendar = Calendar(identifier: .gregorian)

    /// Noon of that day on this phone, for a date wheel.
    static func date(_ iso: String?) -> Date? {
        guard let iso, let day = parts(iso) else { return nil }
        return calendar.date(from: day)
    }

    static func iso(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

// MARK: The page

struct SettingsCareJobs: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    /// What the hub says about its water: when that changes, so does what is due.
    let water: Bool?

    @State private var care: CareList?
    @State private var failed = false
    @State private var all = false
    @State private var open: CareJob?
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { parts }
            .task(id: water) { await watch() }
            .sheet(item: $open) { picked in
                // the job as it is now: a change made in the sheet comes back in the list
                CareJobSheet(job: care?.jobs.first { $0.id == picked.id } ?? picked, owner: desk.owner, today: care?.today,
                             done: { await mark("done", $0, saying: "Marked as done.") },
                             later: { await mark("snooze", $0, saying: "OK, I'll remind you next week.") },
                             changed: { await load() })
                    .environment(model).environment(desk).environment(\.palette, palette)
            }
            .sheet(isPresented: $adding) {
                CareAddSheet(today: care?.today) { await load() }
                    .environment(model).environment(\.palette, palette)
            }
    }

    @ViewBuilder private var parts: some View {
        Note("Small jobs that keep the bed clean and quiet. Each one counts from the day you last did it.")
        if let care {
            let jobs = desk.owner ? care.jobs : care.jobs.filter(\.enabled)
            let long = jobs.count > 6                                   // hiding just one isn't worth a button
            let shown = long && !all ? Array(jobs.prefix(5)) : jobs
            SettingsCard {
                if jobs.isEmpty {
                    Text("All care reminders are turned off.").font(.body).foregroundStyle(palette.mute)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .accessibilityIdentifier("care-none")
                }
                ForEach(shown) { job in
                    if job.id != shown.first?.id { RowLine() }
                    row(job)
                }
                if long {
                    Button(all ? "Show fewer" : "Show all \(jobs.count) jobs") { withAnimation(.easeOut(duration: 0.18)) { all.toggle() } }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("care-show-all")
                }
            }
            .settingRow("care")
            if desk.owner && care.canAdd {
                Button("Add your own") { adding = true }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityIdentifier("care-add")
            }
        } else {
            Note(failed ? "Couldn't load the care list. It tries again in a minute." : "Loading…")
                .accessibilityIdentifier("care-loading")
        }
    }

    private func row(_ job: CareJob) -> some View {
        HStack(spacing: 10) {
            Button { open = job } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.title).font(.body).foregroundStyle(palette.text)
                    Text(job.statusLine).font(.footnote.weight(.semibold)).foregroundStyle(job.tone(palette))
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(job.title): \(job.statusLine). Show the steps")
            .accessibilityIdentifier("care-job-\(job.id)")
            if job.enabled {
                BusyButton { await mark("done", job, saying: "Marked as done.") } label: { _ in Text("Done") }
                    .buttonStyle(PillButtonStyle(filled: job.dueNow))
                    .accessibilityLabel("Done, \(job.title)")
                    .accessibilityIdentifier("care-done-\(job.id)")
            }
        }
        .padding(.vertical, 4)
    }

    /// Now, when the hub's water changes, and every quarter of an hour (a new day changes what is due); a minute
    /// after a try that failed.
    private func watch() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(nanoseconds: (failed ? 60 : 900) * 1_000_000_000)
        }
    }

    private func load() async {
        do {
            let answer = CareList(try await model.api.json("GET", "/api/care"))
            if answer != care { care = answer }
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    /// Done, or put off for a week: with a plain line either way.
    private func mark(_ what: String, _ job: CareJob, saying: String) async {
        do {
            _ = try await model.api.json("POST", "/api/care/\(job.id)/\(what)", body: [:])
            PushDesk.shared.clear(["maintenance"])           // the reminder on the Lock Screen is answered too
            model.say(saying)
        } catch {
            model.say(bedProblem(error))
        }
        await load()
    }
}

// MARK: One job

/// A job's steps, with Done and "Remind me next week"; for the owner also how often, when it was last done, whether
/// to be reminded, and removing a job of their own.
private struct CareJobSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    let job: CareJob
    let owner: Bool
    let today: String?
    let done: (CareJob) async -> Void
    let later: (CareJob) async -> Void
    let changed: () async -> Void

    @State private var days = ""
    @State private var when: String?                 // picked on the wheel, not saved yet
    @State private var picking = false
    @State private var removing = false
    @State private var busy = false
    @State private var said: String?
    @State private var failed = false                // what is said went wrong
    @FocusState private var typing: Bool

    init(job: CareJob, owner: Bool, today: String?, done: @escaping (CareJob) async -> Void,
         later: @escaping (CareJob) async -> Void, changed: @escaping () async -> Void) {
        self.job = job
        self.owner = owner
        self.today = today
        self.done = done
        self.later = later
        self.changed = changed
    }

    var body: some View {
        BedAsk(id: "care-sheet", title: job.title, tall: true, closes: true) {
            VStack(alignment: .leading, spacing: 3) {
                Text(job.statusLine).font(.subheadline.weight(.semibold)).foregroundStyle(job.tone(palette))
                    .accessibilityIdentifier("care-sheet-status")
                Text(job.history).font(.footnote).foregroundStyle(palette.mute)
                    .accessibilityIdentifier("care-sheet-history")
            }
            .fixedSize(horizontal: false, vertical: true)
            if !job.why.isEmpty {
                Text(job.why).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if let supplies = job.supplies {
                Text("\(Text("You'll need:").fontWeight(.semibold)) \(supplies)")
                    .font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            if !job.steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(job.steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(i + 1).").monospacedDigit().foregroundStyle(palette.mute)
                            Text(step).fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.subheadline)
                        .accessibilityElement(children: .combine)
                    }
                }
                .accessibilityIdentifier("care-sheet-steps")
            }
            source
            if owner { edit }
        } buttons: {
            if job.enabled && !desk.looksOnly {
                // side by side, this one is as wide as its words and Done takes the rest: halves would cut it short on
                // a narrow phone
                let beside = !textSize.isAccessibilitySize
                Button {
                    dismiss()
                    Task { await later(job) }
                } label: {
                    Text("Remind me next week").padding(.horizontal, beside ? 16 : 0)
                }
                .buttonStyle(SoftButtonStyle())
                .fixedSize(horizontal: beside, vertical: false)
                .accessibilityIdentifier("care-sheet-later")
                Button("Done") {
                    dismiss()
                    Task { await done(job) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("care-sheet-done")
            }
        }
        .onChange(of: job.intervalDays, initial: true) { _, now in days = now.map { String($0) } ?? "" }
        .onChange(of: job.lastDone) { when = nil }
    }

    /// "Suggested by Ember & Tide · maker's page"
    @ViewBuilder private var source: some View {
        if let address = job.url, let url = URL(string: address) {
            VStack(alignment: .leading, spacing: 0) {
                Text(job.sourceLabel).font(.footnote).foregroundStyle(palette.faint)
                Link(job.source == "maker" ? "maker's page" : "related maker's page", destination: url)
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityHint("Opens in the browser")
                    .accessibilityIdentifier("care-sheet-link")
            }
        } else if !job.sourceLabel.isEmpty {
            Text(job.sourceLabel).font(.footnote).foregroundStyle(palette.faint)
        }
    }

    // MARK: The owner's part

    private var number: Int? {
        guard let n = Int(days.trimmingCharacters(in: .whitespaces)), (1...3650).contains(n) else { return nil }
        return n
    }

    @ViewBuilder private var every: some View {
        Text("Every").font(.body)
        CareNumber(text: $days, label: "\(job.title): days between jobs", id: "care-days")
            .focused($typing)
        Text("days").font(.body)
    }

    private var saveDays: some View {
        SettingPill("Save", id: "care-days-save") {
            typing = false                  // the number keys have no way of their own to go away
            if let n = number { Task { await put(["interval_days": .number(Double(n))], "Interval saved.") } }
        }
        .disabled(number == nil || number == job.intervalDays)
        .accessibilityLabel("Save how often")
        .fixedSize()
    }

    private var edit: some View {
        VStack(alignment: .leading, spacing: 0) {
            if job.scheduled {
                if textSize.isAccessibilitySize {       // in large text Save has a line of its own
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) { every }
                        saveDays
                    }
                    .padding(.vertical, 10)
                } else {
                    HStack(spacing: 10) {
                        every
                        Spacer(minLength: 4)
                        saveDays
                    }
                    .frame(minHeight: 56)
                }
                if let note = job.note {
                    Text(note).font(.footnote).foregroundStyle(palette.faint)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                }
                RowLine()
            }
            CareWhen(title: "I last did this on", saved: job.lastDone, today: today, when: $when, picking: $picking, id: "care-when")
            if picking {
                HStack {
                    Spacer(minLength: 0)
                    SettingPill("Save", id: "care-when-save") {
                        if let when { Task { await put(["last_done": .string(when)], "Date saved.") } }
                    }
                    .disabled(when == nil || when == job.lastDone)
                    .accessibilityLabel("Save the date")
                }
                .padding(.bottom, 8)
            }
            RowLine()
            SettingToggle(id: "care-remind", title: "Remind me about this", isOn: job.enabled) { on in
                Task { await put(["enabled": .bool(on)], on ? "Turned on." : "Turned off.") }
            }
            .accessibilityLabel("Remind me about \(job.title)")
            if job.custom {
                RowLine()
                if removing {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Remove “\(job.title)” from the list?").font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        FlowRow(spacing: 10, lineSpacing: 8) {
                            Button("Cancel") { removing = false }
                                .buttonStyle(PillButtonStyle())
                                .accessibilityIdentifier("care-remove-cancel")
                            Button("Remove it") { Task { await remove() } }
                                .buttonStyle(PillButtonStyle(filled: true))
                                .accessibilityIdentifier("care-remove-yes")
                        }
                    }
                    .padding(.vertical, 10)
                } else {
                    Button("Remove this job") { removing = true }
                        .buttonStyle(PillButtonStyle())
                        .padding(.vertical, 10)
                        .accessibilityIdentifier("care-remove")
                }
            }
            if let said {
                Note(said).padding(.top, 6).accessibilityIdentifier("care-said")
            }
        }
        .disabled(busy)
        .card(palette)
        .sensoryFeedback(trigger: said) { _, now in now == nil ? nil : failed ? .error : .success }
    }

    /// A change to this job. What came of it is said here: a line at the bottom of the screen would be under the sheet.
    private func put(_ change: JSONValue, _ saying: String) async {
        busy = true
        do {
            _ = try await model.api.json("PUT", "/api/care/\(job.id)", body: change)
            failed = false
            said = saying
            picking = false
        } catch {
            failed = true
            said = bedProblem(error)
        }
        await changed()
        busy = false
    }

    private func remove() async {
        busy = true
        do {
            _ = try await model.api.json("DELETE", "/api/care/\(job.id)")
            dismiss()
            model.say("Removed.")
        } catch {
            failed = true
            said = bedProblem(error)
            removing = false
        }
        await changed()
        busy = false
    }
}

/// A small field for a count of days.
private struct CareNumber: View {
    @Environment(\.palette) private var palette
    @Binding var text: String
    let label: String
    let id: String

    var body: some View {
        TextField("", text: $text)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.center)
            .font(.body.weight(.medium)).monospacedDigit()
            .foregroundStyle(palette.text)
            .frame(minWidth: 64, maxWidth: 84, minHeight: 44)
            .background(palette.bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
            .onChange(of: text) { _, now in
                let digits = String(now.filter(\.isNumber).prefix(4))
                if digits != now { text = digits }
            }
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }
}

/// "I last did this on": the day in words, and a wheel to pick another, never after today.
private struct CareWhen: View {
    @Environment(\.palette) private var palette
    let title: String
    let saved: String?
    let today: String?
    @Binding var when: String?
    @Binding var picking: Bool
    let id: String

    var body: some View {
        let last = CareDay.date(today) ?? Date()
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body).fixedSize(horizontal: false, vertical: true)
                    Text((when ?? saved).map { CareDay.text($0) } ?? "No date")
                        .font(.footnote).foregroundStyle(palette.mute)
                        .accessibilityIdentifier("\(id)-value")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SettingPill(picking ? "Close" : (when ?? saved) == nil ? "Pick a date" : "Change", id: "\(id)-pick") {
                    if !picking, when == nil { when = saved ?? CareDay.iso(last) }
                    withAnimation(.easeOut(duration: 0.18)) { picking.toggle() }
                }
            }
            .frame(minHeight: 56)
            if picking {
                DatePicker(title, selection: Binding(get: { CareDay.date(when ?? saved) ?? last }, set: { when = CareDay.iso($0) }),
                           in: ...last, displayedComponents: .date)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("\(id)-wheel")
            }
        }
    }
}

// MARK: A job of your own

private struct CareAddSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let today: String?
    let added: () async -> Void

    @State private var title = ""
    @State private var days = "30"
    @State private var why = ""
    @State private var steps = ""
    @State private var when: String?
    @State private var picking = false
    @State private var busy = false
    @State private var problem: String?

    private var number: Int? {
        guard let n = Int(days.trimmingCharacters(in: .whitespaces)), (1...3650).contains(n) else { return nil }
        return n
    }
    private var ready: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && number != nil }

    var body: some View {
        BedAsk(id: "care-add", title: "Add your own job", tall: true, problem: problem) {
            CareField(label: "What is it?", text: $title, prompt: "Wash the topper cover", limit: 60, id: "care-new-name")
            HStack(spacing: 10) {
                Text("Every").font(.body)
                CareNumber(text: $days, label: "Days between jobs", id: "care-new-days")
                Text("days").font(.body)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 52)
            VStack(alignment: .leading, spacing: 0) {
                CareWhen(title: "I last did this on (optional)", saved: nil, today: today, when: $when, picking: $picking, id: "care-new-when")
                if when != nil {
                    Button("No date") {
                        when = nil
                        picking = false
                    }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("care-new-when-clear")
                }
            }
            CareField(label: "Why (optional)", text: $why, limit: 200, id: "care-new-why")
            CareField(label: "Steps (optional, one per line)", text: $steps, lines: 4, id: "care-new-steps")
        } buttons: {
            Button("Cancel") { dismiss() }
                .buttonStyle(SoftButtonStyle())
                .accessibilityIdentifier("care-add-cancel")
            Button(busy ? "Adding…" : "Add") { Task { await add() } }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!ready)
                .accessibilityIdentifier("care-add-yes")
        }
        .disabled(busy)
        .interactiveDismissDisabled(busy)
    }

    private func add() async {
        guard let n = number else { return }
        busy = true
        problem = nil
        let lines: [JSONValue] = steps.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.map { JSONValue.string($0) }
        var job: [String: JSONValue] = [
            "title": .string(title.trimmingCharacters(in: .whitespacesAndNewlines)),
            "interval_days": .number(Double(n)),
            "why": .string(why.trimmingCharacters(in: .whitespacesAndNewlines)),
            "steps": .array(lines),
        ]
        if let when { job["last_done"] = .string(when) }
        do {
            _ = try await model.api.json("POST", "/api/care", body: .object(job))
            busy = false
            dismiss()
            model.say("Added.")
            await added()
        } catch {
            problem = bedProblem(error)
            busy = false
        }
    }
}

/// A labelled field with an example in it, one line or a few.
private struct CareField: View {
    @Environment(\.palette) private var palette
    let label: String
    @Binding var text: String
    var prompt = ""
    var limit: Int?
    var lines = 1
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.medium)).foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(palette.faint), axis: lines > 1 ? .vertical : .horizontal)
                .lineLimit(lines > 1 ? lines...8 : 1...1)
                .font(.body)
                .foregroundStyle(palette.text)
                .tint(palette.acc)
                .padding(.horizontal, 14).padding(.vertical, lines > 1 ? 12 : 0)
                .frame(minHeight: 52)
                .background(palette.surf, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                .onChange(of: text) { _, now in
                    if let limit, now.count > limit { text = String(now.prefix(limit)) }
                }
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        }
    }
}
