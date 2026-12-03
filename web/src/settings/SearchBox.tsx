import { useEffect, useId, useMemo, useRef, useState } from "react";
import { useNavigate } from "react-router-dom";
import { type Setting, type Surface, settingHref } from "./registry";
import { crumb, didYouMean, related, searchSettings } from "./search";

/** Lists of suggestions are short on purpose: a few good answers beat a long list. */
const SHOW = 6;

/**
 * The search box at the top of Settings. As you type it suggests settings (by name or by other words: "dog" finds
 * Pets), offers a corrected spelling when nothing or only near misses match, and shows related settings next to the
 * best match. Picking one jumps to it (or opens the page it lives on). Arrow keys move, Enter picks, Esc clears.
 * The page underneath narrows to what was found as you type (onFilter).
 */
export default function SearchBox({ surface, ctx, query, onQuery, onFilter }: {
  surface: Surface; ctx: { owner: boolean; app: boolean; studio?: boolean }; query: string;
  onQuery: (q: string) => void; onFilter: (words: string, sections: Set<string>) => void;
}) {
  const nav = useNavigate();
  const id = useId();
  const box = useRef<HTMLDivElement>(null);
  const input = useRef<HTMLInputElement>(null);
  const [open, setOpen] = useState(false);
  const [sel, setSel] = useState(0);

  const r = useMemo(() => {
    const q = query.trim();
    if (!q) return null;
    let hits = searchSettings(q, ctx, SHOW);
    const weak = !hits.length || hits[0].score < 2.5;      // only near misses: a corrected spelling is worth offering
    const fix = weak ? didYouMean(q, ctx) : null;
    if (!hits.length && fix) hits = searchSettings(fix, ctx, SHOW);
    const rel = hits[0] ? related(hits[0].s, new Set(hits.map(h => h.s.id)), ctx, 3) : [];
    return { hits: hits.map(h => h.s), fix, usedFix: !searchSettings(q, ctx, 1).length && !!fix, rel };
  }, [query, ctx.owner, ctx.app, ctx.studio]);

  // the page narrows with the search: by the words typed (or the corrected ones) plus the sections of what was found
  useEffect(() => {
    const words = r?.usedFix && r.fix ? r.fix : query;
    onFilter(r ? words : "", new Set((r?.hits ?? []).filter(s => !s.route).map(s => s.section)));
    setSel(0);
  }, [r]);

  // click or tap outside closes the list (the text and the narrowed page stay)
  useEffect(() => {
    const away = (e: PointerEvent) => { if (!box.current?.contains(e.target as Node)) setOpen(false); };
    document.addEventListener("pointerdown", away);
    return () => document.removeEventListener("pointerdown", away);
  }, []);

  const options = r ? [...r.hits, ...r.rel] : [];
  const pick = (s: Setting) => {
    setOpen(false);
    onQuery("");
    nav(settingHref(s.id, surface), { state: { jump: Date.now() } });
    input.current?.blur();
  };
  const clear = () => { onQuery(""); setOpen(false); input.current?.focus(); };

  const item = (s: Setting, i: number) => (
    <li key={s.id} id={`${id}-${i}`} role="option" aria-selected={sel === i} className={`ss-opt${sel === i ? " on" : ""}`}
      onPointerDown={e => e.preventDefault()} onClick={() => pick(s)} onPointerEnter={() => setSel(i)}>
      <span className="ss-t">{s.label ?? s.title}</span>
      <span className="ss-c">{s.route ? `${crumb(s)} · opens its page ›` : crumb(s)}</span>
    </li>
  );

  return (
    <div className="ss" ref={box}>
      <div className="ss-field">
        <input ref={input} type="search" role="combobox" aria-expanded={open && !!r?.hits.length} aria-controls={`${id}-list`} aria-autocomplete="list"
          aria-activedescendant={open && options.length ? `${id}-${sel}` : undefined} aria-label="Search settings" enterKeyHint="search"
          placeholder="Search, e.g. alarm or dark mode" value={query} autoComplete="off" spellCheck={false}
          onFocus={() => setOpen(true)}
          onChange={e => { onQuery(e.target.value); setOpen(true); }}
          onKeyDown={e => {
            if (e.key === "Escape") { if (open && query) setOpen(false); else clear(); e.preventDefault(); return; }
            if (!options.length) return;
            if (e.key === "ArrowDown") { setOpen(true); setSel(i => (i + 1) % options.length); e.preventDefault(); }
            else if (e.key === "ArrowUp") { setSel(i => (i - 1 + options.length) % options.length); e.preventDefault(); }
            else if (e.key === "Enter") { pick(options[Math.min(sel, options.length - 1)]); e.preventDefault(); }
          }} />
        {query && <button type="button" className="ss-clear" aria-label="Clear search" onClick={clear}>×</button>}
      </div>
      {open && r && (
        <div className="ss-pop">
          {r.fix && !r.usedFix && <button type="button" className="ss-fix" onPointerDown={e => e.preventDefault()} onClick={() => onQuery(r.fix!)}>
            Did you mean <b>{r.fix}</b>?</button>}
          {r.usedFix && <p className="ss-note">Nothing for "{query.trim()}". Showing <b>{r.fix}</b>.</p>}
          {r.hits.length > 0
            ? <ul role="listbox" id={`${id}-list`} aria-label="Settings found" className="ss-list">
                {r.hits.map(item)}
                {r.rel.length > 0 && <li role="presentation" className="ss-h">Related</li>}
                {r.rel.map((s, i) => item(s, r.hits.length + i))}
              </ul>
            : <p className="ss-note">Nothing in Settings matches "{query.trim()}". Try another word, like "cooler", "partner" or "watch".</p>}
        </div>
      )}
    </div>
  );
}
