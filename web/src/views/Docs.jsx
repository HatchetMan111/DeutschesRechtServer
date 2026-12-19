import { docUrl, formatSize } from "../api";
import { FileIcon } from "../icons";

export default function Docs({ overview }) {
  const docs = overview?.docs || [];
  return (
    <div className="page">
      <header className="page-head">
        <div>
          <p className="eyebrow">Übersichten</p>
          <h1>Dokumente</h1>
          <p className="page-lead">
            Die zentralen Leitfäden, Kataloge und Übersichten der Sammlung – lokal gespiegelt und direkt lesbar.
          </p>
        </div>
      </header>

      <div className="doc-grid">
        {docs.map((doc) => (
          <a className="doc-card" key={doc.path} href={docUrl(doc.path)}>
            <span className="doc-icon"><FileIcon width={20} height={20} /></span>
            <div className="doc-card-main">
              <strong>{doc.title}</strong>
              <span className="doc-card-desc">{doc.description}</span>
              <span className="doc-card-meta">
                <code>{doc.path}</code> · {formatSize(doc.size)}
              </span>
            </div>
          </a>
        ))}
      </div>
    </div>
  );
}
