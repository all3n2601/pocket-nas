import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  ApiException,
  cleanItems,
  getDuplicates,
  getJunk,
  getStorageSummary,
  postLogout,
  rescanIndex,
  searchFiles,
  startDuplicateScan,
} from "../api";
import { FileIcon } from "../art/FileIcon";
import { Icon } from "../art/Icon";
import { EmptyFolder } from "../art/Illustrations";
import { AppShell } from "../components/AppShell";
import { fileKind } from "../fileKind";
import { Skeleton } from "../ui/Skeleton";
import type { CleanResult, DuplicateReport, JunkGroup, SearchResult, StorageSummary } from "../types";
import { dateYearsAgo, formatBytes, navigate, timeAgo } from "../utils";
import { groupsFullySelected, isInside, itemKey, parseKey, selectAllButNewest, sumBytes, withoutNested, type Key } from "./housekeeping/selection";
import "./housekeeping.css";

type Props = { onLogout: () => void; pollMs?: number };
type TabId = "overview" | "duplicates" | "large" | "old" | "junk";

const TABS: { id: TabId; label: string }[] = [
  { id: "overview", label: "Overview" },
  { id: "duplicates", label: "Duplicates" },
  { id: "large", label: "Large files" },
  { id: "old", label: "Old files" },
  { id: "junk", label: "Junk" },
];

const KIND_LABELS: Record<string, string> = {
  video: "Videos",
  image: "Images",
  audio: "Audio",
  doc: "Documents",
  sheet: "Spreadsheets",
  archive: "Archives",
  code: "Code",
  other: "Other",
};

const LARGE_SIZES = [
  { value: 10 * 1024 * 1024, label: "10 MB" },
  { value: 100 * 1024 * 1024, label: "100 MB" },
  { value: 1024 * 1024 * 1024, label: "1 GB" },
];
const OLD_YEARS = [1, 2, 5];

function message(err: unknown, fallback: string): string {
  return err instanceof ApiException ? err.message : fallback;
}

function plural(n: number, word: string): string {
  return `${n} ${word}${n === 1 ? "" : "s"}`;
}

function parentOf(path: string): string {
  const slash = path.lastIndexOf("/");
  return slash < 0 ? "" : path.slice(0, slash);
}

function whereIs(shareName: string, path: string): string {
  const folder = parentOf(path);
  return folder ? `${shareName} / ${folder}` : shareName;
}

type Listing = { results: SearchResult[]; hasMore: boolean };

export function Housekeeping({ onLogout, pollMs = 1500 }: Props) {
  const [tab, setTab] = useState<TabId>("overview");
  const [error, setError] = useState("");
  const [selected, setSelected] = useState<Set<Key>>(new Set());
  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const [outcome, setOutcome] = useState<CleanResult | null>(null);

  const [summary, setSummary] = useState<StorageSummary | null>(null);
  const [dup, setDup] = useState<DuplicateReport | null>(null);
  const [junk, setJunk] = useState<JunkGroup[] | null>(null);
  const [largeMin, setLargeMin] = useState(LARGE_SIZES[1].value);
  const [large, setLarge] = useState<Listing | null>(null);
  const [oldYears, setOldYears] = useState(1);
  const [old, setOld] = useState<Listing | null>(null);
  const poll = useRef<number | undefined>(undefined);
  const mounted = useRef(true);
  const largeRequest = useRef(0);
  const oldRequest = useRef(0);

  const fail = useCallback((err: unknown, fallback: string) => setError(message(err, fallback)), []);

  const loadDuplicates = useCallback(async () => {
    window.clearTimeout(poll.current);
    try {
      const report = await getDuplicates();
      if (!mounted.current) return;
      setDup(report);
      if (report.scanning) poll.current = window.setTimeout(() => void loadDuplicates(), pollMs);
    } catch (err) {
      fail(err, "Could not load duplicates.");
    }
  }, [pollMs, fail]);

  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
      window.clearTimeout(poll.current);
    };
  }, []);

  // Each tab loads when it opens. The overview is read fresh every time.
  useEffect(() => {
    setError("");
    window.clearTimeout(poll.current);
    if (tab === "overview") {
      getStorageSummary().then(setSummary, (err) => fail(err, "Could not load the overview."));
    } else if (tab === "duplicates") {
      void loadDuplicates();
    } else if (tab === "junk") {
      getJunk().then((r) => setJunk(r.groups), (err) => fail(err, "Could not look for junk."));
    }
  }, [tab, loadDuplicates, fail]);

  useEffect(() => {
    if (tab !== "large") return;
    const id = ++largeRequest.current;
    setLarge(null);
    setSelected(new Set());
    setConfirming(false);
    searchFiles({ sort: "size", minSize: largeMin }).then(
      (r) => id === largeRequest.current && setLarge({ results: r.results, hasMore: r.has_more }),
      (err) => id === largeRequest.current && fail(err, "Could not list large files."),
    );
  }, [tab, largeMin, fail]);

  useEffect(() => {
    if (tab !== "old") return;
    const id = ++oldRequest.current;
    setOld(null);
    setSelected(new Set());
    setConfirming(false);
    searchFiles({ sort: "oldest", before: dateYearsAgo(oldYears) }).then(
      (r) => id === oldRequest.current && setOld({ results: r.results, hasMore: r.has_more }),
      (err) => id === oldRequest.current && fail(err, "Could not list old files."),
    );
  }, [tab, oldYears, fail]);

  function changeTab(next: TabId) {
    setTab(next);
    setSelected(new Set());
    setConfirming(false);
  }

  function toggle(key: Key) {
    setConfirming(false);
    setSelected((cur) => {
      const next = new Set(cur);
      if (next.has(key)) next.delete(key);
      else next.add(key);
      return next;
    });
  }

  function selectMany(keys: Key[], on: boolean) {
    setConfirming(false);
    setSelected((cur) => {
      const next = new Set(cur);
      for (const key of keys) {
        if (on) next.add(key);
        else next.delete(key);
      }
      return next;
    });
  }

  async function startScan() {
    setError("");
    setSelected(new Set());
    setConfirming(false);
    try {
      await startDuplicateScan();
      await loadDuplicates();
    } catch (err) {
      fail(err, "Could not start the scan.");
    }
  }

  // Sizes of everything listed on this tab, to total up a selection.
  const sizes = useMemo(() => {
    const map = new Map<Key, number>();
    if (tab === "duplicates") for (const g of dup?.groups ?? []) for (const f of g.files) map.set(itemKey(f.share_id, f.path), g.size);
    if (tab === "large") for (const r of large?.results ?? []) map.set(itemKey(r.share_id, r.path), r.size);
    if (tab === "old") for (const r of old?.results ?? []) map.set(itemKey(r.share_id, r.path), r.size);
    if (tab === "junk") for (const g of junk ?? []) for (const i of g.items) map.set(itemKey(i.share_id, i.path), i.size);
    return map;
  }, [tab, dup, large, old, junk]);

  const allCopies = tab === "duplicates" ? groupsFullySelected(dup?.groups ?? [], selected) : [];

  // Folders from the system-clutter group (like __MACOSX) are junk with their contents.
  const wholeFolders = useMemo(() => {
    const keys = new Set<Key>();
    for (const g of junk ?? []) if (g.id === "os-junk") for (const i of g.items) if (i.is_dir) keys.add(itemKey(i.share_id, i.path));
    return keys;
  }, [junk]);

  async function moveToTrash() {
    // Only what is on screen right now, whatever happened to the lists since it was ticked.
    const visible = new Set(sizes.keys());
    const ticked = new Set([...selected].filter((key) => visible.has(key)));
    if (tab === "duplicates" && groupsFullySelected(dup?.groups ?? [], ticked).length > 0) {
      setError("That would trash every copy of a file. Keep at least one copy of each.");
      setConfirming(false);
      return;
    }
    const keys = [...withoutNested(ticked)];
    if (keys.length === 0) {
      setSelected(new Set());
      setConfirming(false);
      return;
    }
    setBusy(true);
    setError("");
    setConfirming(false);
    try {
      const result = await cleanItems(
        keys.map((key) => {
          const item = parseKey(key);
          return wholeFolders.has(key) ? { ...item, allow_non_empty: true } : item;
        }),
      );
      const failed = new Set(result.failed.map((f) => itemKey(f.share_id, f.path)));
      const sent = new Set(keys.filter((k) => !failed.has(k)));
      // A folder that moved took everything inside it along.
      const gone = (key: Key) => sent.has(key) || [...sent].some((folder) => isInside(key, folder));
      setOutcome(result);
      setSelected(new Set());
      // The index trails the disk by a few seconds, so drop what moved instead of asking again.
      setDup((cur) => (cur ? pruneDuplicates(cur, gone) : cur));
      setJunk((cur) => (cur ? pruneJunk(cur, gone) : cur));
      setLarge((cur) => (cur ? pruneListing(cur, gone) : cur));
      setOld((cur) => (cur ? pruneListing(cur, gone) : cur));
    } catch (err) {
      fail(err, "Could not move the items to the trash.");
    } finally {
      setBusy(false);
    }
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  const count = selected.size;
  const selectedBytes = sumBytes(sizes, selected);

  return (
    <AppShell shares={[]} onSelectShare={() => {}} currentPath="/housekeeping" onLogout={() => void handleLogout()}>
      <header className="page-header reveal">
        <span className="eyebrow">Storage health</span>
        <h1>Tidy up</h1>
        <p className="muted">See where space goes and move what you don't need to the trash. You can restore anything for 30 days.</p>
      </header>

      <div className="hk-tabs" role="tablist" aria-label="Tidy up">
        {TABS.map((t) => (
          <button key={t.id} type="button" role="tab" aria-selected={tab === t.id} className={tab === t.id ? "on" : ""} onClick={() => changeTab(t.id)}>
            {t.label}
          </button>
        ))}
      </div>

      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
      {allCopies.length > 0 && (
        <p className="error" role="alert">
          You have ticked every copy of {plural(allCopies.length, "file")}. Keep at least one copy of each.
        </p>
      )}
      {outcome && (
        <div className="hk-outcome" role="status">
          <p className="notice">
            <Icon name="check" size={16} /> Moved {plural(outcome.trashed, "item")} to the trash.{" "}
            <button type="button" className="ghost" onClick={() => navigate("/trash")}>
              Open trash
            </button>
          </p>
          {outcome.failed.length > 0 && (
            <div className="error">
              <p>Could not move {plural(outcome.failed.length, "item")}:</p>
              <ul>
                {outcome.failed.map((f) => (
                  <li key={`${f.share_id}:${f.path}`}>
                    {f.path}: {f.error}
                  </li>
                ))}
              </ul>
            </div>
          )}
        </div>
      )}

      {tab === "overview" && (
        <Overview
          summary={summary}
          onScan={() =>
            void rescanIndex().then(
              () => getStorageSummary().then(setSummary, (err) => fail(err, "Could not load the overview.")),
              (err) => fail(err, "Could not scan."),
            )
          }
        />
      )}
      {tab === "duplicates" && (
        <Duplicates
          report={dup}
          selected={selected}
          onToggle={toggle}
          onSelectAllButNewest={() => selectMany([...selectAllButNewest(dup?.groups ?? [])], true)}
          onClear={() => setSelected(new Set())}
          onScan={() => void startScan()}
        />
      )}
      {tab === "large" && (
        <section>
          <label className="hk-filter">
            <span className="small muted">At least</span>
            <select value={largeMin} onChange={(e) => setLargeMin(Number(e.target.value))}>
              {LARGE_SIZES.map((s) => (
                <option key={s.value} value={s.value}>
                  {s.label}
                </option>
              ))}
            </select>
          </label>
          <FileList listing={large} selected={selected} onToggle={toggle} empty="No files this large." />
        </section>
      )}
      {tab === "old" && (
        <section>
          <label className="hk-filter">
            <span className="small muted">Older than</span>
            <select value={oldYears} onChange={(e) => setOldYears(Number(e.target.value))}>
              {OLD_YEARS.map((y) => (
                <option key={y} value={y}>
                  {plural(y, "year")}
                </option>
              ))}
            </select>
          </label>
          <FileList listing={old} selected={selected} onToggle={toggle} empty="Nothing that old." />
        </section>
      )}
      {tab === "junk" && <Junk groups={junk} selected={selected} onToggle={toggle} onSelectGroup={(keys, on) => selectMany(keys, on)} />}

      {count > 0 && (
        <div className="hk-bar" role="region" aria-label="Selection">
          <span className="hk-bar-total">
            {plural(count, "item")} selected · {formatBytes(selectedBytes)}
          </span>
          {confirming ? (
            <span className="hk-confirm" role="group" aria-label="Confirm moving to the trash">
              <span>They stay in the trash for 30 days.</span>
              <button type="button" className="danger" disabled={busy} onClick={() => void moveToTrash()}>
                Yes, move to trash
              </button>
              <button type="button" className="ghost" onClick={() => setConfirming(false)}>
                Cancel
              </button>
            </span>
          ) : (
            <span className="hk-actions">
              <button type="button" className="ghost" onClick={() => setSelected(new Set())}>
                Clear
              </button>
              <button type="button" className="danger" disabled={busy || allCopies.length > 0} onClick={() => setConfirming(true)}>
                <Icon name="trash" size={16} /> Move {plural(count, "item")} to trash
              </button>
            </span>
          )}
        </div>
      )}
    </AppShell>
  );
}

function pruneDuplicates(report: DuplicateReport, gone: (key: Key) => boolean): DuplicateReport {
  const groups = report.groups
    .map((g) => {
      const files = g.files.filter((f) => !gone(itemKey(f.share_id, f.path)));
      return { ...g, files, wasted: g.size * (files.length - 1) };
    })
    .filter((g) => g.files.length > 1);
  return { ...report, groups, wasted_bytes: groups.reduce((sum, g) => sum + g.wasted, 0) };
}

function pruneJunk(groups: JunkGroup[], gone: (key: Key) => boolean): JunkGroup[] {
  return groups
    .map((g) => {
      const items = g.items.filter((i) => !gone(itemKey(i.share_id, i.path)));
      return { ...g, items, total_bytes: items.reduce((sum, i) => sum + i.size, 0) };
    })
    .filter((g) => g.items.length > 0);
}

function pruneListing(listing: Listing, gone: (key: Key) => boolean): Listing {
  return { ...listing, results: listing.results.filter((r) => !gone(itemKey(r.share_id, r.path))) };
}

function Rows() {
  return (
    <div className="hk-list card" aria-busy="true">
      {[0, 1, 2].map((n) => (
        <div key={n} className="hk-row">
          <Skeleton width="32px" height="32px" radius="8px" />
          <Skeleton width="45%" height="1rem" />
        </div>
      ))}
    </div>
  );
}

function Empty({ text }: { text: string }) {
  return (
    <div className="empty-state">
      <EmptyFolder />
      <p>{text}</p>
    </div>
  );
}

function Overview({ summary, onScan }: { summary: StorageSummary | null; onScan: () => void }) {
  if (!summary) return <Rows />;
  if (summary.files === 0) {
    return (
      <div className="empty-state">
        <EmptyFolder />
        <p>Nothing indexed yet.</p>
        <button type="button" className="primary" onClick={onScan}>
          Scan now
        </button>
      </div>
    );
  }
  const biggest = Math.max(1, ...summary.by_kind.map((k) => k.bytes));
  return (
    <div className="hk-overview">
      <p className="hk-total" data-testid="hk-total">
        <strong>{formatBytes(summary.bytes)}</strong> in {plural(summary.files, "file")}
      </p>
      <ul className="hk-kinds card">
        {summary.by_kind.map((k) => (
          <li key={k.kind}>
            <span className="hk-kind">{KIND_LABELS[k.kind] ?? k.kind}</span>
            <span className="hk-meter" aria-hidden="true">
              <span style={{ width: `${Math.max(2, Math.round((k.bytes / biggest) * 100))}%` }} />
            </span>
            <span className="num small">{formatBytes(k.bytes)}</span>
          </li>
        ))}
      </ul>
      {summary.shares.map((share) =>
        share.folders.length === 0 ? null : (
          <section key={share.share_id}>
            <h2>{share.share_name}: biggest folders</h2>
            <ul className="hk-kinds card">
              {share.folders.map((f) => (
                <li key={f.name}>
                  <span className="hk-kind trunc">{f.name}</span>
                  <span className="hk-meter" aria-hidden="true">
                    <span style={{ width: `${Math.max(2, Math.round((f.bytes / Math.max(1, share.folders[0].bytes)) * 100))}%` }} />
                  </span>
                  <span className="num small">
                    {formatBytes(f.bytes)} · {plural(f.files, "file")}
                  </span>
                </li>
              ))}
            </ul>
          </section>
        ),
      )}
    </div>
  );
}

type SelectProps = { selected: Set<Key>; onToggle: (key: Key) => void };

function Duplicates({
  report,
  selected,
  onToggle,
  onSelectAllButNewest,
  onClear,
  onScan,
}: SelectProps & { report: DuplicateReport | null; onSelectAllButNewest: () => void; onClear: () => void; onScan: () => void }) {
  if (!report) return <Rows />;
  // After a server restart the scan time is gone but the groups are still there.
  const scanned = report.scanned_at !== null || report.groups.length > 0;
  const hasGroups = report.groups.length > 0 && !report.scanning;
  return (
    <section>
      <div className="hk-dup-head">
        <p className="muted">
          {report.scanning
            ? report.total === 0
              ? "Preparing…"
              : `Hashing ${report.done} of ${report.total} files…`
            : scanned
              ? `${plural(report.groups.length, "group")} of identical files · ${formatBytes(report.wasted_bytes)} wasted`
              : "Look for files that are exactly the same."}
        </p>
        <span className="hk-actions">
          {hasGroups && (
            <>
              <button type="button" onClick={onSelectAllButNewest}>
                Select all but the newest
              </button>
              <button type="button" className="ghost" onClick={onClear}>
                Clear
              </button>
            </>
          )}
          <button type="button" className="primary" disabled={report.scanning} onClick={onScan}>
            {scanned ? "Scan again" : "Find duplicates"}
          </button>
        </span>
      </div>
      {scanned && !report.scanning && report.groups.length === 0 && <Empty text="No duplicate files found." />}
      {/* While a scan runs the old groups may be about to change, so they are not offered. */}
      {!report.scanning &&
        report.groups.map((group) => (
          <div key={group.files.map((f) => itemKey(f.share_id, f.path)).join("|")} className="hk-group card">
            <p className="hk-group-head small muted">
              {formatBytes(group.size)} × {group.files.length} copies · {formatBytes(group.wasted)} wasted
            </p>
            <ul className="hk-list">
              {group.files.map((f, i) => {
                const key = itemKey(f.share_id, f.path);
                const where = whereIs(f.share_name, f.path);
                return (
                  <li key={key} className="hk-row">
                    <input type="checkbox" aria-label={`Select ${f.name}, ${where}`} checked={selected.has(key)} onChange={() => onToggle(key)} />
                    <FileIcon kind={fileKind(f.name, false)} size={28} />
                    <span className="hk-copy">
                      <strong className="trunc" title={f.name}>
                        {f.name}
                      </strong>
                      <span className="small muted trunc">{where}</span>
                    </span>
                    <span className="small muted num">
                      {i === 0 && <span className="chip">Newest</span>} {timeAgo(f.modified_at)}
                    </span>
                  </li>
                );
              })}
            </ul>
          </div>
        ))}
    </section>
  );
}

function FileList({ listing, selected, onToggle, empty }: SelectProps & { listing: Listing | null; empty: string }) {
  if (!listing) return <Rows />;
  if (listing.results.length === 0) return <Empty text={empty} />;
  return (
    <>
      <ul className="hk-list card">
        {listing.results.map((r) => {
          const key = itemKey(r.share_id, r.path);
          return (
            <li key={key} className="hk-row">
              <input type="checkbox" aria-label={`Select ${r.name}`} checked={selected.has(key)} onChange={() => onToggle(key)} />
              <FileIcon kind={fileKind(r.name, r.is_dir)} size={28} />
              <span className="hk-copy">
                <strong className="trunc" title={r.name}>
                  {r.name}
                </strong>
                <span className="small muted trunc">{whereIs(r.share_name, r.path)}</span>
              </span>
              <span className="small muted num">
                {formatBytes(r.size)} · {timeAgo(r.modified_at)}
              </span>
            </li>
          );
        })}
      </ul>
      {listing.hasMore && <p className="small muted">Showing the first {listing.results.length}. Move some, then reopen for more.</p>}
    </>
  );
}

function Junk({ groups, selected, onToggle, onSelectGroup }: SelectProps & { groups: JunkGroup[] | null; onSelectGroup: (keys: Key[], on: boolean) => void }) {
  if (!groups) return <Rows />;
  if (groups.length === 0) return <Empty text="No junk found. Nice and tidy." />;
  return (
    <>
      {groups.map((group) => {
        const keys = group.items.map((i) => itemKey(i.share_id, i.path));
        return (
          <section key={group.id} className="hk-group card">
            <div className="hk-group-title">
              <div>
                <h2>{group.label}</h2>
                <p className="small muted">
                  {group.description} {plural(group.items.length, "item")} · {formatBytes(group.total_bytes)}
                </p>
              </div>
              <button type="button" aria-label={`Select all in ${group.label}`} onClick={() => onSelectGroup(keys, true)}>
                Select all
              </button>
            </div>
            <ul className="hk-list">
              {group.items.map((item) => {
                const key = itemKey(item.share_id, item.path);
                return (
                  <li key={key} className="hk-row">
                    <input type="checkbox" aria-label={`Select ${item.name}`} checked={selected.has(key)} onChange={() => onToggle(key)} />
                    <FileIcon kind={fileKind(item.name, item.is_dir)} size={28} />
                    <span className="hk-copy">
                      <strong className="trunc" title={item.name}>
                        {item.name}
                      </strong>
                      <span className="small muted trunc">{whereIs(item.share_name, item.path)}</span>
                    </span>
                    <span className="small muted num">{item.is_dir ? "Folder" : formatBytes(item.size)}</span>
                  </li>
                );
              })}
            </ul>
            {group.truncated && <p className="small muted">Showing the first {group.items.length}. Clean these, then look again for more.</p>}
          </section>
        );
      })}
    </>
  );
}
