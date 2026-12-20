#!/usr/bin/env bash
# =============================================================================
#  🧪 Klotzkette Portal – Mock-Harness
#  Testet install/deutschesrecht.sh End-to-End gegen eine gemockte Proxmox-Umgebung:
#   - `unshare -rm` mappt den Harness-User auf root (EUID-Prüfung des Scripts)
#   - pct/qm/pveam/pvesm/pvesh/curl/sleep als Mocks (Fakebin), echte Binaries
#     per Symlink
#   - Getestet: --help, Argument-Validierung, Install (Happy Path, Storage-/
#     Template-Wahl, Optionen, --skip-zips, DNS-Fallback), Idempotenz, --force,
#     --update (Erhalt von Port/ZIP-Schalter), --status, --uninstall, Fehlerkette.
#  Usage: bash harness/run.sh [-v]   (Exit 0 = alle Cases grün)
# =============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
INSTALLER="$REPO_ROOT/install/deutschesrecht.sh"
[[ -f "$INSTALLER" ]] || { echo "✘ Installer fehlt: $INSTALLER"; exit 1; }

WORK_DIR="$(mktemp -d /tmp/deutschesrecht-harness.XXXXXX)"
KEEP="${HARNESS_KEEP:-0}"
cleanup() {
  if [[ "$KEEP" == "1" ]]; then echo "(Behalten: $WORK_DIR)"; else rm -rf "$WORK_DIR"; fi
}
trap cleanup EXIT

STATE="$WORK_DIR/state"
HOSTBIN="$WORK_DIR/bin-host"
mkdir -p "$STATE" "$HOSTBIN"
export MOCK_STATE_DIR="$STATE"
export REPO_ROOT

PASS=0; FAIL=0; CUR=""; OUT=""; RC=0; CASE_DIR=""

pass() { PASS=$((PASS+1)); echo "  ✔ $CUR – $1"; }
fail() { FAIL=$((FAIL+1)); echo "  ✘ $CUR – $1"; if [[ -n "${2:-}" ]]; then echo "      ↳ $2"; fi; }
t() { CUR="$1"; CASE_DIR=$(mktemp -d "$WORK_DIR/case.XXXXXX"); echo "→ $CUR"; }
check() { # <desc> <cmd...>
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}
check_out() { # <desc> <pattern> (prüft $OUT)
  local desc="$1" pattern="$2"
  if grep -qE -- "$pattern" <<< "$OUT"; then pass "$desc"; else fail "$desc" "Muster nicht gefunden: $pattern"; fi
}
check_not_out() {
  local desc="$1" pattern="$2"
  if grep -qE -- "$pattern" <<< "$OUT"; then fail "$desc" "Muster unerwartet gefunden: $pattern"; else pass "$desc"; fi
}

# ── Echte Binaries in die Fakebin verlinken ─────────────────────────────────
realbin() { env -i /bin/sh -c "command -v $1" || { echo "✘ real binary fehlt: $1" >&2; exit 1; }; }
link_real() {
  local dest="$1"; shift
  local b
  for b in "$@"; do ln -sf "$(realbin "$b")" "$dest/$b"; done
}
link_real "$HOSTBIN" bash sh env awk sed grep cut head tail tr od mktemp tee openssl \
  seq cat mv cp rm mkdir chmod dirname basename sort uniq readlink date printf ls touch stat wc install id

# ── Mock-Binaries ───────────────────────────────────────────────────────────
cat > "$WORK_DIR/mock-sleep" <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
chmod +x "$WORK_DIR/mock-sleep"
ln -sf "$WORK_DIR/mock-sleep" "$HOSTBIN/sleep"

cat > "$WORK_DIR/mock-pct" <<'MOCK'
#!/usr/bin/env bash
set -u
STATE="${MOCK_STATE_DIR:?}"
mkdir -p "$STATE"
cmd="${1:-}"; shift || true
printf 'pct %s %s\n' "$cmd" "$*" >> "$STATE/calls.log"

is_active_file() {
  local id="$1" svc="$2"
  case "$svc" in
    klotzkette) [[ -f "$STATE/$id.service-active" ]] ;;
    klotzkette-update.timer) [[ -f "$STATE/$id.timer-active" ]] ;;
    *) return 1 ;;
  esac
}

case "$cmd" in
  list)
    echo " VMID       Status     Lock         Name"
    echo "-----------------------------------------------"
    cat "$STATE/list.txt" 2>/dev/null || true
    ;;
  status)
    id="${1:-}"
    if [[ -f "$STATE/$id.status" ]]; then
      printf 'status: %s\n' "$(cat "$STATE/$id.status")"
      exit 0
    fi
    exit 255
    ;;
  create)
    id="${1:-}"; shift || true
    tmpl="${1:-}"; shift || true
    hostname="deutschesrecht"; rootfs=""; onboot=""; unpriv=""; memory=""; cores=""; start=""
    args=("$@")
    for ((i = 0; i < ${#args[@]}; i++)); do
      case "${args[$i]}" in
        --hostname)   hostname="${args[$((i + 1))]:-}" ;;
        --rootfs)     rootfs="${args[$((i + 1))]:-}" ;;
        --memory)     memory="${args[$((i + 1))]:-}" ;;
        --cores)      cores="${args[$((i + 1))]:-}" ;;
        --unprivileged) unpriv="${args[$((i + 1))]:-}" ;;
        --onboot)     onboot="${args[$((i + 1))]:-}" ;;
        --start)      start="${args[$((i + 1))]:-}" ;;
      esac
    done
    if [[ -f "$STATE/create_fail" ]]; then echo "mock: pct create absichtlich fehlgeschlagen" >&2; exit 1; fi
    base="${tmpl##*/}"
    if [[ -n "$tmpl" && ! -f "$STATE/templates/$base" ]]; then
      echo "mock: Template $tmpl fehlt" >&2; exit 2
    fi
    echo "running" > "$STATE/$id.status"
    echo "10.120.5.$((id % 250 + 1))" > "$STATE/$id.ip"
    echo "$id running - $hostname" >> "$STATE/list.txt"
    printf '%s\n' "$rootfs" > "$STATE/$id.rootfs"
    {
      echo "TEMPLATE=$tmpl"
      echo "HOSTNAME=$hostname"
      echo "ROOTFS=$rootfs"
      echo "MEMORY=$memory"
      echo "CORES=$cores"
      echo "UNPRIV=$unpriv"
      echo "ONBOOT=$onboot"
      echo "START=$start"
      echo "ARGS=$*"
    } > "$STATE/$id.create"
    ;;
  set)
    printf 'pct set %s\n' "$*" >> "$STATE/calls.log"
    ;;
  start)
    id="${1:-}"
    [[ -f "$STATE/$id.status" ]] || exit 2
    echo "running" > "$STATE/$id.status"
    sed -i "s/^$id stopped /$id running /" "$STATE/list.txt" 2>/dev/null || true
    ;;
  stop)
    id="${1:-}"
    [[ -f "$STATE/$id.status" ]] || exit 2
    echo "stopped" > "$STATE/$id.status"
    sed -i "s/^$id running /$id stopped /" "$STATE/list.txt" 2>/dev/null || true
    ;;
  destroy)
    id="${1:-}"
    if [[ -f "$STATE/destroy_fail" ]]; then exit 1; fi
    [[ -f "$STATE/destroyed.log" ]] || : > "$STATE/destroyed.log"
    echo "$id" >> "$STATE/destroyed.log"
    sed -i "/^$id /d" "$STATE/list.txt" 2>/dev/null || true
    rm -f "$STATE/$id.status" "$STATE/$id.ip" "$STATE/$id.env" "$STATE/$id.versions" \
          "$STATE/$id.setup-env" "$STATE/$id.service-active" "$STATE/$id.timer-active" \
          "$STATE/$id.create" "$STATE/$id.rootfs" "$STATE/$id.zips"
    ;;
  push)
    src="${2:-}"; dst="${3:-}"
    mkdir -p "$STATE/pushed"
    cp "$src" "$STATE/pushed/$(basename "$dst")"
    ;;
  config)
    id="${1:-}"
    rootfs=$(cat "$STATE/$id.rootfs" 2>/dev/null || echo "local-lvm:16")
    echo "rootfs: $rootfs"
    ;;
  exec)
    id="${1:-}"; shift || true
    if [[ "${1:-}" == "--" ]]; then shift; fi
    if [[ "${1:-}" == "env" ]]; then
      shift
      while [[ $# -gt 0 && "$1" == *=* ]]; do export "$1"; shift; done
    fi
    cmd2="${1:-}"; shift || true
    case "$cmd2" in
      hostname)
        cat "$STATE/$id.ip" 2>/dev/null || echo "10.120.5.$((id % 250 + 1))"
        ;;
      getent)
        if [[ -f "$STATE/dns-broken" && ! -f "$STATE/dns-fixed" ]]; then exit 2; fi
        exit 0
        ;;
      ip)
        cat "$STATE/$id.ip" 2>/dev/null || true
        ;;
      sh)
        script="${2:-}"
        if [[ "$script" == *".env.runtime"* ]]; then
          if [[ -f "$STATE/$id.env" ]]; then
            if [[ "$script" == *"KLOTZ_PORT"* ]]; then grep '^KLOTZ_PORT=' "$STATE/$id.env" | cut -d= -f2-
            elif [[ "$script" == *"KLOTZ_PLUGIN_ZIPS"* ]]; then grep '^KLOTZ_PLUGIN_ZIPS=' "$STATE/$id.env" | cut -d= -f2-
            else cat "$STATE/$id.env"; fi
          fi
          exit 0
        fi
        if [[ "$script" == *".versions"* ]]; then
          cat "$STATE/$id.versions" 2>/dev/null || true
          exit 0
        fi
        if [[ "$script" == *"plugin-zips"* && "$script" == *"wc -l"* ]]; then
          cat "$STATE/$id.zips" 2>/dev/null || echo 0
          exit 0
        fi
        if [[ "$script" == *"nameserver"* && "$script" == *"resolv.conf"* ]]; then
          touch "$STATE/dns-fixed"
          exit 0
        fi
        if [[ "$script" == *"journalctl"* || "$script" == *"ss -tlnp"* ]]; then
          echo "mock: keine Listener/Logs"
          exit 0
        fi
        echo "mock sh"
        ;;
      bash)
        script="${2:-}"
        if [[ "$script" == *"setup-inner.sh"* ]]; then
          if [[ -f "$STATE/setup_fail" ]]; then echo "mock: setup-inner.sh fehlgeschlagen" >&2; exit 1; fi
          {
            echo "PORT=${PORT:-}"
            echo "PLUGIN_ZIPS=${PLUGIN_ZIPS:-}"
            echo "APP_TARBALL_URL=${APP_TARBALL_URL:-}"
            echo "CONTENT_URL=${CONTENT_URL:-}"
            echo "CONTENT_BRANCH=${CONTENT_BRANCH:-}"
            echo "HOST_DNS=${HOST_DNS:-}"
          } > "$STATE/$id.setup-env"
          port="${PORT:-8782}"
          pz="${PLUGIN_ZIPS:-1}"
          cat > "$STATE/$id.env" <<ENV
KLOTZ_PORT=${port}
KLOTZ_MIRROR=/opt/klotzkette/mirror
KLOTZ_DATA=/opt/klotzkette/data
KLOTZ_WEB_DIST=/opt/klotzkette/app/web/dist
KLOTZ_PLUGIN_ZIPS=${pz}
PYTHONUNBUFFERED=1
ENV
          printf 'INSTALLER_VERSION=1.0.0\nMIRROR_COMMIT=8ac96dc\nPYTHON_VERSION=3.11.2\nNODE_VERSION=v22.0.0\n' \
            > "$STATE/$id.versions"
          if [[ "$pz" == "1" ]]; then echo 316; else echo 0; fi > "$STATE/$id.zips"
          [[ ! -f "$STATE/no_svc" ]] && touch "$STATE/$id.service-active"
          [[ ! -f "$STATE/no_timer" ]] && touch "$STATE/$id.timer-active"
          echo "mock: setup-inner.sh ausgeführt (Port ${port}, Plugin-ZIPs ${pz})"
          exit 0
        fi
        if [[ "$script" == *"dhclient-enter-hooks"* ]]; then exit 0; fi
        exit 0
        ;;
      systemctl)
        sub="${1:-}"; shift || true
        quiet=0; svc=""
        for a in "$@"; do
          if [[ "$a" == "--quiet" ]]; then quiet=1
          elif [[ "$a" == -* ]]; then :
          else svc="$a"; fi
        done
        if [[ "$sub" == "is-active" ]]; then
          if is_active_file "$id" "$svc"; then
            [[ "$quiet" == "0" ]] && echo "active"
            exit 0
          fi
          [[ "$quiet" == "0" ]] && echo "inactive"
          exit 3
        fi
        if [[ "$sub" == "status" ]]; then
          echo "mock systemctl status $svc"
          exit 0
        fi
        echo "mock systemctl $*"
        ;;
      test)
        if [[ "$*" == *"index.json"* ]]; then
          [[ -f "$STATE/no_index" ]] && exit 1
          exit 0
        fi
        if [[ "$*" == *"dist/index.html"* || "$*" == *"opt/klotzkette"* ]]; then
          [[ -f "$STATE/no_dist" ]] && exit 1
          exit 0
        fi
        exit 0
        ;;
      curl)
        if [[ "$*" == *"%{http_code}"* ]]; then
          if [[ -f "$STATE/health_fail" ]]; then echo "000"; else echo "200"; fi
          exit 0
        fi
        if [[ "$*" == *"/health"* ]]; then
          echo '{"status":"ok","app":"klotzkette-portal","stand":"v500.0.0","commit":"8ac96dc","counts":{"plugins":316,"skills":3206,"prompts":829,"testakten":688}}'
          exit 0
        fi
        exit 0
        ;;
      journalctl)
        echo "mock journalctl: keine Einträge"
        ;;
      *)
        echo "mock pct exec($id): $cmd2 $*"
        ;;
    esac
    ;;
  *)
    echo "mock pct: $cmd $*"
    ;;
esac
exit 0
MOCK
chmod +x "$WORK_DIR/mock-pct"
ln -sf "$WORK_DIR/mock-pct" "$HOSTBIN/pct"

cat > "$WORK_DIR/mock-qm" <<'MOCK'
#!/usr/bin/env bash
set -u
STATE="${MOCK_STATE_DIR:?}"
cmd="${1:-}"; shift || true
printf 'qm %s %s\n' "$cmd" "$*" >> "$STATE/calls.log"
case "$cmd" in
  status)
    id="${1:-}"
    if grep -q "^$id " "$STATE/qm-list.txt" 2>/dev/null; then echo "status: stopped"; exit 0; fi
    exit 255
    ;;
  list)
    echo "      VMID NAME                 STATUS     MEM(MB)    BOOTDISK(GB) PID"
    cat "$STATE/qm-list.txt" 2>/dev/null || true
    ;;
esac
exit 0
MOCK
chmod +x "$WORK_DIR/mock-qm"
ln -sf "$WORK_DIR/mock-qm" "$HOSTBIN/qm"

cat > "$WORK_DIR/mock-pveam" <<'MOCK'
#!/usr/bin/env bash
set -u
STATE="${MOCK_STATE_DIR:?}"
printf 'pveam %s\n' "$*" >> "$STATE/calls.log"
case "${1:-}" in
  list)
    cat "$STATE/templates.list" 2>/dev/null || true
    ;;
  available)
    if [[ -f "$STATE/templates.avail" ]]; then
      while IFS= read -r tpl; do
        [[ -n "$tpl" ]] && printf 'system  %s\n' "$tpl"
      done < "$STATE/templates.avail"
    fi
    ;;
  update) exit 0 ;;
  download)
    tpl="${3:-}"
    if [[ -n "$tpl" ]]; then
      echo "local:vztmpl/$tpl" >> "$STATE/templates.list"
      mkdir -p "$STATE/templates"
      touch "$STATE/templates/$tpl"
    fi
    ;;
esac
exit 0
MOCK
chmod +x "$WORK_DIR/mock-pveam"
ln -sf "$WORK_DIR/mock-pveam" "$HOSTBIN/pveam"

cat > "$WORK_DIR/mock-pvesm" <<'MOCK'
#!/usr/bin/env bash
set -u
STATE="${MOCK_STATE_DIR:?}"
printf 'pvesm %s\n' "$*" >> "$STATE/calls.log"
if [[ "${1:-}" == "status" ]]; then
  echo "Name             Type     Status           Total            Used       Available        %"
  if [[ -f "$STATE/storage.txt" ]]; then
    while read -r n t avail _rest; do
      [[ -n "$n" ]] || continue
      avail="${avail:-50000000}"
      total=$((avail + 10000000))
      used=10000000
      echo "$n $t active $total $used $avail 25%"
    done < "$STATE/storage.txt"
  fi
fi
exit 0
MOCK
chmod +x "$WORK_DIR/mock-pvesm"
ln -sf "$WORK_DIR/mock-pvesm" "$HOSTBIN/pvesm"

cat > "$WORK_DIR/mock-pvesh" <<'MOCK'
#!/usr/bin/env bash
set -u
STATE="${MOCK_STATE_DIR:?}"
printf 'pvesh %s\n' "$*" >> "$STATE/calls.log"
if [[ "$*" == *"nextid"* ]]; then printf '"200"\n'; fi
exit 0
MOCK
chmod +x "$WORK_DIR/mock-pvesh"
ln -sf "$WORK_DIR/mock-pvesh" "$HOSTBIN/pvesh"

cat > "$WORK_DIR/mock-curl" <<'MOCK'
#!/usr/bin/env bash
set -u
STATE="${MOCK_STATE_DIR:?}"
printf 'curl %s\n' "$*" >> "$STATE/calls.log"
if [[ "$*" == *"%{http_code}"* ]]; then
  if [[ -f "$STATE/host_curl_fail" || -f "$STATE/health_fail" ]]; then echo "000"; else echo "200"; fi
  exit 0
fi
if [[ "$*" == *"/health"* ]]; then
  echo '{"status":"ok","app":"klotzkette-portal","stand":"v500.0.0","commit":"8ac96dc","counts":{"plugins":316,"skills":3206,"prompts":829,"testakten":688}}'
  exit 0
fi
out=""; prev=""
for a in "$@"; do
  if [[ "$prev" == "-o" ]]; then out="$a"; fi
  prev="$a"
done
if [[ -n "$out" && "$out" != "/dev/null" ]]; then
  echo "dummy" > "$out"
fi
exit 0
MOCK
chmod +x "$WORK_DIR/mock-curl"
ln -sf "$WORK_DIR/mock-curl" "$HOSTBIN/curl"

export PATH="$HOSTBIN:$PATH"
if [[ "$(id -u)" -ne 0 ]] && command -v unshare >/dev/null 2>&1 && unshare -rm true 2>/dev/null; then
  RUN_PREFIX=(unshare -rm bash "$INSTALLER")
else
  RUN_PREFIX=(bash "$INSTALLER")
fi

# ── Zustand & Helfer ────────────────────────────────────────────────────────
reset_state() {
  rm -rf "$STATE"
  mkdir -p "$STATE/templates"
  : > "$STATE/list.txt"
  : > "$STATE/qm-list.txt"
  : > "$STATE/calls.log"
  : > "$STATE/templates.list"
  printf 'debian-12-standard_12.12-1_amd64.tar.zst\ndebian-13-standard_13.2-1_amd64.tar.zst\n' > "$STATE/templates.avail"
  printf 'local dir 50000000\nlocal-lvm lvmthin 30000000\n' > "$STATE/storage.txt"
}

seed_templates() {
  local tpl
  while IFS= read -r tpl; do
    [[ -n "$tpl" ]] || continue
    echo "local:vztmpl/$tpl" >> "$STATE/templates.list"
    touch "$STATE/templates/$tpl"
  done <<'TPL'
debian-12-standard_12.12-1_amd64.tar.zst
debian-13-standard_13.2-1_amd64.tar.zst
TPL
}

seed_ct() { # <id> <hostname> [state]
  local id="$1" hn="$2" st="${3:-running}"
  echo "$st" > "$STATE/$id.status"
  echo "10.120.5.$((id % 250 + 1))" > "$STATE/$id.ip"
  echo "$id $st - $hn" >> "$STATE/list.txt"
}

run_installer() {
  local cdir="$1"; shift
  set +e
  OUT=$(cd "$cdir" && env -u CTID -u CPU -u RAM -u DISK -u SWAP -u UNPRIV -u BRIDGE \
        -u STATIC_IP -u GATEWAY -u STORAGE -u CT_PASSWORD -u PORT -u PLUGIN_ZIPS \
        "${RUN_PREFIX[@]}" "$@" 2>&1 </dev/null)
  RC=$?
  set -e
}

run_capture_env() { # wie run_installer, aber erbt die aktuellen Env-Variablen
  local cdir="$1"; shift
  set +e
  OUT=$(cd "$cdir" && "${RUN_PREFIX[@]}" "$@" 2>&1 </dev/null)
  RC=$?
  set -e
}

# ── Cases ───────────────────────────────────────────────────────────────────
t "Hilfe und Argument-Validierung"
reset_state
run_installer "$CASE_DIR" --help
check "--help exit 0" test "$RC" -eq 0
check_out "--help zeigt Optionen" -- "--update"

run_installer "$CASE_DIR" --port 80
check "Port < 1024 wird abgelehnt" test "$RC" -ne 0
check_out "Port-Fehlermeldung" "Ungültiger Port"

run_installer "$CASE_DIR" --hostname "Böser Host"
check "ungültiger Hostname abgelehnt" test "$RC" -ne 0

run_installer "$CASE_DIR" --rootfs 4
check "zu kleine Disk abgelehnt" test "$RC" -ne 0
check_out "Disk-Fehlermeldung" "Disk-Größe"

run_installer "$CASE_DIR" --ip 10.0.0.5/24 --gateway kaputt
check "ungültiges Gateway abgelehnt" test "$RC" -ne 0

run_installer "$CASE_DIR" --gateway 10.0.0.1
check "Gateway ohne IP abgelehnt" test "$RC" -ne 0

run_installer "$CASE_DIR" --unbekannt
check "unbekannte Option abgelehnt" test "$RC" -ne 0
check_not_out "kein pct create bei Fehler" "Container.*erstellt"

t "Install Happy Path (Defaults, non-interactive)"
reset_state
seed_templates
run_installer "$CASE_DIR" --non-interactive
check "Install exit 0" test "$RC" -eq 0
check_out "CT-ID 200 aus nextid" "Container 200"
check "Container angelegt" test -f "$STATE/200.create"
check "Template Debian 12" grep -q "^TEMPLATE=local:vztmpl/debian-12-standard" "$STATE/200.create"
check "Hostname deutschesrecht" grep -q "^HOSTNAME=deutschesrecht" "$STATE/200.create"
check "2 vCPU" grep -q "^CORES=2" "$STATE/200.create"
check "2048 MB RAM" grep -q "^MEMORY=2048" "$STATE/200.create"
check "16 GB Disk auf local-lvm (Thin zuerst)" grep -q "^ROOTFS=local-lvm:16" "$STATE/200.create"
check "unprivileged=1" grep -q "^UNPRIV=1" "$STATE/200.create"
check "onboot=1" grep -q "^ONBOOT=1" "$STATE/200.create"
check "onboot per pct set nachgesetzt" grep -q "pct set 200 --onboot 1" "$STATE/calls.log"
check "Setup mit Port 8782 + ZIPs" grep -q "PORT=8782" "$STATE/200.setup-env"
check "Plugin-ZIPs standardmäßig an" grep -q "PLUGIN_ZIPS=1" "$STATE/200.setup-env"
check "App-Tarball-URL korrekt" grep -q "DeutschesRechtServer/tar.gz" "$STATE/200.setup-env"
check "Inhalts-Repo-URL korrekt" grep -q "Klotzkette/claude-fuer-deutsches-recht.git" "$STATE/200.setup-env"
check_out "Summary zeigt Portal-URL" "http://10.120.5.201:8782"
check_out "Summary zeigt 316 Plugin-ZIPs" "316 lokal gespiegelt"
check_out "Summary zeigt Auto-Update" "täglich"
check_out "Verifikation Service" "Service läuft: klotzkette"
check_out "Verifikation Timer" "Auto-Update-Timer aktiv"

t "Explizite Optionen + statische IP + --skip-zips"
reset_state
seed_templates
run_installer "$CASE_DIR" --non-interactive --id 250 --cores 4 --memory 4096 --rootfs 20 \
  --ip 10.0.0.5/24 --gateway 10.0.0.1 --port 8899 --skip-zips
check "Install exit 0" test "$RC" -eq 0
check "CT 250 angelegt" test -f "$STATE/250.create"
check "4 vCPU" grep -q "^CORES=4" "$STATE/250.create"
check "4096 MB RAM" grep -q "^MEMORY=4096" "$STATE/250.create"
check "20 GB Disk" grep -q "^ROOTFS=local-lvm:20" "$STATE/250.create"
check "statische IP in net0" grep -q "ip=10.0.0.5/24,gw=10.0.0.1" "$STATE/250.create"
check "Port 8899 im Setup" grep -q "PORT=8899" "$STATE/250.setup-env"
check "Plugin-ZIPs aus" grep -q "PLUGIN_ZIPS=0" "$STATE/250.setup-env"
check_out "Summary zeigt statische IP" "http://10.0.0.5:8899"
check_out "Summary zeigt 0 Plugin-ZIPs" "0 lokal gespiegelt"

t "Idempotenz: existierender Container"
reset_state
seed_ct 200 deutschesrecht running
OUT=$(cd "$CASE_DIR" && env -u CTID -u PORT "${RUN_PREFIX[@]}" --non-interactive 2>&1) || RC=$?
check "Install bricht ab (RC != 0)" test "${RC:-0}" -ne 0
check_out "Hinweis auf --update" "--update"
check "kein create" test ! -f "$STATE/200.create"

t "Template-Download, wenn keins vorhanden"
reset_state
run_installer "$CASE_DIR" --non-interactive
check "Install exit 0" test "$RC" -eq 0
check_out "Template wurde geladen" "Template geladen: local:vztmpl/debian-12-standard"

t "Expliziter Storage + Nur-dir-Warnung"
reset_state
seed_templates
printf 'local dir 60000000\n' > "$STATE/storage.txt"
run_installer "$CASE_DIR" --non-interactive --storage local
check "Install exit 0" test "$RC" -eq 0
check "Storage local genutzt" grep -q "^ROOTFS=local:" "$STATE/200.create"
OUT=$(cd "$CASE_DIR" && env -u CTID "${RUN_PREFIX[@]}" --non-interactive --storage gibt-es-nicht 2>&1) || RC=$?
check "unbekannter Storage abgelehnt" test "${RC:-0}" -ne 0

t "DNS-Fallback im Container"
reset_state
seed_templates
touch "$STATE/dns-broken"
run_installer "$CASE_DIR" --non-interactive
check "Install exit 0 trotz DNS-Störung" test "$RC" -eq 0
check "DNS-Fallback ausgelöst" test -f "$STATE/dns-fixed"
check_out "DNS-Fallback gemeldet" "DNS-Fallback aktiv"

t "Update erhält Port und ZIP-Schalter"
reset_state
seed_templates
seed_ct 200 deutschesrecht running
cat > "$STATE/200.env" <<ENV
KLOTZ_PORT=8899
KLOTZ_MIRROR=/opt/klotzkette/mirror
KLOTZ_DATA=/opt/klotzkette/data
KLOTZ_PLUGIN_ZIPS=0
ENV
touch "$STATE/200.service-active" "$STATE/200.timer-active"
echo "8ac96dc" > "$STATE/200.versions"
run_installer "$CASE_DIR" --update --non-interactive
check "Update exit 0" test "$RC" -eq 0
check "erhaltener Port 8899" grep -q "PORT=8899" "$STATE/200.setup-env"
check "erhaltener ZIP-Schalter 0" grep -q "PLUGIN_ZIPS=0" "$STATE/200.setup-env"
check_out "Update-Summary zeigt Port 8899" "http://10.120.5.201:8899"

t "Update setzt expliziten Port"
reset_state
seed_ct 200 deutschesrecht running
cat > "$STATE/200.env" <<ENV
KLOTZ_PORT=8899
KLOTZ_PLUGIN_ZIPS=1
ENV
run_installer "$CASE_DIR" --update --non-interactive --port 8900 --zips
check "Update exit 0" test "$RC" -eq 0
check "neuer Port 8900" grep -q "PORT=8900" "$STATE/200.setup-env"

t "Status"
reset_state
seed_ct 200 deutschesrecht running
cat > "$STATE/200.env" <<ENV
KLOTZ_PORT=8782
KLOTZ_PLUGIN_ZIPS=1
ENV
touch "$STATE/200.service-active" "$STATE/200.timer-active"
printf 'PYTHON_VERSION=3.11.2\nNODE_VERSION=v22.0.0\nMIRROR_COMMIT=8ac96dc\n' > "$STATE/200.versions"
echo 316 > "$STATE/200.zips"
run_installer "$CASE_DIR" --status --non-interactive
check "Status exit 0" test "$RC" -eq 0
check_out "Status zeigt Service" "klotzkette läuft"
check_out "Status zeigt Timer" "klotzkette-update.timer aktiv"
check_out "Status zeigt Portal-URL" "http://10.120.5.201:8782"
check_out "Status zeigt Health" "klotzkette-portal"

t "Status mit Legacy-Hostname klotzkette"
reset_state
seed_ct 200 klotzkette running
cat > "$STATE/200.env" <<ENV
KLOTZ_PORT=8782
KLOTZ_PLUGIN_ZIPS=1
ENV
touch "$STATE/200.service-active" "$STATE/200.timer-active"
echo 316 > "$STATE/200.zips"
run_installer "$CASE_DIR" --status --non-interactive
check "Legacy-Status exit 0" test "$RC" -eq 0
check_out "Legacy-Status findet CT 200" "Container:  200"

t "Status bei gestopptem Container"
reset_state
seed_ct 200 deutschesrecht stopped
run_installer "$CASE_DIR" --status --non-interactive
check "Status exit 0" test "$RC" -eq 0
check_out "Hinweis gestoppt" "nicht gestartet"

t "Uninstall ohne Bestätigung vs. --yes"
reset_state
seed_ct 200 deutschesrecht running
run_installer "$CASE_DIR" --uninstall
check "ohne --yes: Abbruch (RC != 0)" test "$RC" -ne 0
check_out "Meldung keine Bestätigung" "Keine Bestätigung erhalten"
check "nicht gelöscht" test ! -f "$STATE/destroyed.log"
run_installer "$CASE_DIR" --uninstall --non-interactive --yes
check "mit --yes exit 0" test "$RC" -eq 0
check "CT gelöscht" grep -q "^200$" "$STATE/destroyed.log"

t "Force-Recreate"
reset_state
seed_templates
seed_ct 200 deutschesrecht running
run_installer "$CASE_DIR" --non-interactive --force
check "Force exit 0" test "$RC" -eq 0
check "alter CT gelöscht" grep -q "^200$" "$STATE/destroyed.log"
check "neu angelegt" test -f "$STATE/200.create"

t "Fehlerkette: Setup-Fehler"
reset_state
seed_templates
touch "$STATE/setup_fail"
run_installer "$CASE_DIR" --non-interactive
check "Setup-Fehler → RC != 0" test "$RC" -ne 0
check_out "Fehlerblock mit Phase" "Phase     : App-Installation"
check_out "Fehlerblock mit CTID" "CTID      : 200"
check_out "Container-Diagnose" "Container-Diagnose"

t "Fehlerkette: Service startet nicht"
reset_state
seed_templates
touch "$STATE/no_dist"
run_installer "$CASE_DIR" --non-interactive
check "fehlender Frontend-Build → RC != 0" test "$RC" -ne 0
check_out "Diagnose-Hinweis auf Log" "klotzkette-setup.log"

t "Fehlerkette: Health-Check schlägt fehl"
reset_state
seed_templates
touch "$STATE/health_fail"
run_installer "$CASE_DIR" --non-interactive
check "Health-Fehler → RC != 0" test "$RC" -ne 0
check_out "Listener-Diagnose" "KEIN Listener|journalctl"

t "Fehlerkette: pct create schlägt fehl"
reset_state
seed_templates
touch "$STATE/create_fail"
run_installer "$CASE_DIR" --non-interactive
check "create-Fehler → RC != 0" test "$RC" -ne 0
check_out "Meldung pct create" "pct create 200 fehlgeschlagen"

t "Belegte ID aus pct/qm wird abgelehnt"
reset_state
seed_templates
seed_ct 200 altname running
echo "201 vm  stopped" > "$STATE/qm-list.txt"
run_installer "$CASE_DIR" --non-interactive --id 201
check "belegte VM-ID abgelehnt" test "$RC" -ne 0
check_out "Belegt-Meldung" "bereits belegt"

# ── Ergebnis ────────────────────────────────────────────────────────────────
echo ""
echo "════════════════════════════════════════════"
printf '  Ergebnis: %s bestanden, %s fehlgeschlagen\n' "$PASS" "$FAIL"
echo "════════════════════════════════════════════"
(( FAIL == 0 ))
