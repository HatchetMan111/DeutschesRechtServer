"""API-Tests des Klotzkette-Portals gegen den Mini-Spiegel."""
from __future__ import annotations

import shutil
import zipfile

import pytest


def test_health_and_overview(client):
    health = client.get("/health")
    assert health.status_code == 200
    body = health.json()
    assert body["status"] == "ok"
    assert body["counts"]["plugins"] == 2
    assert body["counts"]["skills"] == 3
    assert body["commit"] == ""

    overview = client.get("/api/overview")
    assert overview.status_code == 200
    data = overview.json()
    assert data["stand"] == "v1.0.0"
    assert data["plugin_zips"]["available"] == 1
    assert data["plugin_zips"]["release_tag"] == "v1.0.0"
    assert data["docs"][0]["path"] == "README.md"


def test_plugin_list_and_detail(client):
    plugins = client.get("/api/plugins").json()
    assert plugins["count"] == 2
    alpha = next(p for p in plugins["plugins"] if p["name"] == "alpha-recht")
    assert alpha["skill_count"] == 2

    detail = client.get("/api/plugins/alpha-recht")
    assert detail.status_code == 200
    data = detail.json()
    assert data["plugin"]["zip_url"] == "/api/plugin-zip/alpha-recht"
    assert len(data["skills"]) == 2
    assert {s["name"] for s in data["skills"]} == {"kuendigung-pruefen", "agb-pruefen"}
    assert len(data["local_testakten"]) == 1
    assert len(data["related_testakten"]) == 1

    missing = client.get("/api/plugins/gibt-es-nicht")
    assert missing.status_code == 404


def test_skills_and_search(client):
    skills = client.get("/api/skills").json()
    assert skills["count"] == 3

    # Umlaut-Faltung: "Kündigung" und "kuendigung" finden dasselbe.
    for query in ("Kündigung", "kuendigung", "AGB"):
        result = client.get("/api/search", params={"q": query}).json()
        assert result["counts"]["skills"] >= 1
    assert client.get("/api/search", params={"q": "Kündigung"}).json()["skills"][0]["name"] == "kuendigung-pruefen"
    assert client.get("/api/search", params={"q": "Anfechtung"}).json()["testakten"][0]["slug"] == "fall-zwei"
    assert client.get("/api/search", params={"q": "alpha"}).json()["plugins"][0]["name"] == "alpha-recht"
    empty = client.get("/api/search", params={"q": "xyzxyz"}).json()
    assert empty["counts"] == {"plugins": 0, "skills": 0, "testakten": 0}


def test_testakten_and_zip_download(client):
    listing = client.get("/api/testakten").json()
    assert listing["count"] == 3
    slugs = [c["slug"] for c in listing["testakten"]]
    assert slugs[:2] == ["fall-eins", "fall-zwei"] or slugs[:2] == ["fall-zwei", "fall-eins"]
    assert listing["testakten"][0]["scope"] == "Zentrale Sammlung"
    assert "alpha-recht--lokaler-fall" in slugs

    detail = client.get("/api/testakten/fall-eins").json()
    files = detail["files"]
    assert {f["path"] for f in files} == {"01_kuendigung.md", "02_mail.eml", "README.md", "gesamt-pdf/fall_gesamt.pdf"}
    assert detail["testakte"]["zip_url"] == "/api/testakten/fall-eins/zip"
    assert detail["testakte"]["readme_doc_url"].startswith("/api/doc?path=")

    archive = client.get("/api/testakten/fall-eins/zip")
    assert archive.status_code == 200
    assert archive.headers["content-type"] == "application/zip"
    cache = client.app.state.portal.cfg.testakte_cache / "fall-eins.zip"
    assert cache.is_file()
    with zipfile.ZipFile(cache) as zipped:
        names = set(zipped.namelist())
    assert "fall-eins/01_kuendigung.md" in names
    assert "fall-eins/gesamt-pdf/fall_gesamt.pdf" in names

    missing = client.get("/api/testakten/nope")
    assert missing.status_code == 404
    assert client.get("/api/testakten/nope/zip").status_code == 404


def test_doc_raw_and_file_download(client):
    doc = client.get("/api/doc", params={"path": "README.md"})
    assert doc.status_code == 200
    assert "Demo-Start" in doc.json()["content"]

    raw = client.get("/api/raw", params={"path": "testakten/fall-eins/README.md"})
    assert raw.status_code == 200
    assert "Kündigung bei Muster GmbH" in raw.text

    download = client.get("/api/file", params={"path": "testakten/fall-eins/01_kuendigung.md"})
    assert download.status_code == 200
    assert "attachment" in download.headers["content-disposition"]
    assert "01_kuendigung.md" in download.headers["content-disposition"]

    too_big_type = client.get("/api/doc", params={"path": "testakten/fall-eins/02_mail.eml"})
    assert too_big_type.status_code == 415


def test_plugin_zip_cached_and_fallback(client):
    cached = client.get("/api/plugin-zip/alpha-recht")
    assert cached.status_code == 200
    assert cached.headers["content-type"] == "application/zip"
    assert zipfile.is_zipfile(client.app.state.portal.cfg.plugin_zips / "alpha-recht.zip")

    fallback = client.get("/api/plugin-zip/beta-recht", follow_redirects=False)
    assert fallback.status_code == 302
    assert fallback.headers["location"].endswith("/releases/latest/download/beta-recht.zip")

    traversal = client.get("/api/plugin-zip/..%2F..%2Fetc%2Fpasswd")
    assert traversal.status_code == 404
    assert b"root:" not in traversal.content


def test_dir_listing(client):
    listing = client.get("/api/dir", params={"path": "alpha-recht"}).json()
    names = {e["name"]: e for e in listing["entries"]}
    assert names["README.md"]["type"] == "file"
    assert names["README.md"]["download_url"].startswith("/api/file?path=")
    assert names["skills"]["type"] == "dir"


@pytest.mark.parametrize(
    "path",
    [
        "../outside.txt",
        "/etc/passwd",
        ".git/config",
        "alpha-recht/../../outside.txt",
        "alpha-recht\\..\\x",
    ],
)
def test_path_traversal_rejected(client, path):
    response = client.get("/api/file", params={"path": path})
    assert response.status_code in (400, 404)
    assert "root:" not in response.text


def test_symlink_escape_rejected(client, config, tmp_path):
    outside = tmp_path / "secret.txt"
    outside.write_text("geheim", encoding="utf-8")
    link = config.mirror / "link.txt"
    link.symlink_to(outside)
    response = client.get("/api/file", params={"path": "link.txt"})
    assert response.status_code == 400


def test_fulltext_search(client):
    result = client.get("/api/fulltext", params={"q": "Kündigung"}).json()
    assert result["available"] is True
    assert result["engine"] == "fts"
    assert result["matches"]
    first = result["matches"][0]
    assert first["path"] == "alpha-recht/skills/kuendigung-pruefen/SKILL.md"
    assert first["category"] == "skill"
    assert "kuendigung" in first["title"]
    assert "…" in first["text"] or "Kündigung" in first["text"]
    # Nur Dateien, keine Binärdateien
    assert all(m["path"].endswith((".md", ".txt")) for m in result["matches"])

    shorter = client.get("/api/fulltext", params={"q": "Kündigung", "limit": 1}).json()
    assert len(shorter["matches"]) <= 1
    assert shorter["truncated"] is True
    assert shorter["total_paths"] >= result["total_paths"] or shorter["total_paths"] > 1


def test_fulltext_umlaut_variants(client):
    for term in ("Kündigung", "Kuendigung", "kuendigung", "kundigung"):
        result = client.get("/api/fulltext", params={"q": term}).json()
        assert result["available"] is True, term
        assert result["total_paths"] > 0, term
        assert any(m["path"] == "alpha-recht/skills/kuendigung-pruefen/SKILL.md" for m in result["matches"]), term

    # Mehrere Wörter werden als UND verknüpft, Präfixsuche funktioniert.
    both = client.get("/api/fulltext", params={"q": "Insolvenzanfechtung prüf"}).json()
    assert both["total_paths"] > 0
    assert all("beta-recht" in m["path"] or "anfechtung" in m["path"] for m in both["matches"])
    none = client.get("/api/fulltext", params={"q": "xyzgibtesnicht"}).json()
    assert none["matches"] == []
    assert none["total_paths"] == 0
    # Sonderzeichen dürfen keine FTS-Syntaxfehler auslösen.
    weird = client.get("/api/fulltext", params={"q": 'Kündigung" OR (NEAR*'}).json()
    assert weird["available"] is True
    assert weird["engine"] == "fts"


def test_fulltext_categories_round_robin(client):
    result = client.get("/api/fulltext", params={"q": "Kündigung", "limit": 10}).json()
    categories = [m["category"] for m in result["matches"]]
    assert "skill" in categories
    assert "testakte" in categories
    assert set(categories) <= {"skill", "testakte", "plugin", "prompt", "doc", "other"}


def test_fulltext_rg_fallback(config, client):
    if shutil.which("rg") is None:
        pytest.skip("ripgrep nicht installiert")
    (config.data / "fulltext.db").unlink()
    result = client.get("/api/fulltext", params={"q": "Kündigung"}).json()
    assert result["available"] is True
    assert result["engine"] == "rg"
    assert result["matches"]
    assert result["matches"][0]["path"] == "alpha-recht/skills/kuendigung-pruefen/SKILL.md"


def test_spa_fallback_and_assets(client):
    root = client.get("/")
    assert root.status_code == 200
    assert "Demo-UI" in root.text
    deep = client.get("/irgendein/pfad")
    assert deep.status_code == 200
    assert "Demo-UI" in deep.text
    asset = client.get("/assets/app.js")
    assert asset.status_code == 200
    assert "console.log" in asset.text
    api_missing = client.get("/api/gibt-es-nicht")
    assert api_missing.status_code == 404
