import Foundation

// Every section and setting of the Settings tab: the same groups, names, order and search words as the web app's
// registry.ts. The search, links from other tabs (`AppModel.openSetting`) and the pages all read it. Left out: what
// only a browser, Studio or an Android phone has, and what belongs to the app without a server.

enum SettingsCatalog {
    struct Group: Identifiable {
        let id: String
        let title: String
    }

    struct Section: Identifiable {
        let id: String
        let group: String
        let title: String
        var keywords: String?                    // other words for the search
        var help: String?                        // the place in Studio's Help behind "Learn more"
        var owner = false
        var intro: String?                       // one plain sentence at the top of its page
    }

    struct Setting: Identifiable {
        let id: String
        let section: String
        let title: String
        var label: String?                       // how it reads in search results, when its own words need context
        var route: String?                       // lives somewhere else: "/rhythm" (the Rhythm tab) or a Studio page
        var owner = false
        var keywords: String?
        var help: String?
    }

    static let groups: [Group] = [
        Group(id: "you", title: "You"),
        Group(id: "nights", title: "Your nights"),
        Group(id: "notify", title: "Notifications"),
        Group(id: "devices", title: "Phone, watch and health"),
        Group(id: "home", title: "Home"),
        Group(id: "people", title: "People and access"),
        Group(id: "app", title: "App"),
    ]

    static let sections: [Section] = [
        Section(id: "you", group: "you", title: "About you",
                intro: "Your name and colour show on every screen and on the bedside dial."),
        Section(id: "side", group: "you", title: "Side of the bed", help: "people",
                intro: "Left and right as you lie in bed."),
        Section(id: "week", group: "you", title: "Work days",
                intro: "Your work-night and day-off rhythms follow these days."),
        Section(id: "units", group: "you", title: "Units and language"),
        Section(id: "flash", group: "nights", title: "Hot and cold flashes", help: "tonight",
                intro: "What the flash buttons do on your side: on the phone, the bedside dial, the watch and Home Assistant."),
        Section(id: "autopilot", group: "nights", title: "Autopilot", help: "autopilot",
                intro: "Autopilot learns your normal nights and suggests, or makes, small changes within the limits you set."),
        Section(id: "sleepdata", group: "nights", title: "Sleep data", help: "night",
                intro: "How your in-bed, asleep and wake times are worked out."),
        Section(id: "rhythm", group: "nights", title: "Bedtime, wake and temperatures", keywords: "rhythm schedule plan nightly",
                intro: "Your nightly plan has its own screen."),
        Section(id: "notify-device", group: "notify", title: "On this phone", help: "notifications"),
        Section(id: "notify", group: "notify", title: "What to tell you", keywords: "notifications alerts which", help: "notifications",
                intro: "Pick what you hear about. Recommended: everything on, quiet while you sleep."),
        Section(id: "notify-where", group: "notify", title: "Where they're sent", help: "notifications", owner: true,
                intro: "The app, a browser, ntfy or Home Assistant. Set up once for the household."),
        Section(id: "phone", group: "devices", title: "From this phone", help: "devices",
                intro: "What this phone tells the bed: home or away, your next alarm, charging at the bedside."),
        Section(id: "watch", group: "devices", title: "Watch or ring", help: "wearables",
                intro: "Sleep stages, heart rate and skin temperature from what you wear."),
        Section(id: "sensors", group: "devices", title: "Sensors in the room", owner: true,
                intro: "Radar, bed scales, room temperature and other devices have their own page."),
        Section(id: "sharing", group: "home", title: "Sharing with your partner",
                intro: "What your partner may do to your side."),
        Section(id: "pets", group: "home", title: "Pets on the bed", owner: true,
                intro: "So a cat or dog isn't mistaken for someone in bed."),
        Section(id: "layout", group: "home", title: "Bed layouts", owner: true,
                intro: "How the bed is usually used, and what happens when someone stays over."),
        Section(id: "guest", group: "home", title: "Guest mode", help: "guest", owner: true,
                intro: "Run a side for a guest on a simple plan of its own."),
        Section(id: "hub", group: "home", title: "Bed hub"),
        Section(id: "care", group: "home", title: "Care"),
        Section(id: "people", group: "people", title: "Accounts and invites", help: "people", owner: true,
                intro: "Who can sign in, what each person's phone shows, and keys for other apps."),
        Section(id: "connections", group: "people", title: "Connections", help: "ha", owner: true,
                intro: "Home Assistant, the bedside dials, an AI model and data export have their own pages."),
        Section(id: "appearance", group: "app", title: "Appearance"),
        Section(id: "tonight", group: "app", title: "Tonight screen", help: "tonight"),
        Section(id: "account", group: "app", title: "Account"),
        Section(id: "updates", group: "app", title: "App version"),
        Section(id: "setup", group: "app", title: "First-time setup"),
        Section(id: "shortcuts", group: "app", title: "Siri & Shortcuts", keywords: "siri shortcut widget widgets lock screen control center voice",
                intro: "Reach your side of the bed without opening the app."),
    ]

    static let settings: [Setting] = [you, nights, notify, devices, home, people, app].flatMap { $0 }

    private static let you: [Setting] = [
        Setting(id: "name", section: "you", title: "Name",
                keywords: "rename call me"),
        Setting(id: "persona", section: "you", title: "How I sleep",
                keywords: "ember tide run hot run cold sleeper warm cool sleep style",
                help: "Run hot (Tide) or run cold (Ember) sets your colours and starting temperatures."),
        Setting(id: "color", section: "you", title: "Your colour",
                keywords: "colour color chart line dial theme"),
        Setting(id: "phone-owner", section: "you", title: "This phone belongs to", owner: true,
                keywords: "whose phone switch person showing the app as who am i"),
        Setting(id: "side", section: "side", title: "My side of the bed",
                keywords: "left right side which side bed half"),
        Setting(id: "side-check", section: "side", title: "Check sides with the bed",
                keywords: "test lie down confirm wrong side"),
        Setting(id: "side-swap", section: "side", title: "Swap sides",
                keywords: "switch sides partner move"),
        Setting(id: "orientation", section: "side", title: "Your bed calls its sides", owner: true,
                keywords: "orientation foot of the bed as you lie mirrored labels backwards"),
        Setting(id: "workdays", section: "week", title: "Work days",
                keywords: "weekdays weekend school days off schedule week monday friday"),
        Setting(id: "units", section: "units", title: "Units",
                keywords: "temperature fahrenheit celsius °f °c degrees"),
        Setting(id: "weight-units", section: "units", title: "Weights",
                keywords: "kg lb pounds kilograms weight units scale"),
        Setting(id: "clock", section: "units", title: "Clock",
                keywords: "24 hour 12 hour am pm time format"),
        Setting(id: "language", section: "units", title: "Assistant language",
                keywords: "language spanish french german translate ask reviews"),
    ]

    private static let nights: [Setting] = [
        Setting(id: "hot-flash", section: "flash", title: "Hot flash",
                keywords: "too hot sweating night sweats cool blast cold air menopause",
                help: "A quick blast of cooling, then it eases back to your plan."),
        Setting(id: "cold-flash", section: "flash", title: "Cold flash",
                keywords: "too cold freezing chilly warm blast heat",
                help: "A quick burst of warmth, then it eases back to your plan."),
        Setting(id: "autopilot", section: "autopilot", title: "Autopilot",
                keywords: "automatic learn adjust smart ai off suggest act mode self tuning"),
        Setting(id: "learning", section: "autopilot", title: "Learning your nights",
                keywords: "learning nights calibrate first week start now"),
        Setting(id: "suggestions", section: "autopilot", title: "Suggestions",
                keywords: "ideas how often daily weekly monthly cadence tips"),
        Setting(id: "max-change", section: "autopilot", title: "Biggest change from your rhythm",
                keywords: "limit maximum change degrees how much"),
        Setting(id: "floor", section: "autopilot", title: "Never below",
                keywords: "minimum lowest coldest floor limit"),
        Setting(id: "ceiling", section: "autopilot", title: "Never above",
                keywords: "maximum highest warmest ceiling limit"),
        Setting(id: "max-actions", section: "autopilot", title: "Changes per night, at most",
                keywords: "how many changes per night limit"),
        Setting(id: "ap-phases", section: "autopilot", title: "Parts of the night it can adjust",
                keywords: "phases wind-down fall asleep deep late night warm wake"),
        Setting(id: "min-gap", section: "autopilot", title: "Gap between changes",
                keywords: "wait between changes minutes apart"),
        Setting(id: "respect-manual", section: "autopilot", title: "Your own change wins for",
                keywords: "manual override hands off my change press"),
        Setting(id: "quiet-wake", section: "autopilot", title: "No changes this close to wake",
                keywords: "quiet before wake morning"),
        Setting(id: "recalibrate", section: "autopilot", title: "Learn again from scratch",
                keywords: "reset recalibrate start over forget relearn"),
        Setting(id: "ap-sensitivity", section: "autopilot", title: "Autopilot sensitivity", route: "/studio/autopilot",
                keywords: "sensitive how quickly react signals"),
        Setting(id: "ap-signals", section: "autopilot", title: "What Autopilot listens to", route: "/studio/autopilot",
                keywords: "signals restless heart rate skin room trust sources"),
        Setting(id: "ap-learn-nights", section: "autopilot", title: "Nights to learn first", route: "/studio/autopilot",
                keywords: "learning nights how many first week"),
        Setting(id: "ap-ai-review", section: "autopilot", title: "AI review of each night", route: "/studio/autopilot",
                keywords: "ai review every morning night story model"),
        Setting(id: "ap-suggest-manual", section: "autopilot", title: "Suggest adding my own night-time changes to the rhythm", route: "/studio/autopilot",
                keywords: "my changes learn from presses"),
        Setting(id: "ap-advanced", section: "autopilot", title: "Autopilot details and tuning", route: "/studio/autopilot",
                keywords: "trust sensitivity signals replay history decisions why advanced"),
        Setting(id: "trust", section: "sleepdata", title: "When the bed and your watch or ring disagree, trust",
                keywords: "trust watch ring bed accuracy which counts more"),
        Setting(id: "alarm", section: "sleepdata", title: "Wake with my phone's alarm",
                keywords: "alarm clock snooze wake up morning follow alarm"),
        Setting(id: "calendar-wake", section: "sleepdata", title: "Wake earlier for early events",
                keywords: "calendar meeting early event flight appointment"),
        Setting(id: "end-maker-session", section: "sleepdata", title: "End Orion's sleep tracking with my night",
                keywords: "orion stop end sleep tracking session recording still tracking stages morning results app"),
        Setting(id: "bed-stage-estimate", section: "sleepdata", title: "Show the bed's own sleep stage estimate",
                keywords: "sleep stages estimate bed deep light rem rough guide hide turn off orion watch ring"),
        Setting(id: "pet-questions", section: "sleepdata", title: "Ask me about the pet",
                keywords: "dog cat pet question was it the dog"),
        Setting(id: "in-bed-after", section: "sleepdata", title: "Lying down before the night starts",
                keywords: "start delay in bed minutes getting into bed"),
        Setting(id: "up-after", section: "sleepdata", title: "Out of bed before it counts as up",
                keywords: "bathroom break got up out of bed minutes"),
        Setting(id: "lie-in-up", section: "sleepdata", title: "Lying in: out of bed before your side turns off",
                keywords: "lie in lying in sleep in morning bathroom back in bed turn off minutes"),
        Setting(id: "bedtime", section: "rhythm", title: "Bedtime", route: "/rhythm",
                keywords: "go to bed sleep time schedule usually in bed"),
        Setting(id: "wake-time", section: "rhythm", title: "Wake time", route: "/rhythm",
                keywords: "wake up morning get up schedule alarm"),
        Setting(id: "temperatures", section: "rhythm", title: "Temperatures through the night", route: "/rhythm",
                keywords: "rhythm phases deep warm wake wind-down fall asleep late night schedule plan curve"),
        Setting(id: "precondition", section: "rhythm", title: "Pre-conditioning before bedtime", route: "/rhythm",
                keywords: "precool pre-cool preheat warm up cool down before bed ready"),
        Setting(id: "start-on-presence", section: "rhythm", title: "Start when I get into bed", route: "/rhythm",
                keywords: "presence start in bed sensor"),
        Setting(id: "weekend-rhythm", section: "rhythm", title: "Weekend rhythm", route: "/rhythm",
                keywords: "weekends days off different schedule saturday sunday"),
    ]

    private static let notify: [Setting] = [
        Setting(id: "push", section: "notify-device", title: "Notifications on this phone",
                keywords: "push allow permission android browser iphone web push not getting notifications"),
        Setting(id: "notify-morning", section: "notify", title: "A short morning summary",
                keywords: "morning report how did i sleep check-in"),
        Setting(id: "notify-away", section: "notify", title: "Pre-conditioning is due and I'm not home",
                keywords: "away not home precool wait"),
        Setting(id: "notify-empty", section: "notify", title: "My side is pre-conditioned but empty",
                keywords: "empty side evening"),
        Setting(id: "notify-left-on", section: "notify", title: "I turned my side on and left it empty",
                keywords: "left on forgot wasting energy"),
        Setting(id: "notify-not-started", section: "notify", title: "Ask to start my side if the bed isn't sure it's me",
                keywords: "start now not started presence"),
        Setting(id: "notify-review", section: "notify", title: "My night, reviewed",
                keywords: "review ai night story"),
        Setting(id: "notify-pet", section: "notify", title: "Was the pet on the bed?",
                keywords: "pet dog cat question"),
        Setting(id: "notify-problems", section: "notify", title: "Bed or sensor trouble",
                keywords: "problem error offline broken sensor bed unreachable"),
        Setting(id: "notify-hub", section: "notify", title: "Bed hub needs a look", owner: true,
                keywords: "hub fault water"),
        Setting(id: "notify-account", section: "notify", title: "A connected account needs signing in again",
                keywords: "oura withings sign in expired"),
        Setting(id: "notify-reach", section: "notify", title: "A phone stopped getting notifications", owner: true,
                keywords: "push failing delivery"),
        Setting(id: "notify-bridge", section: "notify", title: "The Home Assistant link is down", owner: true,
                keywords: "home assistant mqtt bridge offline"),
        Setting(id: "notify-storage", section: "notify", title: "The server is nearly out of space", owner: true,
                keywords: "disk storage full space"),
        Setting(id: "notify-wearable", section: "notify", title: "My watch or ring has gone quiet",
                keywords: "watch ring no data"),
        Setting(id: "notify-bed-silent", section: "notify", title: "The bed's sensors reported nothing all night",
                keywords: "no sensor data silent"),
        Setting(id: "notify-sensor", section: "notify", title: "A presence sensor keeps flipping or looks stuck", owner: true,
                keywords: "radar sensor flapping stuck"),
        Setting(id: "notify-target", section: "notify", title: "My side isn't reaching its temperature",
                keywords: "not reaching temperature too slow"),
        Setting(id: "notify-care", section: "notify", title: "Care reminders",
                keywords: "maintenance tablets clean reminder"),
        Setting(id: "quiet-hours", section: "notify", title: "Quiet while I sleep",
                keywords: "do not disturb dnd silent night quiet hours"),
        Setting(id: "notify-reminders", section: "notify", title: "Reminders and questions",
                keywords: "reminders evening not home left on empty start now pet"),
        Setting(id: "notify-trouble", section: "notify", title: "Problems",
                keywords: "problems trouble alerts errors offline"),
        Setting(id: "tone", section: "notify", title: "How it talks to you",
                keywords: "tone voice wording calm friendly cheeky personality"),
        Setting(id: "notify-where", section: "notify-where", title: "Where they're sent", owner: true,
                keywords: "ntfy home assistant webhook apprise push relay server public address delivery"),
    ]

    private static let devices: [Setting] = [
        Setting(id: "share-location", section: "phone", title: "Location",
                keywords: "gps home away distance on my way home"),
        Setting(id: "share-wifi", section: "phone", title: "Home Wi-Fi",
                keywords: "wifi network home"),
        Setting(id: "share-calendar", section: "phone", title: "Calendar on this phone",
                keywords: "calendar events late evening early start"),
        Setting(id: "share-alarm", section: "phone", title: "Next alarm",
                keywords: "alarm clock"),
        Setting(id: "share-charging", section: "phone", title: "Charging and bedtime mode",
                keywords: "charger plugged in do not disturb"),
        Setting(id: "share-watch", section: "phone", title: "Watch connected",
                keywords: "bluetooth paired watch"),
        Setting(id: "share-watch-hr", section: "phone", title: "Watch heart rate (live)",
                keywords: "heart rate wear os galaxy watch live"),
        Setting(id: "share-dial", section: "phone", title: "Bedside dial nearby",
                keywords: "dial bluetooth crowpanel"),
        Setting(id: "share-steps", section: "phone", title: "Steps",
                keywords: "steps walking pedometer"),
        Setting(id: "wifi-away", section: "phone", title: "Off the home Wi-Fi means away",
                keywords: "away travel vacation trip wifi"),
        Setting(id: "health-connect", section: "watch", title: "Watch or ring",
                keywords: "health connect samsung health google fit pixel watch fitbit apple watch oura garmin whoop withings wearable tracker"),
        Setting(id: "health-write", section: "watch", title: "Write to Apple Health",
                keywords: "apple health write export nights sleep stages heart rate breathing rate healthkit other apps"),
        Setting(id: "oura", section: "watch", title: "Oura ring, direct",
                keywords: "oura cloud ring"),
        Setting(id: "garmin", section: "watch", title: "Garmin, direct",
                keywords: "garmin hrv cloud"),
        Setting(id: "devices", section: "sensors", title: "Devices and calibration", route: "/studio/devices", owner: true,
                keywords: "sensor radar bed scale room temperature humidity calibration add device leak light"),
    ]

    private static let home: [Setting] = [
        Setting(id: "partner-flash", section: "sharing", title: "can start a hot or cold flash", label: "Partner can start a flash on my side",
                keywords: "partner wife husband spouse flash my side permission"),
        Setting(id: "partner-adjust", section: "sharing", title: "can change", label: "Partner can change my temperature",
                keywords: "partner wife husband spouse control my side temperature permission"),
        Setting(id: "pets", section: "pets", title: "Pets on the bed", owner: true,
                keywords: "dog cat pet weight ignore animal"),
        Setting(id: "layout", section: "layout", title: "Bed layouts", owner: true,
                keywords: "whole bed one sleeper just me single sleep alone both sides split partner staying over sleepover"),
        Setting(id: "layout-split", section: "layout", title: "When someone stays over", owner: true,
                keywords: "split other side off keep tracking own temperature back to whole bed morning"),
        Setting(id: "guest", section: "guest", title: "Guest mode", owner: true,
                keywords: "visitor guest friend family staying over spare"),
        Setting(id: "guest-page", section: "guest", title: "Guest mode page", route: "/studio/guest", owner: true,
                keywords: "guest schedule dial screen ends"),
        Setting(id: "hub", section: "hub", title: "Bed hub",
                keywords: "hub light fan water leak restart add water"),
        Setting(id: "care", section: "care", title: "Care",
                keywords: "maintenance filter tablets water clean reminder purification"),
    ]

    private static let people: [Setting] = [
        Setting(id: "accounts", section: "people", title: "Accounts", owner: true,
                keywords: "users sign in login accounts"),
        Setting(id: "invite", section: "people", title: "Invite", label: "Invite someone", owner: true,
                keywords: "invite partner add person link"),
        Setting(id: "phone-app-mode", section: "people", title: "Phone app", owner: true,
                keywords: "simple full app mode each phone"),
        Setting(id: "keys", section: "people", title: "Keys for other apps", owner: true,
                keywords: "api token key home assistant access key device key"),
        Setting(id: "integrations", section: "connections", title: "Integrations", route: "/studio/integrations", owner: true,
                keywords: "home assistant mqtt bedside dials cloud accounts esphome"),
        Setting(id: "ai-model", section: "connections", title: "AI model", route: "/studio/ai", owner: true,
                keywords: "llm ollama openai model local ai assistant"),
        Setting(id: "mcp", section: "connections", title: "Connect an AI app", route: "/studio/mcp",
                keywords: "mcp claude chatgpt assistant app"),
        Setting(id: "data", section: "connections", title: "Data export", route: "/studio/data",
                keywords: "export download csv backup delete my data privacy"),
    ]

    private static let app: [Setting] = [
        Setting(id: "theme", section: "appearance", title: "Light or dark",
                keywords: "dark mode light mode theme night automatic"),
        Setting(id: "open-on", section: "tonight", title: "Open on",
                keywords: "default view tonight opens both partner"),
        Setting(id: "night-screen-auto", section: "tonight", title: "Switch to the night screen once I'm in bed",
                keywords: "night screen automatic in bed simple screen dark minimal by default"),
        Setting(id: "night-red", section: "tonight", title: "Red text on the night screen",
                keywords: "red light dim night eyes"),
        Setting(id: "simple-app", section: "tonight", title: "Simple app",
                keywords: "simple easy basic fewer buttons"),
        Setting(id: "account", section: "account", title: "Account",
                keywords: "sign in signed in log out sign out"),
        Setting(id: "password", section: "account", title: "Change password",
                keywords: "password reset login"),
        Setting(id: "signed-in-devices", section: "account", title: "Signed-in devices",
                keywords: "devices sessions sign out everywhere"),
        Setting(id: "delete-account", section: "account", title: "Delete account",
                keywords: "delete remove close my account erase my data nights privacy leave"),
        Setting(id: "app-version", section: "updates", title: "App version",
                keywords: "update upgrade version apk new release"),
        Setting(id: "move-in", section: "setup", title: "I'm moving from my phone",
                keywords: "without a server move import bring nights code phone only transfer"),
        Setting(id: "setup-again", section: "setup", title: "Run first-time setup again",
                keywords: "welcome onboarding restart setup questions start over"),
    ]
}

// MARK: Finding one

extension SettingsCatalog {
    static func section(_ id: String) -> Section? { sections.first { $0.id == id } }
    static func setting(_ id: String) -> Setting? { settings.first { $0.id == id } }

    /// Older names that notifications and other screens already link to.
    private static let aliases = ["workdays": "week", "wearable": "watch", "health": "watch", "webpush": "notify-device",
                                  "notifications": "notify", "appear": "appearance"]

    /// What a name points at: a page of Settings (and one row on it), or a place outside Settings.
    enum Target: Equatable {
        case page(section: String, setting: String?)
        case elsewhere(String)
    }

    static func resolve(_ name: String) -> Target? {
        let id = aliases[name] ?? name
        if let s = setting(id) {
            if let route = s.route { return .elsewhere(route) }
            return .page(section: s.section, setting: s.id)
        }
        guard let s = section(id) else { return nil }
        return s.id == "rhythm" ? .elsewhere("/rhythm") : .page(section: s.id, setting: nil)
    }

    /// The part of a page, closed until it is asked for, that holds a setting: opened before the page is shown.
    static func fold(of setting: String) -> String? {
        switch setting {
        case "max-change", "floor", "ceiling", "max-actions", "ap-phases", "min-gap", "respect-manual", "quiet-wake":
            return "settings.autopilot.limits"
        case "in-bed-after", "up-after", "lie-in-up": return "settings.sleepdata.timings"
        case "oura", "garmin": return "settings.\(setting)"
        case "health-write": return "health.write"
        case "notify-reminders", "notify-trouble", "notify-care", "notify-where", "notify-device": return nil
        default: return setting.hasPrefix("notify-") ? "settings.notify.each" : nil
        }
    }

    /// Whether this person sees it at all, so the search never offers something that is not there for them.
    static func visible(_ s: Setting, owner: Bool) -> Bool {
        (owner || !s.owner) && (owner || section(s.section)?.owner != true)
    }
}
