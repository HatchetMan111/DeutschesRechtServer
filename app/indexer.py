#!/usr/bin/env python3
"""Baut den Suchindex für das Klotzkette-Portal aus dem lokalen Repository-Spiegel.

Der Indexer liest ausschließlich Dateien aus dem Spiegel (git clone von
Klotzkette/claude-fuer-deutsches-recht) und schreibt eine kompakte JSON-Datei
(data/index.json). Es werden keine Inhalte verändert.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

# Reihenfolge der Dokumente, die im Portal unter "Dokumente" erscheinen.
DOC_ORDER = [
    ("README.md", "Startseite", "Überblick über das Projekt und den Plugin-Katalog"),
    ("INSTALLATION_EINFACH.md", "Installation", "Plugins in Claude Code, Cowork und Organisationen einrichten"),
    ("QUICKSTART.md", "Schnellstart", "In fünf Minuten vom Plugin zur ersten Akte"),
    ("SKILLS.md", "Skill-Gesamtübersicht", "Alle Skills alphabetisch nach Plugin"),
    ("ASSET_INDEX.md", "Download-Index", "Sammelarchive, Einzelpakete und Prüfsummen"),
    ("SCHWERPUNKTE.md", "Schwerpunkte", "Schwerpunkt-Prompts für typische Rechtsfragen"),
    ("PROMPTLISTE.md", "Promptliste", "Kuratierte juristische Promptliste"),
    ("QUALITY.md", "Qualitätslabor", "Prüfverfahren und Qualitätsstandards"),
    ("CLAUDE.md", "CLAUDE.md", "Repository-Leitfaden für das Modell"),
    ("AGENTS.md", "AGENTS.md", "Hinweise für agentische Arbeitsumgebungen"),
    ("CONNECTORS.md", "Connectoren", "Anbindung an Arbeitsumgebungen und Datenquellen"),
    ("TESTBERICHT.md", "Testbericht", "Ergebnisse der Qualitätstests"),
]

SKILL_ROW_RE = re.compile(
    r"^\|\s*\[`([^`]+)`\]\(([^)]*)\)\s*\|\s*(.*?)\s*\|\s*\[MD herunterladen[^\]]*\]\(([^)]*)\)"
)
PATH_PARAM_RE = re.compile(r"[?&]path=([^&\s)]+)")
PROMPT_FILE_RE = re.compile(r"^(?P<stem>.+)-(?P<kind>werkstatt|schnellstart|hauptproblem)\.(?P<fmt>md|txt)$")

PROMPT_LABELS = {
    "werkstatt": "Werkstatt",
    "schnellstart": "Schnellstart",
    "hauptproblem": "Hauptproblem",
    "prompt": "Prompt",
}


def _clean_inline(text: str) -> str:
    """Entfernt einfache Markdown-Auszeichnungen für Listen-/Suchtexte."""
    text = re.sub(r"!\[[^\]]*\]\([^)]*\)", "", text)
    text = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"[`*_]+", "", text)
    text = text.replace("&nbsp;", " ")
    return re.sub(r"\s+", " ", text).strip()


def _read_text(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def _git_info(mirror: Path) -> dict[str, str]:
    def run(*args: str) -> str:
        try:
            out = subprocess.run(
                ["git", "-C", str(mirror), *args],
                capture_output=True,
                text=True,
                timeout=15,
                check=False,
            )
            return out.stdout.strip() if out.returncode == 0 else ""
        except (OSError, subprocess.TimeoutExpired):
            return ""

    return {
        "commit": run("rev-parse", "HEAD"),
        "commit_short": run("rev-parse", "--short", "HEAD"),
        "commit_date": run("log", "-1", "--format=%cI"),
        "commit_subject": run("log", "-1", "--format=%s"),
    }


def _find_stand(mirror: Path) -> str:
    pattern = re.compile(r"Stand:\s*`?(v[0-9][0-9A-Za-z.\-]*)`?")
    for name in ("SKILLS.md", "README.md", "ASSET_INDEX.md"):
        match = pattern.search(_read_text(mirror / name)[:20000])
        if match:
            return match.group(1)
    return ""


def _parse_skills(mirror: Path, plugin_names: set[str]) -> list[dict[str, str]]:
    skills: list[dict[str, str]] = []
    index_dir = mirror / "skills-index"
    if not index_dir.is_dir():
        return skills
    for name in sorted(plugin_names):
        page = index_dir / f"{name}.md"
        if not page.is_file():
            continue
        for line in _read_text(page).splitlines():
            match = SKILL_ROW_RE.match(line)
            if not match:
                continue
            skill_name, url, desc, _download = match.groups()
            path_match = PATH_PARAM_RE.search(url)
            path = path_match.group(1) if path_match else ""
            if not path or not (mirror / path).is_file():
                continue
            skills.append(
                {
                    "name": skill_name.strip(),
                    "plugin": name,
                    "description": _clean_inline(desc),
                    "path": path,
                }
            )
    skills.sort(key=lambda s: (s["plugin"], s["name"]))
    return skills


def _collect_prompts(plugin_dir: Path) -> list[dict[str, str]]:
    prompts: list[dict[str, str]] = []
    if not plugin_dir.is_dir():
        return prompts
    for entry in sorted(plugin_dir.iterdir()):
        if not entry.is_file():
            continue
        match = PROMPT_FILE_RE.match(entry.name)
        if not match:
            continue
        kind = match.group("kind")
        fmt = match.group("fmt")
        prompts.append(
            {
                "kind": kind,
                "format": fmt,
                "path": entry.relative_to(plugin_dir.parent).as_posix(),
                "label": f"{PROMPT_LABELS[kind]} ({fmt.upper()})",
                "size": entry.stat().st_size,
            }
        )
    prompt_dir = plugin_dir / "prompts"
    if prompt_dir.is_dir():
        for entry in sorted(prompt_dir.rglob("*")):
            if entry.is_file() and entry.suffix.lower() in (".md", ".txt"):
                prompts.append(
                    {
                        "kind": "prompt",
                        "format": entry.suffix.lower().lstrip("."),
                        "path": entry.relative_to(plugin_dir.parent).as_posix(),
                        "label": f"Prompt · {entry.stem}",
                        "size": entry.stat().st_size,
                    }
                )
    order = {"werkstatt": 0, "schnellstart": 1, "hauptproblem": 2, "prompt": 3}
    prompts.sort(key=lambda p: (order.get(p["kind"], 9), p["format"], p["path"]))
    return prompts


def _parse_case_readme(readme: Path) -> tuple[str, str, str | None]:
    """Liefert Titel, Kurzbeschreibung und zugeordnetes Plugin einer Akte."""
    text = _read_text(readme)
    cleaned = re.sub(r"<!--.*?-->", "", text, flags=re.S)
    lines = cleaned.splitlines()

    title = ""
    for line in lines:
        if line.startswith("# "):
            title = _clean_inline(line[2:])
            break

    plugin = None
    plugin_match = re.search(r"Zugeordnetes Plugin:.*?\]\(\.\./\.\./([A-Za-z0-9._-]+)/", text)
    if plugin_match:
        plugin = plugin_match.group(1)

    sections: list[tuple[str, list[str]]] = []
    heading = ""
    body: list[str] = []
    for line in lines:
        if line.startswith("#"):
            if heading or body:
                sections.append((heading, body))
            heading = line.lstrip("#").strip()
            body = []
        else:
            body.append(line)
    sections.append((heading, body))

    def paragraph_after(selected: list[tuple[str, list[str]]]) -> str:
        for _h, section_body in selected:
            para: list[str] = []
            for raw in section_body:
                line = raw.strip()
                if not line:
                    if para:
                        break
                    continue
                if line.startswith((">", "|")):
                    if para:
                        break
                    continue
                if "Zugeordnetes Plugin" in line or "Testakte wurde mit KI generiert" in line:
                    if para:
                        break
                    continue
                para.append(line)
            candidate = _clean_inline(" ".join(para))
            if len(candidate) > 30:
                return candidate
        return ""

    description = paragraph_after(
        [(h, b) for h, b in sections if re.search(r"Vorgang|Akteninhalt|Sachverhalt", h)]
    )
    if not description:
        skip_re = re.compile(r"komplett herunterladen|Downloads|Einzelunterlagen", re.I)
        description = paragraph_after(
            [(h, b) for h, b in sections if h != title and not skip_re.search(h)]
        )

    if len(description) > 300:
        description = description[:297].rsplit(" ", 1)[0].rstrip(",;:") + "…"
    return title or readme.parent.name, description, plugin


def _dir_stats(folder: Path) -> tuple[int, int]:
    count = 0
    total = 0
    for root, _dirs, files in os.walk(folder):
        for name in files:
            try:
                total += (Path(root) / name).stat().st_size
            except OSError:
                continue
            count += 1
    return count, total


def _collect_testakten(mirror: Path, plugin_names: set[str]) -> list[dict[str, Any]]:
    cases: list[dict[str, Any]] = []
    used_slugs: set[str] = set()

    def add_case(case_dir: Path, scope: str, plugin_hint: str | None) -> None:
        readme = case_dir / "README.md"
        if not readme.is_file():
            return
        title, description, plugin = _parse_case_readme(readme)
        if plugin not in plugin_names:
            plugin = plugin_hint if plugin_hint in plugin_names else None
        slug = case_dir.name
        if scope != "Zentrale Sammlung":
            slug = f"{scope}--{case_dir.name}"
        base = slug
        counter = 2
        while slug in used_slugs:
            slug = f"{base}-{counter}"
            counter += 1
        used_slugs.add(slug)
        file_count, size = _dir_stats(case_dir)
        cases.append(
            {
                "slug": slug,
                "title": title,
                "description": description,
                "plugin": plugin,
                "scope": scope,
                "path": case_dir.relative_to(mirror).as_posix(),
                "readme": readme.relative_to(mirror).as_posix(),
                "file_count": file_count,
                "size": size,
            }
        )

    central = mirror / "testakten"
    if central.is_dir():
        for entry in sorted(central.iterdir()):
            if entry.is_dir():
                add_case(entry, "Zentrale Sammlung", None)

    # Plugin-lokale Akten unter <plugin>/testakte(n)/<fall>
    for top in sorted(mirror.iterdir()):
        if not top.is_dir() or top.name in (".git", "testakten", "docs", "scripts", "quality"):
            continue
        for folder in sorted(top.glob("testak*")):
            if not folder.is_dir():
                continue
            for case_dir in sorted(folder.iterdir()):
                if case_dir.is_dir():
                    add_case(case_dir, top.name, top.name)

    cases.sort(key=lambda c: (c["scope"] != "Zentrale Sammlung", c["title"].lower()))
    return cases


def _collect_docs(mirror: Path) -> list[dict[str, str]]:
    docs: list[dict[str, str]] = []
    for filename, title, description in DOC_ORDER:
        path = mirror / filename
        if path.is_file():
            docs.append(
                {
                    "path": filename,
                    "name": filename,
                    "title": title,
                    "description": description,
                    "size": path.stat().st_size,
                }
            )
    return docs


def build_index(mirror: Path, data_dir: Path) -> dict[str, Any]:
    mirror = mirror.resolve()
    if not (mirror / ".claude-plugin" / "marketplace.json").is_file():
        raise FileNotFoundError(
            f"Kein Klotzkette-Repository unter {mirror} (marketplace.json fehlt)."
        )

    manifest = json.loads((mirror / ".claude-plugin" / "marketplace.json").read_text(encoding="utf-8"))
    plugins: list[dict[str, Any]] = []
    plugin_names: set[str] = set()
    for raw in manifest.get("plugins", []):
        name = str(raw.get("name", "")).strip()
        if not name:
            continue
        plugin_names.add(name)
        source = str(raw.get("source") or f"./{name}")
        plugin_dir = (mirror / source).resolve()
        try:
            plugin_dir.relative_to(mirror)
        except ValueError:
            plugin_dir = mirror / name
        plugins.append(
            {
                "name": name,
                "version": str(raw.get("version", "")),
                "description": _clean_inline(str(raw.get("description", ""))),
                "source": source,
                "readme": f"{name}/README.md" if (mirror / name / "README.md").is_file() else "",
                "prompts": _collect_prompts(plugin_dir),
            }
        )

    skills = _parse_skills(mirror, plugin_names)
    skills_by_plugin: dict[str, int] = {}
    for skill in skills:
        skills_by_plugin[skill["plugin"]] = skills_by_plugin.get(skill["plugin"], 0) + 1

    testakten = _collect_testakten(mirror, plugin_names)
    local_by_plugin: dict[str, int] = {}
    related_by_plugin: dict[str, int] = {}
    for case in testakten:
        if case["scope"] != "Zentrale Sammlung":
            local_by_plugin[case["scope"]] = local_by_plugin.get(case["scope"], 0) + 1
        elif case["plugin"]:
            related_by_plugin[case["plugin"]] = related_by_plugin.get(case["plugin"], 0) + 1

    for plugin in plugins:
        plugin["skill_count"] = skills_by_plugin.get(plugin["name"], 0)
        plugin["prompt_count"] = len(plugin["prompts"])
        plugin["local_testakten_count"] = local_by_plugin.get(plugin["name"], 0)
        plugin["related_testakten_count"] = related_by_plugin.get(plugin["name"], 0)

    docs = _collect_docs(mirror)
    git_info = _git_info(mirror)
    now = datetime.now(timezone.utc).isoformat(timespec="seconds")
    index: dict[str, Any] = {
        "generated_at": now,
        "source": "https://github.com/Klotzkette/claude-fuer-deutsches-recht",
        "stand": _find_stand(mirror),
        "repo": git_info,
        "counts": {
            "plugins": len(plugins),
            "skills": len(skills),
            "prompts": sum(len(p["prompts"]) for p in plugins),
            "testakten": len(testakten),
            "testakten_central": sum(1 for c in testakten if c["scope"] == "Zentrale Sammlung"),
            "docs": len(docs),
        },
        "docs": docs,
        "plugins": sorted(plugins, key=lambda p: p["name"].lower()),
        "skills": skills,
        "testakten": testakten,
    }

    data_dir.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".index-", suffix=".json", dir=str(data_dir))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(index, handle, ensure_ascii=False, separators=(",", ":"))
        os.chmod(tmp_name, 0o644)
        os.replace(tmp_name, data_dir / "index.json")
    finally:
        if os.path.exists(tmp_name):
            os.unlink(tmp_name)
    return index


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Klotzkette-Portal: Suchindex bauen")
    parser.add_argument(
        "--mirror",
        default=os.environ.get("KLOTZ_MIRROR", "/opt/klotzkette/mirror"),
        help="Pfad zum lokalen Repository-Spiegel",
    )
    parser.add_argument(
        "--data",
        default=os.environ.get("KLOTZ_DATA", "/opt/klotzkette/data"),
        help="Zielordner für index.json",
    )
    args = parser.parse_args(argv)
    index = build_index(Path(args.mirror), Path(args.data))
    counts = index["counts"]
    print(
        "Index gebaut: {plugins} Plugins, {skills} Skills, {prompts} Prompts, "
        "{testakten} Testakten (Stand {stand}, Commit {commit})".format(
            stand=index.get("stand") or "?",
            commit=index.get("repo", {}).get("commit_short") or "?",
            **counts,
        )
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
