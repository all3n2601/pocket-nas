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
import { Icon } from "../art/Icon";
import { AppShell } from "../components/AppShell";
import type { DuplicateReport, JunkGroup, StorageSummary } from "../types";
import { dateYearsAgo, formatBytes, navigate } from "../utils";
import { Breakdown } from "./housekeeping/Breakdown";
import { CategoryCards, type CardData } from "./housekeeping/Cards";
import type { CategoryId } from "./housekeeping/categories";
import { plural } from "./housekeeping/format";
import { Hero, type HeroState } from "./housekeeping/Hero";
import type { ConfirmInfo, Listing, Outcome } from "./housekeeping/model";
import { LARGE_SIZES, ReviewPanel } from "./housekeeping/ReviewPanel";
import { groupsFullySelected, isInside, itemKey, parseKey, selectAllButNewest, sumBytes, withoutNested, type Key } from "./housekeeping/selection";
import "./housekeeping.css";

type Props = { onLogout: () => void; pollMs?: number };

function message(err: unknown, fallback: string): string {
  return err instanceof ApiException ? err.message : fallback;
}

export function Housekeeping({ onLogout, pollMs = 1500 }: Props) {
  const [open, setOpen] = useState<CategoryId | null>(null);
  const [error, setError] = useState("");
  const [summaryFailed, setSummaryFailed] = useState(false);
  const [selected, setSelected] = useState<Set<Key>>(new Set());
  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const [outcome, setOutcome] = useState<Outcome | null>(null);
  const [banner, setBanner] = useState<Outcome | null>(null);
  const [freedTotal, setFreedTotal] = useState(0);

  const [summary, setSummary] = useState<StorageSummary | null>(null);
  const [dup, setDup] = useState<DuplicateReport | null>(null);
  const [junk, setJunk] = useState<JunkGroup[] | null>(null);
  const [largeMin, setLargeMin] = useState(LARGE_SIZES[1].value);
  const [large, setLarge] = useState<Listing | null>(null);
  const [oldYears, setOldYears] = useState(1);
  const [old, setOld] = useState<Listing | null>(null);
  // Bumped whenever the index has been refreshed, so the lists load again.
  const [reload, setReload] = useState(0);

  const poll = useRef<number | undefined>(undefined);
  const mounted = useRef(true);
  const scanRequested = useRef(false);
  const largeRequest = useRef(0);
  const oldRequest = useRef(0);

  const fail = useCallback((err: unknown, fallback: string) => setError(message(err, fallback)), []);

  const loadSummary = useCallback(() => {
    setSummaryFailed(false);
    return getStorageSummary().then(
      (s) => mounted.current && setSummary(s),
      (err) => {
        setSummaryFailed(true);
        fail(err, "Could not load the overview.");
      },
    );
  }, [fail]);

  const loadJunk = useCallback(
    () => getJunk().then((r) => mounted.current && setJunk(r.groups), (err) => fail(err, "Could not look for junk.")),
    [fail],
  );

  const loadDuplicates = useCallback(async () => {
    window.clearTimeout(poll.current);
    try {
      const report = await getDuplicates();
      if (!mounted.current) return;
      setDup(report);
      if (report.scanning) {
        poll.current = window.setTimeout(() => void loadDuplicates(), pollMs);
      } else if (scanRequested.current) {
        // The scan refreshed the file index, so everything else may have changed too.
        scanRequested.current = false;
        void loadSummary();
        void loadJunk();
        setReload((n) => n + 1);
      }
    } catch (err) {
      fail(err, "Could not load duplicates.");
    }
  }, [pollMs, fail, loadSummary, loadJunk]);

  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
      window.clearTimeout(poll.current);
    };
  }, []);

  const loadAll = useCallback(
    (refreshLists = true) => {
      setError("");
      void loadSummary();
      void loadJunk();
      void loadDuplicates();
      if (refreshLists) setReload((n) => n + 1);
    },
    [loadSummary, loadJunk, loadDuplicates],
  );

  useEffect(() => {
    loadAll(false);
    // Only on first show; later refreshes are explicit.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    const id = ++largeRequest.current;
    setLarge(null);
    setSelected(new Set());
    setConfirming(false);
    searchFiles({ sort: "size", minSize: largeMin }).then(
      (r) => id === largeRequest.current && setLarge({ results: r.results, hasMore: r.has_more }),
      (err) => id === largeRequest.current && fail(err, "Could not list large files."),
    );
  }, [largeMin, reload, fail]);

  useEffect(() => {
    const id = ++oldRequest.current;
    setOld(null);
    setSelected(new Set());
    setConfirming(false);
    searchFiles({ sort: "oldest", before: dateYearsAgo(oldYears) }).then(
      (r) => id === oldRequest.current && setOld({ results: r.results, hasMore: r.has_more }),
      (err) => id === oldRequest.current && fail(err, "Could not list old files."),
    );
  }, [oldYears, reload, fail]);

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
    setBanner(null);
    setSelected(new Set());
    setConfirming(false);
    scanRequested.current = true;
    try {
      await startDuplicateScan();
      await loadDuplicates();
    } catch (err) {
      scanRequested.current = false;
      fail(err, "Could not start the scan.");
    }
  }

  function indexScan() {
    setError("");
    void rescanIndex().then(() => loadAll(), (err) => fail(err, "Could not scan."));
  }

  function openCategory(id: CategoryId) {
    setError("");
    setBanner(null);
    setSelected(new Set());
    setConfirming(false);
    setOutcome(null);
    setOpen(id);
  }

  function closePanel() {
    if (outcome && outcome.trashed > 0) setBanner(outcome);
    setOpen(null);
    setSelected(new Set());
    setConfirming(false);
    setOutcome(null);
  }

  // What is listed in the open category: size, name and kind of each, to total up a selection.
  const listed = useMemo(() => {
    const sizes = new Map<Key, number>();
    const names = new Map<Key, string>();
    const add = (key: Key, size: number, name: string) => {
      sizes.set(key, size);
      names.set(key, name);
    };
    if (open === "duplicates") for (const g of dup?.groups ?? []) for (const f of g.files) add(itemKey(f.share_id, f.path), g.size, f.name);
    if (open === "large") for (const r of large?.results ?? []) add(itemKey(r.share_id, r.path), r.size, r.name);
    if (open === "old") for (const r of old?.results ?? []) add(itemKey(r.share_id, r.path), r.size, r.name);
    if (open === "junk") for (const g of junk ?? []) for (const i of g.items) add(itemKey(i.share_id, i.path), i.size, i.name);
    return { sizes, names };
  }, [open, dup, large, old, junk]);
  const sizes = listed.sizes;

  const allCopies = open === "duplicates" ? groupsFullySelected(dup?.groups ?? [], selected).length : 0;

  // Folders from the system-clutter group (like __MACOSX) are junk with their contents.
  const wholeFolders = useMemo(() => {
    const keys = new Set<Key>();
    for (const g of junk ?? []) if (g.id === "os-junk") for (const i of g.items) if (i.is_dir) keys.add(itemKey(i.share_id, i.path));
    return keys;
  }, [junk]);

  const visibleSelection = () => new Set([...selected].filter((key) => sizes.has(key)));
  const selectedBytes = sumBytes(sizes, selected);

  const confirm: ConfirmInfo | null = confirming
    ? (() => {
        const ticked = [...visibleSelection()];
        return {
          count: ticked.length,
          bytes: sumBytes(sizes, new Set(ticked)),
          names: ticked.map((k) => listed.names.get(k) ?? k),
          folders: ticked.filter((k) => wholeFolders.has(k)).map((k) => listed.names.get(k) ?? k),
        };
      })()
    : null;

  function askMove() {
    // Only what is on screen right now, whatever happened to the lists since it was ticked.
    const ticked = visibleSelection();
    if (open === "duplicates" && groupsFullySelected(dup?.groups ?? [], ticked).length > 0) {
      setError("That would trash every copy of a file. Keep at least one copy of each.");
      return;
    }
    if (ticked.size === 0) {
      setSelected(new Set());
      return;
    }
    setError("");
    setConfirming(true);
  }

  async function moveToTrash() {
    const ticked = visibleSelection();
    const keys = [...withoutNested(ticked)];
    if (keys.length === 0) {
      setSelected(new Set());
      setConfirming(false);
      return;
    }
    setBusy(true);
    setError("");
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
      const freed = [...sizes].reduce((sum, [key, size]) => (gone(key) ? sum + size : sum), 0);
      setOutcome({ trashed: result.trashed, failed: result.failed, freed });
      setFreedTotal((n) => n + freed);
      setSelected(new Set());
      // The index trails the disk by a few seconds, so drop what moved instead of asking again.
      setDup((cur) => (cur ? pruneDuplicates(cur, gone) : cur));
      setJunk((cur) => (cur ? pruneJunk(cur, gone) : cur));
      setLarge((cur) => (cur ? pruneListing(cur, gone) : cur));
      setOld((cur) => (cur ? pruneListing(cur, gone) : cur));
      setSummary((cur) => (cur ? { ...cur, bytes: Math.max(0, cur.bytes - freed) } : cur));
    } catch (err) {
      fail(err, "Could not move the items to the trash.");
    } finally {
      setBusy(false);
      setConfirming(false);
    }
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  // ---- what the page shows ----
  const dupScanned = dup !== null && (dup.scanned_at !== null || dup.groups.length > 0);
  const dupCopies = dup ? dup.groups.reduce((n, g) => n + g.files.length - 1, 0) : 0;
  const junkItems = junk ? junk.reduce((n, g) => n + g.items.length, 0) : 0;
  const junkBytes = junk ? junk.reduce((n, g) => n + g.total_bytes, 0) : 0;
  const listBytes = (l: Listing | null) => (l ? l.results.reduce((n, r) => n + r.size, 0) : 0);

  let hero: HeroState;
  if (dup?.scanning) hero = { kind: "scanning", done: dup.done, total: dup.total };
  else if (summaryFailed && !summary) hero = { kind: "failed" };
  else if (!summary || !dup) hero = { kind: "loading" };
  else if (summary.files === 0) hero = { kind: "empty-index" };
  else if (!dupScanned) hero = { kind: "idle" };
  else if (junk === null) hero = { kind: "loading" };
  else if (dup.wasted_bytes + junkBytes === 0) hero = { kind: "tidy" };
  else {
    hero = {
      kind: "ready",
      dupBytes: dup.wasted_bytes,
      junkBytes,
      dupCopies,
      junkItems,
      libraryBytes: summary.bytes,
      reviewBytes: listBytes(large) + listBytes(old),
    };
  }

  const cards: Record<CategoryId, CardData> = {
    duplicates: !dup
      ? { status: "loading" }
      : dup.scanning
        ? { status: "scanning" }
        : !dupScanned
          ? { status: "unscanned" }
          : dup.groups.length === 0
            ? { status: "empty" }
            : { status: "ready", items: dupCopies, itemWord: "extra copy", bytes: dup.wasted_bytes, more: false, note: plural(dup.groups.length, "group") },
    large: !large
      ? { status: "loading" }
      : large.results.length === 0
        ? { status: "empty" }
        : { status: "ready", items: large.results.length, itemWord: "file", bytes: listBytes(large), more: large.hasMore, note: `over ${LARGE_SIZES.find((s) => s.value === largeMin)?.label ?? formatBytes(largeMin)}` },
    old: !old
      ? { status: "loading" }
      : old.results.length === 0
        ? { status: "empty" }
        : { status: "ready", items: old.results.length, itemWord: "file", bytes: listBytes(old), more: old.hasMore, note: `older than ${plural(oldYears, "year")}` },
    junk: !junk ? { status: "loading" } : junkItems === 0 ? { status: "empty" } : { status: "ready", items: junkItems, itemWord: "item", bytes: junkBytes, more: false },
  };

  function reviewBest() {
    const dupHas = (dup?.groups.length ?? 0) > 0;
    const junkHas = junkItems > 0;
    if (dupHas && (!junkHas || (dup?.wasted_bytes ?? 0) >= junkBytes)) openCategory("duplicates");
    else if (junkHas) openCategory("junk");
    else openCategory("duplicates");
  }

  const showCards = hero.kind !== "failed" && hero.kind !== "empty-index";

  return (
    <AppShell shares={[]} onSelectShare={() => {}} currentPath="/housekeeping" onLogout={() => void handleLogout()}>
      <div className="hk-page" inert={open !== null}>
        <header className="page-header reveal">
          <span className="eyebrow">Storage health</span>
          <h1 id="hk-title" tabIndex={-1}>
            Tidy up
          </h1>
          <p className="muted">Clear duplicates, junk, and files you no longer need. Everything goes to the trash first, so you can undo it for 30 days.</p>
        </header>

        {error && !open && (
          <p className="hk-banner error" role="alert">
            <Icon name="warning" size={18} /> {error}
          </p>
        )}
        {banner && (
          <div className="hk-banner is-ok" role="status">
            <Icon name="check" size={18} />
            <span>
              Freed {formatBytes(banner.freed)} · Moved {plural(banner.trashed, "item")} to the trash.
            </span>
            <button type="button" className="ghost" onClick={() => navigate("/trash")}>
              Open trash
            </button>
            <button type="button" className="ghost hk-banner-close" aria-label="Dismiss" onClick={() => setBanner(null)}>
              <Icon name="close" size={16} />
            </button>
          </div>
        )}

        <div className="reveal" style={{ "--i": 1 } as React.CSSProperties}>
          <Hero state={hero} freed={freedTotal} onScan={() => void startScan()} onIndexScan={indexScan} onReview={reviewBest} onRetry={() => loadAll()} />
        </div>

        {showCards && <CategoryCards data={cards} libraryBytes={summary?.bytes ?? 0} onReview={openCategory} />}

        {summary && summary.files > 0 && <Breakdown summary={summary} />}
      </div>

      {open && (
        <ReviewPanel
          category={open}
          dup={dup}
          large={large}
          old={old}
          junk={junk}
          largeMin={largeMin}
          oldYears={oldYears}
          onLargeMin={setLargeMin}
          onOldYears={setOldYears}
          selected={selected}
          selectedBytes={selectedBytes}
          allKeys={[...sizes.keys()]}
          allCopies={allCopies}
          busy={busy}
          error={error}
          outcome={outcome}
          confirm={confirm}
          onToggle={toggle}
          onSelectMany={selectMany}
          onSelectNewestKept={() => selectMany([...selectAllButNewest(dup?.groups ?? [])], true)}
          onClear={() => setSelected(new Set())}
          onAskMove={askMove}
          onConfirmMove={() => void moveToTrash()}
          onCancelMove={() => setConfirming(false)}
          onKeepGoing={() => setOutcome(null)}
          onClose={closePanel}
          onOpenTrash={() => navigate("/trash")}
        />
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
