import { downloadUrl } from "../api";
import MarkdownView from "../MarkdownView";
import { CopyButton } from "../components";
import { ArrowLeftIcon, DownloadIcon, ExternalIcon } from "../icons";

const SOURCE_BLOB = "https://github.com/Klotzkette/claude-fuer-deutsches-recht/blob/main/";

export default function DocView({ route }) {
  const path = route.query.get("path") || "";
  if (!path) {
    return (
      <div className="page">
        <div className="notice notice-error">Kein Dokumentpfad angegeben.</div>
      </div>
    );
  }
  const isText = /\.(md|txt)$/i.test(path);
  const name = path.split("/").pop();
  const dir = path.includes("/") ? path.slice(0, path.lastIndexOf("/")) : "";

  return (
    <div className="page doc-page">
      <div className="doc-toolbar">
        <a className="back-link" href="#/dokumente">
          <ArrowLeftIcon width={15} height={15} /> Dokumente
        </a>
        <div className="doc-path" title={path}>
          {dir ? <span className="doc-path-dir">{dir}/</span> : null}
          <strong>{name}</strong>
        </div>
        <div className="doc-actions">
          <CopyButton text={path} label="Pfad" />
          {isText ? (
            <a className="button button-small" href={downloadUrl(path)}>
              <DownloadIcon width={14} height={14} /> Herunterladen
            </a>
          ) : null}
          <a className="button button-small button-ghost" href={SOURCE_BLOB + path} target="_blank" rel="noopener noreferrer">
            GitHub <ExternalIcon width={13} height={13} />
          </a>
        </div>
      </div>

      <article className="doc-sheet">
        {isText ? (
          <MarkdownView path={path} />
        ) : (
          <div className="notice">
            Dieser Dateityp wird nicht als Text dargestellt.{" "}
            <a href={downloadUrl(path)}>Datei herunterladen</a>
          </div>
        )}
      </article>
    </div>
  );
}
