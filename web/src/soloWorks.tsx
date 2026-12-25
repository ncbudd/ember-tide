import type { ReactNode } from "react";
import Sheet from "./components/Sheet";
import { BED_NAMES, type Kind } from "./soloBeds";

/**
 * What this app can and can't do with each bed, in one list: before connecting it, and later in Settings → Your bed.
 * `feels`: the bed notices who is in it (an Orion does; a Sleepme dock with a Sleep Tracker does, null = depends on that).
 */
export const KEEPS: Kind[] = ["orion", "free-sleep", "ooler"];
const YOUR: Record<Kind, string> = { ...BED_NAMES, "ha-climate": "bed", "free-sleep": "Pod" };

export function worksWith(kind: Kind, feels: boolean | null): { yes: ReactNode[]; no: ReactNode[] } {
  const bed = YOUR[kind], keeps = KEEPS.includes(kind), blue = kind === "bedjet" || kind === "ooler", home = kind === "free-sleep" || kind === "ha-climate";
  const start = "Your night starts at your bedtime, or when you plug in the phone.";
  const yes: (ReactNode | false)[] = [
    <><b>Your nights.</b> Your own temperatures from bedtime to waking, with other times at the weekend.</>,
    <><b>Changes at any moment.</b> Warmer, cooler, hot and cold flash, a nap, off for tonight.</>,
    <><b>Working in the background.</b> Lock the phone, turn its screen off or use other apps.</>,
    keeps && <><b>Phone off or empty.</b> {kind === "orion" ? "Orion holds about a week of your plan, so the bed carries on." : `The ${bed} has your plan and carries on.`}</>,
    !(kind === "orion" || kind === "sleepme" && feels !== false) && <><b>Autopilot.</b> It suggests small changes from what you press at night and how you say it felt.</>,
    kind === "orion" && <><b>Noticing you.</b> Late or early, your night starts when you get in. You see your sleep, heart rate and history, and Autopilot learns from them.</>,
    kind === "sleepme" && feels !== false && <><b>Noticing you{feels === null ? ", with a Sleep Tracker" : ""}.</b> Your night starts when you get in, you see when you were in bed, and Autopilot learns from it.</>,
  ];
  const no: (ReactNode | false)[] = [
    !keeps && <><b>Phone off or empty.</b> Nothing moves the bed then: it stays at its last temperature. So keep the phone on its charger at night.</>,
    kind === "orion" && <><b>More than a week with the phone off.</b> Orion then has only your usual week from this app: no changes from Autopilot, and on days with your Orion alarm off the bed stays on until you turn it off.</>,
    kind === "free-sleep" && <><b>A side in away mode.</b> The Pod runs no plan for it. Turn away mode off in free-sleep first.</>,
    kind === "orion" ? false : kind === "sleepme" && feels !== false ? <><b>Sleep stages and heart rate.</b> Ember & Tide doesn't read them from Sleepme yet.{feels === null ? ` Without a tracker the bed can't tell when you're in it. ${start}` : ""}</>
      : <><b>Noticing you.</b> This bed can't tell when you're in it. {start} There's no sleep history.</>,
    kind === "bedjet" && <><b>Colder than your room.</b> A BedJet cools with the air of the room.</>,
    blue && <><b>From another room.</b> The phone has to be near the bed{kind === "ooler" ? " for changes" : ""}, and the {bed}'s own app closed.</>,
    home && <><b>Away from home.</b> {kind === "free-sleep" ? "Changes need" : "It needs"} your home Wi-Fi.</>,
    <><b>Only with a server:</b> both sides in one app, the watch app, widgets, alerts, bedside dials and Home Assistant{kind === "ha-climate" ? " automations" : ""}. You can move to one later.</>,
  ];
  return { yes: yes.filter(Boolean), no: no.filter(Boolean) };
}

const Mark = ({ ok }: { ok?: boolean }) => <svg viewBox="0 0 24 24" aria-hidden><path d={ok ? "m5 12.5 4.5 4.5L19 7.5" : "M6 12h12"} fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" /></svg>;

export function WorksSheet({ kind, feels, onClose }: { kind: Kind; feels: boolean | null; onClose: () => void }) {
  const { yes, no } = worksWith(kind, feels);
  return <Sheet onClose={onClose} aria-labelledby="works-title">
    <h2 id="works-title" style={{ fontSize: 20 }}>{kind === "ha-climate" ? "What works with your bed" : `What works with your ${YOUR[kind]}`}</h2>
    <h3 className="works-h">Works</h3>
    <ul className="works">{yes.map((x, i) => <li key={i} data-ok><Mark ok /><span>{x}</span></li>)}</ul>
    <h3 className="works-h">Doesn't</h3>
    <ul className="works">{no.map((x, i) => <li key={i}><Mark /><span>{x}</span></li>)}</ul>
    <button type="button" className="btn big" onClick={onClose}>Got it</button>
  </Sheet>;
}
