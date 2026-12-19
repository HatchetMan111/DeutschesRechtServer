"""Klotzkette-Portal – FastAPI-Backend.

Stellt einen lokalen, durchsuchbaren Spiegel der Skill-Sammlung
Klotzkette/claude-fuer-deutsches-recht bereit: Katalog, Volltextsuche,
Datei- und ZIP-Downloads und Markdown-Dokumente. Keine Schreibzugriffe.
"""
from __future__ import annotations

import json
import mimetypes
import os
import re
import shutil
import sqlite3
import subprocess
import threading
import time
import unicodedata
import zipfile
from pathlib import Path
from typing import Any
from urllib.parse import quote

from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse, RedirectResponse, Response
from fastapi.staticfiles import StaticFiles

try:  # Paket-Import (Tests, python -m)
    from .config import RELEASE_ZIP_URL, SOURCE_URL, Config
    from .indexer import build_index
except ImportError:  # pragma: no cover – uvicorn main:app mit --app-dir app
    from config import RELEASE_ZIP_URL, SOURCE_URL, Config  # type: ignore[no-redef]
    from indexer import build_index  # type: ignore[no-redef]

DOC_EXTENSIONS = {
    ".md", ".txt", ".json", ".yml", ".yaml", ".csv", ".py", ".js", ".mjs",
    ".html", ".css", ".xml", ".conf", ".service", ".timer", ".sh",
}
MAX_DOC_BYTES = 4 * 1024 * 1024
ZIP_STORED_EXTENSIONS = {
    ".zip", ".pdf", ".docx", ".xlsx", ".pptx", ".odt", ".jpg", ".jpeg",
    ".png", ".gif", ".webp", ".gz", ".mp4", ".mov",
}
NAME_RE = re.compile(r"^[A-Za-z0-9._-]+$")


def fold(text: str) -> str:
    """Normalisiert Text für die Suche (Umlaute, Groß-/Kleinschreibung)."""
    text = text.casefold()
    text = text.replace("ä", "ae").replace("ö", "oe").replace("ü", "ue").replace("ß", "ss")
    text = unicodedata.normalize("NFKD", text)
    return "".join(ch for ch in text if not unicodedata.combining(ch))


def _human_size(size: int) -> str:
    value = float(size)
    for unit in ("B", "KB", "MB", "GB"):
        if value < 1024 or unit == "GB":
            return f"{value:.0f} {unit}" if unit == "B" else f"{value:.1f} {unit}"
        value /= 1024
    return f"{size} B"


def fts_token_variants(token: str) -> list[str]:
    """Schreibvarianten deutscher Suchwörter (Kündigung / kuendigung / kundigung)."""
    base = token.casefold()
    variants = {base}
    for umlaut, digraph in (("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss")):
        if umlaut in base:
            variants.add(base.replace(umlaut, digraph))
        if digraph in base:
            variants.add(base.replace(digraph, umlaut))
    variants.add(base.replace("ä", "a").replace("ö", "o").replace("ü", "u").replace("ß", "ss"))
    variants.add(base.replace("ae", "a").replace("oe", "o").replace("ue", "u"))
    return sorted(v for v in variants if v)


def fts_match_query(raw: str) -> str:
    """Baut aus einer Nutzereingabe eine sichere FTS5-Prefix-Abfrage."""
    tokens = re.findall(r"[0-9A-Za-zÄÖÜäöüß]+", raw)[:8]
    groups = []
    for token in tokens:
        variants = fts_token_variants(token)
        groups.append("(" + " OR ".join(f'"{variant}"*' for variant in variants) + ")")
    return " AND ".join(groups)


def select_round_robin(matches: list[dict[str, Any]], limit: int) -> list[dict[str, Any]]:
    """Mischt Kategorien abwechselnd, Reihenfolge innerhalb der Kategorie bleibt erhalten."""
    priority = {"skill": 0, "testakte": 1, "plugin": 2, "prompt": 3, "doc": 4}
    ordered = sorted(matches, key=lambda m: priority.get(m["category"], 9))
    buckets: dict[str, list[dict[str, Any]]] = {}
    for match in ordered:
        buckets.setdefault(match["category"], []).append(match)
    selected: list[dict[str, Any]] = []
    while len(selected) < limit:
        progressed = False
        for category in ("skill", "testakte", "plugin", "prompt", "doc", "other"):
            bucket = buckets.get(category)
            if bucket:
                selected.append(bucket.pop(0))
                progressed = True
                if len(selected) >= limit:
                    break
        if not progressed:
            break
    return selected


class PortalState:
    """Hält Index und abgeleitete Suchstrukturen im Speicher."""

    def __init__(self, cfg: Config) -> None:
        self.cfg = cfg
        self._index: dict[str, Any] | None = None
        self._index_mtime = 0.0
        self._lock = threading.RLock()
        self._zip_lock = threading.Lock()
        self._skill_by_path: dict[str, dict[str, Any]] = {}
        self._label_by_path: dict[str, dict[str, str]] = {}

    # ── Index ────────────────────────────────────────────────────────────
    def _load_index(self) -> dict[str, Any]:
        index_file = self.cfg.index_file
        try:
            mtime = index_file.stat().st_mtime
        except OSError:
            mtime = 0.0
        if mtime == 0.0:
            if not (self.cfg.mirror / ".claude-plugin" / "marketplace.json").is_file():
                raise HTTPException(status_code=503, detail="Index nicht verfügbar: Repository-Spiegel fehlt.")
            built = build_index(self.cfg.mirror, self.cfg.data)
            self._apply_index(built, self.cfg.index_file.stat().st_mtime)
            return built
        if self._index is not None and mtime == self._index_mtime:
            return self._index
        with self._lock:
            try:
                mtime = index_file.stat().st_mtime
            except OSError:
                raise HTTPException(status_code=503, detail="Index nicht verfügbar.")
            if self._index is not None and mtime == self._index_mtime:
                return self._index
            try:
                data = json.loads(index_file.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError) as exc:
                raise HTTPException(status_code=503, detail=f"Index nicht lesbar: {exc}")
            self._apply_index(data, mtime)
            return data

    def _apply_index(self, index: dict[str, Any], mtime: float) -> None:
        self._index = index
        self._index_mtime = mtime
        skills_by_path: dict[str, dict[str, Any]] = {}
        labels: dict[str, dict[str, str]] = {}
        for skill in index.get("skills", []):
            skills_by_path[skill["path"]] = skill
            labels[skill["path"]] = {
                "category": "skill",
                "title": f"{skill['name']} · {skill['plugin']}",
            }
        for plugin in index.get("plugins", []):
            if plugin.get("readme"):
                labels.setdefault(
                    plugin["readme"],
                    {"category": "plugin", "title": f"Plugin {plugin['name']}"},
                )
            for prompt in plugin.get("prompts", []):
                labels.setdefault(
                    prompt["path"],
                    {"category": "prompt", "title": f"{plugin['name']} · {prompt['label']}"},
                )
        for case in index.get("testakten", []):
            labels.setdefault(
                case["readme"],
                {"category": "testakte", "title": case["title"]},
            )
        for doc in index.get("docs", []):
            labels.setdefault(
                doc["path"],
                {"category": "doc", "title": doc["title"]},
            )
        self._skill_by_path = skills_by_path
        self._label_by_path = labels

    def index(self) -> dict[str, Any]:
        return self._load_index()

    def plugin_map(self) -> dict[str, dict[str, Any]]:
        return {p["name"]: p for p in self.index().get("plugins", [])}

    def testakte_map(self) -> dict[str, dict[str, Any]]:
        return {c["slug"]: c for c in self.index().get("testakten", [])}

    # ── Pfadsicherheit ───────────────────────────────────────────────────
    def resolve(self, rel: str) -> Path:
        if not rel or "\x00" in rel or "\\" in rel or len(rel) > 1024:
            raise HTTPException(status_code=400, detail="Ungültiger Pfad.")
        rel = rel.strip()
        if rel.startswith("/"):
            raise HTTPException(status_code=400, detail="Ungültiger Pfad.")
        candidate_rel = Path(rel)
        if ".." in candidate_rel.parts or ".git" in candidate_rel.parts:
            raise HTTPException(status_code=400, detail="Ungültiger Pfad.")
        root = self.cfg.mirror.resolve()
        candidate = (root / candidate_rel).resolve()
        if not candidate.is_relative_to(root):
            raise HTTPException(status_code=400, detail="Pfad außerhalb des Spiegels.")
        if not candidate.is_file():
            raise HTTPException(status_code=404, detail="Datei nicht gefunden.")
        return candidate

    def relpath(self, path: Path) -> str:
        return path.resolve().relative_to(self.cfg.mirror.resolve()).as_posix()

    # ── Testakten-ZIP (mit Cache) ────────────────────────────────────────
    def _newest_mtime(self, folder: Path) -> float:
        newest = 0.0
        for root, _dirs, files in os.walk(folder):
            for name in files:
                try:
                    newest = max(newest, (Path(root) / name).stat().st_mtime)
                except OSError:
                    continue
        return newest

    def testakte_zip(self, slug: str) -> Path:
        case = self.testakte_map().get(slug)
        if not case:
            raise HTTPException(status_code=404, detail="Testakte nicht gefunden.")
        folder = self.resolve_dir(case["path"])
        cache_dir = self.cfg.testakte_cache
        cache_dir.mkdir(parents=True, exist_ok=True)
        cache_file = cache_dir / f"{slug}.zip"
        with self._zip_lock:
            fresh = cache_file.is_file() and cache_file.stat().st_mtime >= self._newest_mtime(folder)
            if not fresh:
                tmp = cache_file.with_suffix(".zip.tmp")
                try:
                    with zipfile.ZipFile(tmp, "w", allowZip64=True) as archive:
                        for root, _dirs, files in os.walk(folder):
                            for name in sorted(files):
                                file_path = Path(root) / name
                                rel = file_path.relative_to(folder).as_posix()
                                arcname = f"{folder.name}/{rel}"
                                compress = (
                                    zipfile.ZIP_STORED
                                    if file_path.suffix.lower() in ZIP_STORED_EXTENSIONS
                                    else zipfile.ZIP_DEFLATED
                                )
                                archive.write(file_path, arcname, compress_type=compress)
                    os.replace(tmp, cache_file)
                finally:
                    if tmp.exists():
                        tmp.unlink()
        return cache_file

    def resolve_dir(self, rel: str) -> Path:
        if not rel or "\x00" in rel or "\\" in rel:
            raise HTTPException(status_code=400, detail="Ungültiger Pfad.")
        candidate_rel = Path(rel)
        if candidate_rel.is_absolute() or ".." in candidate_rel.parts or ".git" in candidate_rel.parts:
            raise HTTPException(status_code=400, detail="Ungültiger Pfad.")
        root = self.cfg.mirror.resolve()
        candidate = (root / candidate_rel).resolve()
        if not candidate.is_relative_to(root):
            raise HTTPException(status_code=400, detail="Pfad außerhalb des Spiegels.")
        if not candidate.is_dir():
            raise HTTPException(status_code=404, detail="Ordner nicht gefunden.")
        return candidate

    # ── Listen von Dateien ───────────────────────────────────────────────
    def case_files(self, folder: Path) -> list[dict[str, Any]]:
        files: list[dict[str, Any]] = []
        for root, _dirs, names in os.walk(folder):
            for name in names:
                path = Path(root) / name
                try:
                    size = path.stat().st_size
                except OSError:
                    continue
                rel = path.relative_to(folder).as_posix()
                files.append(
                    {
                        "path": rel,
                        "name": name,
                        "size": size,
                        "size_label": _human_size(size),
                        "download_url": f"/api/file?path={quote((folder / rel).relative_to(self.cfg.mirror.resolve()).as_posix())}",
                    }
                )
        files.sort(key=lambda f: f["path"].lower())
        return files


def create_app(cfg: Config | None = None) -> FastAPI:
    cfg = cfg or Config.from_env()
    state = PortalState(cfg)
    app = FastAPI(
        title="Klotzkette Portal",
        description="Lokaler Spiegel der Klotzkette-Skill-Sammlung für deutsches Recht",
        version="1.0.0",
        docs_url="/api/docs",
        redoc_url=None,
        openapi_url="/api/openapi.json",
    )
    app.state.portal = state
    app.add_middleware(GZipMiddleware, minimum_size=800)

    @app.get("/health")
    def health() -> JSONResponse:
        try:
            index = state.index()
        except HTTPException as exc:
            return JSONResponse({"status": "degraded", "detail": exc.detail}, status_code=503)
        repo = index.get("repo", {})
        return JSONResponse(
            {
                "status": "ok",
                "app": "klotzkette-portal",
                "stand": index.get("stand", ""),
                "commit": repo.get("commit_short", ""),
                "indexed_at": index.get("generated_at", ""),
                "counts": index.get("counts", {}),
            }
        )

    @app.get("/api/overview")
    def overview() -> dict[str, Any]:
        index = state.index()
        plugin_zips = cfg.plugin_zips
        zip_count = 0
        zip_tag = ""
        if plugin_zips.is_dir():
            zip_count = sum(1 for p in plugin_zips.glob("*.zip"))
            tag_file = plugin_zips / ".release-tag"
            if tag_file.is_file():
                zip_tag = tag_file.read_text(encoding="utf-8", errors="replace").strip()
        return {
            "app": "klotzkette-portal",
            "source": index.get("source", SOURCE_URL),
            "stand": index.get("stand", ""),
            "generated_at": index.get("generated_at", ""),
            "repo": index.get("repo", {}),
            "counts": index.get("counts", {}),
            "docs": index.get("docs", []),
            "plugin_zips": {"available": zip_count, "release_tag": zip_tag},
        }

    @app.get("/api/plugins")
    def list_plugins() -> dict[str, Any]:
        index = state.index()
        plugins = [
            {
                "name": p["name"],
                "version": p.get("version", ""),
                "description": p.get("description", ""),
                "skill_count": p.get("skill_count", 0),
                "prompt_count": p.get("prompt_count", 0),
                "local_testakten_count": p.get("local_testakten_count", 0),
                "related_testakten_count": p.get("related_testakten_count", 0),
            }
            for p in index.get("plugins", [])
        ]
        return {"plugins": plugins, "count": len(plugins)}

    @app.get("/api/plugins/{name}")
    def plugin_detail(name: str) -> dict[str, Any]:
        index = state.index()
        plugin = state.plugin_map().get(name)
        if not plugin:
            raise HTTPException(status_code=404, detail="Plugin nicht gefunden.")
        skills = [s for s in index.get("skills", []) if s["plugin"] == name]
        local_cases = [
            {
                "slug": c["slug"],
                "title": c["title"],
                "description": c["description"],
                "file_count": c["file_count"],
                "size": c["size"],
            }
            for c in index.get("testakten", [])
            if c.get("scope") == name
        ]
        related_cases = [
            {
                "slug": c["slug"],
                "title": c["title"],
                "description": c["description"],
                "file_count": c["file_count"],
                "size": c["size"],
            }
            for c in index.get("testakten", [])
            if c.get("scope") == "Zentrale Sammlung" and c.get("plugin") == name
        ]
        return {
            "plugin": {
                **plugin,
                "zip_url": f"/api/plugin-zip/{quote(name)}",
            },
            "skills": skills,
            "local_testakten": local_cases,
            "related_testakten": related_cases,
        }

    @app.get("/api/skills")
    def list_skills() -> dict[str, Any]:
        index = state.index()
        skills = index.get("skills", [])
        return {"skills": skills, "count": len(skills)}

    @app.get("/api/testakten")
    def list_testakten() -> dict[str, Any]:
        index = state.index()
        cases = [
            {
                "slug": c["slug"],
                "title": c["title"],
                "description": c["description"],
                "plugin": c.get("plugin"),
                "scope": c["scope"],
                "file_count": c["file_count"],
                "size": c["size"],
            }
            for c in index.get("testakten", [])
        ]
        return {"testakten": cases, "count": len(cases)}

    @app.get("/api/testakten/{slug}")
    def testakte_detail(slug: str) -> dict[str, Any]:
        case = state.testakte_map().get(slug)
        if not case:
            raise HTTPException(status_code=404, detail="Testakte nicht gefunden.")
        folder = state.resolve_dir(case["path"])
        files = state.case_files(folder)
        readme_path = case.get("readme", "")
        return {
            "testakte": {
                **case,
                "zip_url": f"/api/testakten/{quote(slug)}/zip",
                "readme_doc_url": f"/api/doc?path={quote(readme_path)}" if readme_path else "",
                "folder_url": f"/api/dir?path={quote(case['path'])}",
            },
            "files": files,
        }

    @app.get("/api/dir")
    def dir_listing(path: str = Query(..., min_length=1)) -> dict[str, Any]:
        folder = state.resolve_dir(path)
        entries = []
        for entry in sorted(folder.iterdir(), key=lambda p: (p.is_file(), p.name.lower())):
            rel = entry.relative_to(cfg.mirror.resolve()).as_posix()
            if entry.is_dir():
                entries.append({"type": "dir", "name": entry.name, "path": rel, "download_url": ""})
            elif entry.is_file():
                size = entry.stat().st_size
                entries.append(
                    {
                        "type": "file",
                        "name": entry.name,
                        "path": rel,
                        "size": size,
                        "size_label": _human_size(size),
                        "download_url": f"/api/file?path={quote(rel)}",
                    }
                )
        return {"path": path, "entries": entries}

    @app.get("/api/testakten/{slug}/zip")
    def testakte_zip(slug: str) -> FileResponse:
        cache_file = state.testakte_zip(slug)
        return FileResponse(cache_file, media_type="application/zip", filename=f"{slug}.zip")

    @app.get("/api/doc")
    def doc_content(path: str = Query(..., min_length=1)) -> dict[str, Any]:
        candidate = state.resolve(path)
        if candidate.suffix.lower() not in DOC_EXTENSIONS:
            raise HTTPException(status_code=415, detail="Dateityp wird nicht als Text angezeigt.")
        size = candidate.stat().st_size
        if size > MAX_DOC_BYTES:
            raise HTTPException(status_code=413, detail="Datei zu groß für die Textansicht.")
        try:
            content = candidate.read_text(encoding="utf-8", errors="replace")
        except OSError as exc:
            raise HTTPException(status_code=500, detail=f"Datei nicht lesbar: {exc}")
        return {"path": state.relpath(candidate), "content": content, "size": size}

    @app.get("/api/raw")
    def raw_file(path: str = Query(..., min_length=1)) -> FileResponse:
        candidate = state.resolve(path)
        media_type = mimetypes.guess_type(candidate.name)[0] or "application/octet-stream"
        return FileResponse(candidate, media_type=media_type)

    @app.get("/api/file")
    def download_file(path: str = Query(..., min_length=1)) -> FileResponse:
        candidate = state.resolve(path)
        media_type = mimetypes.guess_type(candidate.name)[0] or "application/octet-stream"
        return FileResponse(candidate, media_type=media_type, filename=candidate.name)

    @app.get("/api/plugin-zip/{name}")
    def plugin_zip(name: str) -> Response:
        plugins = state.plugin_map()
        if not NAME_RE.match(name) or name not in plugins:
            raise HTTPException(status_code=404, detail="Plugin nicht gefunden.")
        cached = cfg.plugin_zips / f"{name}.zip"
        if cached.is_file():
            return FileResponse(cached, media_type="application/zip", filename=f"{name}.zip")
        return RedirectResponse(
            RELEASE_ZIP_URL.format(name=quote(name) + ".zip"), status_code=302
        )

    @app.get("/api/search")
    def search(
        q: str = Query(..., min_length=1, max_length=200),
        limit: int = Query(20, ge=1, le=100),
    ) -> dict[str, Any]:
        index = state.index()
        query = q.strip()
        if not query:
            return {"query": q, "plugins": [], "skills": [], "testakten": [], "counts": {}}
        terms = [fold(t) for t in query.split() if t.strip()]
        whole = fold(query)

        def score(name: str, description: str, context: str) -> int:
            fn, fd, fc = fold(name), fold(description), fold(context)
            total = 0
            for term in terms:
                in_name = term in fn
                in_desc = term in fd
                in_ctx = term in fc
                if not (in_name or in_desc or in_ctx):
                    return 0
                if fn == term:
                    total += 120
                elif fn.startswith(term):
                    total += 60
                elif in_name:
                    total += 35
                if in_ctx:
                    total += 12
                if in_desc:
                    total += 10
            if whole and (whole == fn or whole in fn):
                total += 20
            return total

        plugin_hits = []
        for plugin in index.get("plugins", []):
            sc = score(plugin["name"], plugin.get("description", ""), plugin["name"])
            if sc:
                plugin_hits.append(
                    (
                        sc,
                        {
                            "name": plugin["name"],
                            "description": plugin.get("description", ""),
                            "version": plugin.get("version", ""),
                            "skill_count": plugin.get("skill_count", 0),
                        },
                    )
                )
        plugin_hits.sort(key=lambda item: (-item[0], item[1]["name"].lower()))

        skill_hits = []
        for skill in index.get("skills", []):
            sc = score(skill["name"], skill.get("description", ""), skill["plugin"])
            if sc:
                skill_hits.append(
                    (
                        sc,
                        {
                            "name": skill["name"],
                            "plugin": skill["plugin"],
                            "description": skill.get("description", ""),
                            "path": skill["path"],
                        },
                    )
                )
        skill_hits.sort(key=lambda item: (-item[0], item[1]["plugin"], item[1]["name"]))

        case_hits = []
        for case in index.get("testakten", []):
            sc = score(case["title"], case.get("description", ""), f"{case.get('plugin') or ''} {case.get('scope') or ''}")
            if sc:
                case_hits.append(
                    (
                        sc,
                        {
                            "slug": case["slug"],
                            "title": case["title"],
                            "description": case.get("description", ""),
                            "plugin": case.get("plugin"),
                            "scope": case["scope"],
                            "file_count": case["file_count"],
                        },
                    )
                )
        case_hits.sort(key=lambda item: (-item[0], item[1]["title"].lower()))

        return {
            "query": query,
            "plugins": [item[1] for item in plugin_hits[:limit]],
            "skills": [item[1] for item in skill_hits[:limit]],
            "testakten": [item[1] for item in case_hits[:limit]],
            "counts": {
                "plugins": len(plugin_hits),
                "skills": len(skill_hits),
                "testakten": len(case_hits),
            },
        }

    def _fts_fulltext(state: PortalState, query: str, limit: int, started: float) -> dict[str, Any] | None:
        """Volltextsuche über den vorgebauten SQLite-FTS5-Index (schnell, lastunabhängig)."""
        db_file = cfg.data / "fulltext.db"
        if not db_file.is_file():
            return None
        match_expr = fts_match_query(query)
        if not match_expr:
            return {
                "query": query, "available": True, "engine": "fts",
                "matches": [], "total_paths": 0, "truncated": False,
                "duration_ms": int((time.monotonic() - started) * 1000),
            }
        per_category = max(limit, 60)
        try:
            uri = "file:" + quote(str(db_file), safe="/") + "?mode=ro&immutable=1"
            conn = sqlite3.connect(uri, uri=True, timeout=5)
            try:
                rows: list[tuple[str, str, str, str]] = []
                for category in ("skill", "testakte", "plugin", "prompt", "doc", "other"):
                    cur = conn.execute(
                        "SELECT path, title, category, snippet(search, 3, '', '', '…', 32) AS snip "
                        "FROM search WHERE search MATCH ? AND category = ? "
                        "ORDER BY bm25(search, 10.0, 0.0, 0.0, 1.0) LIMIT ?",
                        (match_expr, category, per_category),
                    )
                    rows.extend(cur.fetchall())
                total = conn.execute(
                    "SELECT count(*) FROM search WHERE search MATCH ?", (match_expr,)
                ).fetchone()[0]
            finally:
                conn.close()
        except sqlite3.Error:
            return None
        matches = [
            {
                "path": path,
                "line": 0,
                "text": re.sub(r"\s+", " ", snip or "").strip(),
                "category": category,
                "title": title,
            }
            for path, title, category, snip in rows
        ]
        selected = select_round_robin(matches, limit)
        return {
            "query": query,
            "available": True,
            "engine": "fts",
            "matches": selected,
            "total_paths": total,
            "truncated": total > len(selected),
            "duration_ms": int((time.monotonic() - started) * 1000),
        }

    @app.get("/api/fulltext")
    def fulltext(
        q: str = Query(..., min_length=2, max_length=200),
        limit: int = Query(40, ge=1, le=100),
    ) -> dict[str, Any]:
        state.index()
        query = q.strip()
        started = time.monotonic()
        result = _fts_fulltext(state, query, limit, started)
        if result is not None:
            return result

        # Fallback: ripgrep (nur falls kein FTS-Index gebaut wurde).
        rg = shutil.which("rg")
        if not rg:
            return {"query": query, "available": False, "matches": [], "truncated": False}
        cmd = [
            rg,
            "--line-number",
            "--no-heading",
            "--fixed-strings",
            "--ignore-case",
            "--max-count", "1",
            "--max-columns", "300",
            "--max-columns-preview",
            "--max-filesize", "3M",
            "--glob", "*.md",
            "--glob", "*.txt",
            "--glob", "!.git/**",
            "--", query, ".",
        ]
        try:
            proc = subprocess.run(
                cmd, cwd=str(cfg.mirror), capture_output=True, text=True,
                timeout=30, check=False,
            )
        except (OSError, subprocess.TimeoutExpired):
            return {"query": query, "available": True, "matches": [], "truncated": False, "timeout": True}
        raw_lines = proc.stdout.splitlines()
        matches: list[dict[str, Any]] = []
        seen: set[str] = set()
        for line in raw_lines:
            parts = line.split(":", 2)
            if len(parts) < 3:
                continue
            path, lineno, text = parts
            if path.startswith("./"):
                path = path[2:]
            if path in seen:
                continue
            seen.add(path)
            info = state._label_by_path.get(path)
            if info:
                category, title = info["category"], info["title"]
            else:
                category, title = "other", Path(path).name
            matches.append(
                {
                    "path": path,
                    "line": int(lineno) if lineno.isdigit() else 0,
                    "text": text.strip(),
                    "category": category,
                    "title": title,
                }
            )
        truncated = len(matches) > limit
        selected = select_round_robin(matches, limit)
        return {
            "query": query,
            "available": True,
            "engine": "rg",
            "matches": selected,
            "total_paths": len(matches),
            "truncated": truncated,
            "duration_ms": int((time.monotonic() - started) * 1000),
        }

    # ── Frontend (SPA) ───────────────────────────────────────────────────
    dist = cfg.web_dist
    assets_dir = dist / "assets"
    if assets_dir.is_dir():
        app.mount("/assets", StaticFiles(directory=assets_dir), name="assets")

    @app.get("/{full_path:path}", include_in_schema=False)
    def spa(full_path: str) -> Response:
        if full_path == "api" or full_path.startswith("api/"):
            raise HTTPException(status_code=404, detail="Nicht gefunden.")
        dist_root = dist.resolve()
        if full_path and (dist_root / full_path).is_file():
            candidate = (dist_root / full_path).resolve()
            if candidate.is_relative_to(dist_root):
                return FileResponse(candidate)
        index_html = dist_root / "index.html"
        if index_html.is_file():
            return FileResponse(index_html)
        return HTMLResponse(
            "<!doctype html><meta charset='utf-8'><title>Klotzkette-Portal</title>"
            "<h1>Klotzkette-Portal</h1><p>Das Frontend wurde noch nicht gebaut.</p>",
            status_code=200,
        )

    return app


app = create_app()
