import Foundation
import Observation
import EmberKit

/// What the Settings tab works with: this phone's person with their latest changes on top, saving those changes, and
/// the few answers its first screen shows besides the snapshot.
@MainActor @Observable
final class SettingsDesk {
    typealias Edit = (inout PersonSettings) -> Void
    private struct Change {
        let id: Int
        let edit: Edit
    }

    let model: AppModel

    /// For each person, in order: changes made here that the server has not confirmed, or only just has.
    private var changes: [String: [Change]] = [:]
    /// Those of them that are not on their way yet.
    @ObservationIgnored private var waiting: [String: [Change]] = [:]
    @ObservationIgnored private var sending: Set<String> = []
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var nights: [String: NightView] = [:]

    /// Autopilot's learning nights, by person.
    private(set) var learning: [String: SettingsLearning] = [:]
    private(set) var pets: Int?
    /// Care jobs: how many are due, and whether one is late. Nil without any.
    private(set) var care: SettingsCare?
    /// The bed names its sides as seen from its foot. Nil until the server has said.
    private(set) var fromFoot: Bool?

    init(_ model: AppModel) { self.model = model }

    /// This phone's person, with what was just changed here shown at once while the server catches up.
    var me: PersonView? {
        guard let me = model.me else { return nil }
        var p = still(me)
        for c in changes[p.id] ?? [] { c.edit(&p.settings) }
        return p
    }
    var partner: PersonView? { model.partner.map { still($0) } }

    /// A person without what the bed measures: that is different in nearly every snapshot, a few seconds apart, and
    /// Settings shows none of it. With it, every page would be drawn again each time, also under a finger or while a
    /// menu is open, and the tap is then lost.
    private func still(_ person: PersonView) -> PersonView {
        var p = person
        if let first = nights[p.id] { p.night = first } else { nights[p.id] = p.night }
        p.bed = nil
        p.presence = nil
        p.next = nil
        p.curve = nil
        p.rhythmCurve = nil
        p.actual = nil
        return p
    }

    /// Without a sign-in anyone in the house can set everything up, as in the web app.
    var owner: Bool { model.auth?.enabled != true || model.isOwner }
    /// An account that can look but not change anything.
    var looksOnly: Bool { model.auth?.enabled == true && model.auth?.me?.role == "viewer" }

    /// "left side", as you lie in bed.
    func side(_ zone: String?) -> String? {
        guard let zone, let fromFoot else { return nil }
        return (zone == "left") != fromFoot ? "left side" : "right side"
    }

    // MARK: Saving

    /// Change this person's settings: shown at once, saved on its own. Changes made while one is on its way go
    /// together in the next. `edit` sets values (it runs again on every newer snapshot, so it must not flip them).
    func change(_ edit: @escaping Edit) {
        guard let person = model.me?.id else { return }
        count += 1
        let c = Change(id: count, edit: edit)
        changes[person, default: []].append(c)
        waiting[person, default: []].append(c)
        guard sending.insert(person).inserted else { return }
        Task { await send(person) }
    }

    private func send(_ person: String) async {
        while let batch = waiting.removeValue(forKey: person) {
            do {
                try await save(batch, for: person)
                if waiting[person] == nil { model.say("Saved") }
                // an older snapshot may still be on its way: keep showing the change for a moment
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    self?.drop(batch, of: person)
                }
            } catch {
                drop(batch, of: person)
                model.say("Couldn't save: \(error.localizedDescription)")
            }
        }
        sending.remove(person)
    }

    private func drop(_ batch: [Change], of person: String) {
        let done = Set(batch.map(\.id))
        changes[person]?.removeAll { done.contains($0.id) }
    }

    private func save(_ batch: [Change], for person: String) async throws {
        guard let first = batch.first, var before = model.snapshot?.person(person)?.settings else { return }
        for c in changes[person] ?? [] where c.id < first.id { c.edit(&before) }       // saved, maybe not in the snapshot yet
        var after = before
        for c in batch { c.edit(&after) }
        var patch = SettingsPatch.changes(from: before, to: after)
        guard !patch.isEmpty else { return }
        if patch.values.contains(where: { $0.object != nil }) {
            // The server replaces a group of settings (a flash, Autopilot, notifications) as a whole, so what changed
            // goes into the newest it has, with everything in it that this app doesn't know.
            let all = try await model.api.json("GET", "/api/snapshot")
            guard let newest = all["people"].array?.first(where: { $0["id"].string == person })?["settings"], !newest.isNull else {
                throw APIError("the server's answer couldn't be read", write: true)
            }
            for (key, value) in patch {
                guard let part = value.object else { continue }
                patch[key] = .object((newest[key].object ?? [:]).merging(part) { _, new in new })
            }
        }
        // rhythms that follow the work days change with them: no rhythm edit may still be on its way, and the Rhythm
        // tab reads them again
        let workDays = patch["work_days"] != nil
        if workDays { await model.rhythmEdits.settled(person) }
        model.show(try await model.api.patch("/api/people/\(person)/settings", .object(patch), as: Snapshot.self))
        if workDays, model.rhythmEdits.rhythms(person) != nil { try? await model.rhythmEdits.load(person) }
    }

    /// Name, and Ember or Tide: they belong to the person, not to their settings. `person` is whose page it was typed
    /// on: by now this phone may be showing the app as somebody else.
    @discardableResult
    func profile(_ body: JSONValue, for person: String) async -> Bool {
        do {
            model.show(try await model.api.put("/api/people/\(person)/profile", body, as: Snapshot.self))
            model.say("Saved")
            return true
        } catch {
            model.say("Couldn't save: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: The other answers

    /// Everything the first screen shows besides the snapshot. What doesn't answer stays as it was.
    func look() async {
        let api = model.api
        async let feet = Self.ask(api, "/api/bed-orientation")
        let pets = owner ? "/api/pets" : nil              // the pets are the owner's to set up
        async let animals = Self.ask(api, pets)
        async let jobs = try? api.get("/api/care", as: SettingsCareList.self)
        await lookAtLearning()
        if let v = await feet?["from_foot"].bool { fromFoot = v }
        if let list = await animals?["pets"].array { self.pets = list.count }
        if let tasks = await jobs?.tasks { care = SettingsCare(tasks) }
    }
    nonisolated private static func ask(_ api: APIClient, _ path: String?) async -> JSONValue? {
        guard let path else { return nil }
        return try? await api.json("GET", path)
    }

    func lookAtLearning() async {
        guard let person = model.me?.id else { return }
        struct Answer: Decodable { let learning: SettingsLearning? }
        if let a = try? await model.api.get("/api/people/\(person)/autopilot", as: Answer.self) { learning[person] = a.learning }
    }

    /// Autopilot forgets what it has learned and starts watching again.
    func startOver() async {
        guard let person = model.me?.id else { return }
        struct Answer: Decodable { let learning: SettingsLearning? }
        do {
            learning[person] = try await model.api.post("/api/people/\(person)/autopilot/recalibrate", as: Answer.self).learning
            model.say("Starting over")
        } catch { model.say("Couldn't start over: \(error.localizedDescription)") }
    }
}

// MARK: What the server answers

struct SettingsLearning: Decodable, Hashable {
    struct Night: Decodable, Hashable {
        let date: String
        let why: String?
    }
    let need: Int?
    let have: Int?
    let done: Bool?
    let paused: Bool?
    let leftOut: [Night]?                        // recent nights that didn't count, each with its reason
}

struct SettingsCareList: Decodable {
    struct Job: Decodable {
        let due: Bool?
        let dueNow: Bool?
        let status: String?
    }
    let tasks: [Job]?
}

struct SettingsCare: Equatable {
    let due: Int
    let late: Bool

    init?(_ jobs: [SettingsCareList.Job]) {
        guard !jobs.isEmpty else { return nil }
        due = jobs.filter { $0.due == true }.count
        late = jobs.contains { $0.dueNow == true && $0.status == "overdue" }
    }
}

// MARK: What to send

/// The difference between two versions of a person's settings, in the server's names. Of a group of settings (a flash,
/// Autopilot, notifications) only what changed in it.
enum SettingsPatch {
    private struct Differences<Root> {
        let old: Root
        let new: Root
        var found: [String: JSONValue] = [:]

        init(_ old: Root, _ new: Root) {
            self.old = old
            self.new = new
        }

        mutating func text(_ key: String, _ path: KeyPath<Root, String?>) { note(key, path) { .string($0) } }
        mutating func flag(_ key: String, _ path: KeyPath<Root, Bool?>) { note(key, path) { .bool($0) } }
        mutating func number(_ key: String, _ path: KeyPath<Root, Double?>) { note(key, path) { .number($0) } }
        mutating func whole(_ key: String, _ path: KeyPath<Root, Int?>) { note(key, path) { .number(Double($0)) } }
        mutating func texts(_ key: String, _ path: KeyPath<Root, [String]?>) { note(key, path) { .array($0.map { .string($0) }) } }
        mutating func wholes(_ key: String, _ path: KeyPath<Root, [Int]?>) { note(key, path) { .array($0.map { .number(Double($0)) }) } }
        mutating func group(_ key: String, _ changes: [String: JSONValue]) { if !changes.isEmpty { found[key] = .object(changes) } }

        private mutating func note<T: Equatable>(_ key: String, _ path: KeyPath<Root, T?>, _ json: (T) -> JSONValue) {
            guard old[keyPath: path] != new[keyPath: path] else { return }
            if let v = new[keyPath: path] { found[key] = json(v) } else { found[key] = JSONValue.null }
        }
    }

    static func changes(from old: PersonSettings, to new: PersonSettings) -> [String: JSONValue] {
        var d = Differences(old, new)
        d.text("units", \.units)
        d.text("weight_units", \.weightUnits)
        d.text("clock", \.clock)
        d.text("language", \.language)
        d.text("color", \.color)
        d.text("app_mode", \.appMode)
        d.flag("welcomed", \.welcomed)
        d.text("default_view", \.defaultView)
        d.flag("simple_default", \.simpleDefault)
        d.flag("simple_at_night", \.simpleAtNight)
        d.flag("simple_red", \.simpleRed)
        d.text("appearance", \.appearance)
        d.text("light_from", \.lightFrom)
        d.text("dark_from", \.darkFrom)
        d.flag("partner_can_flash", \.partnerCanFlash)
        d.flag("partner_can_adjust", \.partnerCanAdjust)
        d.text("tone", \.tone)
        d.flag("bed_stage_estimate", \.bedStageEstimate)
        d.flag("end_maker_session", \.endMakerSession)
        d.wholes("work_days", \.workDays)
        d.texts("setup_steps", \.setupSteps)
        d.flag("pet_questions", \.petQuestions)
        d.flag("wake_with_alarm", \.wakeWithAlarm)
        d.flag("wake_with_calendar", \.wakeWithCalendar)
        d.flag("wifi_off_away", \.wifiOffAway)
        d.number("in_bed_after_min", \.inBedAfterMin)
        d.number("up_after_min", \.upAfterMin)
        d.number("lie_in_up_min", \.lieInUpMin)
        d.group("hot_flash", flash(old.hotFlash, new.hotFlash))
        d.group("cold_flash", flash(old.coldFlash, new.coldFlash))
        d.group("autopilot", autopilot(old.autopilot, new.autopilot))
        d.group("notify", notify(old.notify, new.notify))
        return d.found
    }

    private static func flash(_ old: FlashSettings?, _ new: FlashSettings?) -> [String: JSONValue] {
        guard let old, let new else { return [:] }
        var d = Differences(old, new)
        d.number("target_c", \.targetC)
        d.flag("relative", \.relative)
        d.number("delta_c", \.deltaC)
        d.number("duration_min", \.durationMin)
        d.number("ease_min", \.easeMin)
        d.number("extend_min", \.extendMin)
        d.number("max_total_min", \.maxTotalMin)
        return d.found
    }

    private static func autopilot(_ old: AutopilotPolicy?, _ new: AutopilotPolicy?) -> [String: JSONValue] {
        guard let old, let new else { return [:] }
        var d = Differences(old, new)
        d.text("mode", \.mode)
        d.number("max_delta_c", \.maxDeltaC)
        d.number("floor_c", \.floorC)
        d.number("ceiling_c", \.ceilingC)
        d.text("suggest_cadence", \.suggestCadence)
        d.whole("suggest_weekday", \.suggestWeekday)
        d.flag("learn_skip", \.learnSkip)
        d.text("trust_more", \.trustMore)
        d.whole("max_actions", \.maxActions)
        d.number("min_gap_min", \.minGapMin)
        d.number("respect_manual_min", \.respectManualMin)
        d.number("quiet_before_wake_min", \.quietBeforeWakeMin)
        d.texts("phases", \.phases)
        return d.found
    }

    private static func notify(_ old: Switches?, _ new: Switches?) -> [String: JSONValue] {
        let before = old?.on ?? [:]
        return (new?.on ?? [:]).filter { before[$0.key] != $0.value }.mapValues { .bool($0) }
    }
}
