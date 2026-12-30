"""Default rhythm names follow work days in both directions, while names typed by the person stay as they are."""

from fastapi.testclient import TestClient

from embertide.app import create_app
from embertide.config import Config
from embertide.models import Person, sync_rhythm_days
from embertide.seed import default_rhythms

H = {"X-Embertide": "1"}
MON_FRI = [0, 1, 2, 3, 4]


def client(tmp_path):
    cfg = Config()
    cfg.data_dir, cfg.tz, cfg.bed, cfg.web_dir, cfg.llm_url, cfg.auth = tmp_path, "America/New_York", "sim", tmp_path / "noweb", None, False
    return TestClient(create_app(cfg))


def test_default_names_change_away_from_mon_fri_and_back():
    p = Person(id="p1", name="Sam", zone="left", rhythms=default_rhythms("tide"))
    work = next(r for r in p.rhythms if r.nights == "work")
    off = next(r for r in p.rhythms if r.nights == "off")
    assert (work.name, off.name) == ("Weeknights", "Weekends")

    p.settings.work_days = [4, 5, 6, 0]
    assert sync_rhythm_days(p, was=MON_FRI) is True
    assert (work.name, off.name) == ("Work nights", "Days off")
    assert sync_rhythm_days(p, was=[4, 5, 6, 0]) is False

    p.settings.work_days = MON_FRI
    assert sync_rhythm_days(p, was=[4, 5, 6, 0]) is True
    assert (work.name, off.name) == ("Weeknights", "Weekends")
    assert (work.days, off.days) == ([0, 1, 2, 3, 6], [4, 5])
    assert sync_rhythm_days(p, was=MON_FRI) is False


def test_custom_names_are_kept_in_both_directions():
    p = Person(id="p2", name="Robin", zone="right", rhythms=default_rhythms("ember"))
    work = next(r for r in p.rhythms if r.nights == "work")
    off = next(r for r in p.rhythms if r.nights == "off")
    work.name = "Early shifts"
    off.name = "Rest nights"

    p.settings.work_days = [5, 6]
    assert sync_rhythm_days(p, was=MON_FRI) is True
    assert (work.name, off.name) == ("Early shifts", "Rest nights")
    assert (work.days, off.days) == ([4, 5], [0, 1, 2, 3, 6])

    p.settings.work_days = MON_FRI
    assert sync_rhythm_days(p, was=[5, 6]) is True
    assert (work.name, off.name) == ("Early shifts", "Rest nights")
    assert (work.days, off.days) == ([0, 1, 2, 3, 6], [4, 5])


def test_settings_api_restores_default_names_and_keeps_custom_ones(tmp_path):
    with client(tmp_path) as c:
        # Robin renames the work rhythm while keeping the default off rhythm
        rh0 = {x["id"]: x for x in c.get("/api/people/p2/rhythms").json()}
        assert c.put("/api/people/p2/rhythms/weeknights", json={**rh0["weeknights"], "name": "Hospital shifts"}, headers=H).status_code == 200

        # Sam keeps both defaults; both switch away from Mon–Fri
        assert c.patch("/api/people/p1/settings", json={"work_days": [5, 6]}, headers=H).status_code == 200
        assert c.patch("/api/people/p2/settings", json={"work_days": [5, 6]}, headers=H).status_code == 200
        sam = {x["id"]: x for x in c.get("/api/people/p1/rhythms").json()}
        robin = {x["id"]: x for x in c.get("/api/people/p2/rhythms").json()}
        assert (sam["weeknights"]["name"], sam["weekends"]["name"]) == ("Work nights", "Days off")
        assert (robin["weeknights"]["name"], robin["weekends"]["name"]) == ("Hospital shifts", "Days off")

        # Back to Mon–Fri via PATCH (Sam) and PUT (Robin)
        assert c.patch("/api/people/p1/settings", json={"work_days": [0, 1, 2, 3, 4]}, headers=H).status_code == 200
        s2 = c.get("/api/household").json()["people"][1]["settings"]
        s2["work_days"] = [0, 1, 2, 3, 4]
        assert c.put("/api/people/p2/settings", json=s2, headers=H).status_code == 200

        sam = {x["id"]: x for x in c.get("/api/people/p1/rhythms").json()}
        robin = {x["id"]: x for x in c.get("/api/people/p2/rhythms").json()}
        assert (sam["weeknights"]["name"], sam["weekends"]["name"]) == ("Weeknights", "Weekends")
        assert (robin["weeknights"]["name"], robin["weekends"]["name"]) == ("Hospital shifts", "Weekends")


def test_fixed_day_rhythm_keeps_its_name_when_work_days_return():
    p = Person(id="p1", name="Sam", zone="left", rhythms=default_rhythms("tide"))
    p.settings.work_days = [5, 6]
    sync_rhythm_days(p, was=MON_FRI)
    off = next(r for r in p.rhythms if r.id == "weekends")
    off.nights = ""

    p.settings.work_days = MON_FRI
    sync_rhythm_days(p, was=[5, 6])
    assert off.name == "Days off"


def test_a_name_typed_on_a_monday_to_friday_week_is_kept(tmp_path):
    """Someone who works Monday to Friday and calls their rhythms "Work nights" and "Days off" keeps those names:
    saving another setting is not a change of work days."""
    with client(tmp_path) as c:
        rh = {x["id"]: x for x in c.get("/api/people/p1/rhythms").json()}
        assert c.put("/api/people/p1/rhythms/weeknights", json={**rh["weeknights"], "name": "Work nights"}, headers=H).status_code == 200
        assert c.put("/api/people/p1/rhythms/weekends", json={**rh["weekends"], "name": "Days off"}, headers=H).status_code == 200
        assert c.patch("/api/people/p1/settings", json={"units": "C"}, headers=H).status_code == 200
        s = c.get("/api/household").json()["people"][0]["settings"]
        assert c.put("/api/people/p1/settings", json=s, headers=H).status_code == 200
        rh = {x["id"]: x for x in c.get("/api/people/p1/rhythms").json()}
        assert (rh["weeknights"]["name"], rh["weekends"]["name"]) == ("Work nights", "Days off")
