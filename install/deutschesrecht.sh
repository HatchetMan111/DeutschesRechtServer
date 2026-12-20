#!/usr/bin/env bash
# =============================================================================
#  📚 DeutschesRecht – Proxmox VE One-Click-Installer
#  https://github.com/HatchetMan111/DeutschesRechtServer
#
#  Copyright (c) 2026 Phil / HatchetMan111 (Portal-Code, MIT)
#  Inhalte: Klotzkette German Legal Skills · © 2026 Klotzkette
#           https://github.com/Klotzkette/claude-fuer-deutsches-recht · Apache-2.0 OR MIT
#
#  Erstellt einen unprivilegierten LXC-Container und installiert darin einen
#  lokalen, durchsuchbaren Spiegel der Skill-Sammlung
#  Klotzkette/claude-fuer-deutsches-recht (deutsches Recht für KI-Assistenten):
#    - FastAPI-Backend + Suchindex: 316 Plugins, 3.200+ Skills, hunderte
#      Testakten, 800+ Werkstatt-/Schnellstart-Prompts
#    - React/Vite-Portal: Katalog, Volltextsuche (SQLite FTS5), Markdown-Viewer,
#      Datei- und ZIP-Downloads, Plugin-ZIPs lokal gespiegelt
#    - Täglicher Auto-Update-Timer (git pull + Neuindexierung)
#    - systemd-Unit: klotzkette (Port 8782)
#
#  Installation (auf dem Proxmox-Host als root):
#    bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/DeutschesRechtServer/main/install/deutschesrecht.sh)"
#
#  Mit Optionen (direkt hinter dem schließenden Anführungszeichen):
#    ... " --id 250 --rootfs 20 --ip 192.168.1.60/24 --gateway 192.168.1.1
#    ... " --update   |   ... " --status   |   ... " --uninstall   |   ... " --debug
# =============================================================================

# shellcheck disable=SC1111  # deutsche Anführungszeichen („…“) sind Absicht
set -Eeuo pipefail

# ── Defaults / Metadaten ────────────────────────────────────────────────────
INSTALLER_VERSION="1.1.0"
APP_NAME="DeutschesRecht"
APP_SLUG="deutschesrecht"
CT_HOSTNAME_DEFAULT="deutschesrecht"
SERVICE_NAME="klotzkette"
INSTALL_DIR="/opt/klotzkette"
HEALTH_PATH="/health"
APP_PORT="${PORT:-8782}"
PORT_SET="false"
PLUGIN_ZIPS="${PLUGIN_ZIPS:-1}"
ZIPS_SET="false"
UPSTREAM_OWNER="HatchetMan111"
UPSTREAM_REPO="DeutschesRechtServer"
UPSTREAM_BRANCH="main"
UPSTREAM_TARBALL_URL="${APP_TARBALL_URL:-https://codeload.github.com/${UPSTREAM_OWNER}/${UPSTREAM_REPO}/tar.gz/refs/heads/${UPSTREAM_BRANCH}}"
CONTENT_URL="https://github.com/Klotzkette/claude-fuer-deutsches-recht.git"
CONTENT_BRANCH="main"

# shellcheck disable=SC2016  # Absicht: Literal für Ausgabe/Hinweise
ONE_LINER='bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/DeutschesRechtServer/main/install/deutschesrecht.sh)"'

# Container-Defaults: System + 3,8-GB-Spiegel + Build + ~100 MB Plugin-ZIPs
CT_ID="${CTID:-}"
CT_HOSTNAME="${HOSTNAME_CT:-${CT_HOSTNAME:-$CT_HOSTNAME_DEFAULT}}"
CT_STORAGE="${STORAGE:-}"
CT_ROOTFS="${DISK:-16}"                  # GB – Spiegel (~3,8 GB) + System + Build
CT_CORES="${CPU:-2}"
CT_MEMORY="${RAM:-2048}"                 # MB – FastAPI + Index + npm-Build
CT_SWAP="${SWAP:-1024}"
CT_BRIDGE="${BRIDGE:-vmbr0}"
CT_IP="${STATIC_IP:-}"
CT_GATEWAY="${GATEWAY:-}"
CT_PASSWORD="${CT_PASSWORD:-}"
CT_UNPRIV="${UNPRIV:-1}"
EXISTING_CT_ID=""

# Aktionen
UPDATE="false"
UNINSTALL="false"
STATUS_CHECK="false"
FORCE_RECREATE="false"
ASSUME_YES="false"
NON_INTERACTIVE=0

# Laufzeit-Zustand
TMP_DIR=""
CT_IP_ADDR=""
TEMPLATE_VOLID=""
CURRENT_STAGE="Initialisierung"
ERROR_REPORTED="0"

# ── Farben & Logging ────────────────────────────────────────────────────────
if [[ -t 1 ]]; then
  GN=$'\033[1;32m'; YW=$'\033[1;33m'; RD=$'\033[1;31m'
  BL=$'\033[1;34m'; CY=$'\033[1;36m'; BOLD=$'\033[1m'; CL=$'\033[0m'
else
  GN=""; YW=""; RD=""; BL=""; CY=""; BOLD=""; CL=""
fi
info()  { printf '%s[INFO]%s %s\n' "$BL" "$CL" "$*"; }
ok()    { printf '%s[ OK ]%s %s\n' "$GN" "$CL" "$*"; }
warn()  { printf '%s[WARN]%s %s\n' "$YW" "$CL" "$*" >&2; }
err()   { printf '%s[FAIL]%s %s\n' "$RD" "$CL" "$*" >&2; }
header(){ printf '\n%s━━━ %s ━━━%s\n' "$CY" "$*" "$CL"; }
die() {
  local line="${BASH_LINENO[0]:-$LINENO}"
  err "$*"
  if [[ "${ERROR_REPORTED:-0}" != "1" ]]; then
    on_error 1 "$line" "die: $*"
  fi
  exit 1
}

cleanup() {
  if [[ -n "${TMP_DIR:-}" && -d "${TMP_DIR:-}" ]]; then
    rm -rf "$TMP_DIR"
  fi
}

on_error() {
  local exit_code=$1 line=$2 cmd=$3
  ERROR_REPORTED="1"
  trap - ERR
  {
    printf '\n==================== FEHLER ====================\n'
    printf 'Exit-Code : %s\n' "$exit_code"
    printf 'Zeile     : %s\n' "$line"
    printf 'Befehl    : %s\n' "$cmd"
    printf 'Phase     : %s\n' "$CURRENT_STAGE"
    printf 'CTID      : %s\n' "${CT_ID:-<noch nicht gesetzt>}"
    printf '================================================\n'
    if [[ -n "${CT_ID:-}" ]] && command -v pct >/dev/null 2>&1; then
      if pct status "$CT_ID" &>/dev/null; then
        printf '\n--- Container-Diagnose (%s) ---\n' "$CT_ID"
        pct status "$CT_ID" 2>&1 || true
        if pct status "$CT_ID" 2>/dev/null | grep -q running; then
          pct exec "$CT_ID" -- systemctl status "$SERVICE_NAME" --no-pager -l 2>&1 | head -n 25 || true
          pct exec "$CT_ID" -- journalctl -u "$SERVICE_NAME" -n 30 --no-pager 2>&1 || true
        fi
      fi
    fi
    printf 'Container bleibt zur Inspektion bestehen: pct enter %s\n' "${CT_ID:-<id>}"
    printf 'Für den vollen bash -x-Trace erneut mit --debug starten.\n'
  } >&2
}

on_exit() {
  local ec=$?
  if (( ec != 0 )) && [[ "${ERROR_REPORTED:-0}" != "1" ]]; then
    on_error "$ec" "${BASH_LINENO[0]:-$LINENO}" "(Exit ohne ERR-Trap)"
  fi
  cleanup
}
trap on_exit EXIT
trap 'on_error "$?" "$LINENO" "$BASH_COMMAND"' ERR

# ── Hilfe ───────────────────────────────────────────────────────────────────
usage() {
  cat <<EOF
${APP_NAME} – Proxmox-VE-Installer (v${INSTALLER_VERSION})

  Lokaler Spiegel von Klotzkette/claude-fuer-deutsches-recht (Apache-2.0 OR MIT).
  Inhalte: Klotzkette German Legal Skills · © 2026 Klotzkette

  bash deutschesrecht.sh [Optionen]

Aktion (ohne Angabe = Installation):
  --update             Vorhandene Installation aktualisieren (App, Frontend, Spiegel, Index)
  --uninstall          Container stoppen und löschen (ALLE Daten gehen verloren!)
  --status             Status der Installation anzeigen
  --debug              Bash-Trace (set -x) für vollständige Fehlersuche
  --non-interactive    Keine Rückfragen, Defaults + Umgebungsvariablen verwenden
  --yes, -y            Rückfragen überspringen (z. B. bei --uninstall)

Container:
  --id ID              Container-ID (Default: nächste freie ID ab pvesh nextid)
  --hostname NAME      Container-Hostname (Default: ${CT_HOSTNAME_DEFAULT})
  --storage NAME       Storage fürs rootfs (Default: automatisch, Thin-Pool bevorzugt)
  --rootfs GB          Disk-Größe in GB (Default: ${CT_ROOTFS}; Spiegel belegt ~4 GB)
  --cores N            vCPUs (Default: ${CT_CORES})
  --memory MB          RAM in MB (Default: ${CT_MEMORY})
  --swap MB            Swap in MB (Default: ${CT_SWAP})
  --bridge BR          Netzwerk-Bridge (Default: ${CT_BRIDGE})
  --ip CIDR            Statt DHCP, z. B. 192.168.1.60/24 (+ --gateway 192.168.1.1)
  --gateway GW         Gateway für statische IP
  --password PW        Root-Passwort des CTs (Default: automatisch generiert)
  --privileged         Privileged Container (nicht empfohlen)
  --unprivileged       Unprivileged Container (Default)
  --force              Vorhandenen CT gleichen Hostnamens löschen und neu anlegen

App:
  --port PORT          Web-Port im Container (Default: ${APP_PORT}, 1024–65535)
  --skip-zips          Plugin-ZIPs (~103 MB) nicht lokal spiegeln; Downloads leiten
                       dann zu GitHub weiter
  --zips               Plugin-ZIPs lokal spiegeln (Default)

Umgebungsvariablen: CTID CPU RAM DISK SWAP UNPRIV BRIDGE STATIC_IP GATEWAY
                    STORAGE CT_PASSWORD PORT PLUGIN_ZIPS
EOF
}

# ── Argumente ───────────────────────────────────────────────────────────────
need_val() {
  if (( $2 < 2 )); then
    err "Option $1 braucht einen Wert."
    usage >&2
    exit 1
  fi
}

parse_args() {
  if [[ "${0:-}" == --* ]]; then
    set -- "$0" "$@"
  fi
  local -a norm=()
  local a
  for a in "$@"; do
    if [[ "$a" == --*=* ]]; then
      norm+=("${a%%=*}" "${a#*=}")
    else
      norm+=("$a")
    fi
  done
  set -- ${norm[@]+"${norm[@]}"}

  while (($#)); do
    case "$1" in
      --id|--ctid)       need_val "$1" "$#"; CT_ID="$2"; shift 2 ;;
      --hostname)        need_val "$1" "$#"; CT_HOSTNAME="$2"; shift 2 ;;
      --storage)         need_val "$1" "$#"; CT_STORAGE="$2"; shift 2 ;;
      --rootfs)          need_val "$1" "$#"; CT_ROOTFS="$2"; shift 2 ;;
      --cores)           need_val "$1" "$#"; CT_CORES="$2"; shift 2 ;;
      --memory)          need_val "$1" "$#"; CT_MEMORY="$2"; shift 2 ;;
      --swap)            need_val "$1" "$#"; CT_SWAP="$2"; shift 2 ;;
      --bridge)          need_val "$1" "$#"; CT_BRIDGE="$2"; shift 2 ;;
      --ip)              need_val "$1" "$#"; CT_IP="$2"; shift 2 ;;
      --gateway)         need_val "$1" "$#"; CT_GATEWAY="$2"; shift 2 ;;
      --password)        need_val "$1" "$#"; CT_PASSWORD="$2"; shift 2 ;;
      --port)            need_val "$1" "$#"; APP_PORT="$2"; PORT_SET="true"; shift 2 ;;
      --skip-zips)       PLUGIN_ZIPS="0"; ZIPS_SET="true"; shift ;;
      --zips)            PLUGIN_ZIPS="1"; ZIPS_SET="true"; shift ;;
      --privileged)      CT_UNPRIV="0"; shift ;;
      --unprivileged)    CT_UNPRIV="1"; shift ;;
      --force)           FORCE_RECREATE="true"; shift ;;
      --yes|-y)          ASSUME_YES="true"; shift ;;
      --non-interactive) NON_INTERACTIVE=1; ASSUME_YES="true"; shift ;;
      --update)          UPDATE="true"; shift ;;
      --uninstall)       UNINSTALL="true"; shift ;;
      --status)          STATUS_CHECK="true"; shift ;;
      --debug|-x)        set -x; shift ;;
      -h|--help)         usage; exit 0 ;;
      -*)                err "Unbekannte Option: $1"; usage >&2; exit 1 ;;
      *)                 err "Unerwartetes Argument: $1"; usage >&2; exit 1 ;;
    esac
  done
}

validate_args() {
  local pair name val
  if ! [[ "$APP_PORT" =~ ^[0-9]+$ ]] || (( APP_PORT < 1024 || APP_PORT > 65535 )); then
    die "Ungültiger Port: '$APP_PORT' (1024–65535 erwartet; der Dienst läuft als non-root)."
  fi
  for pair in "CPU:$CT_CORES" "RAM:$CT_MEMORY" "Disk:$CT_ROOTFS"; do
    name="${pair%%:*}"
    val="${pair#*:}"
    if ! [[ "$val" =~ ^[0-9]+$ ]] || (( val < 1 )); then
      die "Ungültiger Wert für ${name}: '${val}' (positive Zahl erwartet)."
    fi
  done
  if ! [[ "$CT_SWAP" =~ ^[0-9]+$ ]]; then
    die "Ungültiger Swap-Wert: '$CT_SWAP' (Zahl in MB, 0 erlaubt)."
  fi
  if (( CT_CORES > 64 )); then die "Zu viele vCPUs: $CT_CORES (max. 64)."; fi
  if (( CT_MEMORY < 1024 || CT_MEMORY > 131072 )); then die "RAM muss zwischen 1024 und 131072 MB liegen."; fi
  if (( CT_ROOTFS < 8 || CT_ROOTFS > 2048 )); then
    die "Disk-Größe muss zwischen 8 und 2048 GB liegen (empfohlen: 16 GB für den ~4-GB-Spiegel)."
  fi
  if (( CT_ROOTFS < 12 )); then
    warn "Disk ${CT_ROOTFS} GB ist knapp: der Repository-Spiegel belegt ca. 3,8 GB plus System/Build. Empfohlen: 16 GB."
  fi
  if [[ "$CT_UNPRIV" != "0" && "$CT_UNPRIV" != "1" ]]; then
    die "UNPRIV muss 0 oder 1 sein (ist: '$CT_UNPRIV')."
  fi
  if [[ "$PLUGIN_ZIPS" != "0" && "$PLUGIN_ZIPS" != "1" ]]; then
    die "PLUGIN_ZIPS muss 0 oder 1 sein (ist: '$PLUGIN_ZIPS')."
  fi
  if ! [[ "$CT_HOSTNAME" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]] || (( ${#CT_HOSTNAME} > 63 )); then
    die "Ungültiger Hostname '$CT_HOSTNAME' (nur a–z, 0–9 und -; max. 63 Zeichen)."
  fi
  if ! [[ "$CT_BRIDGE" =~ ^[A-Za-z0-9._-]+$ ]]; then
    die "Ungültige Bridge '$CT_BRIDGE'."
  fi
  if [[ -n "$CT_IP" ]]; then
    if ! [[ "$CT_IP" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}$ ]]; then
      die "Ungültige statische IP '$CT_IP' (CIDR erwartet, z. B. 192.168.1.60/24)."
    fi
    if [[ -n "$CT_GATEWAY" ]] && ! [[ "$CT_GATEWAY" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
      die "Ungültiges Gateway '$CT_GATEWAY' (IPv4 erwartet)."
    fi
  elif [[ -n "$CT_GATEWAY" ]]; then
    die "--gateway erfordert eine statische IP (--ip CIDR)."
  fi
  if [[ -n "$CT_ID" ]] && ! [[ "$CT_ID" =~ ^[0-9]+$ ]]; then
    die "CT-ID muss numerisch sein (ist: '$CT_ID')."
  fi
}

require_root() {
  if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    die "Bitte als root ausführen (Proxmox-Shell oder sudo -i)."
  fi
}

require_pct() {
  if ! command -v pct >/dev/null 2>&1; then
    die "pct nicht gefunden – das Script muss auf einem Proxmox-VE-Host laufen."
  fi
}

# ── Proxmox-Helfer ──────────────────────────────────────────────────────────
id_in_use() {
  local id="$1"
  if pct status "$id" &>/dev/null; then return 0; fi
  if qm status "$id" &>/dev/null; then return 0; fi
  if pct list 2>/dev/null | awk -v id="$id" 'NR>1 && $1==id {found=1} END {exit !found}'; then return 0; fi
  if qm list 2>/dev/null | awk -v id="$id" '$1==id {found=1} END {exit !found}'; then return 0; fi
  return 1
}

find_ct_id_by_hostname() {
  local id=""
  id=$(pct list 2>/dev/null \
    | awk -v h="$CT_HOSTNAME" 'NR>1 && $1 ~ /^[0-9]+$/ && $0 ~ ("(^|[[:space:]])" h "([[:space:]]|$)") {print $1; exit}')
  # Bestehende Installationen aus der Zeit vor der Umbenennung (Hostname klotzkette) weiter finden.
  if [[ -z "$id" && "$CT_HOSTNAME" == "$CT_HOSTNAME_DEFAULT" ]]; then
    id=$(pct list 2>/dev/null \
      | awk -v h="klotzkette" 'NR>1 && $1 ~ /^[0-9]+$/ && $0 ~ ("(^|[[:space:]])" h "([[:space:]]|$)") {print $1; exit}')
  fi
  printf '%s\n' "$id"
}

find_free_id() {
  local id=""
  id=$(pvesh get /cluster/nextid --output-format json 2>/dev/null | tr -d '"[:space:]' || true)
  if ! [[ "$id" =~ ^[0-9]+$ ]] || (( id < 100 )); then id=200; fi
  while id_in_use "$id"; do id=$((id + 1)); done
  printf '%s\n' "$id"
}

ctid_problem() {
  local id="$1"
  if ! [[ "$id" =~ ^[0-9]+$ ]]; then echo "muss numerisch sein"; return 0; fi
  if (( id < 100 || id > 999999999 )); then echo "muss zwischen 100 und 999999999 liegen"; return 0; fi
  if [[ -n "${EXISTING_CT_ID:-}" && "$id" == "$EXISTING_CT_ID" && "$FORCE_RECREATE" == "true" ]]; then
    return 0
  fi
  if id_in_use "$id"; then echo "ist bereits belegt (CT oder VM)"; return 0; fi
  return 0
}

validate_ctid_for_install() {
  local id="$1" problem=""
  problem=$(ctid_problem "$id")
  if [[ -n "$problem" ]]; then
    die "Ungültige CT-ID '${id}': ${problem}."
  fi
}

get_ct_ip() {
  local id="$1"
  if [[ -n "${CT_IP_ADDR:-}" ]]; then echo "$CT_IP_ADDR"; return 0; fi
  if [[ -n "$CT_IP" ]]; then echo "${CT_IP%%/*}"; return 0; fi
  pct exec "$id" -- hostname -I 2>/dev/null | awk '{print $1}' || true
}

get_ct_env() {
  local id="$1" key="$2"
  pct exec "$id" -- sh -c "sed -n 's/^${key}=//p' /opt/klotzkette/.env.runtime 2>/dev/null" 2>/dev/null \
    | head -n1 | tr -d '[:space:]' || true
}

wait_for_ct_ip() {
  CURRENT_STAGE="Container-Start"
  local id="$1" i ip=""
  for ((i = 1; i <= 60; i++)); do
    if pct status "$id" 2>/dev/null | grep -q running; then
      if [[ -n "$CT_IP" ]]; then
        ip="${CT_IP%%/*}"
        break
      fi
      ip=$(pct exec "$id" -- hostname -I 2>/dev/null | awk '{print $1}' || true)
      if [[ -n "$ip" ]]; then break; fi
    fi
    sleep 1
  done
  if [[ -z "$ip" ]]; then
    pct status "$id" 2>&1 || true
    pct exec "$id" -- ip addr 2>&1 || true
    die "Container ${id} läuft nicht oder hat keine IPv4-Adresse erhalten."
  fi
  CT_IP_ADDR="$ip"
  ok "Container-IP: ${ip}"
}

verify_ct_dns() {
  CURRENT_STAGE="DNS-Prüfung"
  local id="$1" ok_count=0 tries=0 host_ns="" ns_list=""
  info "Prüfe DNS im Container (3x hintereinander) ..."
  while true; do
    if pct exec "$id" -- getent hosts codeload.github.com >/dev/null 2>&1; then
      ok_count=$((ok_count + 1))
      if (( ok_count >= 3 )); then
        ok "DNS im Container funktioniert (3x bestätigt)"
        return 0
      fi
    else
      ok_count=0
    fi
    tries=$((tries + 1))
    if (( tries >= 10 )); then break; fi
    sleep 2
  done

  host_ns=$(grep -h '^nameserver' /etc/resolv.conf 2>/dev/null | awk '{print $2}' | grep -v '^127\.' | head -n1 || true)
  ns_list="1.1.1.1 8.8.8.8 9.9.9.9"
  if [[ -n "$host_ns" ]]; then ns_list="${host_ns} ${ns_list}"; fi
  warn "DNS im Container gestört – schreibe Fallback-Nameserver (${ns_list}) nach /etc/resolv.conf"
  # shellcheck disable=SC2086  # ns_list ist eine bewusst leerzeichengetrennte Liste
  pct exec "$id" -- sh -c "printf 'nameserver %s\n' ${ns_list} > /etc/resolv.conf"
  pct exec "$id" -- bash -c 'mkdir -p /etc/dhcp/dhclient-enter-hooks.d && printf "make_resolv_conf() { :; }\n" > /etc/dhcp/dhclient-enter-hooks.d/no-dns'
  if pct exec "$id" -- getent hosts codeload.github.com >/dev/null 2>&1; then
    ok "DNS-Fallback aktiv und gegen DHCP-Überschreiben geschützt – Auflösung funktioniert"
    return 0
  fi
  die "DNS im Container weiterhin ohne Funktion (auch mit Fallback).
  Prüfe: pct exec ${id} -- cat /etc/resolv.conf && pct exec ${id} -- ping -c2 1.1.1.1
  Firewall/Router: ausgehende DNS-Anfragen (Port 53) am Bridge-Netz erlauben."
}

ensure_ct_running() {
  local id="$1" state=""
  state=$(pct status "$id" 2>/dev/null || echo "unknown")
  if [[ "$state" == *running* ]]; then return 0; fi
  warn "Container ${id} läuft nicht (Status: ${state}) – starte ihn ..."
  if ! pct start "$id"; then
    die "Container ${id} konnte nicht gestartet werden. Manuell prüfen: pct start ${id}"
  fi
  CT_IP_ADDR=""
  wait_for_ct_ip "$id"
}

resolve_ct_id_or_die() {
  if [[ -n "$CT_ID" ]]; then
    if ! [[ "$CT_ID" =~ ^[0-9]+$ ]]; then
      die "CT-ID '${CT_ID}' ist nicht numerisch."
    fi
    if ! id_in_use "$CT_ID"; then
      die "Container ${CT_ID} existiert nicht."
    fi
  else
    CT_ID=$(find_ct_id_by_hostname || true)
    if [[ -z "$CT_ID" ]]; then
      die "Kein Container mit Hostname '${CT_HOSTNAME}' gefunden.
  Installieren: ${ONE_LINER}"
    fi
  fi
}

# ── Storage: Thin-Pools zuerst, Host-Root vermeiden ─────────────────────────
select_storage() {
  CURRENT_STAGE="Storage-Auswahl"
  local listing="" name="" type=""
  listing=$(pvesm status --content rootdir 2>/dev/null || true)
  if [[ -z "$listing" ]]; then
    die "pvesm status --content rootdir lieferte keine Storage-Liste. Läuft das Script auf einem Proxmox-Host?"
  fi

  if [[ -n "$CT_STORAGE" ]]; then
    if ! awk 'NR>1 {print $1}' <<< "$listing" | grep -qx "$CT_STORAGE"; then
      die "Storage '${CT_STORAGE}' existiert nicht oder unterstützt kein rootdir (pvesm status --content rootdir)."
    fi
    ok "Storage (explizit): ${CT_STORAGE}"
  else
    local -a thin=() other=()
    while read -r name type; do
      [[ -n "$name" ]] || continue
      case "$type" in
        lvmthin|zfspool|btrfs) thin+=("$name") ;;
        dir|lvm)               other+=("$name") ;;
      esac
    done < <(awk 'NR>1 {print $1, $2}' <<< "$listing")

    if (( ${#thin[@]} > 0 )); then
      CT_STORAGE="${thin[0]}"
      info "Storage automatisch gewählt: ${CT_STORAGE} (Thin-Pool)"
    elif (( ${#other[@]} > 0 )); then
      for name in "${other[@]}"; do
        if [[ "$name" == "local-lvm" ]]; then CT_STORAGE="$name"; break; fi
      done
      if [[ -z "$CT_STORAGE" ]]; then CT_STORAGE="${other[0]}"; fi
      warn "Kein Thin-Pool verfügbar – nutze '${CT_STORAGE}' (${other[*]}). Prüfe den freien Platz!"
    else
      die "Kein Storage mit rootdir-Unterstützung gefunden (pvesm status --content rootdir)."
    fi
  fi

  local avail_kib=""
  avail_kib=$(awk -v s="$CT_STORAGE" 'NR>1 && $1==s {print $(NF-1)}' <<< "$listing" | head -n1 || true)
  if [[ "$avail_kib" =~ ^[0-9]+$ ]]; then
    local avail_gb=$(( avail_kib / 1024 / 1024 ))
    if (( avail_gb < CT_ROOTFS + 2 )); then
      warn "Storage ${CT_STORAGE}: nur ~${avail_gb} GB frei, geplant sind ${CT_ROOTFS} GB (dünn belegt; real ~6 GB nach Installation)."
    fi
  fi
}

# ── Template ────────────────────────────────────────────────────────────────
select_template() {
  CURRENT_STAGE="Template"
  local existing="" avail="" tpl=""

  existing=$(pveam list local 2>/dev/null | awk '{print $1}' | grep -E 'debian-12[^ /]*standard' | sort -V | tail -n1 || true)
  if [[ -z "$existing" ]]; then
    existing=$(pveam list local 2>/dev/null | awk '{print $1}' | grep -E 'debian-13[^ /]*standard' | sort -V | tail -n1 || true)
  fi
  if [[ -n "$existing" ]]; then
    TEMPLATE_VOLID="$existing"
    ok "Template (vorhanden): ${TEMPLATE_VOLID}"
    return 0
  fi

  info "Aktualisiere Template-Liste (pveam update)"
  pveam update >/dev/null 2>&1 || true
  avail=$(pveam available --section system 2>/dev/null || true)
  if [[ -z "$avail" ]]; then
    avail=$(pveam available 2>/dev/null || true)
  fi

  tpl=$(awk '{print $2}' <<< "$avail" | grep -E '^debian-12[^ ]*standard' | sort -V | tail -n1 || true)
  if [[ -z "$tpl" ]]; then
    tpl=$(awk '{print $2}' <<< "$avail" | grep -E '^debian-13[^ ]*standard' | sort -V | tail -n1 || true)
  fi
  if [[ -z "$tpl" ]]; then
    die "Kein Debian-12/13-Template in pveam available gefunden. Prüfe: pveam available --section system | grep debian"
  fi

  info "Lade Template ${tpl} nach local ..."
  pveam download local "$tpl" >/dev/null 2>&1 || true
  TEMPLATE_VOLID=$(pveam list local 2>/dev/null | awk '{print $1}' | grep -F "$tpl" | head -n1 || true)
  if [[ -z "$TEMPLATE_VOLID" ]]; then
    die "Template ${tpl} wurde nach dem Download nicht in 'local' gefunden (pveam list local)."
  fi
  ok "Template geladen: ${TEMPLATE_VOLID}"
}

# ── Interaktive Abfragen ────────────────────────────────────────────────────
ask_text() {
  local prompt="$1" default="$2" __var="$3" answer=""
  if [[ -n "$default" ]]; then
    read -r -p "${prompt} [${default}]: " answer || answer=""
  else
    read -r -p "${prompt}: " answer || answer=""
  fi
  printf -v "$__var" '%s' "${answer:-$default}"
}

ask_positive_int() {
  local prompt="$1" default="$2" __var="$3" min="$4" max="$5" answer=""
  while true; do
    read -r -p "${prompt} [${default}]: " answer || answer=""
    answer="${answer:-$default}"
    if [[ "$answer" =~ ^[0-9]+$ ]] && (( answer >= min && answer <= max )); then
      printf -v "$__var" '%s' "$answer"
      return 0
    fi
    warn "Bitte eine Zahl zwischen ${min} und ${max} eingeben."
  done
}

ask_yes_no() {
  local prompt="$1" default="${2:-y}" answer=""
  while true; do
    read -r -p "${prompt} [j/N, Standard: ${default}]: " answer || answer=""
    answer="${answer:-$default}"
    case "${answer,,}" in
      j|ja|y|yes) return 0 ;;
      n|nein|no) return 1 ;;
      *) warn "Bitte j oder n eingeben." ;;
    esac
  done
}

prompt_install_options() {
  if (( NON_INTERACTIVE > 0 )) || [[ "$ASSUME_YES" == "true" ]] || [[ ! -t 0 ]]; then
    return 0
  fi
  header "⚙️  Einstellungen (Enter = Standardwert)"
  local input="" problem=""

  ask_text "Container-ID" "$CT_ID" input
  while true; do
    problem=$(ctid_problem "$input")
    if [[ -z "$problem" ]]; then CT_ID="$input"; break; fi
    warn "CT-ID '${input}': ${problem}"
    ask_text "Container-ID" "$CT_ID" input
  done

  ask_positive_int "CPU-Kerne" "$CT_CORES" CT_CORES 1 64
  ask_positive_int "RAM in MB" "$CT_MEMORY" CT_MEMORY 1024 65536
  ask_positive_int "Disk in GB (Spiegel ~4 GB + System/Build)" "$CT_ROOTFS" CT_ROOTFS 8 512

  if ask_yes_no "Unprivileged Container (empfohlen)?" "j"; then
    CT_UNPRIV="1"
  else
    CT_UNPRIV="0"
    warn "Privileged Container: mehr Rechte im Host-Kernel. Nur wenn die App es zwingend braucht."
  fi

  ask_text "Statische IP in CIDR (leer = DHCP)" "${CT_IP:-}" CT_IP
  if [[ -n "$CT_IP" ]]; then
    ask_text "Gateway" "${CT_GATEWAY:-}" CT_GATEWAY
  fi

  read -r -s -p "Root-Passwort für den Container (leer = generieren): " input || input=""
  printf '\n'
  if [[ -n "$input" ]]; then CT_PASSWORD="$input"; fi

  if ask_yes_no "Plugin-ZIPs (~103 MB) lokal spiegeln?" "j"; then
    PLUGIN_ZIPS="1"
  else
    PLUGIN_ZIPS="0"
  fi
  validate_args
}

# ── Container ───────────────────────────────────────────────────────────────
create_container() {
  CURRENT_STAGE="Container-Erstellung"
  local ip_opt="dhcp" net="" desc=""
  if [[ -n "$CT_IP" ]]; then
    ip_opt="$CT_IP"
    if [[ -n "$CT_GATEWAY" ]]; then ip_opt+=",gw=${CT_GATEWAY}"; fi
  fi
  net="name=eth0,bridge=${CT_BRIDGE},ip=${ip_opt}"
  desc="${APP_NAME} (${APP_SLUG}) – lokaler Spiegel von Klotzkette/claude-fuer-deutsches-recht (Apache-2.0 OR MIT) · © 2026 Klotzkette"

  local -a args=(
    "$CT_ID" "$TEMPLATE_VOLID"
    --hostname "$CT_HOSTNAME"
    --cores "$CT_CORES"
    --memory "$CT_MEMORY"
    --swap "$CT_SWAP"
    --rootfs "${CT_STORAGE}:${CT_ROOTFS}"
    --net0 "$net"
    --unprivileged "$CT_UNPRIV"
    --features "nesting=1,keyctl=1"
    --onboot 1
    --start 1
    --password "$CT_PASSWORD"
    --description "$desc"
  )
  info "Erstelle Container ${CT_ID}: ${CT_CORES} vCPU, ${CT_MEMORY} MB RAM, ${CT_ROOTFS} GB Disk auf ${CT_STORAGE}, unprivileged=${CT_UNPRIV}"
  if ! pct create "${args[@]}"; then
    die "pct create ${CT_ID} fehlgeschlagen."
  fi
  # Autostart explizit setzen (bei PVE 9 blieb --onboot 1 in Kombination mit --start 1 aus)
  if ! pct set "$CT_ID" --onboot 1 >/dev/null 2>&1; then
    warn "Autostart konnte nicht gesetzt werden – bitte manuell: pct set ${CT_ID} --onboot 1"
  fi
  ok "Container ${CT_ID} erstellt und gestartet (Autostart aktiv)"
}

# ── In-Container-Setup-Script (idempotent) ──────────────────────────────────
# ACHTUNG: QUOTETER Heredoc ('INNEREOF') – nichts wird vom HOST-Script expandiert.
write_inner_script() {
  cat > "$TMP_DIR/setup-inner.sh" <<'INNEREOF'
#!/usr/bin/env bash
# =============================================================================
# Klotzkette Portal – In-Container-Setup (idempotent, safe für Update & Re-Run)
# Variablen via env: PORT, HOST_DNS, APP_TARBALL_URL, CONTENT_URL, CONTENT_BRANCH, PLUGIN_ZIPS
# =============================================================================
set -Eeuo pipefail
trap 'echo "✘ Setup-Fehler: exit $? in Zeile $LINENO: $BASH_COMMAND" >&2' ERR
export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C

ROOT="/opt/klotzkette"
APP_DIR="$ROOT/app"
MIRROR="$ROOT/mirror"
DATA_DIR="$ROOT/data"
VENV="$ROOT/venv"
RUN_USER="klotzkette"

err()  { echo "✘ $1" >&2; }
die()  { err "$1"; exit 1; }

: "${PORT:?PORT fehlt (env)}"
: "${APP_TARBALL_URL:?APP_TARBALL_URL fehlt (env)}"
: "${CONTENT_URL:=https://github.com/Klotzkette/claude-fuer-deutsches-recht.git}"
: "${CONTENT_BRANCH:=main}"
: "${HOST_DNS:=1.1.1.1}"
: "${PLUGIN_ZIPS:=1}"

echo ">>> Pakete installieren (Python, venv, git, ripgrep, unzip, curl …) ..."
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
  python3 python3-venv python3-pip git curl ca-certificates ripgrep unzip jq \
  iproute2 tzdata openssl >/dev/null

timedatectl set-timezone Europe/Berlin >/dev/null 2>&1 || true

echo ">>> Python-Version prüfen (>= 3.10) ..."
python3 -c 'import sys; assert sys.version_info >= (3, 10), "Python >= 3.10 nötig (Debian 12/13)"' \
  || die "Python zu alt – Debian 12/13 erforderlich."
echo "    Python $(python3 -c 'import sys; print("%d.%d" % sys.version_info[:2])')"

node_major() {
  local v=""
  v=$(node -v 2>/dev/null || true)
  v="${v#v}"
  echo "${v%%.*}"
}
NODE_MAJOR="$(node_major)"
if ! [[ "$NODE_MAJOR" =~ ^[0-9]+$ ]] || (( NODE_MAJOR < 18 )); then
  echo ">>> Installiere Node.js 22 von NodeSource (für den React/Vite-Build) ..."
  curl -fsSL --retry 3 "https://deb.nodesource.com/setup_22.x" -o /tmp/nodesource-setup.sh
  bash /tmp/nodesource-setup.sh >/dev/null
  apt-get install -y -qq --no-install-recommends nodejs >/dev/null
  rm -f /tmp/nodesource-setup.sh
  NODE_MAJOR="$(node_major)"
  if ! [[ "$NODE_MAJOR" =~ ^[0-9]+$ ]] || (( NODE_MAJOR < 18 )); then
    die "Node.js >= 18 konnte nicht installiert werden."
  fi
fi
echo "    node: $(node -v 2>/dev/null || echo unbekannt)  npm: $(npm -v 2>/dev/null || echo unbekannt)"

echo ">>> DNS festschreiben (DHCP-DNS ggf. unzuverlässig) ..."
mkdir -p /etc/dhcp/dhclient-enter-hooks.d
printf '# Klotzkette Portal: resolv.conf nicht von DHCP überschreiben lassen\nmake_resolv_conf() { :; }\n' \
  > /etc/dhcp/dhclient-enter-hooks.d/no-dns
printf 'domain home.arpa\nsearch home.arpa\nnameserver %s\nnameserver 1.1.1.1\nnameserver 8.8.8.8\nnameserver 9.9.9.9\n' "${HOST_DNS}" > /etc/resolv.conf

echo ">>> Systemuser + Verzeichnisse ..."
if ! id -u "$RUN_USER" &>/dev/null; then
  useradd --system --home-dir "$ROOT" --no-create-home --shell /usr/sbin/nologin "$RUN_USER"
fi
mkdir -p "$ROOT" "$DATA_DIR/plugin-zips" "$MIRROR"
chown "${RUN_USER}:${RUN_USER}" "$DATA_DIR" "$DATA_DIR/plugin-zips" "$MIRROR"

echo ">>> Portal-Quellcode (${APP_TARBALL_URL}) laden ..."
curl -fSL --retry 3 --retry-delay 3 "$APP_TARBALL_URL" -o /tmp/klotzkette-app.tar.gz
rm -rf /tmp/klotzkette-src && mkdir -p /tmp/klotzkette-src
tar -xzf /tmp/klotzkette-app.tar.gz -C /tmp/klotzkette-src --strip-components=1
for f in app/main.py app/indexer.py app/build_fulltext.py app/requirements.txt web/package.json \
         deploy/klotzkette.service deploy/klotzkette-update.service deploy/klotzkette-update.timer \
         scripts/update.sh scripts/fetch-plugin-zips.sh; do
  [[ -f "/tmp/klotzkette-src/$f" ]] || die "Unerwartete Repo-Struktur: $f fehlt im Tarball."
done
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR"
cp -a /tmp/klotzkette-src/. "$APP_DIR/"
chmod +x "$APP_DIR/scripts/update.sh" "$APP_DIR/scripts/fetch-plugin-zips.sh" "$APP_DIR/install/deutschesrecht.sh" 2>/dev/null || true

echo ">>> Python-venv + Abhängigkeiten ..."
if [[ ! -x "$VENV/bin/python" ]]; then
  python3 -m venv "$VENV"
fi
"$VENV/bin/pip" install --quiet --upgrade pip >/dev/null 2>&1 || true
"$VENV/bin/pip" install --quiet -r "$APP_DIR/app/requirements.txt"

echo ">>> Repository-Spiegel (Klotzkette/claude-fuer-deutsches-recht, ca. 3,8 GB) ..."
echo "    Der Klon lädt ca. 64.000 Dateien – das kann einige Minuten dauern."
if [[ ! -d "$MIRROR/.git" ]]; then
  rm -rf "$MIRROR"
  install -d -o "$RUN_USER" -g "$RUN_USER" -m 0755 "$MIRROR"
  if ! runuser -u "$RUN_USER" -- env HOME="$ROOT" git clone --depth 1 --single-branch --branch "$CONTENT_BRANCH" \
        "$CONTENT_URL" "$MIRROR"; then
    die "git clone des Inhalts-Repositories fehlgeschlagen (Netzwerk/GitHub prüfen)."
  fi
else
  if ! runuser -u "$RUN_USER" -- env HOME="$ROOT" git -C "$MIRROR" fetch --depth 1 origin "$CONTENT_BRANCH"; then
    die "git fetch des Inhalts-Repositories fehlgeschlagen (Netzwerk/GitHub prüfen)."
  fi
  LOCAL_REV=$(runuser -u "$RUN_USER" -- env HOME="$ROOT" git -C "$MIRROR" rev-parse HEAD 2>/dev/null || true)
  REMOTE_REV=$(runuser -u "$RUN_USER" -- env HOME="$ROOT" git -C "$MIRROR" rev-parse "origin/${CONTENT_BRANCH}" 2>/dev/null || true)
  if [[ -z "$REMOTE_REV" || "$LOCAL_REV" != "$REMOTE_REV" ]]; then
    # Nur bei echtem Update die Arbeitsdateien zurücksetzen (64.000 Dateien, langsam auf Thin-Storage).
    runuser -u "$RUN_USER" -- env HOME="$ROOT" git -C "$MIRROR" reset --hard "origin/${CONTENT_BRANCH}" >/dev/null
  else
    echo "    Spiegel ist bereits aktuell (${LOCAL_REV:0:9})."
  fi
fi
MIRROR_COMMIT=$(runuser -u "$RUN_USER" -- env HOME="$ROOT" git -C "$MIRROR" rev-parse --short HEAD 2>/dev/null || echo "?")
echo "    Spiegel-Stand: ${MIRROR_COMMIT}"

echo ">>> Frontend bauen (npm ci + vite build) ..."
cd "$APP_DIR/web"
if [[ -f package-lock.json ]]; then
  if ! npm ci --no-audit --no-fund --loglevel=error; then
    echo "    npm ci fehlgeschlagen – versuche npm install ..."
    npm install --no-audit --no-fund --loglevel=error
  fi
else
  npm install --no-audit --no-fund --loglevel=error
fi
npm run build
if [[ ! -f "$APP_DIR/web/dist/index.html" ]]; then
  die "Frontend-Build fehlgeschlagen: web/dist/index.html fehlt."
fi
rm -rf "$APP_DIR/web/node_modules"
echo "    Frontend gebaut."

echo ">>> Rechte setzen ..."
chown -R "${RUN_USER}:${RUN_USER}" "$APP_DIR" "$DATA_DIR" "$MIRROR"

echo ">>> Plugin-ZIPs spiegeln ..."
if [[ "$PLUGIN_ZIPS" == "1" ]]; then
  bash "$APP_DIR/scripts/fetch-plugin-zips.sh" "$ROOT" "$DATA_DIR" "$RUN_USER" || \
    echo "    WARNUNG: Plugin-ZIP-Spiegelung fehlgeschlagen – Downloads leiten auf GitHub weiter."
else
  echo "    Übersprungen (--skip-zips)."
fi
echo "    Hinweis: Shell-Fenster während der Installation geöffnet lassen – der Spiegel-Klon"
echo "    (64.125 Dateien) kann je nach Leitung und Hostlast 5–15 Minuten dauern."

echo ">>> Laufzeit-Konfiguration schreiben ..."
cat > "$ROOT/.env.runtime" <<ENVEOF
KLOTZ_PORT=${PORT}
KLOTZ_MIRROR=${MIRROR}
KLOTZ_DATA=${DATA_DIR}
KLOTZ_WEB_DIST=${APP_DIR}/web/dist
KLOTZ_PLUGIN_ZIPS=${PLUGIN_ZIPS}
PYTHONUNBUFFERED=1
ENVEOF
chown root:"$RUN_USER" "$ROOT/.env.runtime"
chmod 0640 "$ROOT/.env.runtime"

echo ">>> Suchindex bauen ..."
runuser -u "$RUN_USER" -- env KLOTZ_MIRROR="$MIRROR" KLOTZ_DATA="$DATA_DIR" \
  "$VENV/bin/python" "$APP_DIR/app/indexer.py"
[[ -s "$DATA_DIR/index.json" ]] || die "index.json wurde nicht erzeugt."

echo ">>> Volltextindex bauen (SQLite FTS5) ..."
runuser -u "$RUN_USER" -- env KLOTZ_MIRROR="$MIRROR" KLOTZ_DATA="$DATA_DIR" \
  "$VENV/bin/python" "$APP_DIR/app/build_fulltext.py"
[[ -s "$DATA_DIR/fulltext.db" ]] || die "fulltext.db wurde nicht erzeugt."

echo ">>> systemd-Units installieren ..."
install -m 0644 "$APP_DIR/deploy/klotzkette.service" /etc/systemd/system/klotzkette.service
install -m 0644 "$APP_DIR/deploy/klotzkette-update.service" /etc/systemd/system/klotzkette-update.service
install -m 0644 "$APP_DIR/deploy/klotzkette-update.timer" /etc/systemd/system/klotzkette-update.timer
systemctl daemon-reload
systemctl enable klotzkette >/dev/null 2>&1 || true
systemctl enable --now klotzkette-update.timer >/dev/null 2>&1 || true
systemctl restart klotzkette || true

echo ">>> Healthcheck im Container (Port ${PORT}) ..."
PORT_OK=""
for _ in $(seq 1 45); do
  if curl -fs -o /dev/null --max-time 2 "http://127.0.0.1:${PORT}/health"; then
    PORT_OK=1
    break
  fi
  sleep 1
done
if [[ -z "$PORT_OK" ]]; then
  echo "--- journalctl -u klotzkette ---" >&2
  journalctl -u klotzkette -n 50 --no-pager >&2 || true
  die "klotzkette lauscht nach Start nicht auf Port ${PORT}."
fi
if ! systemctl is-active --quiet klotzkette; then
  echo "--- klotzkette Zustand ---" >&2
  systemctl status klotzkette --no-pager -l >&2 || true
  journalctl -u klotzkette -n 40 --no-pager >&2 || true
  die "Dienst klotzkette läuft nicht."
fi
{
  echo "INSTALLER_VERSION=${INSTALLER_VERSION}"
  echo "MIRROR_COMMIT=${MIRROR_COMMIT}"
  echo "PYTHON_VERSION=$(python3 -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])')"
  echo "NODE_VERSION=$(node -v 2>/dev/null || echo unbekannt)"
} > "$ROOT/.versions"
chown root:"$RUN_USER" "$ROOT/.versions" 2>/dev/null || true
echo ">>> Healthcheck OK (HTTP 200 auf /health, Dienst aktiv)."

rm -rf /tmp/klotzkette-src /tmp/klotzkette-app.tar.gz /tmp/nodesource-setup.sh
echo ">>> Setup abgeschlossen."
INNEREOF
}

run_inner_setup() {
  CURRENT_STAGE="App-Installation"
  local ct_id="$1" host_dns=""
  header "⚙️  Installiere Klotzkette Portal im Container ${ct_id}"
  host_dns=$(grep -h '^nameserver' /etc/resolv.conf 2>/dev/null \
             | awk '{print $2}' | grep -v '^127\.' | head -n1 || true)
  if [[ -z "$host_dns" ]]; then host_dns="1.1.1.1"; fi
  write_inner_script
  pct push "$ct_id" "$TMP_DIR/setup-inner.sh" /root/setup-inner.sh
  pct exec "$ct_id" -- env PORT="$APP_PORT" HOST_DNS="$host_dns" \
      APP_TARBALL_URL="$UPSTREAM_TARBALL_URL" CONTENT_URL="$CONTENT_URL" \
      CONTENT_BRANCH="$CONTENT_BRANCH" PLUGIN_ZIPS="$PLUGIN_ZIPS" \
      INSTALLER_VERSION="${INSTALLER_VERSION}" \
      bash -c 'set -o pipefail; bash /root/setup-inner.sh 2>&1 | tee /var/log/klotzkette-setup.log'
}

get_installed_versions() {
  pct exec "$1" -- sh -c 'cat /opt/klotzkette/.versions 2>/dev/null' 2>/dev/null || true
}

# ── Verifikation ───────────────────────────────────────────────────────────
verify_installation() {
  CURRENT_STAGE="Verifikation"
  local ct_id="$1" tries=0 code="" ct_ip="" host_code="" diag="" health=""

  header "✅ Verifikation"

  tries=0
  while ! pct exec "$ct_id" -- systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null; do
    tries=$((tries + 1))
    if (( tries >= 30 )); then
      diag=$(pct exec "$ct_id" -- sh -c "
          systemctl status ${SERVICE_NAME} --no-pager -l 2>/dev/null | head -n 20
          journalctl -u ${SERVICE_NAME} -n 20 --no-pager 2>/dev/null" 2>/dev/null || true)
      die "Service ${SERVICE_NAME} läuft nicht.
${diag}
  Debug: pct exec ${ct_id} -- journalctl -u ${SERVICE_NAME} -e"
    fi
    sleep 1
  done
  ok "Service läuft: ${SERVICE_NAME}"

  if pct exec "$ct_id" -- test -f /opt/klotzkette/app/web/dist/index.html 2>/dev/null; then
    ok "Frontend-Build vorhanden (/opt/klotzkette/app/web/dist/index.html)"
  else
    die "web/dist/index.html fehlt im Container – Build fehlgeschlagen.
  Debug: pct exec ${ct_id} -- tail -n 50 /var/log/klotzkette-setup.log"
  fi

  if pct exec "$ct_id" -- test -s /opt/klotzkette/data/index.json 2>/dev/null; then
    ok "Suchindex vorhanden (/opt/klotzkette/data/index.json)"
  else
    die "index.json fehlt im Container."
  fi

  if pct exec "$ct_id" -- test -s /opt/klotzkette/data/fulltext.db 2>/dev/null; then
    ok "Volltextindex vorhanden (/opt/klotzkette/data/fulltext.db)"
  else
    die "fulltext.db fehlt im Container – Volltextindex-Bau fehlgeschlagen."
  fi

  tries=0
  while true; do
    code=$(pct exec "$ct_id" -- curl -s -o /dev/null --max-time 3 -w '%{http_code}' \
           "http://127.0.0.1:${APP_PORT}${HEALTH_PATH}" 2>/dev/null || true)
    if [[ "$code" == "200" ]]; then
      ok "Portal antwortet im Container (HTTP 200 auf ${HEALTH_PATH})"
      break
    fi
    tries=$((tries + 1))
    if (( tries >= 30 )); then
      diag=$(pct exec "$ct_id" -- sh -c "
          echo '--- Listener auf Port ${APP_PORT} (ss -tlnp) ---'
          ss -tlnp 2>/dev/null | grep -E '[:.]${APP_PORT}' || echo '  (KEIN Listener auf Port ${APP_PORT})'
          echo '--- journalctl -u ${SERVICE_NAME} (letzte Zeilen) ---'
          journalctl -u ${SERVICE_NAME} --no-pager 2>/dev/null | tail -n 15 || true" 2>/dev/null || true)
      die "Portal antwortet nicht (letzter HTTP-Code: ${code:-unbekannt}) auf Port ${APP_PORT}.

${diag}
  Debug: pct exec ${ct_id} -- journalctl -u ${SERVICE_NAME} -e"
    fi
    sleep 1
  done

  health=$(pct exec "$ct_id" -- curl -fsS --max-time 5 "http://127.0.0.1:${APP_PORT}/health" 2>/dev/null || true)
  if [[ -n "$health" ]]; then
    info "Health: ${health}"
  fi

  if pct exec "$ct_id" -- systemctl is-active --quiet klotzkette-update.timer 2>/dev/null; then
    ok "Auto-Update-Timer aktiv (täglich ca. 04:30, mit Streuung)"
  else
    warn "Auto-Update-Timer ist nicht aktiv – prüfen: pct exec ${ct_id} -- systemctl status klotzkette-update.timer"
  fi

  ct_ip=$(get_ct_ip "$ct_id")
  if [[ -n "$ct_ip" ]]; then
    host_code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 \
                "http://${ct_ip}:${APP_PORT}${HEALTH_PATH}" || true)
    if [[ "$host_code" == "200" ]]; then
      ok "Vom Host erreichbar: http://${ct_ip}:${APP_PORT} (HTTP 200)"
    else
      warn "Im Container OK, aber vom Proxmox-Host nicht erreichbar (HTTP ${host_code:-000} über http://${ct_ip}:${APP_PORT})."
      info "Prüfe CT-Firewall/Bridge: pct config ${ct_id} | grep -E 'net0|firewall'"
    fi
  fi
}

# ── Zusammenfassung ────────────────────────────────────────────────────────
print_summary() {
  header "📚 DeutschesRecht ist bereit!"
  local ct_ip="" storage_info="" versions="" py_ver="?" node_ver="?" mirror_commit="?" zip_count="0"
  ct_ip=$(get_ct_ip "$CT_ID")
  if [[ -z "$ct_ip" ]]; then ct_ip="<IP-ADRESSE>"; fi
  storage_info=$(pct config "$CT_ID" 2>/dev/null \
    | awk -F': ' '/^rootfs/ {split($2, a, ":"); print a[1]; exit}' || true)
  if [[ -z "$storage_info" ]]; then storage_info="$CT_STORAGE"; fi
  versions=$(get_installed_versions "$CT_ID" || true)
  py_ver=$(printf '%s\n' "$versions" | sed -n 's/^PYTHON_VERSION=//p' | head -n1)
  node_ver=$(printf '%s\n' "$versions" | sed -n 's/^NODE_VERSION=//p' | head -n1)
  mirror_commit=$(printf '%s\n' "$versions" | sed -n 's/^MIRROR_COMMIT=//p' | head -n1)
  zip_count=$(pct exec "$CT_ID" -- sh -c 'find /opt/klotzkette/data/plugin-zips -maxdepth 1 -name "*.zip" 2>/dev/null | wc -l' 2>/dev/null | tr -d '[:space:]' || true)
  if [[ -z "$zip_count" ]]; then zip_count="0"; fi

  echo ""
  echo -e "  ${GN}${BOLD}════════════════════════════════════════════════════════════${CL}"
  echo -e "  ${GN}  🌐 Portal:        http://${ct_ip}:${APP_PORT}${CL}"
  echo -e "  ${GN}  🔌 Health-API:    http://${ct_ip}:${APP_PORT}/health${CL}"
  echo -e "  ${GN}  🐚 Terminal:      pct enter ${CT_ID}${CL}"
  if [[ -n "$CT_PASSWORD" ]]; then
    echo -e "  ${GN}  🔑 Root-PW (CT):  ${CT_PASSWORD}${CL}"
  fi
  echo -e "  ${GN}  🔐 Zugriff:       kein Login (nur LAN/VPN)${CL}"
  echo -e "  ${GN}  📦 Bestand:       lokaler Spiegel, Stand ${mirror_commit} (Klotzkette/claude-fuer-deutsches-recht)${CL}"
  echo -e "  ${GN}  © Inhalte:        Klotzkette German Legal Skills · © 2026 Klotzkette · Apache-2.0 OR MIT${CL}"
  echo -e "  ${GN}  🧩 Plugin-ZIPs:   ${zip_count} lokal gespiegelt${CL}"
  echo -e "  ${GN}  🐍 Laufzeit:      Python ${py_ver:-?} · Node ${node_ver:-?} (nur Build)${CL}"
  echo -e "  ${GN}  📊 Ressourcen:    ${CT_CORES} vCPU, ${CT_MEMORY} MB RAM, ${CT_ROOTFS} GB Disk (${storage_info})${CL}"
  echo -e "  ${GN}  📁 App/Spiegel:   ${INSTALL_DIR} (app/, mirror/, data/)${CL}"
  echo -e "  ${GN}  🔄 Auto-Update:   täglich ca. 04:30 Uhr (git pull + Index + Plugin-ZIPs)${CL}"
  echo -e "  ${GN}  🔧 Installer:     v${INSTALLER_VERSION}${CL}"
  echo -e "  ${GN}${BOLD}════════════════════════════════════════════════════════════${CL}"
  echo ""
  echo -e "  ${CY}So geht es weiter:${CL}"
  echo "  1. Portal öffnen: http://${ct_ip}:${APP_PORT} (nur LAN/VPN – bewusst ohne Login)."
  echo "  2. Über „Plugins“, „Skills“ oder „Testakten“ suchen, lesen und herunterladen."
  echo "  3. Plugin-ZIPs direkt auf der Plugin-Seite laden – für Claude Cowork zum Hochladen,"
  echo "     für Claude Code den Marketplace-Befehl auf der Übersicht nutzen."
  echo "  4. Testakte öffnen → Einzeldateien oder die ganze Akte als ZIP laden."
  echo ""
  echo -e "  ${CY}Nützliche Befehle (exakt kopierbar):${CL}"
  echo "  Status:    ${ONE_LINER} --status"
  echo "  Update:    ${ONE_LINER} --update"
  echo "  Deinstall: ${ONE_LINER} --uninstall"
  echo "  Logs:      pct exec ${CT_ID} -- journalctl -u ${SERVICE_NAME} -f"
}

# ── Install ────────────────────────────────────────────────────────────────
do_install() {
  header "📚 Installiere DeutschesRecht (LXC)"
  info "Installer-Version: v${INSTALLER_VERSION}"
  info "Inhalte: Klotzkette German Legal Skills · © 2026 Klotzkette · Apache-2.0 OR MIT"
  require_root
  require_pct
  validate_args

  local existing=""
  existing=$(find_ct_id_by_hostname || true)
  if [[ -n "$existing" ]]; then
    if [[ "$FORCE_RECREATE" == "true" ]]; then
      warn "Container ${existing} (${CT_HOSTNAME}) existiert – --force: wird vor der Neuinstallation gelöscht."
      EXISTING_CT_ID="$existing"
      if [[ -z "$CT_ID" ]]; then CT_ID="$existing"; fi
    else
      die "Container ${existing} mit Hostname '${CT_HOSTNAME}' existiert bereits.
  Update:         ${ONE_LINER} --update
  Neu aufsetzen:  ${ONE_LINER} --force"
    fi
  fi

  if [[ -z "$CT_ID" ]]; then
    CT_ID=$(find_free_id)
    info "Nächste freie CT-ID: ${CT_ID}"
  fi

  prompt_install_options
  validate_ctid_for_install "$CT_ID"

  if [[ -z "$CT_PASSWORD" ]]; then
    CT_PASSWORD=$(openssl rand -base64 12 2>/dev/null | tr -d '/+=' | cut -c1-16 || true)
    if [[ -z "$CT_PASSWORD" ]]; then CT_PASSWORD="deutschesrecht-$(date +%s)"; fi
  fi

  if [[ -n "$EXISTING_CT_ID" && "$FORCE_RECREATE" == "true" ]]; then
    if id_in_use "$EXISTING_CT_ID"; then
      warn "Lösche vorhandenen Container ${EXISTING_CT_ID} (--force) ..."
      pct stop "$EXISTING_CT_ID" >/dev/null 2>&1 || true
      pct destroy "$EXISTING_CT_ID" --purge || die "Vorhandener Container ${EXISTING_CT_ID} konnte nicht gelöscht werden."
    fi
    if [[ "$CT_ID" != "$EXISTING_CT_ID" ]]; then
      validate_ctid_for_install "$CT_ID"
    fi
  fi

  select_storage
  select_template
  create_container
  wait_for_ct_ip "$CT_ID"
  verify_ct_dns "$CT_ID"
  run_inner_setup "$CT_ID"
  verify_installation "$CT_ID"
  print_summary
}

# ── Update ─────────────────────────────────────────────────────────────────
do_update() {
  CURRENT_STAGE="Update"
  header "🔄 Update DeutschesRecht"
  require_root
  require_pct
  validate_args
  resolve_ct_id_or_die
  ensure_ct_running "$CT_ID"

  if [[ "$PORT_SET" != "true" ]]; then
    local detected=""
    detected=$(get_ct_env "$CT_ID" KLOTZ_PORT)
    if [[ -n "$detected" ]]; then APP_PORT="$detected"; fi
  fi
  if ! [[ "$APP_PORT" =~ ^[0-9]+$ ]] || (( APP_PORT < 1024 || APP_PORT > 65535 )); then
    APP_PORT="8782"
  fi
  if [[ "$ZIPS_SET" != "true" ]]; then
    local detected_zips=""
    detected_zips=$(get_ct_env "$CT_ID" KLOTZ_PLUGIN_ZIPS)
    if [[ "$detected_zips" == "0" || "$detected_zips" == "1" ]]; then PLUGIN_ZIPS="$detected_zips"; fi
  fi
  validate_args

  verify_ct_dns "$CT_ID"
  run_inner_setup "$CT_ID"
  verify_installation "$CT_ID"
  ok "Update abgeschlossen – Daten und Spiegel blieben erhalten."
  print_summary
}

# ── Uninstall ──────────────────────────────────────────────────────────────
do_uninstall() {
  CURRENT_STAGE="Deinstallation"
  header "🗑️  Deinstalliere DeutschesRecht"
  require_root
  require_pct

  if [[ -n "$CT_ID" ]]; then
    if ! [[ "$CT_ID" =~ ^[0-9]+$ ]]; then
      die "CT-ID '${CT_ID}' ist nicht numerisch."
    fi
    if ! id_in_use "$CT_ID"; then
      warn "Container ${CT_ID} existiert nicht – nichts zu tun."
      return 0
    fi
  else
    CT_ID=$(find_ct_id_by_hostname || true)
    if [[ -z "$CT_ID" ]]; then
      warn "Kein Container mit Hostname '${CT_HOSTNAME}' gefunden – nichts zu tun."
      return 0
    fi
  fi

  warn "Container ${CT_ID} (${CT_HOSTNAME}) wird GESTOPPT und GELÖSCHT."
  warn "Spiegel, Index, Plugin-ZIPs und Caches liegen im Container – sie gehen dabei verloren."
  if [[ "$ASSUME_YES" != "true" ]]; then
    local answer=""
    if ! read -r -t 60 -p "Wirklich löschen? (ja/NEIN): " answer; then
      die "Keine Bestätigung erhalten (nicht-interaktiv?) – nichts gelöscht.
  Erzwingen: ${ONE_LINER} --uninstall --yes"
    fi
    if [[ "${answer,,}" != "ja" && "${answer,,}" != "j" ]]; then
      info "Abgebrochen – nichts gelöscht."
      return 0
    fi
  fi

  pct stop "$CT_ID" >/dev/null 2>&1 || true
  if ! pct destroy "$CT_ID" --purge; then
    die "Container ${CT_ID} konnte nicht gelöscht werden."
  fi
  ok "Container ${CT_ID} gelöscht."
}

# ── Status ─────────────────────────────────────────────────────────────────
do_status() {
  CURRENT_STAGE="Status"
  header "📊 Status Klotzkette Portal"
  info "Installer-Version: v${INSTALLER_VERSION}"
  require_root
  require_pct

  local ct_id=""
  if [[ -n "$CT_ID" ]]; then
    if ! [[ "$CT_ID" =~ ^[0-9]+$ ]]; then
      die "CT-ID '${CT_ID}' ist nicht numerisch."
    fi
    if ! id_in_use "$CT_ID"; then
      warn "Container ${CT_ID} existiert nicht."
      return 0
    fi
    ct_id="$CT_ID"
  else
    ct_id=$(find_ct_id_by_hostname || true)
    if [[ -z "$ct_id" ]]; then
      warn "Kein Container mit Hostname '$CT_HOSTNAME' gefunden."
      info "Installieren: ${ONE_LINER}"
      return 0
    fi
  fi
  CT_ID="$ct_id"

  local state=""
  state=$(pct status "$ct_id" 2>/dev/null | awk '{print $2}' || true)
  pct list 2>/dev/null | awk -v id="$ct_id" -v st="$state" -v hn="$CT_HOSTNAME" \
    '$1==id {print "Container:  " $1 " (" hn ") – " st}' || true

  if [[ "$state" != "running" ]]; then
    warn "Container ${ct_id} ist nicht gestartet (${state:-unbekannt}) – Service/Version/Portal ohne Start nicht prüfbar."
    info "Starten:    pct start ${ct_id}"
    return 0
  fi

  local port=""
  port=$(get_ct_env "$ct_id" KLOTZ_PORT)
  if [[ -z "$port" ]]; then port="$APP_PORT"; fi

  if pct exec "$ct_id" -- systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
    ok "Service:    ${SERVICE_NAME} läuft"
  else
    err "Service:    ${SERVICE_NAME} läuft NICHT"
    info "Logs:       pct exec ${ct_id} -- journalctl -u ${SERVICE_NAME} -e"
  fi

  if pct exec "$ct_id" -- systemctl is-active --quiet klotzkette-update.timer 2>/dev/null; then
    ok "Timer:      klotzkette-update.timer aktiv (täglich ca. 04:30)"
  else
    warn "Timer:      klotzkette-update.timer ist NICHT aktiv"
  fi

  local versions="" mirror_commit="" py_ver="" node_ver="" zips=""
  versions=$(get_installed_versions "$ct_id" || true)
  mirror_commit=$(printf '%s\n' "$versions" | sed -n 's/^MIRROR_COMMIT=//p' | head -n1)
  py_ver=$(printf '%s\n' "$versions" | sed -n 's/^PYTHON_VERSION=//p' | head -n1)
  node_ver=$(printf '%s\n' "$versions" | sed -n 's/^NODE_VERSION=//p' | head -n1)
  zips=$(pct exec "$ct_id" -- sh -c 'find /opt/klotzkette/data/plugin-zips -maxdepth 1 -name "*.zip" 2>/dev/null | wc -l' 2>/dev/null | tr -d '[:space:]' || true)
  info "Version:    Python ${py_ver:-?} · Node ${node_ver:-?} · Spiegel-Commit ${mirror_commit:-?} · Plugin-ZIPs ${zips:-0}"

  local ip="" code="" health=""
  ip=$(get_ct_ip "$ct_id")
  if [[ -n "$ip" ]]; then
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://${ip}:${port}${HEALTH_PATH}" || true)
    if [[ "$code" == "200" ]]; then
      health=$(curl -fsS --max-time 5 "http://${ip}:${port}${HEALTH_PATH}" 2>/dev/null || true)
      ok "Portal:     http://${ip}:${port}  (HTTP 200)"
      info "Health:     ${health}"
    else
      warn "Portal:     HTTP-Code ${code:-unbekannt} von http://${ip}:${port}"
    fi
  else
    warn "Container hat keine IP (läuft er?)."
  fi
}

# ── Main ───────────────────────────────────────────────────────────────────
parse_args "$@"
TMP_DIR=$(mktemp -d)

if [[ "$UNINSTALL" == "true" ]]; then
  do_uninstall
elif [[ "$UPDATE" == "true" ]]; then
  do_update
elif [[ "$STATUS_CHECK" == "true" ]]; then
  do_status
else
  do_install
fi
