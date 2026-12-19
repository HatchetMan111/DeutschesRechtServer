import { useEffect, useMemo, useRef, useState } from "react";
import { api, downloadUrl, formatSize } from "./api";
import { CheckIcon, CopyIcon, FileIcon, FolderIcon, SearchIcon } from "./icons";

export function CopyButton({ text, label = "Kopieren", className = "" }) {
  const [copied, setCopied] = useState(false);
  const timer = useRef(null);
  useEffect(() => () => clearTimeout(timer.current), []);

  async function copy() {
    try {
      if (navigator.clipboard && window.isSecureContext) {
        await navigator.clipboard.writeText(text);
      } else {
        const area = document.createElement("textarea");
        area.value = text;
        area.style.position = "fixed";
        area.style.opacity = "0";
        document.body.appendChild(area);
        area.select();
        document.execCommand("copy");
        area.remove();
      }
      setCopied(true);
      clearTimeout(timer.current);
      timer.current = setTimeout(() => setCopied(false), 1800);
    } catch {
      setCopied(false);
    }
  }

  return (
    <button type="button" className={`copy-button ${className}`} onClick={copy} aria-label={label}>
      {copied ? <CheckIcon width={15} height={15} /> : <CopyIcon width={15} height={15} />}
      <span>{copied ? "Kopiert" : label}</span>
    </button>
  );
}

export function Badge({ children, tone = "neutral", as: As = "span", ...rest }) {
  return (
    <As className={`badge badge-${tone}`} {...rest}>
      {children}
    </As>
  );
}

export function Spinner({ label = "Lädt …" }) {
  return (
    <div className="loading-block" role="status" aria-live="polite">
      <span className="spinner" aria-hidden="true" />
      <span>{label}</span>
    </div>
  );
}

export function ErrorBox({ message, onRetry }) {
  return (
    <div className="notice notice-error" role="alert">
      <strong>Fehler:</strong> {message}
      {onRetry ? (
        <button type="button" className="link-button" onClick={onRetry}>
          Erneut versuchen
        </button>
      ) : null}
    </div>
  );
}

export function EmptyState({ title, children }) {
  return (
    <div className="empty-state">
      <p className="empty-title">{title}</p>
      {children ? <p>{children}</p> : null}
    </div>
  );
}

export function useAsync(loader, key) {
  const [state, setState] = useState({ loading: true, data: null, error: null });
  const [nonce, setNonce] = useState(0);

  useEffect(() => {
    let alive = true;
    setState((prev) => ({ ...prev, loading: true, error: null }));
    Promise.resolve()
      .then(loader)
      .then((data) => {
        if (alive) setState({ loading: false, data, error: null });
      })
      .catch((error) => {
        if (alive) setState({ loading: false, data: null, error });
      });
    return () => {
      alive = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key, nonce]);

  return { ...state, retry: () => setNonce((n) => n + 1) };
}

export function SearchField({ value, onChange, onSubmit, placeholder, autoFocus = false, size = "md" }) {
  return (
    <form
      className={`search-field search-${size}`}
      role="search"
      onSubmit={(event) => {
        event.preventDefault();
        if (onSubmit) onSubmit(value);
      }}
    >
      <SearchIcon className="search-field-icon" />
      <input
        type="search"
        value={value}
        onChange={(event) => onChange(event.target.value)}
        placeholder={placeholder}
        autoFocus={autoFocus}
        aria-label={placeholder || "Suchen"}
        spellCheck="false"
      />
      {onSubmit ? (
        <button type="submit" className="search-submit">
          Suchen
        </button>
      ) : null}
    </form>
  );
}

export function Highlight({ text, query }) {
  const parts = useMemo(() => {
    const q = (query || "").trim();
    if (!q) return [text];
    const escaped = q.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    return String(text || "").split(new RegExp(`(${escaped})`, "ig"));
  }, [text, query]);
  if (parts.length === 1) return <>{text}</>;
  const queryLower = (query || "").toLowerCase();
  return (
    <>
      {parts.map((part, index) =>
        part.toLowerCase() === queryLower ? <mark key={index}>{part}</mark> : <span key={index}>{part}</span>,
      )}
    </>
  );
}

const EXT_LABELS = {
  md: "MD",
  txt: "TXT",
  pdf: "PDF",
  zip: "ZIP",
  docx: "DOCX",
  xlsx: "XLSX",
  pptx: "PPTX",
  eml: "EML",
  csv: "CSV",
  json: "JSON",
  yaml: "YAML",
  yml: "YAML",
  odt: "ODT",
  png: "PNG",
  jpg: "JPG",
  jpeg: "JPG",
};

export function fileExtension(name) {
  const match = /\.([a-z0-9]+)$/i.exec(name || "");
  return match ? match[1].toLowerCase() : "";
}

export function ExtBadge({ name }) {
  const ext = fileExtension(name);
  return <span className={`ext-badge ext-${ext || "file"}`}>{EXT_LABELS[ext] || (ext ? ext.toUpperCase() : "DATEI")}</span>;
}

export function FileRow({ file, removePrefix = "" }) {
  const label = removePrefix && file.path.startsWith(removePrefix) ? file.path.slice(removePrefix.length) : file.path;
  const isText = ["md", "txt", "csv", "json", "yaml", "yml"].includes(fileExtension(file.name));
  const docHref = isText ? `#/doc?path=${encodeURIComponent(file.path)}` : null;
  return (
    <li className="file-row">
      <ExtBadge name={file.name} />
      <div className="file-row-main">
        {docHref ? (
          <a href={docHref} className="file-row-name">
            {label}
          </a>
        ) : (
          <span className="file-row-name">{label}</span>
        )}
        {file.size_label ? <span className="file-row-size">{file.size_label}</span> : null}
      </div>
      <a
        className="icon-button"
        href={file.download_url || downloadUrl(file.path)}
        title={`${file.name} herunterladen`}
        aria-label={`${file.name} herunterladen`}
      >
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
          <path d="M12 3v12" />
          <path d="m7 10 5 5 5-5" />
          <path d="M5 21h14" />
        </svg>
      </a>
    </li>
  );
}

export function DirBrowser({ rootPath, rootLabel }) {
  const [path, setPath] = useState(rootPath);
  useEffect(() => setPath(rootPath), [rootPath]);
  const { loading, data, error, retry } = useAsync(
    () => api(`/api/dir?path=${encodeURIComponent(path)}`),
    path,
  );

  const crumbs = useMemo(() => {
    const rootParts = rootPath.split("/").filter(Boolean);
    const parts = path.split("/").filter(Boolean);
    const tail = parts.slice(rootParts.length);
    const list = [{ label: rootLabel || rootParts.join("/"), path: rootPath }];
    let current = rootParts.join("/");
    for (const part of tail) {
      current = current ? `${current}/${part}` : part;
      list.push({ label: part, path: current });
    }
    return list;
  }, [path, rootPath, rootLabel]);

  return (
    <div className="dir-browser">
      <nav className="breadcrumbs" aria-label="Ordnerpfad">
        {crumbs.map((crumb, index) => (
          <span key={crumb.path} className="crumb">
            {index > 0 ? <span className="crumb-sep">/</span> : null}
            {index === crumbs.length - 1 ? (
              <span aria-current="page">{crumb.label}</span>
            ) : (
              <button type="button" className="link-button" onClick={() => setPath(crumb.path)}>
                {crumb.label}
              </button>
            )}
          </span>
        ))}
      </nav>
      {loading ? <Spinner label="Ordner wird geladen …" /> : null}
      {error ? <ErrorBox message={error.message} onRetry={retry} /> : null}
      {data ? (
        data.entries.length ? (
          <ul className="dir-list">
            {data.entries.map((entry) =>
              entry.type === "dir" ? (
                <li key={entry.path} className="dir-entry">
                  <button type="button" className="dir-button" onClick={() => setPath(entry.path)}>
                    <FolderIcon width={16} height={16} />
                    <span>{entry.name}</span>
                  </button>
                </li>
              ) : (
                <FileRow key={entry.path} file={{ ...entry, path: entry.path }} removePrefix={`${path}/`} />
              ),
            )}
          </ul>
        ) : (
          <EmptyState title="Dieser Ordner ist leer." />
        )
      ) : null}
    </div>
  );
}

export function PromptActions({ prompt }) {
  return (
    <div className="prompt-actions">
      <span className="prompt-label">{prompt.label}</span>
      <div className="prompt-links">
        <a className="button button-small" href={`#/doc?path=${encodeURIComponent(prompt.path)}`}>
          <FileIcon width={14} height={14} /> Ansehen
        </a>
        <a className="button button-small button-ghost" href={downloadUrl(prompt.path)}>
          Herunterladen
        </a>
      </div>
    </div>
  );
}

export function ShowMoreButton({ shown, total, onMore, step = 60 }) {
  if (shown >= total) return null;
  const next = Math.min(step, total - shown);
  return (
    <div className="show-more">
      <button type="button" className="button" onClick={onMore}>
        {next} weitere anzeigen
      </button>
      <span className="show-more-count">
        {shown} von {total}
      </span>
    </div>
  );
}

export function formatNumber(n) {
  return Number(n || 0).toLocaleString("de-DE");
}
