import { api, docUrl, formatSize } from "../api";
import MarkdownView from "../MarkdownView";
import { EmptyState, ErrorBox, FileRow, Spinner, useAsync } from "../components";
import { ArrowLeftIcon, DownloadIcon, FileIcon, ZipIcon } from "../icons";

export default function TestakteDetail({ slug }) {
  const { loading, data, error, retry } = useAsync(
    () => api(`/api/testakten/${encodeURIComponent(slug)}`),
    slug,
  );

  if (loading) return <div className="page"><Spinner label="Testakte wird geladen …" /></div>;
  if (error) {
    return (
      <div className="page">
        <a className="back-link" href="#/testakten"><ArrowLeftIcon width={15} height={15} /> Alle Testakten</a>
        <ErrorBox message={error.message} onRetry={retry} />
      </div>
    );
  }

  const akte = data.testakte;
  const files = data.files || [];

  return (
    <div className="page">
      <a className="back-link" href="#/testakten"><ArrowLeftIcon width={15} height={15} /> Alle Testakten</a>

      <header className="detail-head panel">
        <div className="detail-head-main">
          <p className="eyebrow">
            {akte.scope === "Zentrale Sammlung" ? "Zentrale Sammlung" : `Plugin-lokal · ${akte.scope}`}
          </p>
          <h1>{akte.title}</h1>
          {akte.description ? <p className="detail-desc">{akte.description}</p> : null}
          <div className="detail-actions">
            <a className="button button-primary" href={akte.zip_url}>
              <ZipIcon width={16} height={16} /> Akte als ZIP herunterladen
            </a>
            {akte.readme_doc_url ? (
              <a className="button" href={docUrl(akte.readme)}>
                <FileIcon width={16} height={16} /> README öffnen
              </a>
            ) : null}
            {akte.plugin ? (
              <a className="button button-ghost" href={`#/plugins/${encodeURIComponent(akte.plugin)}`}>
                Plugin: {akte.plugin}
              </a>
            ) : null}
          </div>
        </div>
        <dl className="detail-stats">
          <div><dt>Dateien</dt><dd>{files.length}</dd></div>
          <div><dt>Größe</dt><dd>{formatSize(akte.size)}</dd></div>
          <div><dt>Format</dt><dd>ZIP / einzeln</dd></div>
        </dl>
      </header>

      <div className="case-layout">
        <section className="section case-files">
          <div className="section-head">
            <h2>Dateien <span className="count-pill">{files.length}</span></h2>
            <p>Einzelne Unterlagen herunterladen oder im Akten-README nachlesen.</p>
          </div>
          {files.length ? (
            <ul className="file-list">
              {files.map((file) => (
                <FileRow key={file.path} file={file} />
              ))}
            </ul>
          ) : (
            <EmptyState title="Keine Dateien gefunden." />
          )}
          <div className="case-zip-hint">
            <DownloadIcon width={16} height={16} />
            <span>
              Die vollständige Akte inklusive Ordnerstruktur liegt als ZIP bereit:{" "}
              <a href={akte.zip_url}>Akte herunterladen</a>
            </span>
          </div>
        </section>

        <section className="section case-readme">
          <div className="section-head">
            <h2>Aktenbeschreibung</h2>
            <p>README dieser Testakte mit Arbeitsauftrag und Hinweisen.</p>
          </div>
          <div className="readme-card">
            <MarkdownView path={akte.readme} compact />
          </div>
        </section>
      </div>
    </div>
  );
}
