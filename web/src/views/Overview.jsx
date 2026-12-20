import { useState } from "react";
import { docUrl, formatDate, formatDateTime } from "../api";
import { CopyButton, SearchField, formatNumber } from "../components";
import { ArrowRightIcon, BookIcon, DownloadIcon, ScalesIcon } from "../icons";

const CODE_LINES = [
  "/plugin marketplace add Klotzkette/claude-fuer-deutsches-recht",
  "/plugin install arbeitsrecht@klotzkette-german-legal-skills",
];

export default function Overview({ overview }) {
  const [query, setQuery] = useState("");
  const counts = overview?.counts || {};
  const repo = overview?.repo || {};

  function submit(value) {
    const trimmed = value.trim();
    window.location.hash = trimmed ? `#/suche?q=${encodeURIComponent(trimmed)}` : "#/plugins";
  }

  const stats = [
    { value: counts.plugins, label: "Plugins", hint: "installierbare Fachpakete", href: "#/plugins" },
    { value: counts.skills, label: "Skills", hint: "Arbeitsabläufe für Einzelaufgaben", href: "#/skills" },
    { value: counts.prompts, label: "Prompts", hint: "Werkstatt, Schnellstart & Hauptproblem", href: "#/plugins" },
    { value: counts.testakten, label: "Testakten", hint: "Übungsakten mit Originalunterlagen", href: "#/testakten" },
  ];

  return (
    <div className="overview page">
      <section className="hero">
        <div className="hero-copy">
          <p className="eyebrow">DeutschesRecht · Lokaler Spiegel</p>
          <h1>
            Deutsches Recht,
            <br />
            <em>durchsuchbar.</em>
          </h1>
          <p className="lead">
            Der lokale Spiegel der Klotzkette-Skill-Sammlung für KI-Assistenten: {formatNumber(counts.plugins)} Plugins,{" "}
            {formatNumber(counts.skills)} Skills und {formatNumber(counts.testakten)} Übungsakten – durchsuchbar,
            sofort herunterladbar und unabhängig von externen Download-Seiten.
          </p>
          <SearchField
            value={query}
            onChange={setQuery}
            onSubmit={submit}
            placeholder="Wonach suchen Sie? z. B. Kündigung, AGB, Insolvenzanfechtung …"
            size="lg"
          />
          <div className="hero-actions">
            <a className="button button-primary" href="#/plugins">
              Plugins durchsuchen <ArrowRightIcon width={16} height={16} />
            </a>
            <a className="button" href="#/testakten">
              Testakten ansehen
            </a>
            <a className="button button-ghost" href={docUrl("INSTALLATION_EINFACH.md")}>
              Installation
            </a>
          </div>
        </div>
        <aside className="hero-seal" aria-hidden="true">
          <div className="seal-inner">
            <ScalesIcon width={62} height={62} strokeWidth={1.2} />
            <span className="seal-stand">{overview?.stand || "Deutsches Recht"}</span>
            <span className="seal-sub">Rechts-Skills für KI</span>
          </div>
        </aside>
      </section>

      <section className="stat-band" aria-label="Bestand">
        {stats.map((stat) => (
          <a key={stat.label} className="stat-tile" href={stat.href}>
            <span className="stat-value">{formatNumber(stat.value)}</span>
            <span className="stat-label">{stat.label}</span>
            <span className="stat-hint">{stat.hint}</span>
          </a>
        ))}
      </section>

      <div className="overview-grid">
        <section className="panel">
          <div className="panel-head">
            <h2>Schnell einsteigen</h2>
            <p>Drei Wege durch den Bestand – je nachdem, ob Sie ein Fachpaket suchen, einen einzelnen Skill brauchen oder einen Fall üben möchten.</p>
          </div>
          <div className="quick-cards">
            <a className="quick-card" href="#/plugins">
              <span className="quick-icon"><DownloadIcon width={20} height={20} /></span>
              <strong>Plugins</strong>
              <span>Fachpakete für KI-Assistenten – mit Skills, Prompts und Plugin-ZIP.</span>
              <span className="quick-link">Alle {formatNumber(counts.plugins)} Plugins <ArrowRightIcon width={14} height={14} /></span>
            </a>
            <a className="quick-card" href="#/skills">
              <span className="quick-icon"><BookIcon width={20} height={20} /></span>
              <strong>Skills</strong>
              <span>Die konkrete Arbeitsanweisung für eine Aufgabe – einzeln lesen oder als Markdown laden.</span>
              <span className="quick-link">Alle {formatNumber(counts.skills)} Skills <ArrowRightIcon width={14} height={14} /></span>
            </a>
            <a className="quick-card" href="#/testakten">
              <span className="quick-icon"><ScalesIcon width={20} height={20} /></span>
              <strong>Testakten</strong>
              <span>Erfundene Fälle mit Briefen, E-Mails, Tabellen und PDFs zum Ausprobieren.</span>
              <span className="quick-link">{formatNumber(counts.testakten)} Akten <ArrowRightIcon width={14} height={14} /></span>
            </a>
          </div>
        </section>

        <section className="panel">
          <div className="panel-head">
            <h2>In KI-Assistenten einbinden</h2>
            <p>Die Skills sind reine Markdown-Dateien und funktionieren mit jeder leistungsfähigen KI. Für Claude Code und Cowork gibt es zusätzlich Plugin-Komfort:</p>
          </div>
          <div className="code-lines">
            {CODE_LINES.map((line) => (
              <div className="code-line" key={line}>
                <code>{line}</code>
                <CopyButton text={line} label="Kopieren" />
              </div>
            ))}
          </div>
          <p className="panel-note">
            <strong>Claude Code:</strong> Marketplace hinzufügen und Fachpaket installieren (Befehle oben).{" "}
            <strong>Claude Cowork:</strong> das <code>&lt;plugin&gt;.zip</code> auf der Plugin-Seite laden und hochladen.{" "}
            <strong>Jede andere KI</strong> (ChatGPT, Gemini, Copilot, lokale Modelle …): Werkstatt- oder
            Schnellstart-Prompt als Markdown herunterladen und mit den Unterlagen in den Chat geben – ganz ohne Installation.
          </p>
          {overview?.plugin_zips?.available ? (
            <p className="panel-meta">
              <span className="status-dot" aria-hidden="true" /> {overview.plugin_zips.available} Plugin-ZIPs lokal
              gespiegelt{overview.plugin_zips.release_tag ? ` · Release ${overview.plugin_zips.release_tag}` : ""}
            </p>
          ) : (
            <p className="panel-meta">
              <span className="status-dot status-dot-muted" aria-hidden="true" /> Plugin-ZIPs werden beim ersten Aufruf von
              GitHub geladen, falls nicht lokal gespiegelt.
            </p>
          )}
        </section>
      </div>

      <div className="overview-grid">
        <section className="panel">
          <div className="panel-head">
            <h2>Dokumente &amp; Anleitungen</h2>
            <p>Die zentralen Übersichten des Projekts – direkt aus dem lokalen Spiegel.</p>
          </div>
          <ul className="doc-list">
            {(overview?.docs || []).slice(0, 7).map((doc) => (
              <li key={doc.path}>
                <a href={docUrl(doc.path)}>
                  <strong>{doc.title}</strong>
                  <span>{doc.description}</span>
                </a>
              </li>
            ))}
          </ul>
          <a className="text-link" href="#/dokumente">
            Alle Dokumente <ArrowRightIcon width={14} height={14} />
          </a>
        </section>

        <section className="panel panel-quiet">
          <div className="panel-head">
            <h2>Stand des Spiegels</h2>
          </div>
          <dl className="meta-list">
            <div>
              <dt>Quelle</dt>
              <dd>
                <a href={overview?.source} target="_blank" rel="noopener noreferrer">
                  Klotzkette/claude-fuer-deutsches-recht
                </a>
                <br />
                <span className="mini-meta">© 2026 Klotzkette · Apache-2.0 OR MIT</span>
              </dd>
            </div>
            <div>
              <dt>Version</dt>
              <dd>{overview?.stand || "unbekannt"}</dd>
            </div>
            <div>
              <dt>Commit</dt>
              <dd title={repo.commit}>{repo.commit_short || "–"}</dd>
            </div>
            <div>
              <dt>Stand</dt>
              <dd>{formatDate(repo.commit_date) || "–"}</dd>
            </div>
            <div>
              <dt>Indexiert</dt>
              <dd>{formatDateTime(overview?.generated_at) || "–"}</dd>
            </div>
          </dl>
          <div className="notice notice-disclaimer">
            <strong>Hinweis:</strong> Experimentelle Sammlung, keine Rechtsberatung. Testakten sind mit KI erzeugt und
            enthalten erfundene Fälle. Rechtsstand, Fristen und Fundstellen immer anhand der Originale prüfen.
          </div>
        </section>
      </div>
    </div>
  );
}
