import { useMemo, useState } from "react";
import { api, docUrl, downloadUrl, matchesQuery } from "../api";
import { DirBrowser, EmptyState, ErrorBox, ExtBadge, PromptActions, SearchField, Spinner, useAsync } from "../components";
import { ArrowLeftIcon, DownloadIcon, ExternalIcon, FileIcon } from "../icons";

const SOURCE_TREE = "https://github.com/Klotzkette/claude-fuer-deutsches-recht/tree/main/";

export default function PluginDetail({ name }) {
  const { loading, data, error, retry } = useAsync(
    () => api(`/api/plugins/${encodeURIComponent(name)}`),
    name,
  );
  const [skillFilter, setSkillFilter] = useState("");

  const skills = useMemo(() => {
    if (!data?.skills) return [];
    if (!skillFilter.trim()) return data.skills;
    return data.skills.filter((skill) => matchesQuery(skillFilter, skill.name, skill.description));
  }, [data, skillFilter]);

  if (loading) return <div className="page"><Spinner label="Plugin wird geladen …" /></div>;
  if (error) {
    return (
      <div className="page">
        <a className="back-link" href="#/plugins"><ArrowLeftIcon width={15} height={15} /> Alle Plugins</a>
        <ErrorBox message={error.message} onRetry={retry} />
      </div>
    );
  }

  const plugin = data.plugin;
  const prompts = plugin.prompts || [];
  const localCases = data.local_testakten || [];
  const relatedCases = data.related_testakten || [];

  return (
    <div className="page">
      <a className="back-link" href="#/plugins"><ArrowLeftIcon width={15} height={15} /> Alle Plugins</a>

      <header className="detail-head panel">
        <div className="detail-head-main">
          <p className="eyebrow">Plugin{plugin.version ? ` · Version ${plugin.version}` : ""}</p>
          <h1>{plugin.name}</h1>
          <p className="detail-desc">{plugin.description || "Keine Beschreibung hinterlegt."}</p>
          <div className="detail-actions">
            <a className="button button-primary" href={`/api/plugin-zip/${encodeURIComponent(plugin.name)}`}>
              <DownloadIcon width={16} height={16} /> Plugin-ZIP herunterladen
            </a>
            {plugin.readme ? (
              <a className="button" href={docUrl(plugin.readme)}>
                <FileIcon width={16} height={16} /> README lesen
              </a>
            ) : null}
            <a className="button button-ghost" href={SOURCE_TREE + encodeURIComponent(plugin.name)} target="_blank" rel="noopener noreferrer">
              Auf GitHub ansehen <ExternalIcon width={14} height={14} />
            </a>
          </div>
        </div>
        <dl className="detail-stats">
          <div><dt>Skills</dt><dd>{plugin.skill_count}</dd></div>
          <div><dt>Prompts</dt><dd>{plugin.prompt_count}</dd></div>
          <div><dt>Lokale Akten</dt><dd>{plugin.local_testakten_count}</dd></div>
          <div><dt>Zugeordnete Akten</dt><dd>{plugin.related_testakten_count}</dd></div>
        </dl>
      </header>

      <section className="section">
        <div className="section-head">
          <h2>Prompt-Dateien</h2>
          <p>Eigenständige Ein-Datei-Prompts für den Chat – nicht Teil des Plugin-ZIPs.</p>
        </div>
        {prompts.length ? (
          <div className="prompt-grid">
            {prompts.map((prompt) => (
              <PromptActions key={`${prompt.path}-${prompt.label}`} prompt={prompt} />
            ))}
          </div>
        ) : (
          <EmptyState title="Keine eigenständigen Prompt-Dateien hinterlegt." />
        )}
      </section>

      <section className="section">
        <div className="section-head">
          <h2>Skills <span className="count-pill">{data.skills.length}</span></h2>
          <p>Einzelne Arbeitsabläufe dieses Plugins. Als Markdown ansehen oder herunterladen.</p>
        </div>
        <div className="toolbar toolbar-compact">
          <SearchField value={skillFilter} onChange={setSkillFilter} placeholder="Skills dieses Plugins filtern …" />
        </div>
        {skills.length ? (
          <ul className="skill-list">
            {skills.map((skill) => (
              <li className="skill-row" key={skill.path}>
                <div className="skill-row-main">
                  <a className="skill-name" href={docUrl(skill.path)}>{skill.name}</a>
                  <p className="skill-desc">{skill.description}</p>
                </div>
                <div className="skill-row-actions">
                  <a className="button button-small" href={docUrl(skill.path)}>Ansehen</a>
                  <a className="button button-small button-ghost" href={downloadUrl(skill.path)} title="SKILL.md herunterladen">
                    <DownloadIcon width={14} height={14} /> MD
                  </a>
                </div>
              </li>
            ))}
          </ul>
        ) : (
          <EmptyState title="Keine Skills für diesen Filter gefunden." />
        )}
      </section>

      {(localCases.length > 0 || relatedCases.length > 0) ? (
        <section className="section">
          <div className="section-head">
            <h2>Testakten <span className="count-pill">{localCases.length + relatedCases.length}</span></h2>
            <p>Übungsakten aus dem Plugin-Ordner und der zentralen Sammlung.</p>
          </div>
          <div className="case-grid">
            {[...localCases.map((c) => ({ ...c, badge: "Plugin-lokal" })), ...relatedCases.map((c) => ({ ...c, badge: "Zentral" }))].map((item) => (
              <a className="case-card" key={item.slug} href={`#/testakten/${encodeURIComponent(item.slug)}`}>
                <span className="case-badge">{item.badge}</span>
                <strong>{item.title}</strong>
                {item.description ? <span className="case-desc">{item.description}</span> : null}
                <span className="case-meta">{item.file_count} Dateien</span>
              </a>
            ))}
          </div>
        </section>
      ) : null}

      <section className="section">
        <details className="details-panel">
          <summary>
            <span>Dateien im Plugin-Ordner</span>
            <span className="summary-hint">Referenzen, Werkzeuge und Quelltexte durchsuchen</span>
          </summary>
          <DirBrowser rootPath={plugin.name} rootLabel={plugin.name} />
        </details>
      </section>
    </div>
  );
}
