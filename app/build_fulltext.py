#!/usr/bin/env python3
"""Baut den SQLite-FTS5-Volltextindex (data/fulltext.db) für das Klotzkette-Portal.

Ersetzt die langsame ripgrep-Suche zur Laufzeit durch einen vorgebauten Index.
Aufruf:
    python build_fulltext.py [--mirror PFAD] [--data PFAD]

Standardpfade kommen aus KLOTZ_MIRROR / KLOTZ_DATA bzw. KLOTZ_ROOT.
"""
from __future__ import annotations

import argparse
import json
import os
import sqlite3
import sys
import time
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from config import Config  # type: ignore
else:
    from .config import Config

SKIP_DIRS = {".git", "node_modules", "__pycache__"}
TEXT_SUFFIXES = {".md", ".txt"}
MAX_FILE_SIZE = 3 * 1024 * 1024

SCHEMA = (
    "CREATE VIRTUAL TABLE search USING fts5("
    "title, category UNINDEXED, path UNINDEXED, content, "
    "tokenize='unicode61 remove_diacritics 2')"
)


def load_labels(index: dict) -> dict[str, dict[str, str]]:
    """Baut dieselbe Pfad→(Kategorie, Titel)-Zuordnung wie PortalState._apply_index."""
    labels: dict[str, dict[str, str]] = {}
    for skill in index.get("skills", []):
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
    return labels


def iter_text_files(mirror: Path):
    for root, dirs, files in os.walk(mirror):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS)
        for name in sorted(files):
            suffix = Path(name).suffix.lower()
            if suffix not in TEXT_SUFFIXES:
                continue
            full = Path(root) / name
            try:
                if full.stat().st_size > MAX_FILE_SIZE:
                    continue
            except OSError:
                continue
            yield full


def build(mirror: Path, data: Path) -> dict:
    started = time.monotonic()
    mirror = mirror.resolve()
    data = data.resolve()
    data.mkdir(parents=True, exist_ok=True)

    index_file = data / "index.json"
    index: dict = {}
    if index_file.is_file():
        try:
            index = json.loads(index_file.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            index = {}
    labels = load_labels(index)

    target = data / "fulltext.db"
    tmp = data / f".fulltext.db.tmp-{os.getpid()}"
    for leftover in (tmp, Path(str(tmp) + "-journal")):
        leftover.unlink(missing_ok=True)

    files = 0
    total_bytes = 0
    skipped = 0
    conn = sqlite3.connect(tmp)
    try:
        conn.execute("PRAGMA journal_mode=OFF")
        conn.execute("PRAGMA synchronous=OFF")
        conn.execute("PRAGMA temp_store=MEMORY")
        conn.execute("PRAGMA page_size=4096")
        conn.execute(SCHEMA)

        batch: list[tuple[str, str, str, str]] = []
        for full in iter_text_files(mirror):
            rel = full.relative_to(mirror).as_posix()
            try:
                raw = full.read_bytes()
            except OSError:
                skipped += 1
                continue
            if b"\x00" in raw[:8192]:
                skipped += 1
                continue
            text = raw.decode("utf-8", errors="replace")
            info = labels.get(rel)
            if info:
                category, title = info["category"], info["title"]
            else:
                category, title = "other", full.name
            batch.append((title, category, rel, text))
            files += 1
            total_bytes += len(raw)
            if len(batch) >= 200:
                conn.executemany("INSERT INTO search(title, category, path, content) VALUES (?,?,?,?)", batch)
                batch.clear()
        if batch:
            conn.executemany("INSERT INTO search(title, category, path, content) VALUES (?,?,?,?)", batch)
            batch.clear()
        conn.execute("INSERT INTO search(search) VALUES('optimize')")
        conn.commit()
    except Exception:
        conn.close()
        for leftover in (tmp, Path(str(tmp) + "-journal")):
            leftover.unlink(missing_ok=True)
        raise
    conn.close()

    os.chmod(tmp, 0o644)
    os.replace(tmp, target)
    for suffix in ("-journal", "-wal", "-shm"):
        Path(str(target) + suffix).unlink(missing_ok=True)

    duration_ms = int((time.monotonic() - started) * 1000)
    stats = {
        "files": files,
        "skipped": skipped,
        "bytes": total_bytes,
        "db_bytes": target.stat().st_size,
        "duration_ms": duration_ms,
        "db": str(target),
    }
    print(
        "[fulltext] {files} Dateien ({mb:.1f} MB) indexiert → {db} "
        "({db_mb:.1f} MB) in {duration_ms} ms ({skipped} übersprungen)".format(
            files=files,
            mb=total_bytes / (1024 * 1024),
            db=target,
            db_mb=stats["db_bytes"] / (1024 * 1024),
            duration_ms=duration_ms,
            skipped=skipped,
        )
    )
    return stats


def main() -> int:
    cfg = Config.from_env()
    parser = argparse.ArgumentParser(description="Baut den FTS5-Volltextindex des Klotzkette-Portals.")
    parser.add_argument("--mirror", type=Path, default=cfg.mirror)
    parser.add_argument("--data", type=Path, default=cfg.data)
    args = parser.parse_args()
    if not args.mirror.is_dir():
        print(f"[fulltext] FEHLER: Spiegel fehlt: {args.mirror}", file=sys.stderr)
        return 1
    build(args.mirror, args.data)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
