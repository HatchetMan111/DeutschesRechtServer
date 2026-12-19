import { useEffect, useMemo, useState } from "react";
import { apiCached, docUrl, downloadUrl, matchesQuery } from "../api";
import { EmptyState, ErrorBox, SearchField, ShowMoreButton, Spinner, formatNumber, useAsync } from "../components";
import { ArrowRightIcon, DownloadIcon } from "../icons";

const PAGE = 60;

export default function Skills({ route }) {
  const initialPlugin = route.query.get("plugin") || "";
  const initialQuery = route.query.get("q") || "";
  const [query, setQuery] = useState(initialQuery);
  const [plugin, setPlugin] = useState(initialPlugin);
  const [shown, setShown] = useState(PAGE);
  const { loading, data, error, retry } = useAsync(() => apiCached("/api/skills"), "skills");

  useEffect(() => {
    setPlugin(initialPlugin);
    setQuery(initialQuery);
    setShown(PAGE);
  }, [initialPlugin, initialQuery]);

  useEffect(() => {
    setShown(PAGE);
  }, [query, plugin]);

  const pluginOptions = useMemo(() => {
    const counts = new Map();
    for (const skill of data?.skills || []) {
      counts.set(skill.plugin, (counts.get(skill.plugin) || 0) + 1);
    }
    return [...counts.entries()].sort((a, b) => a[0].localeCompare(b[0], "de"));
  }, [data]);

  const filtered = useMemo(() => {
    const list = data?.skills || [];
    return list.filter((skill) => {
      if (plugin && skill.plugin !== plugin) return false;
      if (query.trim() && !matchesQuery(query, skill.name, skill.description, skill.plugin)) return false;
      return true;
    });
  }, [data, query, plugin]);

  return (
    <div className="page">
      <header className="page-head">
        <div>
          <p className="eyebrow">Arbeitsabläufe</p>
          <h1>Skills</h1>
          <p className="page-lead">
            Jeder Skill ist ein konkreter Arbeitsablauf für eine Aufgabe – als Markdown-Datei lesbar und
            herunterladbar. Viele Skills sind Teil eines Plugins und werden mit dessen ZIP installiert.
          </p>
        </div>
      </header>

      <div className="toolbar toolbar-stack">
        <SearchField
          value={query}
          onChange={setQuery}
          placeholder="Skills filtern – z. B. Kündigung, Prüfung, Vertragsentwurf …"
        />
        <select
          className="select"
          value={plugin}
          onChange={(event) => setPlugin(event.target.value)}
          aria-label="Nach Plugin filtern"
        >
          <option value="">Alle Plugins</option>
          {pluginOptions.map(([name, count]) => (
            <option key={name} value={name}>
              {name} ({count})
            </option>
          ))}
        </select>
        <span className="toolbar-count">
          {loading ? "Lade …" : `${formatNumber(filtered.length)} von ${formatNumber(data?.count || 0)} Skills`}
        </span>
      </div>

      {loading ? <Spinner label="Skills werden geladen …" /> : null}
      {error ? <ErrorBox message={error.message} onRetry={retry} /> : null}

      {!loading && !error ? (
        filtered.length ? (
          <>
            <ul className="skill-list skill-list-wide">
              {filtered.slice(0, shown).map((skill) => (
                <li className="skill-row" key={skill.path}>
                  <div className="skill-row-main">
                    <div className="skill-title-line">
                      <a className="skill-name" href={docUrl(skill.path)}>{skill.name}</a>
                      <a className="plugin-chip" href={`#/plugins/${encodeURIComponent(skill.plugin)}`}>
                        {skill.plugin} <ArrowRightIcon width={12} height={12} />
                      </a>
                    </div>
                    <p className="skill-desc">{skill.description}</p>
                  </div>
                  <div className="skill-row-actions">
                    <a className="button button-small" href={docUrl(skill.path)}>Ansehen</a>
                    <a className="button button-small button-ghost" href={downloadUrl(skill.path)} title="Markdown herunterladen">
                      <DownloadIcon width={14} height={14} /> MD
                    </a>
                  </div>
                </li>
              ))}
            </ul>
            <ShowMoreButton shown={shown} total={filtered.length} onMore={() => setShown((n) => n + PAGE)} step={PAGE} />
          </>
        ) : (
          <EmptyState title="Keine Skills gefunden.">
            Passen Sie Suchbegriff oder Plugin-Filter an.
          </EmptyState>
        )
      ) : null}
    </div>
  );
}
