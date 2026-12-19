#!/usr/bin/env bash
# =============================================================================
#  Klotzkette Portal – Spiegel aktualisieren (läuft als root via systemd-Timer)
#  1. git fetch/reset im lokalen Repository-Spiegel
#  2. Plugin-ZIPs aktualisieren (nur wenn neues Release)
#  3. Suchindex neu bauen
#  4. Dienst neu starten
# =============================================================================
set -Eeuo pipefail

ROOT="${KLOTZ_ROOT:-/opt/klotzkette}"
ENV_FILE="$ROOT/.env.runtime"
# Laufzeit-Konfiguration (KLOTZ_PORT, KLOTZ_MIRROR, KLOTZ_DATA, KLOTZ_PLUGIN_ZIPS …)
if [[ -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090  # Datei wird vom Installer erzeugt (KEY=VALUE)
  . "$ENV_FILE"
  set +a
fi
APP_DIR="$ROOT/app"
MIRROR="${KLOTZ_MIRROR:-$ROOT/mirror}"
DATA="${KLOTZ_DATA:-$ROOT/data}"
VENV="$ROOT/venv"
RUN_USER="${KLOTZ_USER:-klotzkette}"
BRANCH="${KLOTZ_BRANCH:-main}"
SERVICE="${KLOTZ_SERVICE:-klotzkette}"
PLUGIN_ZIPS="${KLOTZ_PLUGIN_ZIPS:-1}"

log() { printf '[klotzkette-update] %s\n' "$*"; }
fail() { log "FEHLER: $*"; exit 1; }

[[ -d "$MIRROR/.git" ]] || fail "Spiegel fehlt: $MIRROR"
[[ -x "$VENV/bin/python" ]] || fail "venv fehlt: $VENV"

before=$(runuser -u "$RUN_USER" -- git -C "$MIRROR" rev-parse HEAD 2>/dev/null || true)
log "Aktualisiere Spiegel (${MIRROR}) …"
if ! runuser -u "$RUN_USER" -- git -C "$MIRROR" fetch --depth 1 origin "$BRANCH"; then
  fail "git fetch fehlgeschlagen (Netzwerk/GitHub erreichbar?)"
fi
remote=$(runuser -u "$RUN_USER" -- git -C "$MIRROR" rev-parse "origin/${BRANCH}" 2>/dev/null || true)
if [[ -n "$remote" && "$remote" != "$before" ]]; then
  runuser -u "$RUN_USER" -- git -C "$MIRROR" reset --hard "origin/${BRANCH}" >/dev/null
  after="$remote"
  log "Neuer Stand: ${before:0:9} → ${after:0:9}"
else
  after="$before"
  log "Spiegel ist bereits aktuell (${before:0:9})."
fi

if [[ "${PLUGIN_ZIPS:-1}" == "1" ]]; then
  "$APP_DIR/scripts/fetch-plugin-zips.sh" "$ROOT" "$DATA" "$RUN_USER" || \
    log "WARNUNG: Plugin-ZIP-Aktualisierung fehlgeschlagen – mache trotzdem weiter."
else
  log "Plugin-ZIP-Spiegelung deaktiviert (KLOTZ_PLUGIN_ZIPS=0)."
fi

log "Baue Suchindex neu …"
runuser -u "$RUN_USER" -- env KLOTZ_MIRROR="$MIRROR" KLOTZ_DATA="$DATA" \
  "$VENV/bin/python" "$APP_DIR/app/indexer.py"

# FTS5-Volltextindex nur neu bauen, wenn sich der Spiegel geändert hat,
# die Datenbank fehlt oder der Builder neuer ist.
if [[ "$after" != "$before" || ! -s "$DATA/fulltext.db" || "$APP_DIR/app/build_fulltext.py" -nt "$DATA/fulltext.db" ]]; then
  log "Baue Volltextindex neu (SQLite FTS5) …"
  runuser -u "$RUN_USER" -- env KLOTZ_MIRROR="$MIRROR" KLOTZ_DATA="$DATA" \
    "$VENV/bin/python" "$APP_DIR/app/build_fulltext.py"
else
  log "Volltextindex ist aktuell."
fi

# ZIP-Cache der Testakten leeren, damit keine veralteten Archive ausgeliefert werden.
rm -rf "$DATA/cache/testakten"

log "Starte ${SERVICE} neu …"
systemctl restart "$SERVICE"
sleep 1
if systemctl is-active --quiet "$SERVICE"; then
  log "Fertig: ${before:0:9} → ${after:0:9}"
else
  fail "Dienst ${SERVICE} läuft nach dem Neustart nicht. Prüfe: journalctl -u ${SERVICE} -n 50"
fi
