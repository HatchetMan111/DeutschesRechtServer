# DeutschesRecht – KI-Spiegel für deutsches Recht (Proxmox LXC)

Lokaler, durchsuchbarer Spiegel der Skill-Sammlung
[`Klotzkette/claude-fuer-deutsches-recht`](https://github.com/Klotzkette/claude-fuer-deutsches-recht)
(deutsches Recht für KI-Assistenten) als One-Click-LXC auf Proxmox VE.

**Projekt-Repository:** [`HatchetMan111/DeutschesRechtServer`](https://github.com/HatchetMan111/DeutschesRechtServer)

Das Upstream-Repository ist **keine Server-App**, sondern eine Sammlung aus 316 KI-Skills/Plugins,
über 3.200 Skills, 800+ Werkstatt-/Schnellstart-Prompts und Hunderten Übungsakten (Markdown, ZIP, PDF,
DOCX, XLSX, EML …) samt statischer Download-Seite. Dieses Projekt macht daraus ein eigenständiges
Intranet-Portal: Volltextsuche, Katalog, Markdown-Viewer und Direktdownloads – unabhängig von
GitHub-Seiten und ohne Cloud-Zwang.

## Installation (auf dem Proxmox-Host als root)

```bash
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/DeutschesRechtServer/main/install/deutschesrecht.sh)"
```

Mit Optionen (direkt hinter dem schließenden Anführungszeichen):

```bash
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/DeutschesRechtServer/main/install/deutschesrecht.sh)" \
  --id 250 --rootfs 20 --ip 192.168.1.60/24 --gateway 192.168.1.1 --port 8782
```

> Das Script legt einen unprivilegierten LXC an (Debian 12/13-Template), installiert Python/FastAPI,
> baut das React/Vite-Frontend, klont den Inhaltsspiegel (~3,8 GB, dauert je nach Leitung einige
> Minuten), spiegelt die Plugin-ZIPs (~103 MB), baut den Suchindex und aktiviert zwei systemd-Units
> inklusive täglichem Auto-Update-Timer.

## Was das Portal kann

- **Übersicht** – Bestandszahlen (Plugins, Skills, Prompts, Testakten), Stand/Commit des Spiegels,
  Installationsbefehle für Claude Code mit Kopierknopf (die Skills selbst sind reine Markdown-Dateien
  und funktionieren mit jeder leistungsfähigen KI), Schnelleinstiege und rechtlicher Hinweis.
- **Plugins** – Katalog aller Fachpakete mit Beschreibung, Version und Skill-Zahl. Plugin-Seite mit
  Skills (filterbar), Prompt-Dateien (Werkstatt/Schnellstart/Hauptproblem als MD/TXT), zugeordneten
  Testakten, **Plugin-ZIP** (lokal gespiegelt) und Ordner-Browser für Referenzen/Werkzeuge.
- **Skills** – alle Skills durchsuchen, nach Plugin filtern, als Markdown lesen oder einzeln laden.
- **Testakten** – zentrale Sammlung und plugin-lokale Akten; Detailseite mit Einzeldatei-Downloads,
  „Akte als ZIP“ (wird on-the-fly gebaut und gecacht) und gerenderter Aktenbeschreibung.
- **Dokumente** – README, Installationsanleitung, Schnellstart, Skill-Gesamtübersicht, Download-Index,
  Schwerpunkte, Qualitätslabor u. a. als Markdown-Viewer mit umgeschriebenen relativen Links.
- **Suche** – Katalogsuche (Plugins, Skills, Testakten; umlaut-tolerant: `Kündigung` = `kuendigung`)
  kombiniert mit **Volltextsuche** über alle Markdown-/Textdateien des Spiegels via SQLite-FTS5
  (`data/fulltext.db`, umlaut-tolerant, nach Relevanz sortiert; `ripgrep` nur als Fallback).
- **Kein Login** – bewusst nur für LAN/VPN gedacht (wie die anderen Portale).
- **Auto-Update** – täglicher Timer (`klotzkette-update.timer`, ca. 04:30 mit Streuung): `git fetch`,
  Index neu bauen, Plugin-ZIPs bei neuem Release aktualisieren, Dienst neu starten.

## Ressourcen

| Profil | vCPU | RAM | Disk | Anmerkung |
|---|---|---|---|---|
| Standard (empfohlen) | 2 | 2048 MB | 16 GB | Spiegel ~3,8 GB + System + npm-Build + ZIPs; dünn belegt real ~6 GB |
| Knapp | 2 | 2048 MB | 12 GB | funktioniert, wenig Puffer für Updates/Logs |
| Komfortabel | 4 | 4096 MB | 20 GB | schnellerer npm-Build, mehr Reserve |

Defaults: CT-ID = nächste freie ID (`pvesh nextid`), Hostname `deutschesrecht`, Bridge `vmbr0`, DHCP,
Storage automatisch (Thin-Pool zuerst), unprivileged, `onboot=1`, Port **8782**.

## Ablauf nach dem Einfügen des One-Liners

1. **Abfragen** (interaktiv): Container-ID, CPU, RAM, Disk, unprivileged, optionale statische IP,
   Root-Passwort, ob Plugin-ZIPs gespiegelt werden sollen. Mit `--non-interactive` entfallen sie.
2. **Storage/Template**: Thin-Pool wird bevorzugt; vorhandenes Debian-12/13-Template wird genutzt,
   sonst nach `local` geladen. Belegte CT-/VM-IDs werden abgelehnt.
3. **Container**: `pct create` (unprivileged, `nesting=1,keyctl=1`, `onboot=1`), IP wird abgewartet,
   DNS im Container dreifach geprüft (bei Störung Fallback-Nameserver + DHCP-Schutz).
4. **In-Container-Setup**: Pakete (Python, git, ripgrep, unzip, curl, Node 22 falls nötig), Systemuser
   `klotzkette`, App-Tarball nach `/opt/klotzkette/app`, Python-venv, Klon des Inhaltsspiegels nach
   `/opt/klotzkette/mirror`, `npm ci && npm run build`, Plugin-ZIP-Spiegel, Suchindex + FTS5-Volltextindex
  (`data/fulltext.db`), systemd-Units.
5. **Verifikation**: Service aktiv, `dist/index.html`, `index.json` und `fulltext.db` vorhanden, HTTP 200 auf
   `/health` im Container und vom Host, Auto-Update-Timer aktiv. Fehler zeigen die komplette Kette
   (Exit-Code, Zeile, Befehl, Phase, CTID, `systemctl status`, `journalctl`).
6. **Zusammenfassung** mit URL, CTID, Ressourcen, Passwort, Update-Kommandos und nächsten Schritten.

## Optionen

| Option | Bedeutung |
|---|---|
| `--update` | App/Spiegel/Frontend/Index aktualisieren (Port und ZIP-Schalter bleiben erhalten) |
| `--status` | Container-, Service-, Timer- und Health-Status anzeigen |
| `--uninstall` | Container stoppen und löschen (`--yes` überspringt die Rückfrage) |
| `--debug`, `-x` | vollständiger Bash-Trace |
| `--non-interactive` | Defaults + Umgebungsvariablen, keine Rückfragen |
| `--yes`, `-y` | Rückfragen überspringen |
| `--id ID`, `--hostname NAME`, `--storage NAME` | Container-Einstellungen |
| `--rootfs GB`, `--cores N`, `--memory MB`, `--swap MB` | Ressourcen |
| `--bridge BR`, `--ip CIDR`, `--gateway GW` | Netzwerk |
| `--password PW` | Root-Passwort des CTs (sonst generiert) |
| `--privileged` / `--unprivileged` | Containermodus (Default: unprivileged) |
| `--force` | vorhandenen CT gleichen Hostnamens löschen und neu anlegen |
| `--port PORT` | Portal-Port (Default 8782) |
| `--skip-zips` / `--zips` | Plugin-ZIP-Spiegelung aus/anschalten (Default: an) |

Umgebungsvariablen: `CTID CPU RAM DISK SWAP UNPRIV BRIDGE STATIC_IP GATEWAY STORAGE CT_PASSWORD PORT PLUGIN_ZIPS`.

## Update, Status, Deinstallation

```bash
# Update (Code, Frontend, Spiegel, Index; Daten und Port bleiben)
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/DeutschesRechtServer/main/install/deutschesrecht.sh)" --update

# Status
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/DeutschesRechtServer/main/install/deutschesrecht.sh)" --status

# Deinstallation (löscht Container inkl. Spiegel; vorher bestätigen)
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/DeutschesRechtServer/main/install/deutschesrecht.sh)" --uninstall
```

Zusätzlich aktualisiert der Container sich selbst täglich per Timer (`klotzkette-update.service`).

## Architektur

```
/opt/klotzkette/
├── app/                  # dieses Repository (Backend app/, Frontend web/, Skripte)
├── mirror/               # git clone --depth 1 von Klotzkette/claude-fuer-deutsches-recht
├── data/
│   ├── index.json        # Suchindex: Plugins, Skills, Prompts, Testakten, Docs
│   ├── plugin-zips/      # 314 Plugin-ZIPs aus alle-plugins-megazip.zip
│   └── cache/testakten/  # gecachte Akten-ZIPs (bei Update geleert)
├── venv/                 # FastAPI + Uvicorn
└── .env.runtime          # KLOTZ_PORT, KLOTZ_MIRROR, KLOTZ_DATA, KLOTZ_PLUGIN_ZIPS …
```

- **Backend** (`app/main.py`): FastAPI, bindet `0.0.0.0:<Port>`, `GET /health`, GZip, SPA-Fallback.
  Keine Schreibzugriffe außer Cache/ZIP-Erzeugung in `data/`; Pfade werden strikt auf `mirror/`
  begrenzt (Traversal- und Symlink-Schutz).
- **Indexer** (`app/indexer.py`): liest `marketplace.json`, `skills-index/*.md`, Prompt-Dateien,
  Testakten-READMEs und Git-Metadaten; schreibt atomar `data/index.json` (~2 s Laufzeit).
- **Frontend** (`web/`): React 18 + Vite 5, `marked` + `DOMPurify` für Markdown, eigenes CSS
  (heller Papier-Look, Dark-Mode über `prefers-color-scheme`), hash-basiertes Routing.
- **Units**: `deploy/klotzkette.service` (User `klotzkette`, `ProtectSystem=full`, `ReadWritePaths`
  nur `data/`), `deploy/klotzkette-update.service` + `.timer` (täglich 04:30 ± 30 min).
- **Update-Skript** (`scripts/update.sh`): `git fetch/reset` als Dienstuser (Reset nur bei neuem Commit), Plugin-ZIPs, Index, FTS5-Index bei Bedarf, Restart.
- **Plugin-ZIP-Spiegel** (`scripts/fetch-plugin-zips.sh`): lädt `alle-plugins-megazip.zip` aus dem
  Latest-Release; ist der Release-Tag schon vorhanden, passiert nichts. Schlägt der Download fehl,
  leitet `/api/plugin-zip/<name>` per 302 auf GitHub weiter.

### API (Auszug)

| Endpunkt | Beschreibung |
|---|---|
| `GET /health` | Status, Stand, Commit, Bestandszahlen |
| `GET /api/overview` | Metadaten, Docs, Plugin-ZIP-Status |
| `GET /api/plugins`, `/api/plugins/{name}` | Katalog und Plugin-Detail inkl. Skills/Prompts/Akten |
| `GET /api/skills` | alle Skills (Name, Plugin, Beschreibung, Pfad) |
| `GET /api/testakten`, `/api/testakten/{slug}` | Aktenliste und Detail mit Dateiliste |
| `GET /api/testakten/{slug}/zip` | Akte als ZIP (generiert + gecacht) |
| `GET /api/doc?path=…` | Textinhalt für Markdown-Viewer (max. 4 MB) |
| `GET /api/raw?path=…`, `/api/file?path=…` | Datei inline / als Download |
| `GET /api/plugin-zip/{name}` | lokales Plugin-ZIP oder 302 auf GitHub-Release |
| `GET /api/dir?path=…` | Ordnerliste (Datei-Browser) |
| `GET /api/search?q=…` | Katalogsuche (umlaut-tolerant, gewichtet) |
| `GET /api/fulltext?q=…` | Volltextsuche via SQLite-FTS5 (`data/fulltext.db`, nur `.md`/`.txt` bis 3 MB); Fallback `ripgrep` |

## Entwicklung & Tests

```bash
# Backend-Tests (Mini-Repository-Fixture, keine Netzwerkzugriffe)
PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 python3 -m pytest -q tests/

# Shell-Prüfungen
bash -n install/deutschesrecht.sh scripts/update.sh scripts/fetch-plugin-zips.sh
shellcheck -S warning install/deutschesrecht.sh scripts/update.sh scripts/fetch-plugin-zips.sh

# Mock-Harness (gemockte Proxmox-Umgebung, unshare -rm)
bash harness/run.sh

# Frontend
cd web && npm ci && npm run build

# Lokaler Lauf gegen einen echten Spiegel
python3 app/indexer.py --mirror /tmp/klotz-full --data /tmp/klotz-data
python3 app/build_fulltext.py --mirror /tmp/klotz-full --data /tmp/klotz-data
KLOTZ_MIRROR=/tmp/klotz-full KLOTZ_DATA=/tmp/klotz-data KLOTZ_WEB_DIST=web/dist \
  python3 -m uvicorn main:app --app-dir app --host 127.0.0.1 --port 8782
```

## Bekannte Stolpersteine

- **Disk-Größe**: Der Spiegel ist ~3,8 GB groß (davon ~1,4 GB `.git`), `npm ci` braucht temporär
  Platz. Unter 12 GB wird es eng – Default sind 16 GB (auf Thin-Pools real nur ~6 GB belegt).
- **Erster Klon dauert**: 64.000 Dateien aus GitHub; je nach Leitung und Hostlast 5–15 Minuten.
  Shell-Fenster (auch im Proxmox-Web-UI) währenddessen geöffnet lassen – das Setup meldet den
  Fortschritt, der Container bleibt bei Fehlern zur Inspektion stehen.
- **`raw.githubusercontent.com`-CDN**: Kann nach einem Push kurz hinterherhängen. Für den One-Liner
  notfalls den Commit-/Branch-Stand prüfen oder die Datei direkt von GitHub laden.
- **Kein HTTPS/Login**: Das Portal ist für LAN/VPN gedacht. Für externen Zugriff Reverse-Proxy mit
  TLS/Auth davor setzen.
- **Volltextsuche**: Der FTS5-Index deckt nur `.md`/`.txt` bis 3 MB ab; Binärformate (PDF/DOCX)
  werden nicht indiziert. Katalogsuche funktioniert unabhängig davon. Fehlt `fulltext.db`, fällt das
  Portal automatisch auf `ripgrep` zurück (langsamer, auf belasteten Hosts ggf. mit Timeout).
- **Rechtliches**: Die gespiegelten Inhalte stammen von Klotzkette (Apache-2.0 OR MIT). Es handelt
  sich um ein Experiment, **keine Rechtsberatung**; Testakten sind KI-generiert. Fristen,
  Rechtsstand und Fundstellen immer anhand der Originale prüfen.

## Sicherheitshinweis

Vor der Installation auf einem produktiven Proxmox-Host ein Backup/Snapshot der PVE-Konfiguration
und der bestehenden Container anlegen. Das Portal läuft unprivilegiert, als eigener Systemuser,
ohne Schreibzugriff auf den Spiegel und ohne Login – Port 8782 nur im LAN/VPN erreichbar halten.

## Name, Herkunft & Copyright

**Portal-Code:** Copyright (c) 2026 Phil / HatchetMan111 · MIT (siehe [LICENSE](LICENSE)).

**Gespiegelte Inhalte** (werden bei der Installation aus dem Ursprungs-Repository geladen und sind nicht Teil
dieses Repositories):

- **Klotzkette German Legal Skills** · **Copyright 2026 Klotzkette** ·
  [`Klotzkette/claude-fuer-deutsches-recht`](https://github.com/Klotzkette/claude-fuer-deutsches-recht) ·
  lizenziert unter **Apache-2.0 OR MIT**.
- Inspiriert von und adaptiert nach Anthropics `claude-for-legal`
  ([Quelle](https://github.com/anthropics/claude-for-legal)), Apache License 2.0, Copyright 2026 Anthropic PBC.

Die vollständigen Lizenz- und NOTICE-Dateien des Ursprungsrepos bleiben im lokalen Spiegel unter
`mirror/LICENSE`, `mirror/LICENSE-APACHE`, `mirror/LICENSE-MIT` und `mirror/NOTICE` erhalten; siehe auch
[NOTICE](NOTICE) in diesem Repository. Bei Weitergabe oder eigenem Betrieb müssen diese Copyright-, Lizenz- und
Herkunftsvermerke beibehalten werden. Der Name „Klotzkette" wird ausschließlich zur Beschreibung der Herkunft
verwendet (keine Markenlizenz, vgl. Apache-2.0 § 6; keine Verbindung zu Klotzkette oder Anthropic).
