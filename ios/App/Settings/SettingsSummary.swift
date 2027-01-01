import Foundation
import EmberKit

/// Where each section stands, in one line under its name: the web app's words for a closed section.
@MainActor
enum SettingsSummary {
    /// Something in there wants a look.
    static func needsALook(_ section: String, model: AppModel, desk: SettingsDesk) -> Bool {
        switch section {
        case "hub": return model.snapshot?.system?.hub.map { $0.ok != true } ?? false
        case "care": return desk.care?.late == true
        case "notify-device": return PushDesk.shared.stand.needsALook
        default: return false
        }
    }

    static func text(_ section: String, _ me: PersonView, model: AppModel, desk: SettingsDesk) -> String? {
        let s = me.settings
        let snap = model.snapshot
        switch section {
        case "you":
            let color = Fmt.colors.first { $0.key == Fmt.colorKey(me) }?.name.lowercased()
            return [me.name, color].compactMap { $0 }.joined(separator: " · ")
        case "side": return desk.side(me.zone).map { $0.prefix(1).uppercased() + $0.dropFirst() }
        case "week": return WorkDays.text(s.workDays ?? [0, 1, 2, 3, 4])
        case "units":
            let clock = s.clock ?? "auto"
            return "°\(s.units ?? "F") · \(Fmt.weightUnit(s).rawValue) · \(clock == "auto" ? "auto clock" : "\(clock) h")"
        case "flash": return flash(s)
        case "autopilot": return autopilot(s.autopilot, desk.learning[me.id])
        case "sleepdata": return sleepData(s)
        case "rhythm":
            guard let plan = me.schedule else { return nil }
            let style = Fmt.Clock(setting: s.clock)
            return "\(Fmt.clock(plan.bedtime, tz: snap?.tz, style: style)) – \(Fmt.clock(plan.wake, tz: snap?.tz, style: style))"
        case "notify":
            let kinds = NotifyKind.shown(owner: desk.owner)
            let on = kinds.filter { s.notify?[$0.key] ?? true }.count
            return "\(on == kinds.count ? "All on" : "\(on) of \(kinds.count) on") · \(s.notify?["quiet_hours"] ?? true ? "quiet while you sleep" : "not quiet at night")"
        case "notify-device": return PushDesk.shared.stand.summary
        case "notify-where": return "The app, ntfy, Home Assistant…"
        case "sensors": return "Radar, scales, room sensors"
        case "sharing": return sharing(s)
        case "pets": return desk.pets.map { $0 == 0 ? "None" : "\($0) pet\($0 == 1 ? "" : "s")" }
        case "layout": return layout(snap?.layout)
        case "guest":
            let on = (snap?.guest ?? [:]).filter { $0.value.on == true }.keys.sorted().compactMap { desk.side($0) }
            return on.isEmpty ? "Off" : "On · \(on.joined(separator: ", "))"
        case "hub": return snap?.system?.hub?.line ?? "Light and fan"
        case "care": return desk.care.map { $0.due > 0 ? "\($0.due) due" : "All up to date" }
        case "people": return model.auth?.enabled == true ? "Accounts, invites and keys" : "Sign-in is off"
        case "connections": return "Home Assistant, dials, AI, export"
        case "appearance": return SettingsLook.all.first { $0.value == s.appearance }?.label ?? s.appearance
        case "tonight":
            if s.appMode == "simple" { return "Simple app" }
            switch s.defaultView ?? "me" {
            case "me": return "Opens on \(me.name)"
            case "both": return "Opens on both"
            default: return "Opens on \(model.partner?.name ?? "partner")"
            }
        case "account":
            return model.auth?.enabled == true ? "Signed in as \(model.auth?.me?.name ?? "")" : "Sign-in is off"
        case "updates": return SettingsWords.appVersion
        default: return nil
        }
    }

    /// "Hot 55° · Cold 86° · 15 min"
    private static func flash(_ s: PersonSettings) -> String? {
        guard let hot = s.hotFlash, let cold = s.coldFlash else { return nil }
        let f = s.fahrenheit
        func one(_ x: FlashSettings, _ word: String) -> String {
            x.relative == true ? "\(SettingsDegrees.difference(x.deltaC ?? 0, fahrenheit: f)) \(word)"
                : SettingsDegrees.temperature(x.targetC ?? 0, fahrenheit: f)
        }
        return "Hot \(one(hot, "cooler")) · Cold \(one(cold, "warmer")) · \(SettingsWords.minutes(hot.durationMin ?? 0))"
    }

    private static func autopilot(_ ap: AutopilotPolicy?, _ learning: SettingsLearning?) -> String? {
        guard let ap else { return nil }
        if ap.mode == "off" { return "Off" }
        var text = ap.mode == "suggest" ? "Suggests only" : "Makes small changes"
        if let l = learning, l.done != true {
            text += " · learning \(l.have ?? 0) of \(l.need ?? 0)\(l.paused == true ? " (paused, away)" : "")"
        }
        return text
    }

    private static func sleepData(_ s: PersonSettings) -> String {
        let own = s.inBedAfterMin != nil || s.upAfterMin != nil || s.lieInUpMin != nil
        let trust = SettingsTrust.all.first { $0.value == s.autopilot?.trustMore ?? "wearable" } ?? SettingsTrust.all[0]
        return (trust.value == "balanced" ? "Bed and watch count the same" : "\(trust.label) counts more") + (own ? " · own timings" : "")
    }

    private static func sharing(_ s: PersonSettings) -> String {
        let shared = [s.partnerCanFlash == true ? "flashes" : nil, s.partnerCanAdjust == true ? "temperature" : nil].compactMap { $0 }
        return shared.isEmpty ? "Nothing shared" : "Shares \(shared.joined(separator: " and "))"
    }

    private static func layout(_ l: BedLayout?) -> String {
        guard let l, l.usual == "whole" else { return "A side each" }
        return l.live == "split" ? "Whole bed · split tonight" : "Whole bed"
    }
}

/// Temperatures on the Settings steppers: whole degrees Fahrenheit, half degrees Celsius.
enum SettingsDegrees {
    static func half(_ c: Double) -> Double { (c * 2 + 0.5).rounded(.down) / 2 }
    static func whole(_ f: Double) -> Double { (f + 0.5).rounded(.down) }

    /// "55°" or "12.5°"
    static func temperature(_ c: Double, fahrenheit: Bool) -> String {
        fahrenheit ? "\(Fmt.fixed(whole(Fmt.cToF(c))))°" : "\(Fmt.fixed(half(c), 1))°"
    }
    /// The same for how much warmer or cooler.
    static func difference(_ c: Double, fahrenheit: Bool) -> String {
        fahrenheit ? "\(Fmt.fixed(whole(c * 9 / 5)))°" : "\(Fmt.fixed(half(c), 1))°"
    }
}
