import { type RefObject, useEffect, useLayoutEffect, useState } from "react";
import { useLocation } from "react-router-dom";
import { resolveHash } from "./registry";
import { norm } from "./search";

const ROWS = ".row, .item, .rowbtn, .fld";

function matchRow(rows: Iterable<HTMLElement>, title: string): HTMLElement | null {
  const want = norm(title);
  let best: { el: HTMLElement; rank: number; len: number } | null = null;
  for (const r of rows) {
    if (r.querySelector(".fold-head")) continue;
    const t = norm(r.textContent ?? "");
    const aria = norm([r.getAttribute("aria-label"), ...[...r.querySelectorAll("[aria-label]")].map(x => x.getAttribute("aria-label"))].join(" "));
    const rank = t.startsWith(want) ? 0 : t.includes(want) || aria.includes(want) ? 1 : -1;
    if (rank < 0) continue;
    const len = t.length;
    if (!best || rank < best.rank || (rank === best.rank && len < best.len)) best = { el: r, rank, len };
  }
  return best?.el ?? null;
}

/** The row inside a section for a setting: one whose words start with its name first, else one that contains it
 *  ("Alex can change your temperature"); the shortest wins, so a whole card doesn't beat its row. */
function findRow(sec: Element, title: string): HTMLElement | null {
  return matchRow([...sec.querySelectorAll<HTMLElement>(ROWS)].filter(r => !r.closest("[hidden]")), title);
}

/** Same match for rows inside closed nested folds of the section, inside the section's own body. */
function findHiddenRow(sec: Element, title: string): HTMLElement | null {
  const ownBody = sec.querySelector(":scope > .fold > .fold-body");
  if (!ownBody) return null;
  return matchRow([...ownBody.querySelectorAll<HTMLElement>(ROWS)].filter(r => {
    const fb = r.closest(".fold-body");
    return !!fb && fb !== ownBody && fb.hasAttribute("hidden");
  }), title);
}

function open(sec: Element) {
  const head = sec.querySelector<HTMLButtonElement>(":scope > .fold > .fold-head[aria-expanded=false]");
  if (head && !head.disabled) head.click();
}

function highlight(target: HTMLElement, isRow: boolean) {
  target.scrollIntoView?.({ block: isRow ? "center" : "start", behavior: "smooth" });
  target.classList.remove("jump-hl");
  void target.offsetWidth;                               // restart the animation when the same link is used again
  target.classList.add("jump-hl");
  window.setTimeout(() => target.classList.remove("jump-hl"), 2600);
}

/**
 * Follow a link like /settings#alarm or /studio/settings#notify: open the section, scroll to the setting and light it
 * up for a moment, so it's obvious where you landed. Works for any row on the page; registry.ts maps the name.
 */
let handled = "";                                       // one jump per navigation (effects can run twice)

export function useSettingJump(root: RefObject<HTMLElement | null>, ready: boolean) {
  const loc = useLocation();
  useEffect(() => {
    if (!ready) return;
    const hit = resolveHash(loc.hash);
    const el = root.current;
    const key = loc.key + loc.hash;
    if (!hit || !el || handled === key) return;
    let timer = 0, tries = 0;
    const go = () => {
      const sec = el.querySelector(`[data-section="${hit.section.id}"]`);
      if (!sec) { if (tries++ < 20) timer = window.setTimeout(go, 100); return; }  // still loading
      if (handled === key) return;
      handled = key;
      open(sec);
      window.setTimeout(() => {
        const title = hit.setting && norm(hit.setting.title) !== norm(hit.section.title) ? hit.setting.title : null;
        const row = title ? findRow(sec, title) : null;
        if (row || !title) { highlight((row ?? sec) as HTMLElement, !!row); return; }
        const hiddenRow = findHiddenRow(sec, title);
        if (!hiddenRow) { highlight(sec as HTMLElement, false); return; }
        const head = hiddenRow.closest(".fold")?.querySelector<HTMLButtonElement>(":scope > .fold-head");
        if (head && head.getAttribute("aria-expanded") === "false" && !head.disabled) head.click();
        window.setTimeout(() => highlight(hiddenRow, true), 60);
      }, 60);
    };
    go();
    return () => window.clearTimeout(timer);
  }, [loc.hash, loc.key, ready]);
}

/**
 * Narrow the page to what a search found: a section shows when its words match, or when search found a setting in it
 * by another word (`sections`, from the registry: "dog" finds Pets). Inside a shown section, rows that match stay and
 * the rest hide, unless nothing in it matched by words (then all of it shows). Group headings stay above something.
 */
export function useSettingsFilter(root: RefObject<HTMLElement | null>, query: string, sections: Set<string>): number | null {
  const [count, setCount] = useState<number | null>(null);
  const key = [...sections].sort().join(",");
  useLayoutEffect(() => {
    const el = root.current;
    if (!el) return;
    el.querySelectorAll("[data-miss]").forEach(n => n.removeAttribute("data-miss"));
    const want = norm(query).split(" ").filter(Boolean);
    if (!want.length) { setCount(null); return; }
    const words = (n: Element) => norm(`${n.textContent ?? ""} ${[...n.querySelectorAll("[aria-label],[data-keywords]")].map(x => `${x.getAttribute("aria-label") ?? ""} ${x.getAttribute("data-keywords") ?? ""}`).join(" ")}`);
    const hit = (n: Element) => { const t = words(n); return want.every(w => t.includes(w)); };
    let shown = 0, heading: Element | null = null, any = false;
    const close = () => { if (heading && !any) heading.setAttribute("data-miss", ""); };
    for (const k of [...el.children]) {
      if (k.matches(".settings-group")) { close(); heading = k; any = false; continue; }
      const id = k.getAttribute("data-section");
      const byWords = hit(k), byName = !!id && sections.has(id);
      if (!byWords && !byName) { k.setAttribute("data-miss", ""); continue; }
      shown++; any = true;
      const head = k.querySelector(".fold-head");
      if (!byWords || (head && hit(head))) continue;     // found by another word, or the section's name matched: show all of it
      for (const r of k.querySelectorAll(ROWS)) if (!hit(r) && !r.closest("[data-miss]") && !r.querySelector(".fold-head")) r.setAttribute("data-miss", "");
    }
    close();
    setCount(shown);
  }, [query, key]);
  return count;
}
