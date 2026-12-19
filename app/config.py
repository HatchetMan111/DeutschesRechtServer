"""Konfiguration des Klotzkette-Portals."""
from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

SOURCE_URL = "https://github.com/Klotzkette/claude-fuer-deutsches-recht"
RELEASE_ZIP_URL = SOURCE_URL + "/releases/latest/download/{name}"


@dataclass(frozen=True)
class Config:
    mirror: Path
    data: Path
    web_dist: Path
    port: int = 8782
    host: str = "0.0.0.0"

    @property
    def index_file(self) -> Path:
        return self.data / "index.json"

    @property
    def plugin_zips(self) -> Path:
        return self.data / "plugin-zips"

    @property
    def testakte_cache(self) -> Path:
        return self.data / "cache" / "testakten"

    @classmethod
    def from_env(cls, root: str | Path | None = None) -> "Config":
        base = Path(root) if root else Path(os.environ.get("KLOTZ_ROOT", "/opt/klotzkette"))
        here = Path(__file__).resolve().parent.parent
        return cls(
            mirror=Path(os.environ.get("KLOTZ_MIRROR", base / "mirror")),
            data=Path(os.environ.get("KLOTZ_DATA", base / "data")),
            web_dist=Path(
                os.environ.get(
                    "KLOTZ_WEB_DIST",
                    here / "web" / "dist",
                )
            ),
            port=int(os.environ.get("PORT", "8782")),
            host=os.environ.get("HOST", "0.0.0.0"),
        )
