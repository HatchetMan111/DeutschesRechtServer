import { useEffect, useMemo, useState } from "react";
import { apiCached, formatSize, matchesQuery } from "../api";
import { EmptyState, ErrorBox, SearchField, ShowMoreButton, Spinner, formatNumber, useAsync } from "../components";
import { ArrowRightIcon } from "../icons";

const PAGE = 48;

export default function Testakten({ route }) {
  const initialQuery = route.query.get("q") || "";
  const [query, setQuery] = useState(initialQuery);
  const [scope, setScope] = useState("all");
  const [shown, setShown] = useState(PAGE);
  const { loading, data, error, retry } = useAsync(() => apiCached("/api/testakten"), "testakten");

  useEffect(() => {
    setQuery(initialQuery);
    setShown(PAGE);
  }, [initialQuery]);

  useEffect(() => {
    setShown(PAGE);
  }, [query, scope]);

  const filtered = useMemo(() => {
    const list = data?.testakten || [];
    return list.filter((item) => {
      if (scope === "central" && item.scope !== "Zentrale Sammlung") return false;
      if (scope === "local" && item.scope === "Zentrale Sammlung") return false;
      if (query.trim() && !matchesQuery(query, item.title, item.description, item.plugin, item.scope)) return false;
      return true;
    });
  }, [data, query, scope]);

  return (
    <div className="page">
      <header className="page-head">
        <div>
          <p className="eyebrow">Übungsakten</p>
          <h1>Testakten</h1>
          <p className="page-lead">
            Erfundene Fälle zum Ausprobieren: Briefe, E-Mails, Tabellen, Word- und PDF-Dokumente – mit
            Arbeitsauftrag und Gesamt-PDF. Einzeldateien herunterladen oder die ganze Akte als ZIP.
          </p>
          <p className="page-note">
            Alle Testakten wurden mit KI erzeugt und sind ein Experiment – keine echten Mandate, keine Rechtsberatung.
          </p>
        </div>
      </header>

      <div className="toolbar toolbar-stack">
        <SearchField
          value={query}
          onChange={setQuery}
          placeholder="Testakten filtern – Titel, Thema oder Plugin …"
        />
        <div className="segmented" role="group" aria-label="Umfang filtern">
          <button type="button" className={scope === "all" ? "active" : ""} onClick={() => setScope("all")}>Alle</button>
          <button type="button" className={scope === "central" ? "active" : ""} onClick={() => setScope("central")}>Zentrale Sammlung</button>
          <button type="button" className={scope === "local" ? "active" : ""} onClick={() => setScope("local")}>Plugin-lokal</button>
        </div>
        <span className="toolbar-count">
          {loading ? "Lade …" : `${formatNumber(filtered.length)} von ${formatNumber(data?.count || 0)} Akten`}
        </span>
      </div>

      {loading ? <Spinner label="Testakten werden geladen …" /> : null}
      {error ? <ErrorBox message={error.message} onRetry={retry} /> : null}

      {!loading && !error ? (
        filtered.length ? (
          <>
            <div className="case-grid">
              {filtered.slice(0, shown).map((item) => (
                <a className="case-card" key={item.slug} href={`#/testakten/${encodeURIComponent(item.slug)}`}>
                  <span className="case-badge">
                    {item.scope === "Zentrale Sammlung" ? "Zentrale Sammlung" : `Plugin · ${item.scope}`}
                  </span>
                  <strong>{item.title}</strong>
                  {item.description ? <span className="case-desc">{item.description}</span> : <span className="case-desc case-desc-empty">Keine Kurzbeschreibung hinterlegt.</span>}
                  <span className="case-meta">
                    <span>{item.file_count} Dateien</span>
                    <span>{formatSize(item.size)}</span>
                    {item.plugin && item.scope === "Zentrale Sammlung" ? <span>Plugin: {item.plugin}</span> : null}
                    <span className="case-arrow"><ArrowRightIcon width={15} height={15} /></span>
                  </span>
                </a>
              ))}
            </div>
            <ShowMoreButton shown={shown} total={filtered.length} onMore={() => setShown((n) => n + PAGE)} step={PAGE} />
          </>
        ) : (
          <EmptyState title="Keine Testakten gefunden.">
            Ein anderer Suchbegriff oder Filter bringt Sie weiter.
          </EmptyState>
        )
      ) : null}
    </div>
  );
}
