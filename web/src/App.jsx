import { useEffect, useState } from "react";
import { apiCached, formatDate } from "./api";
import { ErrorBox, SearchField } from "./components";
import { ExternalIcon } from "./icons";
import DocView from "./views/DocView";
import Docs from "./views/Docs";
import Overview from "./views/Overview";
import Plugins from "./views/Plugins";
import PluginDetail from "./views/PluginDetail";
import Search from "./views/Search";
import Skills from "./views/Skills";
import Testakten from "./views/Testakten";
import TestakteDetail from "./views/TestakteDetail";

const NAV = [
  { id: "", label: "Übersicht", href: "#/" },
  { id: "plugins", label: "Plugins", href: "#/plugins" },
  { id: "skills", label: "Skills", href: "#/skills" },
  { id: "testakten", label: "Testakten", href: "#/testakten" },
  { id: "dokumente", label: "Dokumente", href: "#/dokumente" },
];

export function parseRoute() {
  const raw = window.location.hash || "#/";
  const inner = raw.replace(/^#\/?/, "");
  const [pathPart, queryPart] = inner.split("?");
  let segments = [];
  try {
    segments = pathPart.split("/").filter(Boolean).map((part) => decodeURIComponent(part));
  } catch {
    segments = pathPart.split("/").filter(Boolean);
  }
  let query;
  try {
    query = new URLSearchParams(queryPart || "");
  } catch {
    query = new URLSearchParams("");
  }
  return { raw, segments, query };
}

export default function App() {
  const [route, setRoute] = useState(parseRoute);
  const [overview, setOverview] = useState(null);
  const [overviewError, setOverviewError] = useState("");
  const [headerQuery, setHeaderQuery] = useState("");

  useEffect(() => {
    const onHash = () => setRoute(parseRoute());
    window.addEventListener("hashchange", onHash);
    if (!window.location.hash) window.history.replaceState(null, "", "#/");
    return () => window.removeEventListener("hashchange", onHash);
  }, []);

  useEffect(() => {
    apiCached("/api/overview")
      .then(setOverview)
      .catch((err) => setOverviewError(err.message));
  }, []);

  useEffect(() => {
    window.scrollTo({ top: 0, behavior: "instant" in window ? "instant" : "auto" });
    const first = route.segments[0] || "";
    if (first === "suche") setHeaderQuery(route.query.get("q") || "");
  }, [route.raw]);

  const activeSection = route.segments[0] || "";

  function headerSearch(value) {
    const trimmed = value.trim();
    if (!trimmed) return;
    window.location.hash = `#/suche?q=${encodeURIComponent(trimmed)}`;
  }

  let content;
  const [first, second] = route.segments;
  switch (first) {
    case undefined:
      content = <Overview overview={overview} />;
      break;
    case "plugins":
      content = second ? <PluginDetail name={second} /> : <Plugins route={route} />;
      break;
    case "skills":
      content = <Skills route={route} />;
      break;
    case "testakten":
      content = second ? <TestakteDetail slug={second} /> : <Testakten route={route} />;
      break;
    case "dokumente":
      content = <Docs overview={overview} />;
      break;
    case "doc":
      content = <DocView route={route} />;
      break;
    case "suche":
      content = <Search route={route} />;
      break;
    default:
      content = (
        <div className="page">
          <div className="empty-state">
            <p className="empty-title">Seite nicht gefunden.</p>
            <p>
              <a href="#/">Zurück zur Übersicht</a>
            </p>
          </div>
        </div>
      );
  }

  return (
    <div className="app">
      <header className="site-header">
        <div className="header-inner">
          <a className="brand" href="#/" aria-label="DeutschesRecht – zur Übersicht">
            <span className="brand-seal" aria-hidden="true">§</span>
            <span className="brand-text">
              <strong>DeutschesRecht</strong>
              <span>Deutsches Recht für KI</span>
            </span>
          </a>

          <nav className="main-nav" aria-label="Hauptnavigation">
            {NAV.map((item) => (
              <a
                key={item.id || "home"}
                href={item.href}
                className={activeSection === item.id ? "active" : ""}
                aria-current={activeSection === item.id ? "page" : undefined}
              >
                {item.label}
              </a>
            ))}
          </nav>

          <div className="header-search">
            <SearchField
              value={headerQuery}
              onChange={setHeaderQuery}
              onSubmit={headerSearch}
              placeholder="Suchen …"
              size="sm"
            />
          </div>
        </div>
      </header>

      <main className="site-main">
        {overviewError ? (
          <div className="page">
            <ErrorBox message={`Übersicht konnte nicht geladen werden: ${overviewError}`} />
          </div>
        ) : null}
        {content}
      </main>

      <footer className="site-footer">
        <div className="footer-inner">
          <div>
            <strong>DeutschesRecht</strong> · lokaler Spiegel von{" "}
            <a href="https://github.com/Klotzkette/claude-fuer-deutsches-recht" target="_blank" rel="noopener noreferrer">
              Klotzkette/claude-fuer-deutsches-recht <ExternalIcon width={12} height={12} />
            </a>
          </div>
          <div className="footer-meta">
            {overview?.stand ? <span>Version {overview.stand}</span> : null}
            {overview?.repo?.commit_short ? <span>Commit {overview.repo.commit_short}</span> : null}
            {overview?.repo?.commit_date ? <span>Stand {formatDate(overview.repo.commit_date)}</span> : null}
          </div>
          <p className="footer-note">
            Inhalte: © 2026 Klotzkette ·{" "}
            <a href="https://github.com/Klotzkette/claude-fuer-deutsches-recht" target="_blank" rel="noopener noreferrer">
              Klotzkette/claude-fuer-deutsches-recht
            </a>{" "}
            (Apache-2.0 OR MIT), inspiriert von Anthropics claude-for-legal (Apache-2.0). Keine Rechtsberatung.
            Experimentelle Sammlung; Testakten sind KI-generiert. Fristen, Rechtsstand und Fundstellen stets anhand der
            Originale prüfen.
          </p>
        </div>
      </footer>
    </div>
  );
}
