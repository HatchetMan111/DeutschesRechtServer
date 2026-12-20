import { useEffect, useMemo, useState } from "react";
import { apiCached, matchesQuery } from "../api";
import { EmptyState, ErrorBox, SearchField, ShowMoreButton, Spinner, formatNumber, useAsync } from "../components";
import { ArrowRightIcon, BookIcon, FileIcon } from "../icons";

const PAGE = 60;

export default function Plugins({ route }) {
  const initialQuery = route.query.get("q") || "";
  const [query, setQuery] = useState(initialQuery);
  const [shown, setShown] = useState(PAGE);
  const { loading, data, error, retry } = useAsync(() => apiCached("/api/plugins"), "plugins");

  useEffect(() => {
    setQuery(initialQuery);
    setShown(PAGE);
  }, [initialQuery]);

  useEffect(() => {
    setShown(PAGE);
  }, [query]);

  const filtered = useMemo(() => {
    const list = data?.plugins || [];
    if (!query.trim()) return list;
    return list.filter((plugin) => matchesQuery(query, plugin.name, plugin.description));
  }, [data, query]);

  return (
    <div className="page">
      <header className="page-head">
        <div>
          <p className="eyebrow">Katalog</p>
          <h1>Plugins</h1>
          <p className="page-lead">
            Fachpakete mit Skills, Prompts und Plugin-ZIP – für Claude Code/Cowork oder als Markdown für jede KI. Von AGB-Recht bis Zwangsvollstreckung.
            Jedes Plugin enthält Skills, Referenzen und eigenständige Prompts.
          </p>
        </div>
      </header>

      <div className="toolbar">
        <SearchField
          value={query}
          onChange={setQuery}
          placeholder="Plugins filtern – Name oder Stichwort …"
        />
        <span className="toolbar-count">
          {loading ? "Lade …" : `${formatNumber(filtered.length)} von ${formatNumber(data?.count || 0)} Plugins`}
        </span>
      </div>

      {loading ? <Spinner label="Plugins werden geladen …" /> : null}
      {error ? <ErrorBox message={error.message} onRetry={retry} /> : null}

      {!loading && !error ? (
        filtered.length ? (
          <>
            <div className="plugin-grid">
              {filtered.slice(0, shown).map((plugin) => (
                <a className="plugin-card" key={plugin.name} href={`#/plugins/${encodeURIComponent(plugin.name)}`}>
                  <div className="plugin-card-top">
                    <h2>{plugin.name}</h2>
                    {plugin.version ? <span className="version-tag">v{plugin.version}</span> : null}
                  </div>
                  <p className="plugin-card-desc">{plugin.description || "Keine Beschreibung hinterlegt."}</p>
                  <div className="plugin-card-foot">
                    <span className="mini-meta">
                      <BookIcon width={14} height={14} /> {plugin.skill_count} Skills
                    </span>
                    {plugin.prompt_count > 0 ? (
                      <span className="mini-meta">
                        <FileIcon width={14} height={14} /> {plugin.prompt_count} Prompts
                      </span>
                    ) : null}
                    {plugin.local_testakten_count + plugin.related_testakten_count > 0 ? (
                      <span className="mini-meta">
                        {plugin.local_testakten_count + plugin.related_testakten_count} Akten
                      </span>
                    ) : null}
                    <span className="plugin-card-arrow">
                      <ArrowRightIcon width={16} height={16} />
                    </span>
                  </div>
                </a>
              ))}
            </div>
            <ShowMoreButton shown={shown} total={filtered.length} onMore={() => setShown((n) => n + PAGE)} step={PAGE} />
          </>
        ) : (
          <EmptyState title="Keine Plugins gefunden.">
            Versuchen Sie einen anderen Suchbegriff oder setzen Sie den Filter zurück.
          </EmptyState>
        )
      ) : null}
    </div>
  );
}
