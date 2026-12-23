"""How the web page itself is served: after an update a phone or browser must show the new app at once."""

from fastapi.testclient import TestClient

from embertide.app import create_app
from embertide.config import Config


def test_the_page_is_always_asked_for_again_and_its_parts_are_kept(tmp_path):
    web = tmp_path / "dist"
    (web / "assets").mkdir(parents=True)
    (web / "index.html").write_text("<script src=/assets/index-aaa.js></script>")
    (web / "sw.js").write_text("// worker")
    (web / "assets" / "index-aaa.js").write_text("1")
    c = Config(data_dir=tmp_path / "data", bed="sim", auth=False, web_dir=web)
    with TestClient(create_app(c)) as http:
        for page in ("/", "/settings/anything", "/sw.js"):
            r = http.get(page)
            assert r.status_code == 200 and r.headers["cache-control"] == "no-cache", page
        r = http.get("/assets/index-aaa.js")
        assert "immutable" in r.headers["cache-control"]
        assert "immutable" not in http.get("/assets/gone.js").headers.get("cache-control", "")
        # the new version has a new page of the same length and age: it must still come through
        old = http.get("/")
        (web / "index.html").write_text("<script src=/assets/index-bbb.js></script>")
        assert "index-bbb" in http.get("/", headers={"If-None-Match": old.headers.get("etag", ""), "If-Modified-Since": old.headers.get("last-modified", "")}).text
