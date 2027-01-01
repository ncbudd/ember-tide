import { useEffect, useRef, useState } from "react";
import { useLocation, useNavigate } from "react-router-dom";
import { api } from "../api";
import Fold from "../components/Fold";
import NightFix from "../components/NightFix";
import RingCard, { type Ring } from "../components/RingCard";
import NapsCard, { type Nap } from "../components/NapsCard";
import PetQuestion from "../components/PetQuestion";
import SleepHistory from "../components/SleepHistory";
import SleepStageBar, { STAGE_COLORS as STAGE_COLOR, STAGE_ORDER, STAGE_TEXT_COLORS, stageLabel, stageTotal, type StageTotals } from "../components/SleepStageBar";
import SleepReview from "../components/SleepReview";
import { reviewNight } from "../components/reviewNight";
import Tip from "../components/Tip";
import { useApp } from "../ctx";
import { clock, cToF, deltaText, sourceText, tempNum, h12 } from "../format";
import { refusal } from "../refused";
import { timesUp } from "../nightWords";
import SettingLink from "../settings/SettingLink";
import { useSolo } from "../solo";

interface Moment { kind: string; ts: number; end?: number; who?: string; pet?: string | null; corrected?: boolean; count?: number; delta_c?: number; temp_c?: number | null; minutes?: number; extended?: number; stopped_at?: number; source?: string | null; phase?: string | null; phase_name?: string | null; home?: boolean | null; why?: string; text?: string; with_person?: boolean; fitted?: boolean }
interface Night {
  date: string; label: string; in_progress: boolean; has_data: boolean; maker_recording?: string | null; idle?: boolean; away?: boolean; slept_away?: boolean; feedback: { temp?: string; note?: string; rested?: number } | null;
  voice?: { tone: string; checkin: string; story: string | null };     // the check-in question in this person's tone (voice.py)
  in_bed_at?: number | null; out_at?: number | null; in_bed_min?: number; outage_min?: number | null; settled_min?: number; fell_asleep_est?: number | null; time_to_settle_min?: number | null;
  times_up?: number; up_minutes?: number; hr_avg?: number | null; hr_low?: number | null; br_avg?: number | null; tracking_c?: number | null;
  coolest_c?: number | null; warmest_c?: number | null; hot_flashes?: number; cold_flashes?: number; adjustments?: number; moments: Moment[];
  series?: { ts: number; target: number | null; measured: number | null; hr: number | null; occupied: number }[];
  ring?: Ring | null; naps?: Nap[]; nap_min?: number; night_asleep_min?: number | null;
  times_from?: string; stage_totals?: StageTotals | null; stage_totals_from?: string | null;
  stages?: StageSrc | null; stage_sources?: { id: string; label: string; kind: string }[];
}
interface StageSrc { id: string; label: string; kind: string; segments: { start: number; end: number; stage: string }[]; totals: Record<string, number>; agree_with_first?: number | null }
const STAGE_ROWS = ["awake", "rem", "light", "deep"];

function Hypnogram({ src, tz }: { src: StageSrc; tz: string }) {
  const g = src.segments;
  const W = 340, rowH = 16, H = rowH * 4 + 22;
  const t0 = g[0]?.start ?? 0, t1 = g[g.length - 1]?.end ?? 1;
  const sc = useScrub(W, t0, t1);
  if (!g.length) return null;
  const cur = sc.st ? g.find(x => x.start <= sc.st!.t && x.end > sc.st!.t) : null;
  const X = (t: number) => ((t - t0) / Math.max(1, t1 - t0)) * W;
  const ticks: number[] = [];
  for (let t = Math.ceil(t0 / 7200) * 7200; t < t1; t += 7200) ticks.push(t);
  return (
    <div ref={sc.ref} style={{ position: "relative" }} {...sc.handlers}>
    {sc.st && <div className="scrubtip" style={{ left: sc.tipLeft(sc.st.px), top: sc.st.mouse ? 4 : -48 }}>
      <div className="row"><b>{clock(sc.st.t, tz)}</b><span style={{ color: cur ? STAGE_TEXT_COLORS[cur.stage] : undefined }}>{cur ? (cur.stage === "rem" ? "REM" : cur.stage[0].toUpperCase() + cur.stage.slice(1)) : "no data"}</span></div>
      {cur && <span className="mute">{clock(cur.start, tz)} – {clock(cur.end, tz)}</span>}</div>}
    <svg viewBox={`0 0 ${W} ${H}`} style={{ width: "100%", touchAction: "pan-y" }} role="img" aria-label="Sleep stages through the night. Slide along it to see each stage.">
      {STAGE_ROWS.map((r, i) => <line key={r} x1="0" x2={W} y1={i * rowH + rowH / 2} y2={i * rowH + rowH / 2} stroke="var(--line)" />)}
      {g.map((x, i) => { const row = STAGE_ROWS.indexOf(x.stage); return <rect key={i} x={X(x.start)} y={row * rowH + 2} width={Math.max(1, X(x.end) - X(x.start))} height={rowH - 4} rx="2" fill={STAGE_COLOR[x.stage]} />; })}
      {ticks.map(t => <text key={t} x={X(t)} y={H - 4} fontSize="9" textAnchor="middle" fill="var(--faint)">{new Date(t * 1000).toLocaleTimeString([], { ...h12(), hour: "numeric", timeZone: tz })}</text>)}
      {sc.st && <line x1={X(sc.st.t)} x2={X(sc.st.t)} y1={0} y2={rowH * 4} stroke="var(--text)" strokeOpacity=".5" />}
    </svg>
    </div>
  );
}
const hm = (m: number | undefined | null) => (m == null ? "—" : m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${m} min`);
/** Under a bar in the week strip: "8½ h", "45 min". */
const hShort = (m: number | undefined | null) => {
  if (m == null) return "—";
  if (m < 60) return `${Math.round(m)} min`;
  const half = Math.round(m / 30) / 2;
  return `${Math.floor(half)}${half % 1 ? "½" : ""} h`;
};
/** The night in a sentence or two, the way a person would tell it. */
function story(n: Night, tz: string, solo: boolean): string {
  const parts: string[] = [];
  const range = `${clock(n.in_bed_at, tz)}${!n.in_progress && n.out_at ? ` to ${clock(n.out_at, tz)}` : ""}`;
  if (n.slept_away) {
    parts.push(n.in_bed_at ? `Slept away · ${range}, ${hm(n.in_bed_min)} in all.` : "Slept away.");
  } else {
    parts.push(n.in_progress ? (n.in_bed_at ? `In bed since ${range} (${hm(n.in_bed_min)} so far).` : "Not in bed yet tonight.") : `In bed ${range}, ${hm(n.in_bed_min)} in all.`);
  }
  const s: string[] = [];
  if (n.settled_min != null && n.settled_min > 0) s.push(`asleep about ${hm(n.settled_min)}`);
  if (n.time_to_settle_min != null) s.push(n.time_to_settle_min <= 10 ? "drifted off quickly" : `took about ${hm(n.time_to_settle_min)} to drift off`);
  const up = n.times_up ?? 0;
  if (n.slept_away) {
    if (up) s.push(up === 1 ? "woke once" : `woke ${up} times`);
  } else if (!n.in_progress || up) {
    s.push(up === 0 ? "didn't get up" : up === 1 ? "got up once" : `got up ${up} times`);
  }
  if (s.length) parts.push(s.join(", ").replace(/^./, c => c.toUpperCase()) + ".");
  if (!n.slept_away && n.outage_min) parts.push(`Nothing was recorded for about ${hm(n.outage_min)} of it, while the bed couldn't be reached${solo ? " or this phone was off" : ""}.`);
  return parts.join(" ") + flashes(n);
}

function flashes(n: Night): string {
  const fl = (n.hot_flashes ?? 0) + (n.cold_flashes ?? 0);
  return fl ? ` ${fl === 1 ? "One flash" : `${fl} flashes`} along the way.` : "";
}

function useScrub(W: number, t0: number, t1: number) {
  const ref = useRef<HTMLDivElement>(null);
  const [st, setSt] = useState<{ t: number; px: number; mouse?: boolean } | null>(null);
  const timer = useRef<number>();
  const at = (cx: number) => { const r = ref.current!.getBoundingClientRect(); const f = Math.min(1, Math.max(0, (cx - r.left) / r.width)); return { t: t0 + f * (t1 - t0), px: cx - r.left }; };
  const handlers = {
    onPointerDown: (e: React.PointerEvent) => { clearTimeout(timer.current); setSt({ ...at(e.clientX), mouse: e.pointerType === "mouse" }); },
    onPointerMove: (e: React.PointerEvent) => { clearTimeout(timer.current); setSt({ ...at(e.clientX), mouse: e.pointerType === "mouse" }); },
    onPointerUp: (e: React.PointerEvent) => { timer.current = window.setTimeout(() => setSt(null), e.pointerType === "mouse" ? 0 : 1800); },
    onPointerLeave: (e: React.PointerEvent) => { timer.current = window.setTimeout(() => setSt(null), e.pointerType === "mouse" ? 0 : 1800); },
  };
  const w = ref.current?.clientWidth ?? 340;
  const tipLeft = (px: number) => (st?.mouse ? (px + 14 + 180 <= w ? px + 14 : Math.max(0, px - 14 - 180)) : Math.max(4, Math.min(w - 184, px - 90)));
  return { ref, st, handlers, X: (t: number) => ((t - t0) / Math.max(1, t1 - t0)) * W, w, tipLeft };
}

function NightChart({ n, units, tz, blind }: { n: Night; units: "F" | "C"; tz: string; blind: boolean }) {
  const s = n.series ?? [];
  const W = 340, H = 150, T = 8, B = 34;
  const x0 = s[0]?.ts ?? 0, x1 = s[s.length - 1]?.ts ?? 1;
  const sc = useScrub(W, x0, x1);
  if (s.length < 3) return null;
  const temps = s.flatMap(p => [p.target, p.measured]).filter((v): v is number => v != null);
  if (!temps.length) return null;                            // a night with no temperatures yet: nothing to draw
  const lo = Math.min(...temps) - 0.5, hi = Math.max(...temps) + 0.5;
  const hrs = s.map(p => p.hr).filter((v): v is number => v != null);
  const hlo = Math.min(...hrs, 200) - 2, hhi = Math.max(...hrs, 0) + 2;
  const X = (t: number) => ((t - x0) / Math.max(1, x1 - x0)) * W;
  const Y = (v: number) => T + (1 - (v - lo) / (hi - lo)) * (H - T - B);
  const HY = (v: number) => H - 4 - ((v - hlo) / Math.max(1, hhi - hlo)) * 22;
  const path = (key: "target" | "measured") => s.filter(p => p[key] != null).map((p, i) => `${i ? "L" : "M"}${X(p.ts).toFixed(1)},${Y(p[key]!).toFixed(1)}`).join(" ");
  const hrPath = s.filter(p => p.hr != null).map((p, i) => `${i ? "L" : "M"}${X(p.ts).toFixed(1)},${HY(p.hr!).toFixed(1)}`).join(" ");
  const ticks: number[] = [];
  for (let t = Math.ceil(x0 / 7200) * 7200; t < x1; t += 7200) ticks.push(t);
  const near = sc.st ? s.reduce((a2, b2) => (Math.abs(b2.ts - sc.st!.t) < Math.abs(a2.ts - sc.st!.t) ? b2 : a2)) : null;
  const deg = (c: number | null) => (c == null ? "—" : `${(units === "F" ? cToF(c) : c).toFixed(1)}°`);
  return (
    <div ref={sc.ref} style={{ position: "relative" }} {...sc.handlers}>
    {near && <div className="scrubtip" style={{ left: sc.tipLeft(sc.st!.px), top: sc.st!.mouse ? 8 : -64 }}>
      <div className="row"><b>{clock(near.ts, tz)}</b>{!blind && <span className="mute">{near.occupied > 0.5 ? "in bed" : "out of bed"}</span>}</div>
      <span>plan <b>{deg(near.target)}</b> · bed <b>{deg(near.measured)}</b></span>
      {hrs.length > 0 && <span>heart rate <b>{near.hr != null ? Math.round(near.hr) : "—"}</b></span>}</div>}
    <svg viewBox={`0 0 ${W} ${H + 12}`} style={{ width: "100%", touchAction: "pan-y" }} role="img" aria-label="Bed temperature and heart rate through the night. Slide along it to see values.">
      {(() => { const runs: [number, number][] = []; let st: number | null = null;
        s.forEach((p, i) => { if (p.occupied > 0.5 && st == null) st = p.ts; if ((p.occupied <= 0.5 || i === s.length - 1) && st != null) { runs.push([st, p.ts]); st = null; } });
        return blind ? null : runs.map(([a, b2], i) => <rect key={i} x={X(a)} y={T} width={Math.max(1, X(b2) - X(a))} height={H - T - B} fill="var(--acc)" opacity=".07" />); })()}
      <path d={path("measured")} fill="none" stroke="var(--text)" strokeOpacity=".35" strokeWidth="1" />
      <path d={path("target")} fill="none" stroke="var(--acc)" strokeWidth="2" strokeLinejoin="round" />
      <path d={hrPath} fill="none" stroke="var(--warm)" strokeOpacity=".7" strokeWidth="1" />
      {hrs.length > 0 && <text x="0" y={H - 26} fontSize="9" fill="var(--faint)">heart rate</text>}
      <text x={W} y={T + 8} fontSize="9" textAnchor="end" fill="var(--faint)">{tempNum(hi - 0.5, units, 0)}°</text>
      <text x={W} y={H - B - 2} fontSize="9" textAnchor="end" fill="var(--faint)">{tempNum(lo + 0.5, units, 0)}°</text>
      {ticks.map(t => <text key={t} x={X(t)} y={H + 10} fontSize="9" textAnchor="middle" fill="var(--faint)">{new Date(t * 1000).toLocaleTimeString([], { ...h12(), hour: "numeric", timeZone: tz })}</text>)}
      {near && <line x1={X(near.ts)} x2={X(near.ts)} y1={T} y2={H - 2} stroke="var(--text)" strokeOpacity=".45" />}
    </svg>
    </div>
  );
}

const durText = (min: number) => min < 60 ? `${min} min` : `${Math.floor(min / 60)} h${min % 60 ? ` ${min % 60} min` : ""}`;

function momentText(m: Moment, units: "F" | "C"): [string, string, string?] {
  const [icon, title, sub] = momentBase(m, units);
  const from = m.kind === "rhythm_changed" || m.kind === "home_changed" || m.kind === "pet" ? null : sourceText(m.source);
  return [icon, title, [sub, from].filter(Boolean).join(" · ") || undefined];
}

function momentBase(m: Moment, units: "F" | "C"): [string, string, string?] {
  switch (m.kind) {
    case "rhythm_started": return ["◐", "Got into bed · your night started", m.fitted ? "later than usual, so the plan was squeezed to fit before your warm wake" : undefined];
    case "room_cold": return ["·", m.text ?? "The room was cold", "the plan wasn't changed for it"];
    case "sleep": return ["◑", m.text ?? "The night moved on", "until then your side held the getting-into-bed temperature"];
    case "active": return ["·", m.text ?? "Active, not sleeping yet", m.minutes ? `${durText(m.minutes)} · not counted as sleep` : "not counted as sleep"];
    case "out_of_bed": return ["○", `Out of bed ${m.minutes} min`, m.corrected ? "you corrected this" : "your side stayed ready"];
    case "corrected_stretch": return ["✎", m.who === "pet" ? "That was the pet" : "That was me", "you corrected this"];
    case "hot_flash": return ["❄", `Hot flash ${Math.round(m.minutes ?? 15)} min${m.extended ? ` (+${m.extended * 5})` : ""}`, m.stopped_at ? "stopped early" : undefined];
    case "cold_flash": return ["☼", `Cold flash ${Math.round(m.minutes ?? 15)} min${m.extended ? ` (+${m.extended * 5})` : ""}`];
    case "adjust": {
      const net = m.temp_c != null ? `set to ${tempNum(m.temp_c, units)}°` : deltaText(m.delta_c ?? 0, units);
      const dir = (m.delta_c ?? 0) < 0 ? "cooler" : "warmer";
      // a burst of taps is one entry: say which stage, how many taps, and what they added up to
      const what = m.phase_name ? `Made ${m.phase_name} ${dir}` : `Made it ${dir}`;
      const taps = m.count && m.count > 1 ? `${m.count} taps, ` : "";
      return ["±", what, m.temp_c != null ? `${taps}${net}` : `${taps}${net} in all`];
    }
    case "adjust_cleared": return ["↺", "Went back to the rhythm"];
    case "tonight_skip": return ["○", "Turned off for the night"];
    case "tonight_end": return ["○", "Ended the night by hand"];
    case "tonight_resume": return ["●", "Turned back on"];
    case "tonight_pause": return ["‖", "Paused for an hour"];
    case "tonight_start_now": return ["▸", "Started by hand"];
    case "rhythm_changed": return ["✎", (m.count as number) > 1 ? `Rhythm changed ${m.count} times` : "Rhythm changed"];
    case "rhythm_restarted": return ["◐", m.text ?? "Back in bed · your night carried on"];
    case "home_changed": return m.home === false ? ["↗", "Left home", m.why || "pre-condition waits while you're out"]
      : m.home === true ? ["⌂", "Back home", m.why || undefined] : ["·", "Home or away not known", m.why || undefined];
    case "pet": return ["∴", m.text ?? "Looked like a pet on the bed",
      [m.minutes ? `for ${durText(m.minutes)}` : "", m.with_person ? "its moving about isn't counted as yours" : "didn't start or end your night"].filter(Boolean).join(" · ")];
    default: return ["·", m.kind.replace(/_/g, " ")];
  }
}

export default function SleepScreen() {
  const { me, snap, say } = useApp();
  const solo = useSolo();
  const [nights, setNights] = useState<Night[] | null>(null);
  // "?night=2026-11-06" (from the Today card on Tonight) opens that night instead of the newest
  const loc = useLocation();
  const wanted = /^\d{4}-\d{2}-\d{2}$/.test(new URLSearchParams(loc.search).get("night") ?? "") ? new URLSearchParams(loc.search).get("night") : null;
  const [date, setDate] = useState<string | null>(wanted);
  // three sections: the night itself, its review and suggestions (#review, where notifications and Tonight's cards
  // link), and the history of nights (#history)
  const nav = useNavigate();
  const tab: "night" | "review" | "history" = loc.hash === "#review" ? "review" : loc.hash === "#history" ? "history" : "night";
  const setTab = (t: "night" | "review" | "history") => nav({ pathname: loc.pathname, search: loc.search, hash: t === "night" ? "" : `#${t}` }, { replace: true });
  useEffect(() => { if (wanted) setDate(wanted); }, [wanted]);
  const [night, setNight] = useState<Night | null>(null);
  const [stageSrc, setStageSrc] = useState<string | null>(null);
  const [allStages, setAllStages] = useState<StageSrc[]>([]);
  const minute = snap ? Math.floor(snap.now / 120) : 0;
  const inProgress = !!(date && (night?.date === date ? night.in_progress : nights?.find(x => x.date === date)?.in_progress));
  const prevMin = useRef(minute);
  const [liveTick, setLiveTick] = useState(0);
  useEffect(() => {
    if (prevMin.current === minute) return;
    prevMin.current = minute;
    // (also while the bed's maker still records a night that is over here: its stages can arrive any moment)
    if (inProgress || (night?.date === date && night?.maker_recording)) setLiveTick(t => t + 1);
  }, [minute, inProgress, night, date]);
  const [pets, setPets] = useState<{ id: string; name: string }[]>([]);
  useEffect(() => { api.get<{ pets: { id: string; name: string }[] }>("/api/pets").then(r => setPets(r.pets)).catch(() => setPets([])); }, []);
  // before tonight has anything, open on last night
  const [nightsErr, setNightsErr] = useState(false);
  const [refused, setRefused] = useState<string | null>(null);       // the server keeps these nights to their person
  const [retry, setRetry] = useState(0);
  useEffect(() => {
    if (!me) return;
    setNightsErr(false);
    api.get<Night[]>(`/api/people/${me.id}/nights?count=7`)
      .then(n => { setNights(n); setNightsErr(false); setRefused(null); setDate(d => d ?? (n[0]?.has_data || !n[1]?.has_data ? n[0]?.date : n[1].date) ?? null); })
      .catch(e => { setRefused(refusal(e)); setNightsErr(true); });
  }, [me?.id, liveTick, retry]);
  const [nightErr, setNightErr] = useState(false);
  const [late, setLate] = useState("");
  const shownNight = useRef<Night | null>(null);
  useEffect(() => {
    if (!me || !date) return;
    setNightErr(false);
    api.get<Night>(`/api/people/${me.id}/night?date=${date}`)
      .then(x => { shownNight.current = x; setNight(x); setNightErr(false); })
      .catch(() => { setNight(x => (x && x.date === date ? x : null)); setNightErr(true); });
  }, [me?.id, date, liveTick, retry, late]);
  // asking for the stages can bring in the bed maker's staging for that night; the night's numbers, read at the same
  // moment, are then read once more so they follow it too
  useEffect(() => { if (me && date) api.get<StageSrc[]>(`/api/people/${me.id}/stages?date=${date}`).then(st => {
    setAllStages(st);
    const n = shownNight.current;
    if (st.some(x => x.kind === "orion") && !(n?.date === date && (n.stages?.kind === "orion" || n.stages?.kind === "wearable"))) setLate(date);
    // ... and so that it says whether the maker is still recording it: that is learned by the same asking
    else if (st.some(x => x.kind === "orion") && n?.date === date && n.maker_recording) setLate(`${date}:recorded`);
    else if (snap?.system.driver === "orion-cloud" && !st.some(x => x.kind === "orion") && !(n?.date === date && n.maker_recording)) setLate(`${date}:recording`);
  }).catch(() => setAllStages([])); }, [me?.id, date, liveTick, retry]);
  if (!me || !snap) return null;
  const blind = solo?.s.bed.feels_you === false;               // this bed can't tell when someone is in it: only what it did
  const u = me.settings.units;
  const n = night;
  const measured = !!n && ((n.settled_min ?? 0) > 0 || n.hr_avg != null);      // (some beds only know that you're in them)
  const rate = async (patch: { temp?: string; note?: string; rested?: number }) => {
    if (!n) return;
    try {
      await api.post(`/api/people/${me.id}/feedback`, { date: n.date, ...patch });
      setNight({ ...n, feedback: { ...(n.feedback ?? {}), ...patch } });
      say(patch.note !== undefined ? "Saved. It's used when tuning your nights." : "Thanks. That helps tune your nights.");
    } catch { say("Couldn't save that"); }
  };

  return (
    <div className="screen">
        <PetQuestion person={me.id} />
      <div className="k">Sleep</div>
      <div className="seg sleep-tabs" role="tablist" aria-label="Sleep sections">
        {([["night", "Night"], ["review", "Review"], ["history", "History"]] as const).filter(([id]) => !(blind && id === "history")).map(([id, l]) =>
          <button key={id} role="tab" aria-selected={tab === id} className={tab === id ? "on" : ""} onClick={() => setTab(id)}>{l}</button>)}
      </div>
      {tab === "review" && (() => {
        const { date: d, older, newer } = reviewNight(nights ?? [], date);
        const label = (nights ?? []).find(x => x.date === d)?.label ?? (d ? new Date(d + "T12:00:00").toLocaleDateString([], { weekday: "short", month: "short", day: "numeric" }) : "Last night");
        return <SleepReview pid={me.id} date={d} label={label} units={u} say={say} onDate={setDate} older={older} newer={newer} />;
      })()}
      {tab === "history" && <><h1 className="only-read">Sleep history</h1><SleepHistory pid={me.id} onOpen={d => { setDate(d); setTab("review"); }} /></>}
      {tab === "night" && <>
      {(() => {
        const list = nights ?? [];
        const idx = list.findIndex(x => x.date === date);
        const older = idx >= 0 && idx < list.length - 1 ? list[idx + 1] : null;
        const newer = idx > 0 ? list[idx - 1] : null;
        const week = [...list].slice(0, 7).reverse();
        const barMin = (x: Night) => (n && !n.away && n.has_data && x.date === n.date ? n.in_bed_min : x.in_bed_min);
        const maxMin = Math.max(480, ...week.flatMap(x => [barMin(x) ?? 0, x.has_data ? stageTotal(x.stage_totals) : 0]));
        const weekWithTotals = week.filter(x => x.has_data && stageTotal(x.stage_totals) > 0);
        const weekDevices = [...new Set(weekWithTotals.map(x => x.stage_totals_from).filter((d): d is string => !!d))];
        const legendLabel = weekDevices.length === 1 ? `${weekDevices[0]} totals` : "Stage totals";
        return <>
          <div className="daynav">
            <button aria-label="Previous night" data-key="arrowleft" disabled={!older} onClick={() => older && setDate(older.date)}>‹</button>
            <div style={{ textAlign: "center" }}><h1 style={{ fontSize: 24 }}>{n?.in_progress ? "Tonight" : n?.label ?? "…"}</h1>
              <span className="mute" style={{ fontSize: 12.5 }}>{n?.in_progress ? "so far" : n ? "night of" : "\u00a0"}</span></div>
            <button aria-label="Next night" data-key="arrowright" disabled={!newer} onClick={() => newer && setDate(newer.date)}>›</button>
          </div>
          {week.length > 1 && !blind && <div className="week" role="tablist" aria-label="Last 7 nights">
            {week.map(x => { const d = new Date(x.date + "T12:00:00"); const sel = x.date === date; const m = barMin(x);
              const summary = x.has_data && stageTotal(x.stage_totals) > 0;
              const title = `${x.label}${m != null ? ` · ${hShort(m)} ${x.slept_away ? "slept away" : "in bed"}` : ""}${summary ? ` · ${stageLabel(x.stage_totals!, x.stage_totals_from)}` : ""}`;
              return <button key={x.date} role="tab" aria-selected={sel} className={sel ? "on" : ""} onClick={() => setDate(x.date)} title={title}>
                <span className="bar"><i className="week-bed" style={{ height: `${x.has_data ? Math.max(6, ((m ?? 0) / maxMin) * 100) : 0}%` }} />
                  {x.has_data && <SleepStageBar totals={x.stage_totals} from={x.stage_totals_from} vertical scale={maxMin} />}
                </span>
                <span className="d">{x.in_progress ? "Now" : d.toLocaleDateString([], { weekday: "narrow" })}</span>
                <span className="h">{x.has_data ? hShort(m) : x.away ? "away" : "—"}</span></button>; })}
          </div>}
          {weekWithTotals.length > 0 && <div className="stagekey stage-week-key" aria-label="Weekly chart legend">
            <span><i className="inbed-key" />In bed</span>
            {STAGE_ORDER.map(stage => <span key={stage}><i style={{ backgroundColor: STAGE_COLOR[stage] }} />{stage === "rem" ? "REM" : stage[0].toUpperCase() + stage.slice(1)}</span>)}
            <span>{legendLabel}</span>
          </div>}
        </>;
      })()}
      {!n ? (
        nightsErr && !nights && refused ? (
          <p className="mute">{refused}</p>
        ) : nightsErr && !nights ? (
          <div style={{ display: "grid", gap: 10, justifyItems: "start" }}>
            <p className="mute">Couldn't load your nights right now.</p>
            <button type="button" className="btn" onClick={() => setRetry(r => r + 1)}>Try again</button>
          </div>
        ) : nightErr ? (
          <div style={{ display: "grid", gap: 10, justifyItems: "start" }}>
            <p className="mute">Couldn't load this night right now.</p>
            <button type="button" className="btn" onClick={() => setRetry(r => r + 1)}>Try again</button>
          </div>
        ) : nights && nights.length === 0 ? (
          <p className="mute">No nights recorded yet.</p>
        ) : (
          <p className="mute">Loading…</p>
        )
      ) : n.away ? (
        <div className="card"><p>You were away.</p><p className="mute" style={{ fontSize: 13 }}>Nothing is shown for this night because you weren't in bed.</p></div>
      ) : !n.has_data || n.idle ? (
        n.in_progress
          ? <div className="card"><p>Nothing recorded yet tonight.</p><p className="mute" style={{ fontSize: 13 }}>{blind ? "Once your night starts" : "Once you're in bed"}, this fills in as the night goes.</p></div>
          : <div className="card"><p>Nothing recorded for this night.</p><p className="mute" style={{ fontSize: 13 }}>{blind ? "The bed was off, or this phone was." : solo ? "This phone was off, or the bed didn't notice anyone." : <>The bed didn't see anyone on your side. If you were in bed, check your side in <SettingLink id="side">Settings → Side of the bed</SettingLink>.</>}</p></div>
      ) : (<>
        <div className="tcols">
        <section className="tcol">
        <p className="sleep-story">{blind ? `This bed can't tell when you're in it, so here is what it did.${flashes(n)}` : story(n, snap.tz, !!solo)}</p>
        {solo && solo.s.bed.kind !== "orion" && !blind && !measured && !n.in_progress && <p className="mute" style={{ fontSize: 13 }}>This bed knows when you're in it, but doesn't measure sleep or heart rate.</p>}
        {!blind && <div className="stats">
          {measured && <div className="stat"><span className="v">{hm(n.settled_min)}</span><span className="l">asleep, about<Tip label="How this is worked out" text={n.times_from === "orion" ? "From Orion's own sleep stages for this night, not a medical measurement." : n.times_from === "watch" && n.stages?.kind === "wearable" && (n.stages.totals.light ?? 0) + (n.stages.totals.deep ?? 0) + (n.stages.totals.rem ?? 0) > 0 ? "From your watch or ring's sleep stages, not a medical measurement." : "An estimate from the bed's sensors (how still you were and your heart rate), not a medical measurement."} /></span></div>}
          {n.time_to_settle_min != null && <div className="stat"><span className="v">{hm(n.time_to_settle_min)}</span><span className="l">to drift off</span></div>}
          <div className="stat"><span className="v">{n.times_up ?? 0}</span><span className="l">{timesUp(n.times_up ?? 0, !!n.slept_away)}{n.up_minutes ? ` · ${n.up_minutes} min in all` : ""}</span></div>
          {n.hr_avg != null && <div className="stat"><span className="v">{n.hr_avg}</span><span className="l">heart rate, average{n.hr_low != null ? ` · lowest ${n.hr_low}` : ""}</span></div>}
          {n.br_avg != null && <div className="stat"><span className="v">{n.br_avg}</span><span className="l">breaths a minute</span></div>}
          <div className="stat"><span className="v">{n.tracking_c != null ? `±${(u === "F" ? n.tracking_c * 1.8 : n.tracking_c).toFixed(1)}°` : "—"}</span><span className="l">bed vs plan, average gap</span></div>
        </div>}
        {allStages.length > 0 && !blind && (() => {
          const seen = new Set<string>();
          const uniqueStages = allStages.filter(x => {
            const k = (x.kind === "estimate" ? "bed estimate" : x.label.split(" · ")[0]).trim().toLowerCase();
            if (seen.has(k)) return false;
            seen.add(k);
            return true;
          });
          const src = uniqueStages.find(x => x.id === stageSrc) ?? uniqueStages.find(x => x.id === n.stages?.id) ?? uniqueStages.find(x => x.kind !== "summary") ?? uniqueStages[0];
          const t = src.totals; const tot = Object.values(t).reduce((p, q) => p + q, 0) || 1;
          return <Fold id="sleep.stages" title="Sleep stages" defaultOpen
            summary={`deep ${hm(t.deep ?? 0)} · REM ${hm(t.rem ?? 0)}`}><div className="card">
            {src.kind === "estimate" && <span className="faint" style={{ fontSize: 12 }}>Bed estimate: a rough guide, worked out from the bed's heart rate, breathing and movement readings<Tip label="What the bed estimate is" text="Ember & Tide works these stages out itself from what the bed senses. Lying still and awake can look like light sleep, so take it as a rough guide, not a measurement. When something better has stages for a night (your watch or ring, or the bed maker's own sleep staging), that is shown instead, unless you chose to trust the bed more. You can turn the bed estimate off in Settings, under Sleep data." /></span>}
            {src.kind === "summary" && <span className="faint" style={{ fontSize: 12 }}>{src.label.split(" · ")[0]} reports minutes per stage, but not when each stage happened, so there's no timeline.</span>}
            {src.kind === "wearable" && <span className="faint" style={{ fontSize: 12 }}>From your {/ring|oura/i.test(src.label) ? "ring" : "watch"} ({src.label.split(" · ")[0]})</span>}
            <div style={{ display: "flex", height: 8, borderRadius: 4, overflow: "hidden" }}>{["deep", "light", "rem", "awake"].map(k => <span key={k} style={{ width: `${(t[k] ?? 0) / tot * 100}%`, background: STAGE_COLOR[k] }} />)}</div>
            <div className="stagekey">{["deep", "light", "rem", "awake"].map(k => <span key={k}><i style={{ background: STAGE_COLOR[k] }} />{k === "rem" ? "REM" : k[0].toUpperCase() + k.slice(1)}<b>{hm(t[k] ?? 0)}</b></span>)}</div>
            {src.kind !== "summary" && <Hypnogram src={src} tz={snap.tz} />}
            {uniqueStages.length > 1 && <div className="chips">{uniqueStages.map(x => <button key={x.id} className="chip" aria-pressed={x.id === src.id} onClick={() => setStageSrc(x.id)}>{x.kind === "estimate" ? "Bed estimate" : x.label.split(" · ")[0]}</button>)}</div>}
            <span className="faint" style={{ fontSize: 11.5 }}>From {src.label}{src.agree_with_first != null ? ` · agrees ${Math.round(src.agree_with_first * 100)}% with ${uniqueStages[0].label.split(" · ")[0]}` : ""}</span>
          </div></Fold>; })()}
        {n.maker_recording && !n.in_progress && <p className="mute" style={{ fontSize: 13 }}>{n.maker_recording} is still recording this night, so its sleep stages aren't here yet. They arrive by themselves once {n.maker_recording} closes the night. To get them now, end sleep tracking in the {n.maker_recording} app{me.settings.end_maker_session || solo ? "." : <>, or have it ended with your night from now on: <SettingLink id="end-maker-session">{`End ${n.maker_recording}'s sleep tracking with my night`}</SettingLink>.</>}</p>}
        {allStages.length === 0 && !blind && !n.in_progress && me.settings.bed_stage_estimate === false && <p className="mute" style={{ fontSize: 13 }}>No sleep stages for this night. They show here when your watch, your ring or the bed's maker has them. The bed's own estimate is turned off in Settings, under Sleep data.</p>}
        {(n.series?.length ?? 0) >= 3 && <div className="card"><NightChart n={n} units={u} tz={snap.tz} blind={blind} />
          <div className="chartlegend"><span style={{ color: "var(--acc)" }}><i />plan</span><span><i style={{ opacity: .45 }} />bed</span>{n.series!.some(p => p.hr != null) && <span style={{ color: "var(--warm)" }}><i />heart rate</span>}{!blind && <span><i className="lg-in" />in bed</span>}</div></div>}
        </section>
        <section className="tcol">
        {n.ring && <RingCard ring={n.ring} units={u} date={n.date} />}
        {(n.naps ?? []).length > 0 && <NapsCard naps={n.naps!} nightMin={n.in_progress ? null : n.night_asleep_min ?? null} />}
        {!n.in_progress && !blind && <NightFix key={n.date} person={me.id} date={n.date} tz={snap.tz} pets={pets}
          ups={n.moments.filter(m => m.kind === "out_of_bed" && !m.corrected).map(m => ({ ts: m.ts, minutes: m.minutes }))}
          onChanged={() => {
            api.get<Night>(`/api/people/${me.id}/night?date=${n.date}`).then(setNight).catch(() => {});
            api.get<Night[]>(`/api/people/${me.id}/nights?count=7`).then(setNights).catch(() => {});
          }} />}
        {!n.in_progress && (
          <div className="card">
            <span>{n.voice?.checkin ?? "How was the temperature?"}</span>
            <div className="chips">{[["cold", "Too cold"], ["right", "Just right"], ["warm", "Too warm"]].map(([k, l]) =>
              <button key={k} className="chip" aria-pressed={n.feedback?.temp === k} onClick={() => rate({ temp: k })}>{l}</button>)}</div>
            <span style={{ marginTop: 6 }}>How rested do you feel?</span>
            <div className="chips">{[1, 2, 3, 4, 5].map(k => <button key={k} className="chip" aria-pressed={n.feedback?.rested === k} onClick={() => rate({ rested: k })}>{["Wrecked", "Tired", "OK", "Good", "Great"][k - 1]}</button>)}</div>
            <NoteBox key={n.date} initial={n.feedback?.note ?? ""} onSave={note => rate({ note })} />
          </div>
        )}
        <Fold id="sleep.moments" title="The night" defaultOpen summary={n.moments.length ? `${n.moments.length} moment${n.moments.length === 1 ? "" : "s"}` : "a quiet night"}>
        <div className="card" style={{ gap: 0 }}>
          {n.moments.length ? n.moments.map((m, i) => { const [g, t, sub] = momentText(m, u); return (
            <div className="moment" key={i}><span className="tm">{clock(m.ts, snap.tz)}</span><span aria-hidden>{g}</span><span>{t}{sub && <small>{sub}</small>}</span></div>); })
            : <p className="mute">A quiet night: nothing changed.</p>}
        </div>
        </Fold>
        </section>
        </div>
      </>)}
      </>}
    </div>
  );
}


function NoteBox({ initial, onSave }: { initial: string; onSave: (note: string) => void }) {
  const [v, setV] = useState(initial);
  return (
    <div style={{ display: "grid", gap: 6, marginTop: 6 }}>
      <span>Anything else? <small className="mute">In your own words, like "woke up hot around 3" or "feet were cold".</small></span>
      <textarea value={v} maxLength={2000} rows={3} onChange={e => setV(e.target.value)} placeholder="How do you feel?" style={{ background: "var(--bg)", color: "var(--text)", border: "1px solid var(--line2)", borderRadius: 10, padding: "8px 10px", font: "inherit", resize: "vertical" }} />
      {v !== initial && <button className="btn pri" style={{ justifySelf: "start" }} onClick={() => onSave(v)}>Save note</button>}
    </div>
  );
}

