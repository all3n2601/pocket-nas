import { useCallback, useEffect, useRef, useState } from "react";
import { ApiException, getIndexStatus, postLogout, rescanIndex, searchFiles } from "../api";
import { FileIcon } from "../art/FileIcon";
import { Icon } from "../art/Icon";
import { EmptyFolder } from "../art/Illustrations";
import { AppShell } from "../components/AppShell";
import { fileKind } from "../fileKind";
import { Skeleton } from "../ui/Skeleton";
import type { IndexStatus, SearchResult } from "../types";
import { dateFilterToAfter, formatBytes, highlightParts, navigate, timeAgo, type DateFilter } from "../utils";
import "./search.css";

type Props = { onLogout: () => void };

const KINDS = [
  { value: "all", label: "All" },
  { value: "folder", label: "Folders" },
  { value: "image", label: "Images" },
  { value: "video", label: "Videos" },
  { value: "audio", label: "Audio" },
  { value: "doc", label: "Docs" },
  { value: "sheet", label: "Sheets" },
  { value: "archive", label: "Archives" },
  { value: "code", label: "Code" },
] as const;

const DATES: { value: DateFilter; label: string }[] = [
  { value: "any", label: "Any time" },
  { value: "today", label: "Today" },
  { value: "week", label: "Past week" },
  { value: "month", label: "Past month" },
  { value: "year", label: "Past year" },
];

const DEBOUNCE_MS = 250;

function readQuery(): string {
  return new URLSearchParams(window.location.search).get("q") ?? "";
}

function message(err: unknown, fallback: string): string {
  return err instanceof ApiException ? err.message : fallback;
}

function parentOf(path: string): string {
  const slash = path.lastIndexOf("/");
  return slash < 0 ? "" : path.slice(0, slash);
}

function openResult(result: SearchResult): void {
  const folder = result.is_dir ? result.path : parentOf(result.path);
  const params = new URLSearchParams({ share: String(result.share_id) });
  if (folder) params.set("path", folder);
  navigate(`/files?${params}`);
}

function Snippet({ text }: { text: string }) {
  return (
    <span className="sr-snippet">
      {highlightParts(text).map((part, i) => (part.match ? <mark key={i}>{part.text}</mark> : <span key={i}>{part.text}</span>))}
    </span>
  );
}

export function Search({ onLogout }: Props) {
  const [q, setQ] = useState(readQuery);
  const [type, setType] = useState<string>("all");
  const [date, setDate] = useState<DateFilter>("any");
  const [results, setResults] = useState<SearchResult[] | null>(null);
  const [hasMore, setHasMore] = useState(false);
  const [error, setError] = useState("");
  const [status, setStatus] = useState<IndexStatus | null>(null);
  const [rescanning, setRescanning] = useState(false);
  const [refresh, setRefresh] = useState(0);
  const [loadingMore, setLoadingMore] = useState(false);
  const firstRun = useRef(true);
  const latest = useRef(0);

  useEffect(() => {
    const url = q ? `/search?q=${encodeURIComponent(q)}` : "/search";
    window.history.replaceState(null, "", url);
  }, [q]);

  useEffect(() => {
    getIndexStatus().then(setStatus, () => undefined);
  }, []);

  useEffect(() => {
    const delay = firstRun.current ? 0 : DEBOUNCE_MS;
    firstRun.current = false;
    const id = ++latest.current;
    const timer = setTimeout(async () => {
      try {
        const page = await searchFiles({ q, type, after: dateFilterToAfter(date), offset: 0 });
        if (id !== latest.current) return;
        setResults(page.results);
        setHasMore(page.has_more);
        setError("");
      } catch (err) {
        if (id !== latest.current) return;
        setResults([]);
        setHasMore(false);
        setError(message(err, "Search failed."));
      }
    }, delay);
    return () => clearTimeout(timer);
  }, [q, type, date, refresh]);

  const showMore = useCallback(async () => {
    if (!results) return;
    // A newer search makes this page stale; `latest` moves on with every new search.
    const id = latest.current;
    setLoadingMore(true);
    try {
      const page = await searchFiles({ q, type, after: dateFilterToAfter(date), offset: results.length });
      if (id !== latest.current) return;
      setResults((cur) => [...(cur ?? []), ...page.results]);
      setHasMore(page.has_more);
    } catch (err) {
      if (id === latest.current) setError(message(err, "Could not load more."));
    } finally {
      setLoadingMore(false);
    }
  }, [q, type, date, results]);

  async function rescan() {
    setRescanning(true);
    try {
      setStatus(await rescanIndex());
      setRefresh((n) => n + 1);
    } catch (err) {
      setError(message(err, "Could not rescan."));
    } finally {
      setRescanning(false);
    }
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  const recent = q.trim() === "";

  return (
    <AppShell shares={[]} onSelectShare={() => {}} currentPath="/search" onLogout={() => void handleLogout()}>
      <header className="page-header reveal">
        <span className="eyebrow">Index</span>
        <h1>Search</h1>
        <p className="muted">{recent ? "Recent files" : "Names and the text inside files"}</p>
      </header>

      <div className="sr-box">
        <Icon name="search" size={18} />
        <input
          type="text"
          role="searchbox"
          aria-label="Search files"
          placeholder="Search your files"
          value={q}
          autoFocus
          onChange={(e) => setQ(e.target.value)}
        />
      </div>

      <div className="sr-filters">
        <div className="sr-chips" role="group" aria-label="Type">
          {KINDS.map((k) => (
            <button key={k.value} type="button" className={type === k.value ? "on" : ""} aria-pressed={type === k.value} onClick={() => setType(k.value)}>
              {k.label}
            </button>
          ))}
        </div>
        <label className="sr-date">
          <span className="small muted">Modified</span>
          <select value={date} onChange={(e) => setDate(e.target.value as DateFilter)}>
            {DATES.map((d) => (
              <option key={d.value} value={d.value}>
                {d.label}
              </option>
            ))}
          </select>
        </label>
      </div>

      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}

      {results === null ? (
        <div className="sr-list card" aria-busy="true">
          {[0, 1, 2].map((n) => (
            <div key={n} className="sr-item">
              <Skeleton width="32px" height="32px" radius="8px" />
              <Skeleton width="45%" height="1rem" />
            </div>
          ))}
        </div>
      ) : results.length === 0 && !error ? (
        <div className="empty-state">
          <EmptyFolder />
          {recent ? (
            <>
              <p>Nothing here yet.</p>
              <p className="small">
                Recent files appear here once a folder is shared and has been scanned. Add a folder in Settings, or try
                the sample files from Home.
              </p>
              <div className="row">
                <button type="button" className="primary" onClick={() => navigate("/home")}>
                  Go to Home
                </button>
                <button type="button" className="ghost" onClick={() => navigate("/settings?section=folders")}>
                  Open folder settings
                </button>
              </div>
            </>
          ) : (
            <>
              <p>No files match “{q.trim()}”.</p>
              <p className="small">
                Try fewer or shorter words. Search finds names and the text inside notes, and does not read PDFs yet.
              </p>
              <button type="button" className="ghost" onClick={() => setQ("")}>
                Clear search
              </button>
            </>
          )}
        </div>
      ) : (
        <>
          <p className="small muted sr-count" aria-live="polite">
            {results.length}
            {hasMore ? "+" : ""} {results.length === 1 && !hasMore ? "result" : "results"}
          </p>
          <ul className="sr-list card">
            {results.map((r) => {
              const folder = parentOf(r.path);
              const where = folder ? `${r.share_name} / ${folder}` : r.share_name;
              return (
                <li key={`${r.share_id}:${r.path}`} className="sr-item">
                  <button type="button" className="sr-row" onClick={() => openResult(r)}>
                    <FileIcon kind={fileKind(r.name, r.is_dir)} size={32} />
                    <span className="sr-copy">
                      <strong className="trunc" title={r.name}>
                        {r.name}
                      </strong>
                      <span className="small muted trunc">{where}</span>
                      {r.snippet && <Snippet text={r.snippet} />}
                      <span className="small muted num">
                        {r.is_dir ? "Folder" : formatBytes(r.size)} · {timeAgo(r.modified_at)}
                      </span>
                    </span>
                  </button>
                </li>
              );
            })}
          </ul>
          {hasMore && (
            <button type="button" className="sr-more" disabled={loadingMore} onClick={() => void showMore()}>
              Show more
            </button>
          )}
        </>
      )}

      <footer className="sr-foot small muted">
        {status ? (
          <span>
            Indexed {status.files.toLocaleString("en-US")} files
            {status.scanned_at ? ` · updated ${timeAgo(status.scanned_at)}` : " · not scanned yet"}
          </span>
        ) : (
          <span>&nbsp;</span>
        )}
        <button type="button" className="ghost" disabled={rescanning || status?.scanning} onClick={() => void rescan()}>
          {rescanning ? "Scanning…" : "Rescan now"}
        </button>
      </footer>
    </AppShell>
  );
}
