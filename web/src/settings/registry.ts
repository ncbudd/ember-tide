/**
 * Every setting in one list: what it's called, which group and section of the Settings page it lives in, other words
 * people might type for it, and a line of help. Settings search, "did you mean", links from other pages
 * (SettingLink) and the jump-and-highlight all read this, so a setting is found the same way everywhere.
 *
 * `title` is the words on the row itself: a jump highlights the row whose text starts with it. Entries with `route`
 * live on another page (the Rhythm editor, Devices…); search lists them and opens that page.
 *
 * Keep it in step with the page: a new row on the Settings page gets an entry here (docs/settings-map.md is the long
 * version, with who may change what).
 */

export type GroupId = "you" | "nights" | "notify" | "devices" | "home" | "people" | "app";

export interface Group { id: GroupId; title: string; blurb: string }

export interface Section {
  id: string;
  group: GroupId;
  title: string;
  /** other words for search */
  keywords?: string;
  /** one plain sentence at the top of the section */
  intro?: string;
  /** the same, in the app without a server */
  introSolo?: string;
  /** Studio → Help anchor for "Learn more" */
  help?: string;
  owner?: boolean;
  /** only in the Android app / only outside it / only on the phone (not in Studio) */
  app?: boolean; web?: boolean; phone?: boolean;
  /** only in the phone app that runs without a server */
  solo?: boolean;
}

/** What needs a server, a second person's phone or other devices: not shown in the app that runs without one. */
export const NOT_SOLO = new Set(["notify", "devices", "people", "side", "notify-device", "notify-where", "phone", "watch", "sensors", "sharing", "layout",
  "guest", "connections", "account", "updates", "setup", "phone-owner", "language", "trust", "alarm", "calendar-wake", "open-on", "end-maker-session"]);
/** What is about noticing someone in bed: left out in that app when the bed can't. */
export const NEEDS_FEELING = new Set(["sleepdata", "pets", "pet-questions", "bed-stage-estimate", "in-bed-after", "up-after", "lie-in-up", "weight-units"]);

export interface Setting {
  id: string;
  section: string;
  title: string;
  /** how it reads in search results, when the row's own words need context */
  label?: string;
  keywords?: string;
  help?: string;
  /** what we recommend, in words ("On", "3 min") */
  rec?: string;
  /** lives on another page: where the phone and Studio open it */
  route?: { phone?: string; studio: string };
  owner?: boolean;
  app?: boolean; web?: boolean; phone?: boolean;
}

export const GROUPS: Group[] = [
  { id: "you", title: "You", blurb: "Name, side of the bed, work days and units" },
  { id: "nights", title: "Your nights", blurb: "Flashes, Autopilot and how your nights are read" },
  { id: "notify", title: "Notifications", blurb: "What you're told, when, and how it's worded" },
  { id: "devices", title: "Phone, watch and health", blurb: "What your phone and watch or ring share" },
  { id: "home", title: "Home", blurb: "Sharing with your partner, pets, guests, the bed hub and care" },
  { id: "people", title: "People and access", blurb: "Accounts, invites and connections to other apps" },
  { id: "app", title: "App", blurb: "Appearance, the Tonight screen, your account and updates" },
];

export const SECTIONS: Section[] = [
  { id: "you", group: "you", title: "About you", intro: "Your name and colour show on every screen and on the bedside dial.", introSolo: "" },
  { id: "side", group: "you", title: "Side of the bed", intro: "Left and right as you lie in bed.", help: "people" },
  { id: "week", group: "you", title: "Work days", intro: "Your work-night and day-off rhythms follow these days." },
  { id: "units", group: "you", title: "Units and language" },

  { id: "flash", group: "nights", title: "Hot and cold flashes", intro: "What the flash buttons do on your side: on the phone, the bedside dial, the watch and Home Assistant.", introSolo: "What the two flash buttons do.", help: "tonight" },
  { id: "autopilot", group: "nights", title: "Autopilot", intro: "Autopilot learns your normal nights and suggests, or makes, small changes within the limits you set.", help: "autopilot" },
  { id: "sleepdata", group: "nights", title: "Sleep data", intro: "How your in-bed, asleep and wake times are worked out.", help: "night" },
  { id: "rhythm", group: "nights", title: "Bedtime, wake and temperatures", keywords: "rhythm schedule plan nightly", intro: "Your nightly plan has its own screen." },

  { id: "notify-device", group: "notify", title: "On this phone", help: "notifications", phone: true },
  { id: "notify", group: "notify", title: "What to tell you", keywords: "notifications alerts which", intro: "Pick what you hear about. Recommended: everything on, quiet while you sleep.", help: "notifications" },
  { id: "notify-where", group: "notify", title: "Where they're sent", intro: "The app, a browser, ntfy or Home Assistant. Set up once for the household.", owner: true, help: "notifications" },

  { id: "phone", group: "devices", title: "From this phone", intro: "What this phone tells the bed: home or away, your next alarm, charging at the bedside.", app: true, help: "devices" },
  { id: "watch", group: "devices", title: "Watch or ring", intro: "Sleep stages, heart rate and skin temperature from what you wear.", help: "wearables" },
  { id: "sensors", group: "devices", title: "Sensors in the room", intro: "Radar, bed scales, room temperature and other devices have their own page.", owner: true },

  { id: "sharing", group: "home", title: "Sharing with your partner", intro: "What your partner may do to your side." },
  { id: "pets", group: "home", title: "Pets on the bed", intro: "So a cat or dog isn't mistaken for someone in bed.", owner: true },
  { id: "layout", group: "home", title: "Bed layouts", intro: "How the bed is usually used, and what happens when someone stays over.", owner: true },
  { id: "guest", group: "home", title: "Guest mode", intro: "Run a side for a guest on a simple plan of its own.", owner: true, help: "guest" },
  { id: "orion", group: "home", title: "Your bed", keywords: "orion sleepme dock pod free-sleep bedjet ooler home assistant bluetooth sign in key token address give back stop account practice charger move to a server", intro: "How this phone looks after your bed.", solo: true },
  { id: "hub", group: "home", title: "Bed hub" },
  { id: "care", group: "home", title: "Care" },

  { id: "people", group: "people", title: "Accounts and invites", intro: "Who can sign in, what each person's phone shows, and keys for other apps.", owner: true, help: "people" },
  { id: "connections", group: "people", title: "Connections", intro: "Home Assistant, the bedside dials, an AI model and data export have their own pages.", owner: true, help: "ha" },

  { id: "appearance", group: "app", title: "Appearance" },
  { id: "tonight", group: "app", title: "Tonight screen", help: "tonight" },
  { id: "account", group: "app", title: "Account" },
  { id: "updates", group: "app", title: "App version", app: true },
  { id: "setup", group: "app", title: "First-time setup" },
];

const RHYTHM = { phone: "/rhythm", studio: "/studio/rhythm" };

export const SETTINGS: Setting[] = [
  // You
  { id: "name", section: "you", title: "Name", keywords: "rename call me" },
  { id: "persona", section: "you", title: "How I sleep", keywords: "ember tide run hot run cold sleeper warm cool sleep style", help: "Run hot (Tide) or run cold (Ember) sets your colours and starting temperatures." },
  { id: "color", section: "you", title: "Your colour", keywords: "colour color chart line dial theme" },
  { id: "phone-owner", section: "you", title: "This phone belongs to", keywords: "whose phone switch person showing the app as who am i", phone: true, owner: true },
  { id: "side", section: "side", title: "My side of the bed", keywords: "left right side which side bed half" },
  { id: "side-check", section: "side", title: "Check sides with the bed", keywords: "test lie down confirm wrong side" },
  { id: "side-swap", section: "side", title: "Swap sides", keywords: "switch sides partner move" },
  { id: "orientation", section: "side", title: "Your bed calls its sides", keywords: "orientation foot of the bed as you lie mirrored labels backwards", owner: true },
  { id: "workdays", section: "week", title: "Work days", keywords: "weekdays weekend school days off schedule week monday friday" },
  { id: "units", section: "units", title: "Units", keywords: "temperature fahrenheit celsius °f °c degrees" },
  { id: "weight-units", section: "units", title: "Weights", keywords: "kg lb pounds kilograms weight units scale" },
  { id: "clock", section: "units", title: "Clock", keywords: "24 hour 12 hour am pm time format" },
  { id: "language", section: "units", title: "Assistant language", keywords: "language spanish french german translate ask reviews" },
  { id: "timezone", section: "units", title: "Time zone", keywords: "timezone tz ET_TZ", web: true },
  { id: "seasons", section: "units", title: "Seasons", keywords: "hemisphere winter summer southern northern tropics", web: true },

  // Your nights
  { id: "hot-flash", section: "flash", title: "Hot flash", keywords: "too hot sweating night sweats cool blast cold air menopause", help: "A quick blast of cooling, then it eases back to your plan." },
  { id: "cold-flash", section: "flash", title: "Cold flash", keywords: "too cold freezing chilly warm blast heat", help: "A quick burst of warmth, then it eases back to your plan." },
  { id: "autopilot", section: "autopilot", title: "Autopilot", keywords: "automatic learn adjust smart ai off suggest act mode self tuning", rec: "Suggest" },
  { id: "learning", section: "autopilot", title: "Learning your nights", keywords: "learning nights calibrate first week start now" },
  { id: "suggestions", section: "autopilot", title: "Suggestions", keywords: "ideas how often daily weekly monthly cadence tips", rec: "Daily" },
  { id: "max-change", section: "autopilot", title: "Biggest change from your rhythm", keywords: "limit maximum change degrees how much" },
  { id: "floor", section: "autopilot", title: "Never below", keywords: "minimum lowest coldest floor limit" },
  { id: "ceiling", section: "autopilot", title: "Never above", keywords: "maximum highest warmest ceiling limit" },
  { id: "max-actions", section: "autopilot", title: "Changes per night, at most", keywords: "how many changes per night limit" },
  { id: "ap-phases", section: "autopilot", title: "Parts of the night it can adjust", keywords: "phases wind-down fall asleep deep late night warm wake", rec: "Fall asleep, deep and late night" },
  { id: "min-gap", section: "autopilot", title: "Gap between changes", keywords: "wait between changes minutes apart", rec: "20 min" },
  { id: "respect-manual", section: "autopilot", title: "Your own change wins for", keywords: "manual override hands off my change press", rec: "30 min" },
  { id: "quiet-wake", section: "autopilot", title: "No changes this close to wake", keywords: "quiet before wake morning" },
  { id: "recalibrate", section: "autopilot", title: "Learn again from scratch", keywords: "reset recalibrate start over forget relearn" },
  { id: "ap-sensitivity", section: "autopilot", title: "Autopilot sensitivity", keywords: "sensitive how quickly react signals", route: { studio: "/studio/autopilot" } },
  { id: "ap-signals", section: "autopilot", title: "What Autopilot listens to", keywords: "signals restless heart rate skin room trust sources", route: { studio: "/studio/autopilot" } },
  { id: "ap-learn-nights", section: "autopilot", title: "Nights to learn first", keywords: "learning nights how many first week", route: { studio: "/studio/autopilot" } },
  { id: "ap-ai-review", section: "autopilot", title: "AI review of each night", keywords: "ai review every morning night story model", route: { studio: "/studio/autopilot" } },
  { id: "ap-suggest-manual", section: "autopilot", title: "Suggest adding my own night-time changes to the rhythm", keywords: "my changes learn from presses", route: { studio: "/studio/autopilot" } },
  { id: "ap-advanced", section: "autopilot", title: "Autopilot details and tuning", keywords: "trust sensitivity signals replay history decisions why advanced", route: { studio: "/studio/autopilot" } },
  { id: "trust", section: "sleepdata", title: "When the bed and your watch or ring disagree, trust", keywords: "trust watch ring bed accuracy which counts more", rec: "Watch or ring" },
  { id: "alarm", section: "sleepdata", title: "Wake with my phone's alarm", keywords: "alarm clock snooze wake up morning follow alarm", rec: "On" },
  { id: "calendar-wake", section: "sleepdata", title: "Wake earlier for early events", keywords: "calendar meeting early event flight appointment", rec: "On" },
  { id: "end-maker-session", section: "sleepdata", title: "End Orion's sleep tracking with my night", keywords: "orion stop end sleep tracking session recording still tracking stages morning results app", rec: "Off" },
  { id: "bed-stage-estimate", section: "sleepdata", title: "Show the bed's own sleep stage estimate", keywords: "sleep stages estimate bed deep light rem rough guide hide turn off orion watch ring", rec: "On" },
  { id: "pet-questions", section: "sleepdata", title: "Ask me about the pet", keywords: "dog cat pet question was it the dog" },
  { id: "in-bed-after", section: "sleepdata", title: "Lying down before the night starts", keywords: "start delay in bed minutes getting into bed", rec: "3 min" },
  { id: "up-after", section: "sleepdata", title: "Out of bed before it counts as up", keywords: "bathroom break got up out of bed minutes", rec: "3 min" },
  { id: "lie-in-up", section: "sleepdata", title: "Lying in: out of bed before your side turns off", keywords: "lie in lying in sleep in morning bathroom back in bed turn off minutes", rec: "3 min" },
  { id: "bedtime", section: "rhythm", title: "Bedtime", keywords: "go to bed sleep time schedule usually in bed", route: RHYTHM },
  { id: "wake-time", section: "rhythm", title: "Wake time", keywords: "wake up morning get up schedule alarm", route: RHYTHM },
  { id: "temperatures", section: "rhythm", title: "Temperatures through the night", keywords: "rhythm phases deep warm wake wind-down fall asleep late night schedule plan curve", route: RHYTHM },
  { id: "precondition", section: "rhythm", title: "Pre-conditioning before bedtime", keywords: "precool pre-cool preheat warm up cool down before bed ready", route: RHYTHM },
  { id: "start-on-presence", section: "rhythm", title: "Start when I get into bed", keywords: "presence start in bed sensor", route: RHYTHM },
  { id: "weekend-rhythm", section: "rhythm", title: "Weekend rhythm", keywords: "weekends days off different schedule saturday sunday", route: RHYTHM },

  // Notifications
  { id: "push", section: "notify-device", title: "Notifications on this phone", keywords: "push allow permission android browser iphone web push not getting notifications" },
  { id: "notify-morning", section: "notify", title: "A short morning summary", keywords: "morning report how did i sleep check-in", rec: "On" },
  { id: "notify-away", section: "notify", title: "Pre-conditioning is due and I'm not home", keywords: "away not home precool wait", rec: "On" },
  { id: "notify-empty", section: "notify", title: "My side is pre-conditioned but empty", keywords: "empty side evening", rec: "On" },
  { id: "notify-left-on", section: "notify", title: "I turned my side on and left it empty", keywords: "left on forgot wasting energy", rec: "On" },
  { id: "notify-not-started", section: "notify", title: "Ask to start my side if the bed isn't sure it's me", keywords: "start now not started presence", rec: "On" },
  { id: "notify-review", section: "notify", title: "My night, reviewed", keywords: "review ai night story" },
  { id: "notify-pet", section: "notify", title: "Was the pet on the bed?", keywords: "pet dog cat question" },
  { id: "notify-problems", section: "notify", title: "Bed or sensor trouble", keywords: "problem error offline broken sensor bed unreachable", rec: "On" },
  { id: "notify-hub", section: "notify", title: "Bed hub needs a look", keywords: "hub fault water", owner: true },
  { id: "notify-account", section: "notify", title: "A connected account needs signing in again", keywords: "oura withings sign in expired" },
  { id: "notify-reach", section: "notify", title: "A phone stopped getting notifications", keywords: "push failing delivery", owner: true },
  { id: "notify-bridge", section: "notify", title: "The Home Assistant link is down", keywords: "home assistant mqtt bridge offline", owner: true },
  { id: "notify-storage", section: "notify", title: "The server is nearly out of space", keywords: "disk storage full space", owner: true },
  { id: "notify-wearable", section: "notify", title: "My watch or ring has gone quiet", keywords: "watch ring no data" },
  { id: "notify-bed-silent", section: "notify", title: "The bed's sensors reported nothing all night", keywords: "no sensor data silent" },
  { id: "notify-sensor", section: "notify", title: "A presence sensor keeps flipping or looks stuck", keywords: "radar sensor flapping stuck", owner: true },
  { id: "notify-target", section: "notify", title: "My side isn't reaching its temperature", keywords: "not reaching temperature too slow", rec: "On" },
  { id: "notify-care", section: "notify", title: "Care reminders", keywords: "maintenance tablets clean reminder" },
  { id: "quiet-hours", section: "notify", title: "Quiet while I sleep", keywords: "do not disturb dnd silent night quiet hours", rec: "On" },
  { id: "notify-reminders", section: "notify", title: "Reminders and questions", keywords: "reminders evening not home left on empty start now pet" },
  { id: "notify-trouble", section: "notify", title: "Problems", keywords: "problems trouble alerts errors offline" },
  { id: "tone", section: "notify", title: "How it talks to you", keywords: "tone voice wording calm friendly cheeky personality" },
  { id: "notify-where", section: "notify-where", title: "Where they're sent", keywords: "ntfy home assistant webhook apprise push relay server public address delivery", owner: true },

  // Phone, watch and health
  { id: "share-location", section: "phone", title: "Location", keywords: "gps home away distance on my way home", app: true },
  { id: "share-wifi", section: "phone", title: "Home Wi-Fi", keywords: "wifi network home", app: true },
  { id: "share-calendar", section: "phone", title: "Calendar on this phone", keywords: "calendar events late evening early start", app: true },
  { id: "share-alarm", section: "phone", title: "Next alarm", keywords: "alarm clock", app: true },
  { id: "share-charging", section: "phone", title: "Charging and bedtime mode", keywords: "charger plugged in do not disturb", app: true },
  { id: "share-watch", section: "phone", title: "Watch connected", keywords: "bluetooth paired watch", app: true },
  { id: "share-watch-hr", section: "phone", title: "Watch heart rate (live)", keywords: "heart rate wear os galaxy watch live", app: true },
  { id: "share-dial", section: "phone", title: "Bedside dial nearby", keywords: "dial bluetooth crowpanel", app: true },
  { id: "share-steps", section: "phone", title: "Steps", keywords: "steps walking pedometer", app: true },
  { id: "wifi-away", section: "phone", title: "Off the home Wi-Fi means away", keywords: "away travel vacation trip wifi", app: true, rec: "On" },
  { id: "health-connect", section: "watch", title: "Watch or ring", keywords: "health connect samsung health google fit pixel watch fitbit apple watch oura garmin whoop withings wearable tracker" },
  { id: "health-write", section: "watch", title: "Write to Health Connect", keywords: "write export health connect orion sleep stages heart rate google fit fitbit samsung health", app: true,
    help: "Puts your nights into Health Connect for other health apps: sleep, heart rate and breathing rate, each from the source you pick. Off until you turn it on." },
  { id: "oura", section: "watch", title: "Oura ring, direct", keywords: "oura cloud ring", app: true },
  { id: "garmin", section: "watch", title: "Garmin, direct", keywords: "garmin hrv cloud", app: true },
  { id: "devices", section: "sensors", title: "Devices and calibration", keywords: "sensor radar bed scale room temperature humidity calibration add device leak light", route: { studio: "/studio/devices" }, owner: true },

  // Home
  { id: "partner-flash", section: "sharing", title: "can start a hot or cold flash", label: "Partner can start a flash on my side", keywords: "partner wife husband spouse flash my side permission" },
  { id: "partner-adjust", section: "sharing", title: "can change", label: "Partner can change my temperature", keywords: "partner wife husband spouse control my side temperature permission" },
  { id: "pets", section: "pets", title: "Pets on the bed", keywords: "dog cat pet weight ignore animal", owner: true },
  { id: "layout", section: "layout", title: "Bed layouts", keywords: "whole bed one sleeper just me single sleep alone both sides split partner staying over sleepover", owner: true },
  { id: "layout-split", section: "layout", title: "When someone stays over", keywords: "split other side off keep tracking own temperature back to whole bed morning", owner: true },
  { id: "guest", section: "guest", title: "Guest mode", keywords: "visitor guest friend family staying over spare", owner: true },
  { id: "guest-page", section: "guest", title: "Guest mode page", keywords: "guest schedule dial screen ends", route: { studio: "/studio/guest" }, owner: true },
  { id: "hub", section: "hub", title: "Bed hub", keywords: "hub light fan water leak restart add water" },
  { id: "care", section: "care", title: "Care", keywords: "maintenance filter tablets water clean reminder purification" },

  // People and access
  { id: "accounts", section: "people", title: "Accounts", keywords: "users sign in login accounts", owner: true },
  { id: "invite", section: "people", title: "Invite", label: "Invite someone", keywords: "invite partner add person link", owner: true },
  { id: "phone-app-mode", section: "people", title: "Phone app", keywords: "simple full app mode each phone", owner: true },
  { id: "keys", section: "people", title: "Keys for other apps", keywords: "api token key home assistant access key device key", owner: true },
  { id: "integrations", section: "connections", title: "Integrations", keywords: "home assistant mqtt bedside dials cloud accounts esphome", route: { studio: "/studio/integrations" }, owner: true },
  { id: "ai-model", section: "connections", title: "AI model", keywords: "llm ollama openai model local ai assistant", route: { studio: "/studio/ai" }, owner: true },
  { id: "mcp", section: "connections", title: "Connect an AI app", keywords: "mcp claude chatgpt assistant app", route: { studio: "/studio/mcp" } },
  { id: "data", section: "connections", title: "Data export", keywords: "export download csv backup delete my data privacy", route: { studio: "/studio/data" } },

  // App
  { id: "theme", section: "appearance", title: "Light or dark", keywords: "dark mode light mode theme night automatic" },
  { id: "keyboard", section: "appearance", title: "Keyboard layout", keywords: "keyboard minimal phone compact hardware keys" },
  { id: "open-on", section: "tonight", title: "Open on", keywords: "default view tonight opens both partner" },
  { id: "night-screen-auto", section: "tonight", title: "Switch to the night screen once I'm in bed", keywords: "night screen automatic in bed simple screen dark minimal by default" },
  { id: "night-red", section: "tonight", title: "Red text on the night screen", keywords: "red light dim night eyes" },
  { id: "simple-app", section: "tonight", title: "Simple app", keywords: "simple easy basic fewer buttons" },
  { id: "account", section: "account", title: "Account", keywords: "sign in signed in log out sign out" },
  { id: "password", section: "account", title: "Change password", keywords: "password reset login" },
  { id: "signed-in-devices", section: "account", title: "Signed-in devices", keywords: "devices sessions sign out everywhere" },
  { id: "delete-account", section: "account", title: "Delete account", keywords: "delete remove close my account erase my data nights privacy leave" },
  { id: "app-version", section: "updates", title: "App version", keywords: "update upgrade version apk new release", app: true },
  { id: "move-in", section: "setup", title: "I'm moving from my phone", keywords: "without a server move import bring nights code phone only transfer" },
  { id: "setup-again", section: "setup", title: "Run first-time setup again", keywords: "welcome onboarding restart setup questions start over" },
];

export const sectionById = (id: string) => SECTIONS.find(s => s.id === id);
export const settingById = (id: string) => SETTINGS.find(s => s.id === id);

/** Old anchors that notifications and other pages already link to. */
const ALIASES: Record<string, string> = { workdays: "week", wearable: "watch", health: "watch", webpush: "notify-device", notifications: "notify", appear: "appearance" };

/** What a #hash points at: a setting (and its section) or a whole section. */
export function resolveHash(hash: string): { section: Section; setting?: Setting } | null {
  const raw = decodeURIComponent(hash.replace(/^#/, ""));
  if (!raw) return null;
  const id = ALIASES[raw] ?? raw;
  const st = settingById(id);
  if (st && !st.route) { const sec = sectionById(st.section); return sec ? { section: sec, setting: st } : null; }
  const sec = sectionById(id);
  return sec ? { section: sec } : null;
}

export type Surface = "phone" | "studio";

/** The link to a setting (or section) from anywhere: the one Settings page with its #anchor, or the page it lives on. */
export function settingHref(id: string, surface: Surface): string {
  const st = settingById(id);
  if (st?.route) return surface === "studio" ? st.route.studio : st.route.phone ?? st.route.studio;
  return `${surface === "studio" ? "/studio/settings" : "/settings"}#${id}`;
}

export interface Who { owner: boolean; app: boolean; studio?: boolean; solo?: boolean; /** without a server: what is left out (useLeftOut) */ out?: (id: string) => boolean }

/** Who can see an entry, so search never offers something that isn't on the page for them. */
export function visible(x: { id?: string; owner?: boolean; app?: boolean; web?: boolean; phone?: boolean; solo?: boolean; section?: string }, ctx: Who): boolean {
  if (ctx.solo ? !!ctx.out?.(x.id ?? "") || ("route" in x && !!(x as Setting).route && !(x as Setting).route!.phone) : x.solo) return false;
  if (x.owner && !ctx.owner) return false;
  if (x.phone && ctx.studio) return false;
  if (x.app && !ctx.app) return false;
  if (x.web && ctx.app) return false;
  if (x.section) { const s = sectionById(x.section); if (s && !visible(s, ctx)) return false; }
  return true;
}
