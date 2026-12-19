"""The + and − steppers (and the ‹ › night arrows) are plain buttons: each says type="button" and has a name, and the
shared button style keeps a quick double tap from selecting the sign, opening the copy menu or zooming the page.
Steppers are found by their glyph in web/src, so a new one is checked without being listed here."""
import pathlib
import re

WEB = pathlib.Path(__file__).resolve().parents[2] / "web" / "src"
THEME = (WEB / "theme.css").read_text(encoding="utf8")
COMPACT = (WEB / "compact.css").read_text(encoding="utf8")

STEPPER_TEXT = re.compile(r"[−+‹›–-](?:\s*<small>[^<]*</small>|\s*[A-Za-z]+)?")
STEPPER_FILES = {
    "components/BedLayout.tsx", "components/FlashPrefs.tsx", "components/GuestCard.tsx", "components/SleepReview.tsx",
    "screens/RhythmScreen.tsx", "screens/Simple.tsx", "screens/SimpleApp.tsx", "screens/SleepScreen.tsx",
    "screens/Tonight.tsx", "studio/Autopilot.tsx", "studio/Guest.tsx", "studio/RhythmEditor.tsx",
}
STEPPER_BOXES = (".stepper", ".steps", ".sa-steps", ".sa-pair", ".guest-steps", ".daynav")


def _tag_end(src: str, i: int) -> int:
    """Index of the > that closes the tag starting before i, skipping {…} expressions and quoted strings."""
    depth, quote = 0, ""
    while i < len(src):
        c = src[i]
        if quote:
            if c == "\\":
                i += 1
            elif c == quote:
                quote = ""
        elif c in "\"'`":
            quote = c
        elif c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
        elif c == ">" and depth == 0:
            return i
        i += 1
    return -1


def _steppers():
    """(file, line, attributes, content) for every button whose content is a stepper glyph."""
    for path in sorted(WEB.rglob("*.tsx")):
        src = path.read_text(encoding="utf8")
        for m in re.finditer(r"<button(?=[\s>])", src):
            end = _tag_end(src, m.end())
            if end < 0:
                continue
            close = src.find("</button>", end)
            if close < 0:
                continue
            content = src[end + 1:close].strip()
            if STEPPER_TEXT.fullmatch(content):
                yield path.relative_to(WEB).as_posix(), src.count("\n", 0, m.start()) + 1, src[m.end():end], content


def _rules(css: str):
    """(selector, body) for every rule, at-rule wrappers included as their own selectors."""
    return re.findall(r"([^{}]+)\{([^{}]*)\}", css)


def test_the_stepper_search_finds_the_steppers():
    found = list(_steppers())
    assert len(found) >= 36, f"expected at least 36 steppers, found {len(found)}"
    files = {f for f, *_ in found}
    assert STEPPER_FILES <= files, f"no steppers found in: {sorted(STEPPER_FILES - files)}"


def test_every_stepper_is_a_plain_button():
    bad = [f"{f}:{n} {c!r}" for f, n, attrs, c in _steppers() if not re.search(r'(?<![\w-])type="button"', attrs)]
    assert not bad, "steppers without type=\"button\":\n" + "\n".join(bad)


def test_every_stepper_has_a_name():
    named = re.compile(r'aria-label=(?:"[^"]*\S[^"]*"|\{`[^`]*\S[^`]*`\})')
    bad = [f"{f}:{n} {c!r}" for f, n, attrs, c in _steppers() if not named.search(attrs)]
    assert not bad, "steppers without an aria-label:\n" + "\n".join(bad)


def test_buttons_cannot_be_selected_and_take_fast_taps():
    m = re.search(r"(?m)^button\{([^}]*)\}", THEME)
    assert m, "theme.css should have a bare button{…} rule"
    body = m.group(1).replace(" ", "")
    for prop in ("-webkit-user-select:none", "user-select:none", "-webkit-touch-callout:none",
                 "touch-action:manipulation"):
        assert re.search(rf"(?:^|;){re.escape(prop)}(?:;|$)", body), f"theme.css:button{{…}} lacks {prop}"


def test_typed_text_stays_selectable():
    for name, css in (("theme.css", THEME), ("compact.css", COMPACT)):
        for sel, body in _rules(css):
            if re.search(r"\b(?:input|textarea|select)\b|contenteditable|code\.secret", sel):
                assert "user-select:none" not in body.replace(" ", ""), f"{name}: {sel.strip()} can't be selected"
    secret = [body for sel, body in _rules(THEME) if "code.secret" in sel]
    assert any("user-select:all" in b.replace(" ", "") for b in secret), "code.secret should stay user-select:all"
    bad = [f"{f}:{n}" for f, n, attrs, _ in _steppers() if re.search(r"userSelect|touchAction|WebkitTouchCallout", attrs)]
    assert not bad, "steppers with inline selection or touch styles (use the shared button rule):\n" + "\n".join(bad)


def test_stepper_styles_keep_the_focus_ring():
    for name, css in (("theme.css", THEME), ("compact.css", COMPACT)):
        for sel, body in _rules(css):
            s = sel.strip()
            if s == "button" or any(box in s for box in STEPPER_BOXES):
                assert not re.search(r"outline:\s*(?:none|0)\b", body), f"{name}: {s} hides the focus ring"
    assert re.search(r"(?m)^:focus-visible\{[^}]*outline:", THEME), "the global :focus-visible ring should stay"
