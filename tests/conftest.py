"""Gemeinsame Fixtures: Mini-Spiegel eines Klotzkette-Repositories."""
from __future__ import annotations

import json
import sys
import zipfile
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from app.build_fulltext import build as build_fulltext  # noqa: E402
from app.config import Config  # noqa: E402
from app.indexer import build_index  # noqa: E402


def _write(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")


@pytest.fixture()
def mini_repo(tmp_path: Path) -> Path:
    repo = tmp_path / "mirror"
    manifest = {
        "name": "demo-marketplace",
        "plugins": [
            {
                "name": "alpha-recht",
                "source": "./alpha-recht",
                "version": "1.2.3",
                "description": "Alpha-Recht prüft **Kündigungen** und AGB.",
            },
            {
                "name": "beta-recht",
                "source": "./beta-recht",
                "version": "0.9",
                "description": "Beta-Recht für Insolvenzanfechtung.",
            },
        ],
    }
    _write(repo / ".claude-plugin" / "marketplace.json", json.dumps(manifest, ensure_ascii=False))
    _write(repo / "README.md", "# Demo-Start\n\nEin lokaler Spiegel.\n\nStand: v1.0.0\n")
    _write(repo / "SKILLS.md", "# Skills\n\nStand: `v1.0.0`\n")
    _write(repo / "INSTALLATION_EINFACH.md", "# Installation\n\nEinfach.\n")
    _write(repo / "CHANGELOG.md", "# Changelog\n")

    # Plugin alpha
    _write(repo / "alpha-recht" / ".claude-plugin" / "plugin.json", '{"name":"alpha-recht"}')
    _write(repo / "alpha-recht" / "README.md", "# Alpha-Recht\n\nBeschreibung.\n")
    _write(
        repo / "alpha-recht" / "skills" / "kuendigung-pruefen" / "SKILL.md",
        "---\nname: kuendigung-pruefen\ndescription: Kündigung prüfen\n---\n# Kündigung prüfen\n",
    )
    _write(
        repo / "alpha-recht" / "skills" / "agb-pruefen" / "SKILL.md",
        "---\nname: agb-pruefen\ndescription: AGB prüfen\n---\n# AGB prüfen\n",
    )
    _write(repo / "alpha-recht" / "alpha-recht-werkstatt.md", "# Werkstatt\n\nAusführlich.\n")
    _write(repo / "alpha-recht" / "alpha-recht-schnellstart.md", "# Schnellstart\n\nKurz.\n")
    _write(repo / "alpha-recht" / "alpha-recht-schnellstart.txt", "Schnellstart Text\n")
    _write(repo / "alpha-recht" / "prompts" / "extra-prompt.md", "# Extra\n")
    _write(repo / "alpha-recht" / "testakten" / "lokaler-fall" / "README.md",
           "# Lokaler Fall\n\n## 1 Akteninhalt\n\nEin lokaler Übungsfall für Alpha-Recht mit Unterlagen.\n\n"
           "Zugeordnetes Plugin: [Alpha](../../alpha-recht/README.md).\n")
    _write(repo / "alpha-recht" / "testakten" / "lokaler-fall" / "01_schreiben.txt", "Text\n")

    # Plugin beta (ohne Prompts)
    _write(repo / "beta-recht" / ".claude-plugin" / "plugin.json", '{"name":"beta-recht"}')
    _write(repo / "beta-recht" / "README.md", "# Beta-Recht\n\nBeschreibung.\n")
    _write(
        repo / "beta-recht" / "skills" / "anfechtung-pruefen" / "SKILL.md",
        "---\nname: anfechtung-pruefen\ndescription: Anfechtung prüfen\n---\n# Anfechtung\n",
    )

    # Skills-Index
    _write(
        repo / "skills-index" / "alpha-recht.md",
        "# alpha-recht\n\n## Skills in diesem Plugin\n\n"
        "| Skill | Beschreibung | Markdown-Datei |\n| --- | --- | --- |\n"
        "| [`kuendigung-pruefen`](https://klotz.example/download.html?path=alpha-recht/skills/kuendigung-pruefen/SKILL.md) | Kündigung umfassend prüfen. | [MD herunterladen](https://klotz.example/download.html?path=alpha-recht/skills/kuendigung-pruefen/SKILL.md) |\n"
        "| [`agb-pruefen`](https://klotz.example/download.html?path=alpha-recht/skills/agb-pruefen/SKILL.md) | AGB prüfen und entwerfen. | [MD herunterladen](https://klotz.example/download.html?path=alpha-recht/skills/agb-pruefen/SKILL.md) |\n",
    )
    _write(
        repo / "skills-index" / "beta-recht.md",
        "# beta-recht\n\n| Skill | Beschreibung | Markdown-Datei |\n| --- | --- | --- |\n"
        "| [`anfechtung-pruefen`](https://klotz.example/download.html?path=beta-recht/skills/anfechtung-pruefen/SKILL.md) | Insolvenzanfechtung prüfen. | [MD herunterladen](https://klotz.example/download.html?path=beta-recht/skills/anfechtung-pruefen/SKILL.md) |\n",
    )

    # Zentrale Testakten
    _write(
        repo / "testakten" / "fall-eins" / "README.md",
        "# Kündigung bei Muster GmbH\n\n## 1 Akteninhalt\n\nEine Mitarbeiterin erhält eine "
        "Kündigung und prüft die Wirksamkeit anhand der Unterlagen.\n\n"
        "Zugeordnetes Plugin: [Alpha](../../alpha-recht/README.md).\n\n## 2 Downloads\n",
    )
    _write(repo / "testakten" / "fall-eins" / "01_kuendigung.md", "# Kündigung\n\nText\n")
    _write(repo / "testakten" / "fall-eins" / "02_mail.eml", "From: a@example.org\n")
    _write(repo / "testakten" / "fall-eins" / "gesamt-pdf" / "fall_gesamt.pdf", "%PDF-1.4 demo")
    _write(
        repo / "testakten" / "fall-zwei" / "README.md",
        "# Anfechtung einer Zahlung\n\n## 1 Vorgang\n\nDer Verwalter prüft eine Zahlung an "
        "einen Gläubiger auf Anfechtbarkeit.\n",
    )
    _write(repo / "testakten" / "fall-zwei" / "01_vorgang.txt", "Vorgang\n")

    # Vorhandene Release-ZIPs
    zips = tmp_path / "data" / "plugin-zips"
    zips.mkdir(parents=True)
    with zipfile.ZipFile(zips / "alpha-recht.zip", "w") as archive:
        archive.writestr(".claude-plugin/plugin.json", "{}")
    (zips / ".release-tag").write_text("v1.0.0\n", encoding="utf-8")

    build_index(repo, tmp_path / "data")
    build_fulltext(repo, tmp_path / "data")
    return repo


@pytest.fixture()
def config(mini_repo: Path, tmp_path: Path) -> Config:
    dist = tmp_path / "dist"
    dist.mkdir()
    (dist / "index.html").write_text("<!doctype html><title>Demo-UI</title>", encoding="utf-8")
    (dist / "assets").mkdir()
    (dist / "assets" / "app.js").write_text("console.log('ok');", encoding="utf-8")
    return Config(mirror=mini_repo, data=tmp_path / "data", web_dist=dist)


@pytest.fixture()
def client(config: Config):
    from fastapi.testclient import TestClient

    from app.main import create_app

    return TestClient(create_app(config))
