#!/usr/bin/env bash
# =============================================================================
#  Klotzkette Portal – Plugin-ZIPs aus dem GitHub-Release lokal spiegeln
#  Lädt alle-plugins-megazip.zip (~103 MB) und legt die Einzel-ZIPs unter
#  <data>/plugin-zips/ ab. Ist der Release-Stand schon vorhanden, passiert nichts.
#  Aufruf: fetch-plugin-zips.sh [ROOT=/opt/klotzkette] [DATA=$ROOT/data] [USER=klotzkette]
# =============================================================================
set -Eeuo pipefail

ROOT="${1:-/opt/klotzkette}"
DATA="${2:-$ROOT/data}"
RUN_USER="${3:-klotzkette}"
ZIP_DIR="$DATA/plugin-zips"
SOURCE="https://github.com/Klotzkette/claude-fuer-deutsches-recht"

log() { printf '[plugin-zips] %s\n' "$*"; }

tag=$(curl -fsSI -o /dev/null -w '%{redirect_url}' --max-time 25 "$SOURCE/releases/latest" 2>/dev/null \
  | sed 's#/$##; s#.*/tag/##' || true)
if [[ -z "$tag" ]]; then
  log "Release-Tag nicht ermittelbar – überspringe Plugin-ZIPs (Portal leitet auf GitHub weiter)."
  exit 0
fi

if [[ -f "$ZIP_DIR/.release-tag" ]] && [[ "$(cat "$ZIP_DIR/.release-tag" 2>/dev/null)" == "$tag" ]]; then
  count=$(find "$ZIP_DIR" -maxdepth 1 -name '*.zip' 2>/dev/null | wc -l)
  if (( count >= 300 )); then
    log "Plugin-ZIPs bereits aktuell (Release ${tag}, ${count} ZIPs)."
    exit 0
  fi
fi

tmp=$(mktemp -d /tmp/klotz-zips.XXXXXX)
cleanup() { rm -rf "$tmp"; }
trap cleanup EXIT

log "Lade alle-plugins-megazip.zip (Release ${tag}, ca. 103 MB) …"
if ! curl -fSL --retry 3 --retry-delay 3 --max-time 900 \
    -o "$tmp/megazip.zip" "$SOURCE/releases/latest/download/alle-plugins-megazip.zip"; then
  log "WARNUNG: Download fehlgeschlagen – bestehende ZIPs bleiben, Portal leitet auf GitHub weiter."
  exit 0
fi

if ! unzip -q "$tmp/megazip.zip" -d "$tmp/extract"; then
  log "WARNUNG: Megazip konnte nicht entpackt werden – überspringe."
  exit 0
fi

mkdir -p "$tmp/new"
find "$tmp/extract" -maxdepth 1 -type f -name '*.zip' -exec cp {} "$tmp/new/" \;
count=$(find "$tmp/new" -maxdepth 1 -name '*.zip' | wc -l)
if (( count < 50 )); then
  log "WARNUNG: Unerwartet wenige ZIPs (${count}) – behalte alten Stand."
  exit 0
fi
[[ -f "$tmp/extract/marketplace.json" ]] && cp "$tmp/extract/marketplace.json" "$tmp/new/marketplace.json"
printf '%s\n' "$tag" > "$tmp/new/.release-tag"

if [[ -d "$ZIP_DIR" ]]; then
  mv "$ZIP_DIR" "$ZIP_DIR.old"
fi
mv "$tmp/new" "$ZIP_DIR"
rm -rf "$ZIP_DIR.old"

if id -u "$RUN_USER" >/dev/null 2>&1; then
  chown -R "${RUN_USER}:${RUN_USER}" "$ZIP_DIR"
fi
log "${count} Plugin-ZIPs lokal bereitgestellt (Release ${tag})."
