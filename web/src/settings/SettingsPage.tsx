import { type ReactNode, useEffect, useRef, useState } from "react";
import { Link } from "react-router-dom";
import { api, isApp } from "../api";
import { useApp } from "../ctx";
import { useAuth } from "../auth";
import Fold, { FoldLock, FoldSearch } from "../components/Fold";
import Sheet from "../components/Sheet";
import Tip from "../components/Tip";
import BedSidePicker, { BedOrientation, peopleHalves, type Side, SideCheck, sideLower, sideTitle, useBedFromFoot } from "../components/BedSidePicker";
import { notifyOnCount, notifyTotal, NotifyToggles, TonePicker } from "../components/NotifyPrefs";
import { AppearancePicker, appearanceShort, ClockPick, ColorSwatches, LanguagePick, PERSONA_TIP, PersonaPicker, RegionRows, SharingRows, sharingSummary, SimpleScreenRows, TempUnits, WeightUnits } from "../components/PersonPrefs";
import { FlashBlock, flashSummary, minFmt, Steps, TempSteps } from "../components/FlashPrefs";
import WorkDays, { workDaysText } from "../components/WorkDays";
import LeftOutNights from "../components/LeftOutNights";
import PetsEditor from "../components/PetsEditor";
import { GuestStart } from "../components/GuestCard";
import { BedLayoutEditor, layoutSummary } from "../components/BedLayout";
import { HubCard } from "../components/HubControls";
import { CareFold } from "../components/Care";
import { SleepDataRows, sleepDataSummary } from "../screens/SettingsSleep";
import { SettingsWearable, SettingsWebPush, SetupAgain } from "../screens/SettingsExtras";
import PhoneNotifications from "../screens/PhoneNotifications";
import PhoneSources from "../screens/PhoneSources";
import HealthConnect from "../screens/HealthConnect";
import Account from "../screens/Account";
import { AppVersion, KeyboardLayout, PhoneShares } from "./extras";
import { colorKey, COLORS, cToF, h12, limitPhaseNote, personaColor, weightUnit } from "../format";
import type { Learning, PersonSettings, PersonView } from "../types";
import { SoloSettings, useLeftOut, useSolo } from "../solo";
import { GROUPS, type GroupId, sectionById, type Surface, settingHref } from "./registry";
import SearchBox from "./SearchBox";
import Suggested from "./Suggested";
import { useSettingJump, useSettingsFilter } from "./jump";
import { sectionHidden, settingsReadable } from "./lock";
import { ofNights, watchesAgain } from "../learnWords";
// the Studio pages the owner sets up once, shown inside Settings in Studio
import NotifyWhere from "../studio/Notifications";
import Access from "../studio/Access";

const AP_PHASES = [["wind_down", "Wind-down"], ["fall_asleep", "Fall asleep"], ["deep", "Deep"], ["late", "Late night"], ["wake", "Warm wake"]] as const;
const AP_REC = ["fall_asleep", "deep", "late"];
const DAY = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];

/**
 * The one Settings page: the same groups, sections, words and order on the phone (Settings) and in Studio
 * (Settings). Every setting is in registry.ts, which search, "did you mean", the jump-and-highlight and links from
 * other pages (SettingLink) read. Each section is a Fold with a one-line summary, wrapped in [data-section] so links
 * and search can find it.
 *
 * Saving: every change saves on its own (PATCH /api/people/{pid}/settings with just that change); what you just
 * changed shows at once while the live snapshot catches up. Name, Ember / Tide and side go through PUT …/profile.
 * The server checks who may change what.
 */
export default function SettingsPage({ surface }: { surface: Surface }) {
  const { snap, me: viewer, setMe, say, act } = useApp();
  const auth = useAuth();
  useBedFromFoot();
  const studio = surface === "studio";
  const app = isApp() && !studio;
  const owner = !auth.state.enabled || auth.isOwner;
  const readOnly = auth.state.enabled && auth.me?.role === "viewer";

  // whose settings: the phone shows its own person; in Studio the owner can pick (sign-in off: anyone can)
  const own = auth.state.enabled ? auth.me?.person ?? viewer?.id ?? null : viewer?.id ?? null;
  const [pid, setPid] = useState<string | null>(null);
  const person: PersonView | undefined = studio
    ? snap?.people.find(p => p.id === (pid ?? own)) ?? snap?.people.find(p => p.id === own) ?? snap?.people[0]
    : viewer ?? undefined;

  // what you just changed, shown at once while the live snapshot catches up (cleared a few seconds after saving)
  const [over, setOver] = useState<Partial<PersonSettings>>({});
  const [status, setStatus] = useState<string | null>(null);
  const statusTimer = useRef<number>();
  useEffect(() => setOver({}), [person?.id]);
  const flashStatus = (m: string) => { setStatus(m); window.clearTimeout(statusTimer.current); statusTimer.current = window.setTimeout(() => setStatus(null), 1600); };
  const save = async (patch: Partial<PersonSettings>) => {
    if (!person) return;
    setOver(o => ({ ...o, ...patch }));
    setStatus("Saving…");
    try {
      await api.patch(`/api/people/${person.id}/settings`, patch);
      flashStatus("Saved");
      window.setTimeout(() => setOver(o => {
        const n = { ...o };
        for (const k of Object.keys(patch) as (keyof PersonSettings)[]) if (n[k] === patch[k]) delete n[k];
        return n;
      }), 4000);
    } catch (e) {
      setStatus(null);
      say(`Couldn't save: ${(e as Error).message}`);           // a toast, so it shows wherever you've scrolled to
      setOver(o => { const n = { ...o }; for (const k of Object.keys(patch) as (keyof PersonSettings)[]) delete n[k]; return n; });
    }
  };
  const profile = async (body: { name?: string; persona?: string; zone?: string }, done = "Saved") => {
    if (!person) return;
    try { await api.put(`/api/people/${person.id}/profile`, body); flashStatus(done); } catch (e) { say(`Couldn't save: ${(e as Error).message}`); }
  };

  const [learning, setLearning] = useState<Learning | null>(null);
  const ap0 = person?.settings.autopilot;
  useEffect(() => {
    if (!person) return;
    api.get<{ learning?: Learning }>(`/api/people/${person.id}/autopilot`).then(r => setLearning(r.learning ?? null)).catch(() => setLearning(null));
  }, [person?.id, ap0?.learn_skip, ap0?.learn_nights, ap0?.mode]);

  // search: the box's text, and what the page narrows to (the words, or the corrected ones, plus sections found by name)
  const [query, setQuery] = useState("");
  const [filter, setFilter] = useState<{ words: string; sections: Set<string> }>({ words: "", sections: new Set() });
  const flow = useRef<HTMLDivElement>(null);
  const found = useSettingsFilter(flow, filter.words, filter.sections);
  useSettingJump(flow, !!person);

  if (!snap || !person) return null;
  if (!settingsReadable(person.settings)) return (          // an account that can only look, on someone's side
    <div className={`settings${studio ? " settings-studio" : " screen"}`}>
      <div className="row set-top"><div><h1 className="set-h">Settings</h1></div></div>
      <div className="box mute" role="note">This account can look but not change anything. {person.name}'s settings are their own, so they aren't shown here.</div>
      {auth.state.enabled && <div className="settings-flow"><div data-section="account"><Account /></div></div>}
    </div>
  );
  const s: PersonSettings = { ...person.settings, ...over };
  const partner = snap.people.find(p => p.id !== person.id);
  const mine = person.id === own;
  const solo = !!useSolo();
  const out = useLeftOut();
  const ctx = { owner, app, studio, solo, out };
  const searching = !!filter.words.trim();
  const u = s.units;

  const title = studio && !mine && owner && auth.state.enabled ? `${person.name}'s settings` : "Settings";
  const groupsShown = GROUPS.filter(g => (g.id !== "people" || owner) && !out(g.id));

  return (
    <div className={`settings${studio ? " settings-studio" : " screen"}`}>
      <div className="row set-top">
        <div>
          <h1 className="set-h">{title}</h1>
          {!(solo && person.name === "Me") && <span className="set-for"><i style={{ background: personaColor({ zone: person.zone, settings: s }) }} />For {person.name}{partner ? ` · ${sideLower(person.zone)}` : ""}</span>}</div>
        <span className="mute set-status" role="status" aria-live="polite">{status}</span>
      </div>
      {studio && owner && snap.people.length > 1 && <div className="seg set-who" role="group" aria-label="Whose settings">
        {snap.people.map(p => <button key={p.id} type="button" aria-pressed={p.id === person.id} onClick={() => setPid(p.id)}>
          {p.name}{auth.state.enabled && p.id === own ? " (you)" : ""}</button>)}
      </div>}
      {studio && auth.state.enabled && !mine && owner && <div className="box" role="note" style={{ borderColor: "var(--warn)", background: "color-mix(in srgb, var(--warn) 10%, var(--surf))" }}>
        <span><b style={{ fontWeight: 500 }}>Changing {person.name}'s settings as the owner.</b> <span className="mute">They'll see these changes on their phone.{own ? <> <button type="button" className="link" onClick={() => setPid(own)}>Back to yours</button></> : null}</span></span>
      </div>}
      {readOnly && <div className="box mute" role="note">This account can look but not change anything.</div>}

      <div className="set-sticky">
        <SearchBox surface={surface} ctx={ctx} query={query} onQuery={setQuery} onFilter={(words, sections) => setFilter({ words, sections })} />
        {!searching && <nav className="set-groups" aria-label="Settings groups">
          {groupsShown.map(g => <button key={g.id} type="button" className="chip" onClick={() => document.getElementById(`set-g-${g.id}`)?.scrollIntoView({ block: "start", behavior: "smooth" })}>{g.title}</button>)}
        </nav>}
      </div>
      {searching && found === 0 && <p className="mute settings-none" role="status">Nothing on this page matches. The suggestions above may still find it.</p>}
      {!searching && !readOnly && !solo && <Suggested pid={person.id} s={s} save={save} app={app} surface={surface} />}

      <FoldLock.Provider value={readOnly}>
      <FoldSearch.Provider value={searching}>
      <div className="settings-flow" ref={flow}>

        <Group id="you" />
        <Sect id="you" summary={<><span style={{ color: personaColor({ zone: person.zone, settings: s }) }}>●</span> {person.name} · {COLORS.find(c => c.key === colorKey({ zone: person.zone, settings: s }))?.name?.toLowerCase()}</>}>
          <div className="card list">
            <NameRow key={person.id} p={person} profile={profile} />
            <PersonaRow p={person} profile={profile} />
            <div className="item" style={{ display: "grid", gap: 10 }}>
              <span>Your colour<br /><span className="mute" style={{ fontSize: 12 }}>{solo ? "For your name and chart" : "For your name, chart and side everywhere, including the bedside dials"}</span></span>
              <ColorSwatches zone={person.zone} s={s} partner={partner} onPick={c => save({ color: c })} />
            </div>
            {!studio && owner && !solo && <div className="row"><span>{auth.state.enabled ? "Showing the app as" : "This phone belongs to"}</span>
              <select aria-label={auth.state.enabled ? "Showing the app as" : "This phone belongs to"} value={person.id} onChange={e => setMe(e.target.value)}>{snap.people.map(p => <option key={p.id} value={p.id}>{p.name}</option>)}</select></div>}
          </div>
        </Sect>
        <Sect id="side" summary={sideTitle(person.zone as Side)}>
          <SideRows p={person} partner={partner} people={snap.people} owner={owner} profile={profile} say={say} />
        </Sect>
        <Sect id="week" summary={workDaysText(s.work_days ?? [0, 1, 2, 3, 4])}>
          <div className="card">
            <WorkDays value={s.work_days ?? [0, 1, 2, 3, 4]} onChange={v => save({ work_days: v })} />
            <p className="faint" style={{ fontSize: 12.5, marginTop: 8 }}>Set the times for each in <Link to={settingHref("bedtime", surface)}>{studio ? "the Rhythm editor" : "Rhythm"}</Link>.</p>
          </div>
        </Sect>
        <Sect id="units" summary={`°${u} · ${weightUnit(s)} · ${(s.clock ?? "auto") === "auto" ? "auto clock" : `${s.clock} h`}`}>
          <div className="card list">
            <div className="row"><span>Units</span><TempUnits s={s} onChange={k => save({ units: k })} /></div>
            {!out("weight-units") && <div className="row"><span>Weights<br /><span className="mute" style={{ fontSize: 12 }}>{solo ? "For your pets" : "Pets, bed scales and body weight"}</span></span><WeightUnits s={s} onChange={k => save({ weight_units: k })} /></div>}
            <div className="row"><span>Clock<br /><span className="mute" style={{ fontSize: 12 }}>Auto follows this device</span></span><ClockPick s={s} onChange={k => save({ clock: k })} /></div>
            {!solo && <div className="row"><span>Assistant language<br /><span className="mute" style={{ fontSize: 12 }}>For Ask and night reviews</span></span><LanguagePick s={s} onChange={k => save({ language: k })} /></div>}
            {!app && <RegionRows canEdit={owner && !readOnly} />}
          </div>
        </Sect>

        <Group id="nights" />
        <Sect id="flash" summary={flashSummary(s)}>
          <FlashBlock hot label="❄ Hot flash" color="var(--cool)" f={s.hot_flash} units={u} set={f => save({ hot_flash: f })} />
          <FlashBlock hot={false} label="☼ Cold flash" color="var(--warm)" f={s.cold_flash} units={u} set={f => save({ cold_flash: f })} />
        </Sect>
        <Sect id="autopilot" summary={`${s.autopilot.mode === "off" ? "Off" : s.autopilot.mode === "suggest" ? "Suggests only" : "Makes small changes"}${s.autopilot.mode !== "off" && learning && !learning.done ? ` · learning ${learning.have} of ${learning.need}${learning.paused ? " (paused, away)" : ""}` : ""}`}>
          <AutopilotRows s={s} save={save} learning={learning} setLearning={setLearning} person={person} partner={partner} studio={studio} say={say} />
        </Sect>
        <Sect id="sleepdata" summary={solo ? (s.in_bed_after_min === 0 ? "In bed at once" : `In bed after ${s.in_bed_after_min ?? 3} min`) : sleepDataSummary(s)}>
          <div className="card list"><SleepDataRows s={s} upd={save} /></div>
        </Sect>
        <Sect id="rhythm" summary={person.schedule ? `${clock(person.schedule.bedtime, snap.tz)} – ${clock(person.schedule.wake, snap.tz)}` : undefined}>
          <div className="card list">
            <LinkRow to={settingHref("bedtime", surface)} title="Bedtime, wake and temperatures" sub={studio ? "The Rhythm editor: every part of the night, for work nights and days off" : "The Rhythm tab: your times and the temperature for each part of the night"} />
          </div>
        </Sect>

        <Group id="notify" />
        <div data-section="notify-device">{solo ? null : app ? <PhoneNotifications /> : studio ? null : <SettingsWebPush person={person.id} />}</div>
        <Sect id="notify" summary={`${notifyOnCount(s, owner) === notifyTotal(owner) ? "All on" : `${notifyOnCount(s, owner)} of ${notifyTotal(owner)} on`} · ${(s.notify?.quiet_hours ?? true) ? "quiet while you sleep" : "not quiet at night"}`}>
          <div className="card list">
            <NotifyToggles s={s} upd={save} owner={owner} />
            <TonePicker s={s} name={person.name} upd={save} />
          </div>
        </Sect>
        {owner && <Sect id="notify-where" summary="The app, ntfy, Home Assistant…">
          {studio ? <div className="set-embed"><NotifyWhere embedded /></div>
            : <div className="card list"><LinkRow to="/studio/settings#notify-where" title="Set up where notifications go" sub="In Studio, on a computer: ntfy, the Home Assistant app, webhooks, and a test button" /></div>}
        </Sect>}

        <Group id="devices" />
        {app ? <>
          <div data-section="phone"><PhoneSources /></div>
          <div data-section="phone" className="card list" style={{ marginTop: -6 }}>
            <div className="row"><span>Off the home Wi-Fi means away<br /><span className="mute" style={{ fontSize: 12 }}>After 30 minutes off your home Wi-Fi, your side waits at pre-cool time and asks you, unless your location says you're home.</span></span>
              <input type="checkbox" className="toggle" checked={s.wifi_off_away ?? true} onChange={e => save({ wifi_off_away: e.target.checked })} aria-label="Off the home Wi-Fi means away" /></div>
          </div>
          <div data-section="watch"><HealthConnect /></div>
        </> : studio ? <Sect id="phone" summary="What their phone and watch send"><PhoneShares p={person} s={s} /></Sect> : null}
        {!solo && <div data-section="watch"><SettingsWearable person={person.id} value={s.wearable ?? ""} onChange={v => save({ wearable: v })} /></div>}
        {owner && <Sect id="sensors" summary="Radar, scales, room sensors">
          <div className="card list"><LinkRow to="/studio/devices" title="Devices and calibration" sub="Add a sensor, check what each one reports, zero the bed scale" /></div>
        </Sect>}

        <Group id="home" />
        {solo && <Sect id="orion" summary="What works, and how it's connected"><div className="card list solo-set"><SoloSettings /></div></Sect>}
        <Sect id="sharing" summary={sharingSummary(s)}>
          <div className="card list"><SharingRows s={s} partnerName={partner?.name} whose={mine || !studio ? "your" : `${person.name}'s`} onChange={save} /></div>
        </Sect>
        {owner && <PetsSect units={weightUnit(s)} />}
        {owner && snap.layout && <Sect id="layout" summary={layoutSummary(snap.layout)}><BedLayoutEditor /></Sect>}
        {owner && <Sect id="guest" summary={guestSummary(snap.guest)}>
          <div className="card">
            {Object.entries(snap.guest ?? {}).map(([z, g]) => g && (
              <div className="row" key={z}><span>{sideTitle(z as Side)} · guest{g.on ? "" : " (off)"}</span>
                <button className="pill" onClick={() => void act(`/api/guest/${z}/stop`, {})}>End</button></div>
            ))}
            <GuestStart />
            {studio && <p className="faint" style={{ fontSize: 12.5 }}>Schedule, dial screen and when it ends: <Link to="/studio/guest">Guest mode page</Link>.</p>}
          </div>
        </Sect>}
        {(snap.system.hub || owner && !solo) && <Sect id="hub" anchor="hub" summary={snap.system.hub?.line ?? "Light and fan"} attention={!!snap.system.hub && !snap.system.hub.ok}>
          <HubCard snap={snap} owner={owner} />
          {owner && !solo && <p className="faint" style={{ fontSize: 12, padding: "6px 2px 0" }}>Restart, adding water and more detail are on the <Link to="/studio/hub">Bed hub page</Link>.</p>}
        </Sect>}
        <div data-section="care"><CareFold owner={owner} /></div>

        {owner && <><Group id="people" />
          <Sect id="people" summary={auth.state.enabled ? "Accounts, invites and keys" : "Sign-in is off"}>
            {studio ? <div className="set-embed"><Access embedded /></div>
              : <div className="card list"><LinkRow to="/studio/settings#people" title="Accounts, invites and keys" sub="In Studio: who can sign in, each phone's app, keys for Home Assistant" /></div>}
          </Sect>
          <Sect id="connections" summary="Home Assistant, dials, AI, export">
            <div className="card list">
              <LinkRow to="/studio/integrations" title="Integrations" sub="Home Assistant, the bedside dials, cloud accounts, MQTT" />
              {auth.isOwner && <LinkRow to="/studio/ai" title="AI model" sub="The model behind Ask and night reviews" />}
              <LinkRow to="/studio/mcp" title="Connect an AI app" sub="Let Claude, ChatGPT or another app read your nights" />
              <LinkRow to="/studio/data" title="Data export" sub="Download your data" />
            </div>
          </Sect></>}

        <Group id="app" />
        <Sect id="appearance" summary={appearanceShort(s.appearance)}>
          <div className="card list">
            <div className="item" style={{ display: "grid", gap: 8 }}><span>Light or dark</span><AppearancePicker s={s} onChange={save} /></div>
            {app && <KeyboardLayout />}
          </div>
        </Sect>
        <Sect id="tonight" summary={`${(s.app_mode ?? "full") === "simple" ? "Simple app" : solo ? "Full app" : `Opens on ${s.default_view === "me" ? person.name : s.default_view === "both" ? "both" : partner?.name ?? "partner"}`}`}>
          <div className="card list">
            <div className="row"><span>Simple app<Tip label="Simple or Full" text={`Just the temperature, hot and cold flashes and an easy schedule. ${solo ? "You can change back any time." : "Everything else stays in Studio."}`} /></span>
              <input type="checkbox" className="toggle" checked={s.app_mode === "simple"} onChange={e => save({ app_mode: e.target.checked ? "simple" : "full" })} aria-label="Simple app" /></div>
            {(s.app_mode ?? "full") === "full" && <>
              {!solo && <div className="row"><span>Open on</span>
                <div className="seg" style={{ width: 210 }} role="group" aria-label="Tonight opens on">
                  {(["me", "both", "partner"] as const).map(k => <button key={k} type="button" aria-pressed={s.default_view === k} onClick={() => save({ default_view: k })}>{k === "me" ? (studio ? person.name : "Me") : k === "both" ? "Both" : partner?.name ?? "Partner"}</button>)}
                </div></div>}
              <SimpleScreenRows s={s} onChange={save} />
            </>}
          </div>
        </Sect>
        {(!studio || mine) && !solo && <div data-section="account"><Account /></div>}
        {app && <Sect id="updates" summary="Check for a new version"><AppVersion /></Sect>}
        {(!studio || mine) && !solo && !sectionHidden("setup", readOnly) && <div data-section="setup"><SetupAgain person={person.id} /></div>}
      </div>
      </FoldSearch.Provider>
      </FoldLock.Provider>
      {!searching && !studio && !solo && <p className="mute" style={{ fontSize: 12, textAlign: "center" }}>Devices, your data and more tools are in <Link to="/studio">Studio</Link>.</p>}
    </div>
  );
}

const clock = (ts: number, tz?: string) => new Date(ts * 1000).toLocaleTimeString([], { ...h12(), hour: "numeric", minute: "2-digit", timeZone: tz });
const guestSummary = (g?: Record<string, { on?: boolean } | null>) => { const on = Object.entries(g ?? {}).filter(([, x]) => x?.on).map(([z]) => sideLower(z)); return on.length ? `On · ${on.join(", ")}` : "Off"; };

/** A group heading, a jump target for the chips at the top. */
function Group({ id }: { id: GroupId }) {
  const g = GROUPS.find(x => x.id === id)!;
  if (useLeftOut()(id)) return null;
  return <h2 className="settings-group" id={`set-g-${id}`}>{g.title}</h2>;
}

/** One section: a Fold named from the registry, with its intro line and "Learn more". */
function Sect({ id, summary, anchor, attention, children }: { id: string; summary?: ReactNode; anchor?: string; attention?: boolean; children: ReactNode }) {
  const solo = !!useSolo();
  const sec = sectionById(id), intro = (solo ? sec?.introSolo : undefined) ?? sec?.intro;
  if (useLeftOut()(id)) return null;
  return (
    <div data-section={id}>
      <Fold id={`settings.${id}`} anchor={anchor} title={sec?.title ?? id} summary={summary} attention={attention}>
        {(intro || (sec?.help && !solo)) && <p className="set-intro mute">{intro}{sec?.help && !solo && <> <Link to={`/studio/help#${sec.help}`}>Learn more</Link></>}</p>}
        {children}
      </Fold>
    </div>
  );
}

function LinkRow({ to, title, sub }: { to: string; title: string; sub?: string }) {
  return <Link to={to} state={{ jump: Date.now() }} className="row rowbtn set-link"><span>{title}{sub && <><br /><span className="mute" style={{ fontSize: 12 }}>{sub}</span></>}</span><span className="mute" aria-hidden="true">›</span></Link>;
}

function NameRow({ p, profile }: { p: PersonView; profile: (b: { name?: string }) => Promise<void> }) {
  const [name, setName] = useState(p.name);
  const timer = useRef<number>();
  useEffect(() => { if (document.activeElement?.id !== "set-name") setName(p.name); }, [p.name]);
  useEffect(() => () => window.clearTimeout(timer.current), []);
  const send = (v: string) => { window.clearTimeout(timer.current); const t = v.trim(); if (t && t !== p.name) void profile({ name: t }); };
  return <div className="row"><label htmlFor="set-name">Name</label>
    <input id="set-name" type="text" maxLength={40} value={name} style={{ width: 170, maxWidth: "55%" }}
      onChange={e => { setName(e.target.value); window.clearTimeout(timer.current); const v = e.target.value; timer.current = window.setTimeout(() => send(v), 900); }}
      onBlur={() => send(name)} onKeyDown={e => { if (e.key === "Enter") { send(name); (e.target as HTMLInputElement).blur(); } }} /></div>;
}

function PersonaRow({ p, profile }: { p: PersonView; profile: (b: { persona?: string }) => Promise<void> }) {
  const [persona, setPersona] = useState(p.persona);
  useEffect(() => setPersona(p.persona), [p.persona]);
  return <div className="item" style={{ display: "grid", gap: 8 }}><span>How I sleep<Tip label="Ember and Tide" text={PERSONA_TIP} /></span>
    <PersonaPicker value={persona} onChange={k => { setPersona(k as PersonView["persona"]); void profile({ persona: k }); }} /></div>;
}

function SideRows({ p, partner, people, owner, profile, say }: {
  p: PersonView; partner?: PersonView; people: PersonView[]; owner: boolean;
  profile: (b: { zone?: string }, done?: string) => Promise<void>; say: (m: string) => void;
}) {
  const [swapAsk, setSwapAsk] = useState(false);
  const [checking, setChecking] = useState(false);
  const [busy, setBusy] = useState(false);
  return (
    <div className="card list">
      <div className="settings-side">
        <BedSidePicker value={p.zone as Side} halves={peopleHalves(people)} label="My side of the bed"
          caption={<span className="mute" style={{ fontSize: 13 }}>As you lie in bed. Tap the other half to change it.</span>}
          onChange={z => {
            if (z === "both" || z === p.zone) return;
            if (partner && partner.zone === z) { setSwapAsk(true); return; }
            void profile({ zone: z }, `Now on the ${sideLower(z)}`);
          }} />
        <div className="pills"><button type="button" className="pill" onClick={() => setChecking(true)}>Check sides with the bed</button>
          {partner && <button type="button" className="pill" onClick={() => setSwapAsk(true)}>Swap sides</button>}</div>
        {owner && <BedOrientation onSaid={m => say(m)} />}
      </div>
      {checking && <Sheet onClose={() => setChecking(false)} aria-label="Check sides with the bed">
        <h2 style={{ fontSize: 20 }}>Check sides with the bed</h2>
        <SideCheck personId={p.id} onDone={() => setChecking(false)} />
      </Sheet>}
      {swapAsk && partner && <Sheet onClose={() => setSwapAsk(false)} locked={busy} role="alertdialog" aria-labelledby="swap-title" aria-describedby="swap-desc">
        <h2 id="swap-title" style={{ fontSize: 20 }}>Swap sides?</h2>
        <p id="swap-desc" className="mute" style={{ fontSize: 14 }}>{p.name} moves to the {sideLower(partner.zone)} and {partner.name} to the {sideLower(p.zone)}. Rhythms, settings and sleep history move with each of you, and the bed changes both sides right away.</p>
        <p className="faint" style={{ fontSize: 12.5 }}>Watches, phones and bedside dials go with their owner, and so does tonight's night if one of you is already in bed. Sensors in the bed (radar, scale) keep watching the same spot.</p>
        <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: 10, marginTop: 6 }}>
          <button className="btn" disabled={busy} onClick={() => setSwapAsk(false)}>Cancel</button>
          <button className="btn pri" disabled={busy} onClick={async () => {
            setBusy(true);
            try { await api.post("/api/household/swap-sides"); say("Sides swapped"); } catch (e) { say(`Couldn't swap: ${(e as Error).message}`); }
            setBusy(false); setSwapAsk(false);
          }}>{busy ? "Swapping…" : "Swap sides"}</button>
        </div>
      </Sheet>}
    </div>
  );
}

/** Pets: the closed row says how many there are, like every other row says its value. */
function PetsSect({ units }: { units: "kg" | "lb" }) {
  const [count, setCount] = useState<number | null>(null);
  const out = useLeftOut()("pets");
  useEffect(() => { if (!out) api.get<{ pets: unknown[] }>("/api/pets").then(r => setCount(r.pets.length)).catch(() => {}); }, [out]);
  return <Sect id="pets" summary={count == null ? undefined : count === 0 ? "None" : `${count} pet${count === 1 ? "" : "s"}`}><PetsRow units={units} count={count} setCount={setCount} /></Sect>;
}

function PetsRow({ units, count, setCount }: { units: "kg" | "lb"; count: number | null; setCount: (n: number) => void }) {
  const [open, setOpen] = useState(false);
  return <>
    <div className="card list">
      <button type="button" className="row rowbtn" onClick={() => setOpen(true)} data-keywords="dog cat pet weight ignore animal">
        <span>Pets on the bed<br /><span className="mute" style={{ fontSize: 12 }}>Their readings are set aside, so a pet won't start your night or sway Autopilot.</span></span>
        <span className="mute" style={{ whiteSpace: "nowrap" }}>{count == null ? "Set up ›" : count === 0 ? "None ›" : `${count} pet${count === 1 ? "" : "s"} ›`}</span></button>
    </div>
    {open && <Sheet onClose={() => setOpen(false)} role="dialog" aria-label="Pets on the bed">
      <div className="k">Pets on the bed</div>
      <p className="mute" style={{ fontSize: 13 }}>Their readings are recognised and set aside, so a pet won't start your night or sway Autopilot.</p>
      <PetsEditor weightUnit={units} showIgnore compact learned onCount={setCount} />
    </Sheet>}
  </>;
}

/** Autopilot: the mode, how often ideas show, and (when it's on) its limits in a fold of their own. */
function AutopilotRows({ s, save, learning, setLearning, person, partner, studio, say }: {
  s: PersonSettings; save: (p: Partial<PersonSettings>) => Promise<void> | void; learning: Learning | null; setLearning: (l: Learning) => void;
  person: PersonView; partner?: PersonView; studio: boolean; say: (m: string) => void;
}) {
  const ap = s.autopilot, u = s.units;
  const phoneOnly = useSolo(), solo = !!phoneOnly;
  const blind = phoneOnly?.s.bed.feels_you === false;          // nothing to learn from this bed at night: only what the person presses and says
  const [recal, setRecal] = useState(false);
  const set = (patch: Partial<PersonSettings["autopilot"]>) => save({ autopilot: { ...ap, ...patch } });
  return (
    <div className="card list">
      <div className="seg" role="group" aria-label="Autopilot">{(["off", "suggest", "act"] as const).filter(m => !(blind && m === "act")).map(m => <button key={m} type="button" aria-pressed={ap.mode === m} onClick={() => set({ mode: m })}>{m === "off" ? "Off" : m === "suggest" ? "Suggest" : "Act"}</button>)}</div>
      <p className="mute" style={{ fontSize: 12.5, padding: "6px 0" }}>{ap.mode === "off" ? "Never changes or suggests anything." : blind ? "Your bed can't tell how you sleep, so ideas come from what you press at night and how you say it felt. Nothing changes by itself." : ap.mode === "suggest" ? "Recommended. Ideas show up each morning; nothing changes overnight." : "Makes small changes overnight within the limits below, and tells you about them in the morning."}</p>
      {ap.mode !== "off" && learning && !learning.done && <div className="row">
        <span>Learning your nights<Tip label="What are learning nights?" text="For the first nights Autopilot only watches, to learn what a normal night looks like for you. It changes and suggests nothing until then." /><br /><span className="mute" style={{ fontSize: 12 }}>{ofNights(learning.have, learning.need)} so far. Start now to skip the wait.</span></span>
        <button className="pill" onClick={() => set({ learn_skip: true })}>Start now</button></div>}
      {ap.mode !== "off" && learning && !learning.done && <LeftOutNights learning={learning} />}
      {ap.mode !== "off" && <>
        <div className="item" style={{ display: "grid", gap: 8 }}>
          <span>Suggestions<Tip label="How often suggestions show" text="Ideas are saved up and shown on this schedule. A suggestion only appears once a pattern shows on several nights." /></span>
          <div className="seg" role="group" aria-label="How often suggestions show">{([["morning", "Every morning"], ["weekly", "Weekly"], ["monthly", "Monthly"], ["off", "Off"]] as const).map(([k, l]) =>
            <button key={k} type="button" aria-pressed={ap.suggest_cadence === k} onClick={() => set({ suggest_cadence: k })}>{l}</button>)}</div>
          {(ap.suggest_cadence === "weekly" || ap.suggest_cadence === "monthly") && <div className="chips" aria-label="Which morning">
            {["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].map((d, i) => <button key={d} type="button" className="chip" style={{ minWidth: 44, minHeight: 44 }} aria-pressed={ap.suggest_weekday === i} onClick={() => set({ suggest_weekday: i })}>{d}</button>)}</div>}
          <span className="mute" style={{ fontSize: 12 }}>{ap.suggest_cadence === "morning" ? "Ideas wait for you each morning." : ap.suggest_cadence === "weekly" ? `Saved up and shown once a week, on ${DAY[ap.suggest_weekday]}.` : ap.suggest_cadence === "monthly" ? `Saved up and shown on the first ${DAY[ap.suggest_weekday]} of each month.` : "No suggestions on the phone. Studio still shows them."}</span>
        </div>
        {!blind && <Fold id="settings.autopilot.limits" className="fold-sub" title="Limits" summary={`±${u === "F" ? `${Math.round(ap.max_delta_c * 9 / 5)}°` : `${ap.max_delta_c.toFixed(1)}°`} · ${ap.max_actions} a night`}>
          <div className="list">
            <div className="row"><span>Biggest change from your rhythm</span>{u === "F"
              ? <Steps label="change" value={Math.round(ap.max_delta_c * 9 / 5)} min={1} max={6} step={1} fmt={v => `±${v}°`} onChange={v => set({ max_delta_c: v * 5 / 9 })} />
              : <Steps label="change" value={Math.round(ap.max_delta_c * 2) / 2} min={0.5} max={3.5} step={0.5} fmt={v => `±${v.toFixed(1)}°`} onChange={v => set({ max_delta_c: v })} />}</div>
            <div className="row"><span>Never below</span><TempSteps label="floor" c={ap.floor_c} units={u} maxF={Math.round(cToF(ap.ceiling_c)) - 2} onChange={c => set({ floor_c: c })} /></div>
            {(() => { const n = limitPhaseNote(person.phases, ap.floor_c, "below", u); return n ? <p className="faint" style={{ fontSize: 12, margin: "-2px 0 6px" }}>{n}</p> : null; })()}
            <div className="row"><span>Never above</span><TempSteps label="ceiling" c={ap.ceiling_c} units={u} minF={Math.round(cToF(ap.floor_c)) + 2} onChange={c => set({ ceiling_c: c })} /></div>
            {(() => { const n = limitPhaseNote(person.phases, ap.ceiling_c, "above", u); return n ? <p className="faint" style={{ fontSize: 12, margin: "-2px 0 6px" }}>{n}</p> : null; })()}
            <div className="row"><span>Changes per night, at most</span><Steps label="changes" value={ap.max_actions} min={1} max={10} step={1} fmt={v => `${v}`} onChange={v => set({ max_actions: v })} /></div>
            <div className="row"><span>Gap between changes<br /><span className="mute" style={{ fontSize: 12 }}>It waits this long to see if a change helped. Recommended: 20 min.</span></span><Steps label="gap" value={ap.min_gap_min} min={10} max={120} step={5} fmt={minFmt} onChange={v => set({ min_gap_min: v })} /></div>
            <div className="row"><span>Your own change wins for<br /><span className="mute" style={{ fontSize: 12 }}>After you press + or − or a flash, it keeps its hands off. Recommended: 30 min.</span></span><Steps label="hands off" value={ap.respect_manual_min} min={0} max={180} step={15} fmt={minFmt} onChange={v => set({ respect_manual_min: v })} /></div>
            <div className="row"><span>No changes this close to wake</span><Steps label="quiet minutes" value={ap.quiet_before_wake_min} min={0} max={120} step={15} fmt={minFmt} onChange={v => set({ quiet_before_wake_min: v })} /></div>
            <div className="row"><span className="k" style={{ margin: 0 }}>Parts of the night it can adjust<Tip label="Why only some parts" text="Autopilot only touches the parts switched on here. Recommended leaves wind-down and the warm wake alone, so bedtime and waking feel the same every night." /></span>
              {[...ap.phases].sort().join() !== [...AP_REC].sort().join() && <button type="button" className="pill" onClick={() => set({ phases: [...AP_REC] })}>Back to recommended</button>}</div>
            {AP_PHASES.map(([id, name]) => (
              <div className="row" key={id}><span>{name}{AP_REC.includes(id) ? <span className="mute" style={{ fontSize: 11 }}> · recommended</span> : null}</span>
                <input type="checkbox" className="toggle" aria-label={`Autopilot may adjust ${name}`} checked={ap.phases.includes(id)} onChange={e => set({ phases: e.target.checked ? [...ap.phases, id] : ap.phases.filter(x => x !== id) })} /></div>
            ))}
          </div>
        </Fold>}
        {blind ? null : !recal
          ? <div className="row"><span>Learn again from scratch<Tip label="What does this do?" text={`Autopilot forgets what it has learned about your nights, and its past suggestions and changes, ${watchesAgain(ap.learn_nights)}. Your sleep history, rhythm and settings stay.`} /></span>
            <button type="button" className="pill" onClick={() => setRecal(true)}>Start over</button></div>
          : <div role="alertdialog" aria-label="Start over" style={{ display: "grid", gap: 8, padding: "11px 0" }}>
            <span style={{ fontSize: 14 }}>Start Autopilot over for {person.name}?</span>
            <span className="mute" style={{ fontSize: 12.5 }}>It forgets what it has learned about these nights and its past suggestions and changes, {watchesAgain(ap.learn_nights)}. Sleep history, rhythm and other settings stay{solo ? "" : `, and so does everything of ${partner?.name ?? "the partner"}'s`}.</span>
            <div className="row" style={{ justifyContent: "flex-end", gap: 8, border: 0, padding: 0 }}>
              <button type="button" className="btn" onClick={() => setRecal(false)}>Cancel</button>
              <button type="button" className="btn pri" onClick={async () => {
                try { const r = await api.post<{ learning: Learning }>(`/api/people/${person.id}/autopilot/recalibrate`); setLearning(r.learning); say("Starting over"); }
                catch (e) { say(`Couldn't start over: ${(e as Error).message}`); }
                setRecal(false);
              }}>Yes, start over</button></div></div>}
      </>}
      {!solo && <Link to="/studio/autopilot" className="row rowbtn set-link"><span>{studio ? "What Autopilot saw and did" : "Autopilot details in Studio"}<br /><span className="mute" style={{ fontSize: 12 }}>Its decisions, what it trusts, replays and the AI review</span></span><span className="mute" aria-hidden="true">›</span></Link>}
    </div>
  );
}
