import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { ApiException, cleanItems, getShares, getSpace, postLogout, rescanIndex } from "../api";
import { Icon } from "../art/Icon";
import { AppShell } from "../components/AppShell";
import type { Share, SpaceCategory, SpaceFolder, SpaceItem } from "../types";
import { formatBytes, navigate } from "../utils";
import { ConfirmDialog } from "./housekeeping/ConfirmDialog";
import { plural } from "./housekeeping/format";
import { prefersReducedMotion } from "./housekeeping/hooks";
import type { ConfirmInfo } from "./housekeeping/model";
import { Pebbles } from "./space/Art";
import { BubbleMap } from "./space/BubbleMap";
import { layoutBubbles, type GroupBubble } from "./space/bubbles";
import { categoryOf, percent, type SortKey } from "./space/categories";
import { Freed, reasonFor, type Result } from "./space/Freed";
import { Head } from "./space/Head";
import { HoverCard } from "./space/HoverCard";
import { Hint } from "./space/Hint";
import { pruneFolder } from "./space/prune";
import { chunk, coveredBy, EMPTY, keyOf, pickedFrom, remove, toggle, totals, without, type Key, type Selection } from "./space/selection";
import { SpaceList, type RowState } from "./space/SpaceList";
import { Tray } from "./space/Tray";
import { useFitHeight, useMediaQuery, useMoreBelow, useStageSize } from "./space/useStageSize";
import "./housekeeping.css";
import "./space/space.css";

type Props = { onLogout: () => void; pollMs?: number };

type Phase = "loading" | "ready" | "error";

const CLEAN_BATCH = 500;
const MAX_POLLS = 40;

function message(err: unknown, fallback: string): string {
  return err instanceof ApiException ? err.message : fallback;
}

export function SpaceMap({ onLogout, pollMs = 2500 }: Props) {
  const [shares, setShares] = useState<Share[] | null>(null);
  const [shareId, setShareId] = useState<number | null>(null);
  const [path, setPath] = useState("");
  const [data, setData] = useState<SpaceFolder | null>(null);
  const [phase, setPhase] = useState<Phase>("loading");
  const [problem, setProblem] = useState("");
  const [epoch, setEpoch] = useState(0);
  const [retry, setRetry] = useState(0);
  const [rootTotals, setRootTotals] = useState<Record<number, number>>({});

  const [selection, setSelection] = useState<Selection>(EMPTY);
  const [sort, setSort] = useState<SortKey>("size");
  const [view, setView] = useState<"map" | "list">("map");
  const [hot, setHot] = useState<string | null>(null);
  const [active, setActive] = useState<SpaceItem | null>(null);
  const [groupOpen, setGroupOpen] = useState(false);
  const [leaving, setLeaving] = useState<string | null>(null);
  const [arrive, setArrive] = useState<"in" | "out" | "none">("none");
  const [scanning, setScanning] = useState(false);
  const [notice, setNotice] = useState("");

  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const [trayError, setTrayError] = useState("");
  const [result, setResult] = useState<Result | null>(null);
  // How tall the tray is right now, so the map and the list leave room for it.
  const [trayH, setTrayH] = useState(0);

  const headingRef = useRef<HTMLHeadingElement>(null);
  const request = useRef(0);
  const mounted = useRef(true);
  const polls = useRef(0);
  const refocus = useRef(false);
  const timers = useRef<number[]>([]);
  const { ref: stageRef, size } = useStageSize();
  const isPhone = useMediaQuery("(max-width: 767px)");
  const coarse = useMediaQuery("(pointer: coarse)");
  const trayRoom = trayH > 0 ? trayH + 20 : 0;
  const splitRef = useFitHeight(trayRoom, !isPhone);
  const [listNode, setListNode] = useState<HTMLElement | null>(null);
  const moreBelow = useMoreBelow(listNode);

  useEffect(() => {
    mounted.current = true;
    const pending = timers.current;
    return () => {
      mounted.current = false;
      pending.forEach((t) => window.clearTimeout(t));
    };
  }, []);

  // ---- which drives there are ----
  useEffect(() => {
    getShares().then(
      (list) => {
        if (!mounted.current) return;
        setShares(list);
        const first = list.find((s) => s.online) ?? list[0];
        if (first) setShareId(first.id);
        else setPhase("ready");
      },
      (err) => {
        if (!mounted.current) return;
        setShares([]);
        setProblem(message(err, "Could not load your drives."));
        setPhase("error");
      },
    );
  }, []);

  // ---- the folder being shown ----
  const load = useCallback(
    async (silent: boolean) => {
      if (shareId == null) return;
      const id = ++request.current;
      if (!silent) {
        setPhase("loading");
        setProblem("");
      }
      try {
        const folder = await getSpace(shareId, path);
        if (id !== request.current || !mounted.current) return;
        setData(folder);
        setPhase("ready");
        if (folder.path === "") setRootTotals((t) => ({ ...t, [folder.share_id]: folder.total_bytes }));
      } catch (err) {
        if (id !== request.current || !mounted.current) return;
        if (!silent) {
          setProblem(message(err, "Could not read this folder."));
          setPhase("error");
        }
      }
    },
    [shareId, path],
  );
  const reload = useRef(load);
  reload.current = load;

  useEffect(() => {
    polls.current = 0;
    void load(false);
  }, [load, retry]);

  // A drive that has never been scanned fills in by itself.
  useEffect(() => {
    if (!data || data.indexed || phase !== "ready") return;
    if (polls.current >= MAX_POLLS) return;
    const t = window.setTimeout(() => {
      polls.current += 1;
      void reload.current(true);
    }, pollMs);
    return () => window.clearTimeout(t);
  }, [data, phase, pollMs]);

  const here = data && data.share_id === shareId && data.path === path ? data : null;

  // After moving to another folder, say so and put focus at its heading.
  useEffect(() => {
    if (!here) return;
    if (refocus.current) {
      refocus.current = false;
      headingRef.current?.focus({ preventScroll: true });
    }
    const name = here.path ? here.path.split("/").pop() : "your files";
    setNotice(`Showing ${name}: ${formatBytes(here.total_bytes)} in ${plural(here.items.length, "item")}.`);
  }, [here?.share_id, here?.path]); // eslint-disable-line react-hooks/exhaustive-deps

  // ---- moving around ----
  function goTo(next: string, direction: "in" | "out" | "none") {
    setArrive(direction);
    setEpoch((e) => e + 1);
    setPath(next);
    setHot(null);
    setActive(null);
    setGroupOpen(false);
    refocus.current = true;
  }

  function openFolder(item: SpaceItem) {
    if (!item.is_dir || leaving) return;
    setGroupOpen(false);
    if (prefersReducedMotion()) return goTo(item.path, "in");
    setLeaving(item.path);
    const t = window.setTimeout(() => {
      if (!mounted.current) return;
      setLeaving(null);
      goTo(item.path, "in");
    }, 300);
    timers.current.push(t);
  }

  function goUp(target: string) {
    if (leaving) return;
    if (prefersReducedMotion()) return goTo(target, "out");
    setLeaving("back");
    const t = window.setTimeout(() => {
      if (!mounted.current) return;
      setLeaving(null);
      goTo(target, "out");
    }, 200);
    timers.current.push(t);
  }

  function chooseShare(id: number) {
    if (id === shareId) return;
    setShareId(id);
    setData(null);
    goTo("", "none");
  }

  async function scanAgain() {
    setScanning(true);
    setProblem("");
    try {
      await rescanIndex();
      polls.current = 0;
      await load(true);
    } catch (err) {
      setProblem(message(err, "Could not scan your files."));
    } finally {
      if (mounted.current) setScanning(false);
    }
  }

  // ---- ticking ----
  const tick = useCallback(
    (item: SpaceItem) => {
      if (shareId == null) return;
      setTrayError("");
      setSelection((s) => toggle(s, pickedFrom(shareId, item)));
    },
    [shareId],
  );

  const stateOf = useCallback(
    (item: SpaceItem): RowState => {
      if (shareId == null) return "off";
      const picked = pickedFrom(shareId, item);
      if (selection.has(picked.key)) return "on";
      return coveredBy(selection, picked) ? "covered" : "off";
    },
    [selection, shareId],
  );
  const coveredName = useCallback((item: SpaceItem) => (shareId == null ? "" : (coveredBy(selection, pickedFrom(shareId, item))?.name ?? "")), [selection, shareId]);

  // ---- the map ----
  const bubbles = useMemo(() => (here ? layoutBubbles(here.items, here.other, size.w, size.h) : []), [here, size.w, size.h]);
  const hotBubble = hot ? bubbles.find((b) => b.id === hot) : undefined;
  const group = bubbles.find((b): b is GroupBubble => b.kind === "group");

  const legend = useMemo(() => {
    const bytes = new Map<SpaceCategory, number>();
    for (const b of bubbles) if (b.kind === "item") bytes.set(categoryOf(b.item), (bytes.get(categoryOf(b.item)) ?? 0) + b.item.size);
    return [...bytes.entries()].sort((a, b) => b[1] - a[1]).slice(0, 6).map(([c]) => c);
  }, [bubbles]);

  // ---- moving things to the trash ----
  const confirmInfo: ConfirmInfo | null = confirming
    ? (() => {
        const picked = [...selection.values()];
        return { count: picked.length, bytes: picked.reduce((n, p) => n + p.bytes, 0), names: picked.map((p) => p.name), folders: picked.filter((p) => p.isDir).map((p) => p.name) };
      })()
    : null;

  async function moveToTrash() {
    const picked = [...selection.values()];
    if (picked.length === 0) return setConfirming(false);
    setBusy(true);
    setTrayError("");
    try {
      const failed: { share_id: number; path: string; error: string }[] = [];
      let trashed = 0;
      for (const batch of chunk(picked, CLEAN_BATCH)) {
        // A folder goes with everything inside it, which is what the confirmation says.
        const outcome = await cleanItems(batch.map((p) => ({ share_id: p.shareId, path: p.path, ...(p.isDir ? { allow_non_empty: true } : {}) })));
        trashed += outcome.trashed;
        failed.push(...outcome.failed);
      }
      const failedKeys = new Set(failed.map((f) => keyOf(f.share_id, f.path)));
      const moved = picked.filter((p) => !failedKeys.has(p.key));
      const freed = moved.reduce((n, p) => n + p.bytes, 0);
      setSelection((s) => without(s, moved.map((p) => p.key)));
      setData((cur) => (cur ? pruneFolder(cur, moved) : cur));
      setRootTotals((t) => {
        const next = { ...t };
        for (const p of moved) if (next[p.shareId] != null) next[p.shareId] = Math.max(0, next[p.shareId] - p.bytes);
        return next;
      });
      setActive(null);
      setResult({
        trashed,
        freed,
        failed: failed.map((f) => ({ path: f.path, name: f.path.split("/").pop() ?? f.path, reason: reasonFor(f.error) })),
      });
      // The index catches up with the disk in a moment; look again once it has.
      if (trashed > 0) void rescanIndex().then(() => reload.current(true), () => undefined);
    } catch (err) {
      setTrayError(message(err, "Could not move the items to the trash."));
    } finally {
      if (mounted.current) {
        setBusy(false);
        setConfirming(false);
      }
    }
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  // ---- what to show ----
  const readOnly = !!here && (here.read_only || !here.online);
  const multi = (shares?.length ?? 0) > 1;
  const rootLabel = multi && here ? here.share_name : "Your files";
  const crumbs = useMemo(() => {
    const parts = here?.path ? here.path.split("/") : [];
    return [{ label: rootLabel, path: "" }, ...parts.map((label, i) => ({ label, path: parts.slice(0, i + 1).join("/") }))];
  }, [here?.path, rootLabel]);

  const biggest = here?.items[0];
  const picked = totals(selection);
  const mapLabel = here
    ? `Bubble map of ${plural(here.items.length, "item")} in ${crumbs[crumbs.length - 1].label}.${biggest ? ` The biggest is ${biggest.name}, ${formatBytes(biggest.size)}.` : ""} The list has the same things.`
    : "Bubble map";

  const noDrives = shares !== null && shares.length === 0 && phase !== "error";
  const looking = !!here && !here.indexed;
  const nothing = !!here && here.indexed && here.items.length === 0 && here.other.items === 0;

  let body;
  if (noDrives) {
    body = (
      <Quiet art="empty" title="No drives to look at yet" text="Add a drive in Settings, and it will show up here.">
        <button type="button" className="primary" onClick={() => navigate("/settings")}>
          Open Settings
        </button>
      </Quiet>
    );
  } else if (phase === "error" && !here) {
    body = (
      <Quiet art="error" title="Could not read this folder" text="Something went wrong while looking through your files. Your files are fine; this is only the map." detail={problem}>
        <button type="button" className="primary" onClick={() => setRetry((n) => n + 1)}>
          Try again
        </button>
        {path !== "" && (
          <button type="button" onClick={() => goTo("", "out")}>
            Back to your files
          </button>
        )}
      </Quiet>
    );
  } else if (!here) {
    body = <Loading />;
  } else {
    body = (
      <section className="sp-card card" aria-labelledby="sp-folder">
        <Head
          ref={headingRef}
          data={here}
          rootLabel={rootLabel}
          crumbs={crumbs}
          rootTotal={rootTotals[here.share_id] ?? null}
          shares={shares ?? []}
          onShare={chooseShare}
          onGo={(p) => goUp(p)}
          onBack={() => goUp(here.parent ?? "")}
          scanning={scanning}
          onScan={() => void scanAgain()}
          legend={legend}
          bare={looking || nothing}
        />

        {!here.online && (
          <p className="sp-banner" role="status">
            <Icon name="warning" size={18} /> This drive is offline. You are seeing what was there last time, and nothing can be moved until it is back.
          </p>
        )}
        {here.online && here.read_only && (
          <p className="sp-banner" role="status">
            <Icon name="lock" size={18} /> This drive is read-only, so you can look around but not move anything.
          </p>
        )}
        {problem && (
          <p className="sp-banner is-error" role="alert">
            <Icon name="warning" size={18} /> {problem}
          </p>
        )}

        {looking ? (
          <Quiet art="looking" title="Still looking through your files…" text="This can take a few minutes the first time. The map fills in as soon as it is ready." inline>
            <button type="button" className="primary" onClick={() => void scanAgain()} disabled={scanning}>
              {scanning ? "Scanning…" : "Scan now"}
            </button>
          </Quiet>
        ) : nothing ? (
          <Quiet art="empty" title="Nothing here" text={here.path ? "This folder is empty." : "There are no files here yet."} inline>
            {here.parent !== null ? (
              <button type="button" onClick={() => goUp(here.parent ?? "")}>
                Go back
              </button>
            ) : (
              <button type="button" onClick={() => navigate("/files")}>
                Open Files
              </button>
            )}
          </Quiet>
        ) : (
          <>
            {isPhone && (
              <div className="sp-toggle" role="group" aria-label="How to look at it">
                <button type="button" aria-pressed={view === "map"} className={view === "map" ? "is-on" : ""} onClick={() => setView("map")}>
                  <Icon name="bubbles" size={16} /> Map
                </button>
                <button type="button" aria-pressed={view === "list"} className={view === "list" ? "is-on" : ""} onClick={() => setView("list")}>
                  <Icon name="list" size={16} /> List
                </button>
              </div>
            )}
            <div ref={splitRef} className="sp-split" data-view={view}>
              <div className="sp-stage-col">
                <div ref={stageRef} className="sp-stage" data-testid="sp-stage" onClick={() => setActive(null)}>
                  <BubbleMap
                    key={`${here.share_id}:${here.path}:${epoch}`}
                    bubbles={bubbles}
                    width={size.w}
                    height={size.h}
                    total={here.total_bytes}
                    label={mapLabel}
                    isSelected={(i) => stateOf(i) === "on"}
                    isCovered={(i) => stateOf(i) === "covered"}
                    hot={hot}
                    onHot={setHot}
                    onOpen={openFolder}
                    onToggle={tick}
                    onOpenGroup={() => setGroupOpen(true)}
                    leaving={leaving}
                    arrive={arrive}
                    readOnly={readOnly}
                    onTap={setActive}
                  />
                  {!groupOpen && <HoverCard bubble={hotBubble} bubbles={bubbles} total={here.total_bytes} width={size.w} height={size.h} touch={coarse} />}
                  {groupOpen && group && (
                    <div className="sp-group" role="dialog" aria-label={`${group.count} smaller items`}>
                      <div className="sp-group-head">
                        <h3>{plural(group.count, "smaller item")}</h3>
                        <button type="button" className="ghost" aria-label="Close this list" onClick={() => setGroupOpen(false)} data-autofocus>
                          <Icon name="close" size={16} />
                        </button>
                      </div>
                      <SpaceList
                        items={group.items}
                        total={here.total_bytes}
                        sort="size"
                        onSort={() => undefined}
                        showSort={false}
                        stateOf={stateOf}
                        coveredName={coveredName}
                        hot={hot}
                        onHot={setHot}
                        onOpen={openFolder}
                        onToggle={tick}
                        readOnly={readOnly}
                        more={{ items: group.unlisted, bytes: 0 }}
                        label="Smaller items"
                      />
                    </div>
                  )}
                </div>
                {active && !groupOpen && (isPhone || coarse) && (
                  <div className="sp-peek" role="status">
                    <span className={`sp-cat-${categoryOf(active)}`}>
                      <span className="sp-dot" aria-hidden="true" />
                    </span>
                    <span className="sp-peek-text">
                      <strong>{active.name}</strong>
                      <span>
                        {formatBytes(active.size)}, {percent(active.size, here.total_bytes)} of this folder
                        {active.is_dir ? `, ${plural(active.files, "file")}` : ""}
                      </span>
                    </span>
                    {active.is_dir && (
                      <button type="button" onClick={() => openFolder(active)}>
                        Open
                      </button>
                    )}
                  </div>
                )}
                <Hint touch={isPhone || coarse} readOnly={readOnly} count={picked.count} bytes={picked.bytes} />
              </div>
              <div ref={setListNode} className="sp-list-col" data-more={moreBelow ? "yes" : undefined}>
                <SpaceList
                  items={here.items}
                  total={here.total_bytes}
                  sort={sort}
                  onSort={setSort}
                  stateOf={stateOf}
                  coveredName={coveredName}
                  hot={hot}
                  onHot={setHot}
                  onOpen={openFolder}
                  onToggle={tick}
                  readOnly={readOnly}
                  more={{ items: here.other.items, bytes: here.other.bytes }}
                  label={`Items in ${crumbs[crumbs.length - 1].label}`}
                  heading="Everything in this folder"
                />
              </div>
            </div>
          </>
        )}
      </section>
    );
  }

  return (
    <AppShell shares={[]} onSelectShare={() => {}} currentPath="/space" onLogout={() => void handleLogout()}>
      <div className="sp-page" inert={confirming || result !== null} style={{ "--tray-h": `${trayH}px`, "--tray-room": `${trayRoom}px` } as React.CSSProperties}>
        <header className="page-header reveal">
          <h1 id="sp-page-title">Space map</h1>
          <p className="muted">See what is taking up room, tick what you do not need, and move it to the trash. Nothing is deleted for good.</p>
        </header>
        <p className="sr-only" role="status" aria-live="polite">
          {notice}
        </p>
        <div className="reveal" style={{ "--i": 1 } as React.CSSProperties}>
          {body}
        </div>
        <Tray
          selection={selection}
          disabled={busy || readOnly}
          error={trayError}
          onRemove={(key: Key) => setSelection((s) => remove(s, key))}
          onClear={() => setSelection(EMPTY)}
          onHeight={setTrayH}
          onMove={() => (readOnly ? setTrayError("This drive is read-only, so nothing can be moved.") : setConfirming(true))}
        />
      </div>

      {confirmInfo && <ConfirmDialog info={confirmInfo} busy={busy} onConfirm={() => void moveToTrash()} onCancel={() => setConfirming(false)} />}
      {result && <Freed result={result} onDone={() => setResult(null)} onOpenTrash={() => navigate("/trash")} />}
    </AppShell>
  );
}

function Loading() {
  return (
    <section className="sp-card card sp-loading" role="status" aria-label="Looking through your files">
      <Pebbles kind="loading" />
      <p>Looking through your files…</p>
    </section>
  );
}

function Quiet({ art, title, text, detail, children, inline }: { art: "empty" | "error" | "looking" | "offline"; title: string; text: string; detail?: string; children?: React.ReactNode; inline?: boolean }) {
  return (
    <div className={`sp-quiet${inline ? " is-inline" : " card"}`}>
      <Pebbles kind={art} />
      <h3>{title}</h3>
      <p>{text}</p>
      {detail && <p className="sp-quiet-detail">{detail}</p>}
      {children && <div className="sp-quiet-actions">{children}</div>}
    </div>
  );
}
