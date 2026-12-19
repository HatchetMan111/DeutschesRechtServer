"""Tests für den Indexer."""
from __future__ import annotations

from pathlib import Path

from app.indexer import build_index


def test_index_contains_plugins_and_counts(mini_repo: Path, tmp_path: Path):
    index = build_index(mini_repo, tmp_path / "data")
    assert index["stand"] == "v1.0.0"
    assert index["counts"]["plugins"] == 2
    assert index["counts"]["skills"] == 3
    assert index["counts"]["testakten"] == 3
    assert index["counts"]["testakten_central"] == 2

    plugins = {p["name"]: p for p in index["plugins"]}
    alpha = plugins["alpha-recht"]
    assert alpha["description"] == "Alpha-Recht prüft Kündigungen und AGB."
    assert alpha["skill_count"] == 2
    assert alpha["prompt_count"] == 4
    kinds = {p["kind"] for p in alpha["prompts"]}
    assert kinds == {"werkstatt", "schnellstart", "prompt"}
    assert alpha["local_testakten_count"] == 1
    assert alpha["related_testakten_count"] == 1
    assert plugins["beta-recht"]["prompt_count"] == 0


def test_index_skill_entries(mini_repo: Path, tmp_path: Path):
    index = build_index(mini_repo, tmp_path / "data")
    skills = {s["name"]: s for s in index["skills"]}
    assert skills["kuendigung-pruefen"]["plugin"] == "alpha-recht"
    assert skills["kuendigung-pruefen"]["description"] == "Kündigung umfassend prüfen."
    assert skills["kuendigung-pruefen"]["path"] == "alpha-recht/skills/kuendigung-pruefen/SKILL.md"


def test_index_testakten_metadata(mini_repo: Path, tmp_path: Path):
    index = build_index(mini_repo, tmp_path / "data")
    cases = {c["slug"]: c for c in index["testakten"]}
    fall = cases["fall-eins"]
    assert fall["title"] == "Kündigung bei Muster GmbH"
    assert fall["plugin"] == "alpha-recht"
    assert fall["scope"] == "Zentrale Sammlung"
    assert "Kündigung" in fall["description"]
    assert fall["file_count"] == 4
    assert cases["fall-zwei"]["plugin"] is None
    local = cases["alpha-recht--lokaler-fall"]
    assert local["scope"] == "alpha-recht"
    assert local["plugin"] == "alpha-recht"


def test_build_index_is_atomic_and_writes_file(mini_repo: Path, tmp_path: Path):
    index = build_index(mini_repo, tmp_path / "data")
    written = tmp_path / "data" / "index.json"
    assert written.is_file()
    assert written.stat().st_size > 100
    assert index["docs"][0]["path"] == "README.md"
    assert [d["path"] for d in index["docs"]] == ["README.md", "INSTALLATION_EINFACH.md", "SKILLS.md"]
