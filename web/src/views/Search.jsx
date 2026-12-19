import { useEffect, useState } from "react";
import { api, docUrl } from "../api";
import { EmptyState, ErrorBox, Highlight, SearchField, Spinner, useAsync } from "../components";
import { ArrowRightIcon } from "../icons";

const CATEGORY_LABELS = {
  skill: "Skill",
  testakte: "Testakte",
  plugin: "Plugin",
  prompt: "Prompt",
  doc: "Dokument",
  other: "Datei",
};

export default function Search({ route }) {
  const q = route.query.get("q") || "";
  const [input, setInput] = useState(q);

  useEffect(() => {
    setInput(q);
  }, [q]);

  const metaState = useAsync(async () => {
    if (!q.trim()) return null;
    const params = new URLSearchParams({ q, limit: "12" });
    return api(`/api/search?${params.toString()}`);
  }, q);
  const fulltextState = useAsync(async () => {
    if (q.trim().length < 2) return { available: true, matches: [] };
    const params = new URLSearchParams({ q, limit: "30" });
    return api(`/api/fulltext?${params.toString()}`).catch((err) => ({
      available: false,
      error: err.message,
      matches: [],
    }));
  }, q);

  const meta = metaState.data;
  const fulltext = fulltextState.data;
  const metaLoading = metaState.loading;
  const fulltextLoading = fulltextState.loading;
  const hasMeta = meta && (meta.plugins.length || meta.skills.length || meta.testakten.length);
  const hasFulltext = Boolean(fulltext?.matches?.length);
  const loading = metaLoading && fulltextLoading;

  function submit(value) {
    const trimmed = value.trim();
    if (!trimmed) return;
    window.location.hash = `#/suche?q=${encodeURIComponent(trimmed)}`;
  }

  return (
    <div className="page">
      <header className="page-head">
        <div>
          <p className="eyebrow">Suche</p>
          <h1>{q ? `Ergebnisse für „${q}“` : "Suche"}</h1>
        </div>
      </header>

      <div className="toolbar">
        <SearchField value={input} onChange={setInput} onSubmit={submit} placeholder="Suchbegriff eingeben …" />
      </div>

      {!q.trim() ? (
        <EmptyState title="Geben Sie einen Suchbegriff ein.">
          Durchsucht werden Plugin-Namen und -Beschreibungen, Skills, Testakten sowie der Volltext aller
          Markdown- und Textdateien.
        </EmptyState>
      ) : null}

      {loading && q.trim() ? <Spinner label="Suche läuft …" /> : null}
      {metaState.error ? <ErrorBox message={metaState.error.message} onRetry={metaState.retry} /> : null}

      {q.trim() ? (
        <>
          {meta ? (
            <p className="search-summary">
              {meta.counts.plugins} Plugins · {meta.counts.skills} Skills · {meta.counts.testakten} Testakten im Katalog
              {hasFulltext || fulltext?.total_paths
                ? ` · Volltext: ${fulltext.total_paths ?? fulltext.matches.length} Dateien`
                : ""}
            </p>
          ) : null}

          {meta?.plugins?.length ? (
            <section className="section">
              <div className="section-head section-head-row">
                <h2>Plugins <span className="count-pill">{meta.counts.plugins}</span></h2>
                <a className="text-link" href={`#/plugins?q=${encodeURIComponent(q)}`}>
                  Alle anzeigen <ArrowRightIcon width={14} height={14} />
                </a>
              </div>
              <div className="result-list">
                {meta.plugins.map((plugin) => (
                  <a className="result-row" key={plugin.name} href={`#/plugins/${encodeURIComponent(plugin.name)}`}>
                    <div className="result-main">
                      <strong>{plugin.name}</strong>
                      <span>{plugin.description}</span>
                    </div>
                    <span className="result-meta">{plugin.skill_count} Skills</span>
                  </a>
                ))}
              </div>
            </section>
          ) : null}

          {meta?.skills?.length ? (
            <section className="section">
              <div className="section-head section-head-row">
                <h2>Skills <span className="count-pill">{meta.counts.skills}</span></h2>
                <a className="text-link" href={`#/skills?q=${encodeURIComponent(q)}`}>
                  Alle anzeigen <ArrowRightIcon width={14} height={14} />
                </a>
              </div>
              <ul className="skill-list skill-list-wide">
                {meta.skills.map((skill) => (
                  <li className="skill-row" key={skill.path}>
                    <div className="skill-row-main">
                      <div className="skill-title-line">
                        <a className="skill-name" href={docUrl(skill.path)}>{skill.name}</a>
                        <a className="plugin-chip" href={`#/plugins/${encodeURIComponent(skill.plugin)}`}>{skill.plugin}</a>
                      </div>
                      <p className="skill-desc">{skill.description}</p>
                    </div>
                    <div className="skill-row-actions">
                      <a className="button button-small" href={docUrl(skill.path)}>Ansehen</a>
                    </div>
                  </li>
                ))}
              </ul>
            </section>
          ) : null}

          {meta?.testakten?.length ? (
            <section className="section">
              <div className="section-head section-head-row">
                <h2>Testakten <span className="count-pill">{meta.counts.testakten}</span></h2>
                <a className="text-link" href={`#/testakten?q=${encodeURIComponent(q)}`}>
                  Alle anzeigen <ArrowRightIcon width={14} height={14} />
                </a>
              </div>
              <div className="result-list">
                {meta.testakten.map((item) => (
                  <a className="result-row" key={item.slug} href={`#/testakten/${encodeURIComponent(item.slug)}`}>
                    <div className="result-main">
                      <strong>{item.title}</strong>
                      <span>{item.description || (item.plugin ? `Plugin: ${item.plugin}` : item.scope)}</span>
                    </div>
                    <span className="result-meta">{item.file_count} Dateien</span>
                  </a>
                ))}
              </div>
            </section>
          ) : null}

          <section className="section">
            <div className="section-head">
              <h2>Volltextsuche in Dateien</h2>
              <p>Treffer in Markdown- und Textdateien des gesamten Spiegels – inklusive Referenzen und Workshops.</p>
            </div>
            {fulltextLoading ? <Spinner label="Volltextsuche läuft …" /> : null}
            {fulltext && fulltext.available === false ? (
              <div className="notice">
                Die Volltextsuche ist auf diesem Server nicht verfügbar{fulltext.error ? ` (${fulltext.error})` : ""}.
                Die Katalogsuche oben funktioniert weiterhin.
              </div>
            ) : null}
            {fulltext?.timeout ? (
              <div className="notice">Die Volltextsuche hat zu lange gedauert. Bitte einen engeren Suchbegriff verwenden.</div>
            ) : null}
            {!fulltextLoading && hasFulltext ? (
              <ul className="fulltext-list">
                {fulltext.matches.map((match) => (
                  <li className="fulltext-row" key={match.path}>
                    <div className="fulltext-head">
                      <span className={`cat-badge cat-${match.category}`}>{CATEGORY_LABELS[match.category] || "Datei"}</span>
                      <a className="fulltext-title" href={docUrl(match.path)}>{match.title}</a>
                      <span className="fulltext-path">{match.path}{match.line ? `:${match.line}` : ""}</span>
                    </div>
                    <p className="fulltext-snippet">
                      <Highlight text={match.text} query={q} />
                    </p>
                    <a className="text-link" href={docUrl(match.path)}>
                      Dokument öffnen <ArrowRightIcon width={13} height={13} />
                    </a>
                  </li>
                ))}
              </ul>
            ) : null}
            {fulltext?.truncated ? (
              <p className="panel-note">
                Es werden die ersten {fulltext.matches.length} Treffer von {fulltext.total_paths} Dateien angezeigt.
                Präzisieren Sie den Suchbegriff für weniger Treffer.
              </p>
            ) : null}
            {!fulltextLoading && !metaLoading && fulltext && fulltext.available !== false && !hasFulltext && !fulltext.timeout && !hasMeta ? (
              <EmptyState title="Keine Treffer gefunden.">
                Prüfen Sie die Schreibweise oder versuchen Sie einen allgemeineren Begriff.
              </EmptyState>
            ) : null}
          </section>
        </>
      ) : null}
    </div>
  );
}
