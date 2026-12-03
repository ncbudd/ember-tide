"""The one Settings page and its registry stay in step: search, links from other pages and the jump-and-highlight all
read web/src/settings/registry.ts, so every section on the page and every notification switch must be in it."""
import pathlib
import re

WEB = pathlib.Path(__file__).resolve().parents[2] / "web" / "src"
REG = (WEB / "settings" / "registry.ts").read_text(encoding="utf8")
PAGE = (WEB / "settings" / "SettingsPage.tsx").read_text(encoding="utf8")


def _ids(kind: str) -> list[str]:
    block = REG.split(f"export const {kind}")[1].split("];")[0]
    return re.findall(r'\{ id: "([a-z0-9-]+)"', block)


def test_every_section_on_the_page_is_in_the_registry():
    sections = set(_ids("SECTIONS"))
    used = set(re.findall(r'<Sect id="([a-z0-9-]+)"', PAGE)) | set(re.findall(r'data-section="([a-z0-9-]+)"', PAGE))
    assert used, "the page should name its sections"
    assert used <= sections, f"sections on the page but not in registry.ts: {sorted(used - sections)}"


def test_every_registry_section_and_group_is_real():
    groups = set(re.findall(r'\{ id: "([a-z]+)", title:', REG.split("export const GROUPS")[1].split("];")[0]))
    sections = set(_ids("SECTIONS"))
    for sec_group in re.findall(r'group: "([a-z]+)"', REG.split("export const SECTIONS")[1].split("];")[0]):
        assert sec_group in groups
    for sec in re.findall(r'section: "([a-z0-9-]+)"', REG.split("export const SETTINGS")[1].split("];")[0]):
        assert sec in sections, f"setting points at a missing section: {sec}"


def test_setting_ids_are_unique_and_link_safe():
    ids = _ids("SETTINGS")
    assert len(ids) == len(set(ids))
    for i in ids + _ids("SECTIONS"):
        assert re.fullmatch(r"[a-z0-9-]{1,40}", i), i   # notification links only pass [A-Za-z0-9_-]{1,40} anchors


def test_every_notification_switch_can_be_found_by_search():
    prefs = (WEB / "components" / "NotifyPrefs.tsx").read_text(encoding="utf8")
    block = prefs.split("export const NOTIFY_TYPES")[1].split("];")[0] + prefs.split("const QUIET")[1].split(";")[0]
    labels = re.findall(r'\["[a-z_]+", "([^"]+)",', block)
    assert len(labels) >= 18
    titles = set(re.findall(r'title: "([^"]+)"', REG))
    missing = [label for label in labels if label not in titles]
    assert not missing, f"notification switches with no registry entry: {missing}"
