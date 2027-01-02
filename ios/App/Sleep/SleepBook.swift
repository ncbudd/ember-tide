import Foundation
import Observation
import EmberKit

/// The three parts of the Sleep tab.
enum SleepPart: Hashable { case night, review, history }

/// A night some other screen asked to see (`AppModel.openSleep`): last night when no date is given.
struct SleepJump: Equatable {
    var night: String?
    var part: SleepPart = .night
}

/// One night as it is on screen: the night itself, its sleep stages, and the bed next to the watch. While another
/// night is being fetched, the one before stays up.
@MainActor @Observable
final class SleepNightState {
    let person: String
    @ObservationIgnored private let api: APIClient
    /// The night asked for.
    private(set) var date: String?
    /// The night shown: the one asked for, or the one before until that is here.
    private(set) var night: SleepNight?
    /// The night asked for could not be fetched. (One already shown stays, with what was known.)
    private(set) var failed = false
    private var allStages: (date: String, sources: [StageSource])?
    private var beside: (date: String, compare: NightCompare)?
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var readAgain = Set<String>()

    init(person: String, api: APIClient) {
        self.person = person
        self.api = api
    }

    /// The sources of the shown night's stages, each device once.
    var stages: [StageSource] {
        guard let all = allStages, all.date == night?.date else { return [] }
        return all.sources
    }
    var compare: NightCompare? {
        guard let beside, beside.date == night?.date, beside.compare.available == true else { return nil }
        return beside.compare
    }

    /// Show a night, or read the one shown once more. `driver` is what runs the bed.
    func show(_ date: String, driver: String?) async {
        self.date = date
        asked += 1
        let mine = asked
        failed = false
        let path = "/api/people/\(person)"
        async let stagesAnswer = try? await api.get("\(path)/stages?date=\(date)", as: [StageSource].self)
        await readNight(date, mine)
        let found = await stagesAnswer ?? []
        guard mine == asked else { return }
        allStages = (date: date, sources: StageSource.unique(found))
        // Asking for the stages can bring in the bed maker's staging for that night, and tells whether the maker is
        // still recording it. The night's numbers, read at the same moment, are then read once more to follow.
        if let why = reason(found, date, driver), readAgain.insert(why).inserted { await readNight(date, mine) }
        guard mine == asked, let n = night, n.date == date, n.inProgress != true, n.hasData == true, n.away != true, n.idle != true else { return }
        let c = try? await api.get("\(path)/compare?date=\(date)", as: NightCompare.self)
        guard mine == asked else { return }
        beside = c.map { (date: date, compare: $0) }
    }

    private func readNight(_ date: String, _ mine: Int) async {
        do {
            let n = try await api.get("/api/people/\(person)/night?date=\(date)", as: SleepNight.self)
            guard mine == asked else { return }
            night = n
            failed = false
        } catch {
            guard mine == asked else { return }
            if night?.date != date { night = nil }
            failed = true
        }
    }

    private func reason(_ found: [StageSource], _ date: String, _ driver: String?) -> String? {
        let own = night?.date == date ? night : nil
        if found.contains(where: { $0.kind == "orion" }) {
            if own?.stages?.kind != "orion" && own?.stages?.kind != "wearable" { return date }
            return own?.makerRecording != nil ? "\(date):recorded" : nil
        }
        return driver == "orion-cloud" && own?.makerRecording == nil ? "\(date):recording" : nil
    }

    // MARK: The check-in

    /// How the night felt: `temp`, `rested` or `note`. Returns whether it was saved.
    func rate(_ date: String, temp: String? = nil, rested: Int? = nil, note: String? = nil) async -> Bool {
        var body: [String: JSONValue] = ["date": .string(date)]
        if let temp { body["temp"] = .string(temp) }
        if let rested { body["rested"] = .number(Double(rested)) }
        if let note { body["note"] = .string(note) }
        do { _ = try await api.json("POST", "/api/people/\(person)/feedback", body: .object(body)) } catch { return false }
        if var n = night, n.date == date {
            var f = n.feedback ?? SleepFeedback()
            if let temp { f.temp = temp }
            if let rested { f.rested = rested }
            if let note { f.note = note }
            n.feedback = f
            night = n
        }
        return true
    }
}

/// What the Sleep tab knows: the last seven nights, the pets, and the night that is open.
@MainActor @Observable
final class SleepBook {
    let person: String
    let open: SleepNightState
    let api: APIClient
    private(set) var nights: [SleepNight]?
    /// The list could not be fetched, and there is none from before.
    private(set) var failed = false
    /// The server's own sentence when it keeps these nights to their person: said instead of offering "Try again".
    private(set) var refused: String?
    private(set) var pets: [SleepPet] = []
    /// The night the person picked, while the list still begins with the same night.
    private var picked: String?
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var reading = 0

    init(person: String, api: APIClient) {
        self.person = person
        self.api = api
        open = SleepNightState(person: person, api: api)
    }

    /// The night on the Night part: the one picked, else the newest (last night while tonight has nothing yet).
    var date: String? { picked ?? nights.flatMap(SleepNight.opening) }

    /// The night on the Review part: the one picked when it is over, else the last one that is.
    var reviewDate: String? {
        let over = (nights ?? []).filter { $0.inProgress != true }
        if let picked, over.contains(where: { $0.date == picked }) || !(nights ?? []).contains(where: { $0.date == picked }) { return picked }
        return date.flatMap { d in over.contains { $0.date == d } ? d : nil } ?? over.first?.date
    }

    func pick(_ date: String, driver: String?) {
        picked = date
        Task { await open.show(date, driver: driver) }
    }

    /// Read the list and the open night again. (Pets once: they rarely change.)
    func refresh(driver: String?) async {
        asked += 1
        let mine = asked
        reading += 1
        defer { reading -= 1 }
        if pets.isEmpty { Task { pets = (try? await api.get("/api/pets", as: SleepPets.self))?.pets ?? [] } }
        do {
            let list = try await api.get("/api/people/\(person)/nights?count=7", as: [SleepNight].self)
            guard mine == asked else { return }
            if let before = nights?.first?.date, before != list.first?.date { picked = nil }     // a new night began
            nights = list
            failed = false
            refused = nil
        } catch {
            guard mine == asked else { return }
            refused = Refusal.sentence(error)
            failed = true
        }
        if let date { await open.show(date, driver: driver) }
    }

    /// The night goes on: read it again, unless that is still being done.
    func refreshIfIdle(driver: String?) async {
        if reading == 0 { await refresh(driver: driver) }
    }

    func night(_ date: String?) -> SleepNight? { nights?.first { $0.date == date } }
}
