import { useEffect, useState } from "react";
import { marked } from "marked";
import DOMPurify from "dompurify";
import { api } from "./api";

marked.setOptions({ gfm: true, breaks: false });

const docCache = new Map();

export function loadDoc(path) {
  if (!docCache.has(path)) {
    const promise = api(`/api/doc?path=${encodeURIComponent(path)}`)
      .then((res) => res.content || "")
      .catch((err) => {
        docCache.delete(path);
        throw err;
      });
    docCache.set(path, promise);
  }
  return docCache.get(path);
}

export function clearDocCache() {
  docCache.clear();
}

const INLINE_EXT = /\.(pdf|png|jpe?g|gif|svg|webp)$/i;
const TEXT_EXT = /\.(md|txt)$/i;

function resolveRelative(basePath, href) {
  const baseParts = basePath.split("/").slice(0, -1);
  const clean = href.split("#")[0].split("?")[0];
  const parts = clean.startsWith("/") ? [] : [...baseParts];
  for (const segment of clean.replace(/^\/+/, "").split("/")) {
    if (!segment || segment === ".") continue;
    if (segment === "..") parts.pop();
    else parts.push(segment);
  }
  return parts.join("/");
}

const SOURCE_BLOB = "https://github.com/Klotzkette/claude-fuer-deutsches-recht/blob/main/";

export function renderMarkdown(content, path) {
  const raw = marked.parse(content || "");
  const clean = DOMPurify.sanitize(raw, { USE_PROFILES: { html: true } });
  const dom = new DOMParser().parseFromString(clean, "text/html");

  dom.querySelectorAll("a[href]").forEach((link) => {
    const href = link.getAttribute("href") || "";
    if (!href || href.startsWith("#")) return;
    if (/^(https?:)?\/\//i.test(href) || href.startsWith("mailto:")) {
      link.setAttribute("target", "_blank");
      link.setAttribute("rel", "noopener noreferrer");
      return;
    }
    const resolved = resolveRelative(path, href);
    if (!resolved) return;
    if (TEXT_EXT.test(resolved)) {
      link.setAttribute("href", `#/doc?path=${encodeURIComponent(resolved)}`);
    } else if (INLINE_EXT.test(resolved)) {
      link.setAttribute("href", `/api/raw?path=${encodeURIComponent(resolved)}`);
      link.setAttribute("target", "_blank");
      link.setAttribute("rel", "noopener noreferrer");
    } else if (/\.[a-z0-9]{1,6}$/i.test(resolved)) {
      link.setAttribute("href", `/api/file?path=${encodeURIComponent(resolved)}`);
    } else {
      link.setAttribute("href", SOURCE_BLOB + resolved);
      link.setAttribute("target", "_blank");
      link.setAttribute("rel", "noopener noreferrer");
    }
  });

  dom.querySelectorAll("img[src]").forEach((img) => {
    const src = img.getAttribute("src") || "";
    if (!src || /^(https?:)?\/\//i.test(src) || src.startsWith("data:")) return;
    img.setAttribute("src", `/api/raw?path=${encodeURIComponent(resolveRelative(path, src))}`);
    img.setAttribute("loading", "lazy");
  });

  dom.querySelectorAll("table").forEach((table) => {
    const wrap = dom.createElement("div");
    wrap.className = "md-table-wrap";
    table.parentNode.insertBefore(wrap, table);
    wrap.appendChild(table);
  });

  return dom.body.innerHTML;
}

export default function MarkdownView({ path, compact = false }) {
  const [html, setHtml] = useState("");
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    let alive = true;
    setLoading(true);
    setError("");
    loadDoc(path)
      .then((content) => {
        if (!alive) return;
        setHtml(renderMarkdown(content, path));
        setLoading(false);
      })
      .catch((err) => {
        if (!alive) return;
        setError(err.message || "Dokument konnte nicht geladen werden.");
        setLoading(false);
      });
    return () => {
      alive = false;
    };
  }, [path]);

  if (loading) {
    return (
      <div className={`md-skeleton ${compact ? "compact" : ""}`} aria-label="Dokument wird geladen">
        <span />
        <span />
        <span />
        <span />
      </div>
    );
  }
  if (error) {
    return <div className="notice notice-error">Dokument konnte nicht geladen werden: {error}</div>;
  }
  return (
    <div
      className={`md-content ${compact ? "compact" : ""}`}
      // DOMPurify bereinigt das HTML; relative Links werden auf das lokale Portal umgeschrieben.
      dangerouslySetInnerHTML={{ __html: html }}
    />
  );
}
