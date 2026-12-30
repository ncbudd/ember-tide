import SwiftUI
import EmberKit

/// Settings → Care (`CareCompact`, `CareSection`, `CareCard`, `AddSheet` in `web/src/components/Care.tsx`):
/// the household's list of care jobs, marking done, putting off until next week, viewing steps and supplies,
/// and (owner only) editing intervals / last-done dates / reminders, adding custom jobs, and deleting custom jobs.
struct SettingsCareView: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette

    @State private var state: Loaded<CareListAnswer> = .waiting
    @State private var showAll = false
    @State private var selectedId: String?
    @State private var adding = false

    private var waterKey: String {
        model.snapshot?.system?.hub?.waterOk.map { "\($0)" } ?? "nil"
    }

    var body: some View {
        LoadedView(state: state, retry: { Task { await load() } }) { data in
            let all = desk.owner ? (data.tasks ?? []) : (data.tasks ?? []).filter { $0.enabled != false }
            let shown = showAll || all.count <= 6 ? all : Array(all.prefix(6))

            VStack(alignment: .leading, spacing: 14) {
                Note("Small jobs that keep the bed clean and quiet. Each one counts from the day you last did it.")

                SettingsCard {
                    if all.isEmpty {
                        Row("All care reminders are turned off.")
                            .accessibilityIdentifier("care-empty")
                    } else {
                        ForEach(shown) { job in
                            if job.id != shown.first?.id { RowLine() }
                            jobRow(job)
                        }
                        if all.count > 6 {
                            RowLine()
                            Button(showAll ? "Show fewer" : "Show all \(all.count) jobs") {
                                withAnimation(.easeOut(duration: 0.18)) { showAll.toggle() }
                            }
                            .buttonStyle(LinkButtonStyle())
                            .accessibilityIdentifier("care-show-all")
                        }
                    }
                }
                .settingRow("care")

                if desk.owner && data.canAdd == true {
                    Button("Add your own") { adding = true }
                        .buttonStyle(SoftButtonStyle())
                        .accessibilityIdentifier("care-add")
                }
            }
            .sheet(item: Binding(
                get: { selectedId.flatMap { id in (data.tasks ?? []).first { $0.id == id } } },
                set: { selectedId = $0?.id }
            )) { job in
                CareJobDetailSheet(
                    job: job,
                    todayIso: data.today,
                    tz: model.snapshot?.tz,
                    owner: desk.owner,
                    looksOnly: desk.looksOnly,
                    onChanged: { await load() }
                )
                .environment(model)
                .environment(\.palette, palette)
            }
            .sheet(isPresented: $adding) {
                CareAddSheet(todayIso: data.today, tz: model.snapshot?.tz) {
                    await load()
                }
                .environment(model)
                .environment(\.palette, palette)
            }
        }
        .task(id: waterKey) { await load() }
    }

    private func jobRow(_ job: CareJob) -> some View {
        let enabled = job.enabled != false
        let statusLine = (job.statusText ?? "") + (job.snoozedUntil != nil ? " · later" : "")
        return HStack(alignment: .center, spacing: 10) {
            Button { selectedId = job.id } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.title)
                        .font(.body)
                        .foregroundStyle(enabled ? palette.text : palette.mute)
                        .multilineTextAlignment(.leading)
                    Text(statusLine)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(statusColor(job.status))
                        .multilineTextAlignment(.leading)
                        .accessibilityIdentifier("care-status-\(job.id)")
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(job.title): \(job.statusText ?? ""). Show the steps")
            .accessibilityIdentifier("care-row-\(job.id)")

            if enabled && !desk.looksOnly {
                BusyButton { await markDone(job) } label: { _ in Text("Done") }
                    .buttonStyle(PillButtonStyle(filled: job.dueNow == true))
                    .accessibilityLabel("Done: \(job.title)")
                    .accessibilityIdentifier("care-done-\(job.id)")
            }
        }
        .padding(.vertical, 4)
    }

    private func statusColor(_ status: String?) -> Color {
        switch status {
        case "overdue", "water": return palette.bad
        case "due", "soon": return palette.warn
        default: return palette.mute
        }
    }

    private func load() async {
        do {
            state = .there(try await model.api.get("/api/care", as: CareListAnswer.self))
        } catch {
            if state.value == nil { state = .failed(error.localizedDescription) }
        }
    }

    private func markDone(_ job: CareJob) async {
        do {
            _ = try await model.api.json("POST", "/api/care/\(job.id)/done", body: [:])
            model.say("Marked as done.")
            await load()
        } catch {
            model.say(error.localizedDescription.isEmpty ? "That didn't work." : error.localizedDescription)
        }
    }
}

// MARK: Job detail & owner edit sheet (`CareCard` + `CareCompact` sheet in `Care.tsx`)

private struct CareJobDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    let job: CareJob
    let todayIso: String?
    let tz: String?
    let owner: Bool
    let looksOnly: Bool
    let onChanged: () async -> Void

    @State private var daysText: String
    @State private var pickedDate: Date
    @State private var dateDirty = false
    @State private var confirmDelete = false
    @State private var busy = false
    @State private var notice: String?
    @State private var problem: String?

    init(job: CareJob, todayIso: String?, tz: String?, owner: Bool, looksOnly: Bool, onChanged: @escaping () async -> Void) {
        self.job = job
        self.todayIso = todayIso
        self.tz = tz
        self.owner = owner
        self.looksOnly = looksOnly
        self.onChanged = onChanged
        _daysText = State(initialValue: job.intervalDays.map(String.init) ?? "")
        let fallback = CareDateFormat.date(from: todayIso, tz: tz) ?? Date()
        let parsed = CareDateFormat.date(from: job.lastDone, tz: tz) ?? fallback
        _pickedDate = State(initialValue: min(parsed, fallback))
    }

    private var scheduled: Bool { job.trigger == "interval" }
    private var maxDate: Date { CareDateFormat.date(from: todayIso, tz: tz) ?? Date() }
    private var parsedDays: Int? { Int(daysText.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var okDays: Bool {
        guard let n = parsedDays else { return false }
        return (1...3650).contains(n)
    }
    private var statusColor: Color {
        switch job.status {
        case "overdue", "water": return palette.bad
        case "due", "soon": return palette.warn
        default: return palette.mute
        }
    }

    var body: some View {
        SheetFrame(title: job.title) {
            VStack(alignment: .leading, spacing: 14) {
                summaryBlock
                stepsBlock
                sourceBlock

                if job.enabled != false && !looksOnly {
                    HStack(spacing: 10) {
                        Button("Remind me next week") {
                            Task { await act("snooze", message: "OK, I'll remind you next week.") }
                        }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(busy)
                        .accessibilityIdentifier("care-sheet-snooze")

                        Button("Done") {
                            Task { await act("done", message: "Marked as done.") }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(busy)
                        .accessibilityIdentifier("care-sheet-done")
                    }
                }

                if owner && !looksOnly {
                    ownerControls
                }

                if let problem { ErrorLine(text: problem) }
                if let notice { Note(notice).accessibilityIdentifier("care-sheet-notice") }
            }
        }
        .onChange(of: job.intervalDays) { _, now in daysText = now.map(String.init) ?? "" }
        .onChange(of: job.lastDone) { _, now in
            if let d = CareDateFormat.date(from: now, tz: tz) {
                pickedDate = d
                dateDirty = false
            }
        }
    }

    private var summaryBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(job.statusText ?? "")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(statusColor)
                .accessibilityIdentifier("care-sheet-status")

            let historyLine: String = {
                let base: String
                if let last = job.lastDone {
                    base = "Last done \(CareDateFormat.day(last, tz: tz))"
                } else if scheduled, let from = job.countingFrom {
                    base = "Not marked as done yet, counting from \(CareDateFormat.day(from, tz: tz))"
                } else {
                    base = "Not marked as done yet"
                }
                if let snooze = job.snoozedUntil {
                    return base + " · put off until \(CareDateFormat.day(snooze, tz: tz))"
                }
                return base
            }()
            Note(historyLine).accessibilityIdentifier("care-sheet-history")

            if let why = job.why, !why.isEmpty {
                Text(why)
                    .font(.subheadline)
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var stepsBlock: some View {
        let steps = job.steps ?? []
        if (job.supplies?.isEmpty == false) || !steps.isEmpty {
            SettingsCard {
                VStack(alignment: .leading, spacing: 8) {
                    if let supplies = job.supplies, !supplies.isEmpty {
                        Text("\(Text("You'll need:").fontWeight(.semibold)) \(supplies)")
                            .font(.subheadline)
                            .foregroundStyle(palette.mute)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).").font(.subheadline.weight(.medium)).foregroundStyle(palette.mute)
                            Text(step).font(.subheadline).foregroundStyle(palette.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder
    private var sourceBlock: some View {
        if let label = job.sourceLabel, !label.isEmpty {
            FlowRow(spacing: 6, lineSpacing: 4) {
                Text(label).font(.footnote).foregroundStyle(palette.faint)
                if let rawUrl = job.url, let url = URL(string: rawUrl) {
                    Text("·").font(.footnote).foregroundStyle(palette.faint).accessibilityHidden(true)
                    Link(job.source == "maker" ? "maker's page" : "related maker's page", destination: url)
                        .font(.footnote)
                        .foregroundStyle(palette.acc)
                }
            }
        }
    }

    private var ownerControls: some View {
        let pickedIso = CareDateFormat.iso(pickedDate, tz: tz)
        let canSaveDate = (dateDirty || job.lastDone == nil) && pickedIso != job.lastDone
        return SettingsCard {
            VStack(alignment: .leading, spacing: 10) {
                if scheduled {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("Every").font(.subheadline)
                            TextField("", text: $daysText)
                                .keyboardType(.numberPad)
                                .font(.body)
                                .monospacedDigit()
                                .padding(.horizontal, 10)
                                .frame(width: 84, height: 44)
                                .background(palette.raise, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                                .accessibilityLabel("\(job.title): days between jobs")
                                .accessibilityIdentifier("care-edit-days")
                            Text("days").font(.subheadline)
                            Spacer(minLength: 4)
                            SettingPill("Save", id: "care-edit-days-save") {
                                guard let n = parsedDays, okDays else { return }
                                Task { await edit(["interval_days": .number(Double(n))], message: "Interval saved.") }
                            }
                            .disabled(busy || !okDays || parsedDays == job.intervalDays)
                        }
                        if let note = job.note, !note.isEmpty {
                            Text(note).font(.footnote).foregroundStyle(palette.faint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    RowLine()
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("I last did this on").font(.subheadline)
                    HStack(spacing: 8) {
                        DatePicker(
                            "\(job.title): the date you last did this",
                            selection: Binding(
                                get: { pickedDate },
                                set: { pickedDate = $0; dateDirty = true }
                            ),
                            in: ...maxDate,
                            displayedComponents: .date
                        )
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .accessibilityIdentifier("care-edit-date")
                        Spacer(minLength: 4)
                        SettingPill("Save", id: "care-edit-date-save") {
                            Task {
                                await edit(["last_done": .string(pickedIso)], message: "Date saved.")
                                dateDirty = false
                            }
                        }
                        .disabled(busy || !canSaveDate)
                    }
                }

                RowLine()
                ToggleRow(
                    title: "Remind me about this",
                    isOn: Binding(
                        get: { job.enabled != false },
                        set: { v in
                            Task { await edit(["enabled": .bool(v)], message: v ? "Turned on." : "Turned off.") }
                        }
                    )
                )
                .disabled(busy)
                .accessibilityIdentifier("care-edit-enabled")

                if job.custom == true {
                    RowLine()
                    if confirmDelete {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Remove \u{201C}\(job.title)\u{201D} from the list?")
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 10) {
                                Button("Cancel") { confirmDelete = false }
                                    .buttonStyle(SoftButtonStyle())
                                    .disabled(busy)
                                    .accessibilityIdentifier("care-delete-cancel")
                                Button("Remove it") { Task { await remove() } }
                                    .buttonStyle(SoftButtonStyle(tint: palette.bad))
                                    .disabled(busy)
                                    .accessibilityIdentifier("care-delete-confirm")
                            }
                        }
                        .padding(.vertical, 4)
                    } else {
                        Button("Remove this job") { confirmDelete = true }
                            .buttonStyle(SoftButtonStyle(tint: palette.bad))
                            .disabled(busy)
                            .accessibilityIdentifier("care-delete")
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func act(_ endpoint: String, message: String) async {
        busy = true
        problem = nil
        defer { busy = false }
        do {
            _ = try await model.api.json("POST", "/api/care/\(job.id)/\(endpoint)", body: [:])
            model.say(message)
            await onChanged()
            dismiss()
        } catch {
            problem = error.localizedDescription.isEmpty ? "That didn't work." : error.localizedDescription
        }
    }

    private func edit(_ body: JSONValue, message: String) async {
        busy = true
        problem = nil
        notice = nil
        defer { busy = false }
        do {
            _ = try await model.api.json("PUT", "/api/care/\(job.id)", body: body)
            notice = message
            model.say(message)
            await onChanged()
        } catch {
            problem = error.localizedDescription.isEmpty ? "That didn't work." : error.localizedDescription
        }
    }

    private func remove() async {
        busy = true
        problem = nil
        defer { busy = false }
        do {
            _ = try await model.api.json("DELETE", "/api/care/\(job.id)")
            model.say("Removed.")
            await onChanged()
            dismiss()
        } catch {
            problem = error.localizedDescription.isEmpty ? "That didn't work." : error.localizedDescription
        }
    }
}

// MARK: Add custom job sheet (`AddSheet` in `Care.tsx`)

private struct CareAddSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    let todayIso: String?
    let tz: String?
    let onAdded: () async -> Void

    @State private var title = ""
    @State private var days = "30"
    @State private var hasLastDone = false
    @State private var lastDoneDate: Date
    @State private var why = ""
    @State private var stepsText = ""
    @State private var busy = false
    @State private var problem: String?

    init(todayIso: String?, tz: String?, onAdded: @escaping () async -> Void) {
        self.todayIso = todayIso
        self.tz = tz
        self.onAdded = onAdded
        _lastDoneDate = State(initialValue: CareDateFormat.date(from: todayIso, tz: tz) ?? Date())
    }

    private var maxDate: Date { CareDateFormat.date(from: todayIso, tz: tz) ?? Date() }
    private var parsedDays: Int? { Int(days.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var canAdd: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (parsedDays.map { (1...3650).contains($0) } ?? false)
    }

    var body: some View {
        SheetFrame(title: "Add your own job") {
            VStack(alignment: .leading, spacing: 14) {
                LabeledField(label: "What is it?", text: $title, hint: "Wash the topper cover", id: "care-add-title")
                    .onChange(of: title) { _, now in if now.count > 60 { title = String(now.prefix(60)) } }

                HStack(spacing: 8) {
                    Text("Every").font(.subheadline).foregroundStyle(palette.mute)
                    TextField("", text: $days)
                        .keyboardType(.numberPad)
                        .font(.body)
                        .monospacedDigit()
                        .padding(.horizontal, 12)
                        .frame(width: 96, height: 48)
                        .background(palette.surf, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                        .accessibilityLabel("Every days")
                        .accessibilityIdentifier("care-add-days")
                    Text("days").font(.subheadline).foregroundStyle(palette.mute)
                }

                SettingsCard {
                    ToggleRow(title: "I last did this on (optional)", isOn: $hasLastDone)
                        .accessibilityIdentifier("care-add-has-date")
                    if hasLastDone {
                        RowLine()
                        DatePicker(
                            "I last did this on",
                            selection: $lastDoneDate,
                            in: ...maxDate,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.compact)
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("care-add-date")
                    }
                }

                LabeledField(label: "Why (optional)", text: $why, id: "care-add-why")
                    .onChange(of: why) { _, now in if now.count > 200 { why = String(now.prefix(200)) } }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Steps (optional, one per line)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.mute)
                    TextField("", text: $stepsText, axis: .vertical)
                        .lineLimit(4...8)
                        .font(.body)
                        .foregroundStyle(palette.text)
                        .tint(palette.acc)
                        .padding(12)
                        .background(palette.surf, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                        .accessibilityLabel("Steps (optional, one per line)")
                        .accessibilityIdentifier("care-add-steps")
                }

                if let problem { ErrorLine(text: problem) }

                HStack(spacing: 10) {
                    Button("Cancel") { dismiss() }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(busy)
                        .accessibilityIdentifier("care-add-cancel")
                    Button("Add") { Task { await save() } }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!canAdd || busy)
                        .accessibilityIdentifier("care-add-save")
                }
                .padding(.top, 4)
            }
        }
    }

    private func save() async {
        guard let n = parsedDays, canAdd else { return }
        busy = true
        problem = nil
        defer { busy = false }
        let steps = stepsText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var body: [String: JSONValue] = [
            "title": .string(title.trimmingCharacters(in: .whitespacesAndNewlines)),
            "interval_days": .number(Double(n)),
            "why": .string(why.trimmingCharacters(in: .whitespacesAndNewlines)),
            "steps": .array(steps.map { .string($0) }),
        ]
        if hasLastDone {
            body["last_done"] = .string(CareDateFormat.iso(lastDoneDate, tz: tz))
        }
        do {
            _ = try await model.api.json("POST", "/api/care", body: .object(body))
            model.say("Added.")
            await onAdded()
            dismiss()
        } catch {
            problem = error.localizedDescription.isEmpty ? "That didn't work." : error.localizedDescription
        }
    }
}
