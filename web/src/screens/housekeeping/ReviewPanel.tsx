import { useEffect, useId, useRef, type ReactNode } from "react";
import { FileIcon } from "../../art/FileIcon";
import { Icon } from "../../art/Icon";
import { EmptyFolder } from "../../art/Illustrations";
import { fileKind } from "../../fileKind";
import { Skeleton } from "../../ui/Skeleton";
import type { DuplicateGroup, DuplicateReport, JunkGroup, SearchResult } from "../../types";
import { formatBytes } from "../../utils";
import { CheckBurst } from "./Art";
import { ConfirmDialog } from "./ConfirmDialog";
import { CategoryIcon, categoryTitle, type CategoryId } from "./categories";
import { plural, shortDate, whereIs } from "./format";
import { useDialog } from "./hooks";
import type { ConfirmInfo, Listing, Outcome } from "./model";
import { itemKey, type Key } from "./selection";

export const LARGE_SIZES = [
  { value: 10 * 1024 * 1024, label: "10 MB" },
  { value: 100 * 1024 * 1024, label: "100 MB" },
  { value: 1024 * 1024 * 1024, label: "1 GB" },
];
export const OLD_YEARS = [1, 2, 5];

type Props = {
  category: CategoryId;
  dup: DuplicateReport | null;
  large: Listing | null;
  old: Listing | null;
  junk: JunkGroup[] | null;
  largeMin: number;
  oldYears: number;
  onLargeMin: (bytes: number) => void;
  onOldYears: (years: number) => void;

  selected: Set<Key>;
  selectedBytes: number;
  /** Every key the panel lists, in order. */
  allKeys: Key[];
  /** How many duplicate groups have every copy ticked. */
  allCopies: number;
  busy: boolean;
  error: string;
  outcome: Outcome | null;
  confirm: ConfirmInfo | null;
  onToggle: (key: Key) => void;
  onSelectMany: (keys: Key[], on: boolean) => void;
  onSelectNewestKept: () => void;
  onClear: () => void;
  onAskMove: () => void;
  onConfirmMove: () => void;
  onCancelMove: () => void;
  onKeepGoing: () => void;
  onClose: () => void;
  onOpenTrash: () => void;
};

export function ReviewPanel(p: Props) {
  const ref = useRef<HTMLElement>(null);
  const titleId = useId();
  useDialog(ref, p.onClose, { lockScroll: true, fallback: () => document.getElementById("hk-title") });

  const summary = p.outcome ? "Moved to the trash" : describe(p);
  const remaining = remainingCount(p);
  const showResult = p.outcome !== null;

  return (
    <div className="hk-overlay" onMouseDown={(e) => e.target === e.currentTarget && p.onClose()}>
      <section
        ref={ref}
        className="hk-panel"
        role="dialog"
        aria-modal="true"
        aria-labelledby={titleId}
        data-category={p.category}
        inert={p.confirm !== null}
      >
        <header className="hk-panel-head">
          <span className="hk-panel-icon" aria-hidden="true">
            <CategoryIcon id={p.category} size={24} />
          </span>
          <div className="hk-panel-title">
            <h2 id={titleId}>{categoryTitle(p.category)}</h2>
            <p className="small muted">{summary}</p>
          </div>
          <button type="button" className="ghost hk-close" aria-label="Close review" onClick={p.onClose}>
            <Icon name="close" size={20} />
          </button>
        </header>

        {showResult ? (
          <ResultView outcome={p.outcome as Outcome} remaining={remaining} onKeepGoing={p.onKeepGoing} onClose={p.onClose} onOpenTrash={p.onOpenTrash} />
        ) : (
          <>
            <Toolbar {...p} />
            {p.error && (
              <p className="hk-note error" role="alert">
                {p.error}
              </p>
            )}
            {p.allCopies > 0 && (
              <p className="hk-note error" role="alert">
                You have ticked every copy of {plural(p.allCopies, "file")}. Keep at least one copy of each.
              </p>
            )}
            <div className="hk-panel-body">{body(p)}</div>
            <footer className="hk-actionbar" role="region" aria-label="Selection">
              <p className="hk-selection" aria-live="polite">
                {p.selected.size === 0 ? (
                  <span className="muted">Nothing selected</span>
                ) : (
                  <>
                    <strong>{plural(p.selected.size, "item")}</strong> selected <span className="muted num">· {formatBytes(p.selectedBytes)}</span>
                  </>
                )}
              </p>
              <button type="button" className="primary hk-move" disabled={p.busy || p.selected.size === 0 || p.allCopies > 0} onClick={p.onAskMove}>
                <Icon name="trash" size={18} /> Move to trash
              </button>
            </footer>
          </>
        )}
      </section>
      {p.confirm && <ConfirmDialog info={p.confirm} busy={p.busy} onConfirm={p.onConfirmMove} onCancel={p.onCancelMove} />}
    </div>
  );
}

function remainingCount(p: Props): number {
  if (p.category === "duplicates") return p.dup?.groups.length ?? 0;
  if (p.category === "large") return p.large?.results.length ?? 0;
  if (p.category === "old") return p.old?.results.length ?? 0;
  return p.junk?.reduce((n, g) => n + g.items.length, 0) ?? 0;
}

function describe(p: Props): string {
  if (p.category === "duplicates") {
    if (!p.dup) return "Loading…";
    const copies = p.dup.groups.reduce((n, g) => n + g.files.length - 1, 0);
    return `${plural(p.dup.groups.length, "group")} of identical files · ${formatBytes(p.dup.wasted_bytes)} wasted in ${plural(copies, "extra copy")}`;
  }
  if (p.category === "large") {
    const l = p.large;
    return l ? `${plural(l.results.length, "file")}${l.hasMore ? " (first batch)" : ""} · ${formatBytes(l.results.reduce((n, r) => n + r.size, 0))}` : "Loading…";
  }
  if (p.category === "old") {
    const l = p.old;
    return l ? `${plural(l.results.length, "file")}${l.hasMore ? " (first batch)" : ""} · ${formatBytes(l.results.reduce((n, r) => n + r.size, 0))}` : "Loading…";
  }
  if (!p.junk) return "Loading…";
  return `${plural(p.junk.reduce((n, g) => n + g.items.length, 0), "item")} · ${formatBytes(p.junk.reduce((n, g) => n + g.total_bytes, 0))}`;
}

function Toolbar(p: Props) {
  const filter: ReactNode =
    p.category === "large" ? (
      <label className="hk-filter">
        <span>At least</span>
        <select value={p.largeMin} onChange={(e) => p.onLargeMin(Number(e.target.value))}>
          {LARGE_SIZES.map((s) => (
            <option key={s.value} value={s.value}>
              {s.label}
            </option>
          ))}
        </select>
      </label>
    ) : p.category === "old" ? (
      <label className="hk-filter">
        <span>Older than</span>
        <select value={p.oldYears} onChange={(e) => p.onOldYears(Number(e.target.value))}>
          {OLD_YEARS.map((y) => (
            <option key={y} value={y}>
              {plural(y, "year")}
            </option>
          ))}
        </select>
      </label>
    ) : null;
  const hasItems = p.allKeys.length > 0;
  return (
    <div className="hk-toolbar">
      {filter}
      {hasItems && (
        <span className="hk-toolbar-actions">
          {p.category === "duplicates" ? (
            <button type="button" onClick={p.onSelectNewestKept}>
              Select all but the newest
            </button>
          ) : (
            <button type="button" onClick={() => p.onSelectMany(p.allKeys, true)}>
              Select all
            </button>
          )}
          <button type="button" className="ghost" disabled={p.selected.size === 0} onClick={p.onClear}>
            Select none
          </button>
        </span>
      )}
    </div>
  );
}

function Rows() {
  return (
    <ul className="hk-list" aria-busy="true" aria-label="Loading">
      {[0, 1, 2, 3].map((n) => (
        <li key={n} className="hk-row">
          <Skeleton width="20px" height="20px" radius="6px" />
          <Skeleton width="36px" height="36px" radius="10px" />
          <span className="hk-copy">
            <Skeleton width="45%" height="0.95rem" />
            <Skeleton width="30%" height="0.8rem" />
          </span>
        </li>
      ))}
    </ul>
  );
}

function Empty({ text, hint }: { text: string; hint?: string }) {
  return (
    <div className="empty-state">
      <EmptyFolder />
      <p>{text}</p>
      {hint && <p className="small">{hint}</p>}
    </div>
  );
}

function body(p: Props): ReactNode {
  switch (p.category) {
    case "duplicates":
      return <Duplicates report={p.dup} selected={p.selected} onToggle={p.onToggle} onSelectMany={p.onSelectMany} />;
    case "large":
      return <FileList listing={p.large} selected={p.selected} onToggle={p.onToggle} empty="No files this large." hint="Try a smaller size above to see more." />;
    case "old":
      return <FileList listing={p.old} selected={p.selected} onToggle={p.onToggle} empty="Nothing that old." hint="Try a shorter time above. Files you have not touched for a while show up here." />;
    case "junk":
      return <Junk groups={p.junk} selected={p.selected} onToggle={p.onToggle} onSelectMany={p.onSelectMany} />;
  }
}

type SelectProps = { selected: Set<Key>; onToggle: (key: Key) => void };

type RowProps = {
  checked: boolean;
  onToggle: () => void;
  label: string;
  name: string;
  kind: ReturnType<typeof fileKind>;
  where: string;
  meta: ReactNode;
  extra?: ReactNode;
};

function Row({ checked, onToggle, label, name, kind, where, meta, extra }: RowProps) {
  return (
    <li className={`hk-row${checked ? " is-picked" : ""}`}>
      <label className="hk-rowlabel">
        <input type="checkbox" aria-label={label} checked={checked} onChange={onToggle} />
        <span className="hk-thumb">
          <FileIcon kind={kind} size={26} />
        </span>
        <span className="hk-copy">
          <strong className="trunc" title={name}>
            {name}
          </strong>
          <span className="small muted trunc" title={where}>
            {where}
          </span>
        </span>
        <span className="hk-meta">{meta}</span>
      </label>
      {extra}
    </li>
  );
}

function Duplicates({ report, selected, onToggle, onSelectMany }: SelectProps & { report: DuplicateReport | null; onSelectMany: (keys: Key[], on: boolean) => void }) {
  if (!report) return <Rows />;
  if (report.groups.length === 0) return <Empty text="No duplicate files found." hint="Tidy up compares what is inside each file, so renamed copies count too." />;
  return (
    <div className="hk-groups">
      {report.groups.map((group) => (
        <DuplicateGroupCard key={group.files.map((f) => itemKey(f.share_id, f.path)).join("|")} group={group} selected={selected} onToggle={onToggle} onSelectMany={onSelectMany} />
      ))}
    </div>
  );
}

function DuplicateGroupCard({ group, selected, onToggle, onSelectMany }: SelectProps & { group: DuplicateGroup; onSelectMany: (keys: Key[], on: boolean) => void }) {
  const keys = group.files.map((f) => itemKey(f.share_id, f.path));
  const headId = useId();
  return (
    <section className="hk-group" aria-labelledby={headId}>
      <header className="hk-group-head">
        <div>
          <h3 id={headId} className="trunc">
            {group.files[0].name}
          </h3>
          <p className="small muted num">
            {plural(group.files.length, "copy")} · {formatBytes(group.size)} each
          </p>
        </div>
        <span className="chip hk-wasted num">{formatBytes(group.wasted)} wasted</span>
      </header>
      <ul className="hk-list">
        {group.files.map((f, i) => {
          const key = keys[i];
          const where = whereIs(f.share_name, f.path);
          const others = keys.filter((k) => k !== key);
          const keeping = !selected.has(key) && others.every((k) => selected.has(k));
          return (
            <Row
              key={key}
              checked={selected.has(key)}
              onToggle={() => onToggle(key)}
              label={`Select ${f.name}, ${where}`}
              name={f.name}
              kind={fileKind(f.name, false)}
              where={where}
              meta={
                <>
                  <span className="num">{shortDate(f.modified_at)}</span>
                  {i === 0 && <span className="chip">Newest</span>}
                </>
              }
              extra={
                keeping ? (
                  <span className="chip ok hk-keep-chip">
                    <Icon name="check" size={13} /> Keeping
                  </span>
                ) : (
                  <button
                    type="button"
                    className="ghost hk-keep"
                    aria-label={`Keep only ${f.name}, ${where}`}
                    onClick={() => {
                      onSelectMany(others, true);
                      onSelectMany([key], false);
                    }}
                  >
                    Keep this one
                  </button>
                )
              }
            />
          );
        })}
      </ul>
    </section>
  );
}

function FileList({ listing, selected, onToggle, empty, hint }: SelectProps & { listing: Listing | null; empty: string; hint?: string }) {
  if (!listing) return <Rows />;
  if (listing.results.length === 0) return <Empty text={empty} hint={hint} />;
  return (
    <>
      <ul className="hk-list hk-flat">
        {listing.results.map((r: SearchResult) => {
          const key = itemKey(r.share_id, r.path);
          return (
            <Row
              key={key}
              checked={selected.has(key)}
              onToggle={() => onToggle(key)}
              label={`Select ${r.name}`}
              name={r.name}
              kind={fileKind(r.name, r.is_dir)}
              where={whereIs(r.share_name, r.path)}
              meta={
                <>
                  <strong className="num">{formatBytes(r.size)}</strong>
                  <span className="small muted num">{shortDate(r.modified_at)}</span>
                </>
              }
            />
          );
        })}
      </ul>
      {listing.hasMore && <p className="small muted hk-more">Showing the first {listing.results.length}. Move some, then reopen for more.</p>}
    </>
  );
}

function Junk({ groups, selected, onToggle, onSelectMany }: SelectProps & { groups: JunkGroup[] | null; onSelectMany: (keys: Key[], on: boolean) => void }) {
  if (!groups) return <Rows />;
  if (groups.length === 0) return <Empty text="No junk found. Nice and tidy." hint="It looks for .DS_Store, Thumbs.db, unfinished downloads, empty files and empty folders." />;
  return (
    <div className="hk-groups">
      {groups.map((group) => {
        const keys = group.items.map((i) => itemKey(i.share_id, i.path));
        const all = keys.every((k) => selected.has(k));
        return (
          <section key={group.id} className="hk-group" aria-label={group.label}>
            <header className="hk-group-head">
              <div>
                <h3>{group.label}</h3>
                <p className="small muted">{group.description}</p>
                <p className="small muted num">
                  {plural(group.items.length, "item")} · {formatBytes(group.total_bytes)}
                </p>
              </div>
              <button type="button" className="hk-group-select" aria-label={`${all ? "Deselect" : "Select"} all in ${group.label}`} onClick={() => onSelectMany(keys, !all)}>
                {all ? "Deselect all" : "Select all"}
              </button>
            </header>
            <ul className="hk-list">
              {group.items.map((item) => {
                const key = itemKey(item.share_id, item.path);
                return (
                  <Row
                    key={key}
                    checked={selected.has(key)}
                    onToggle={() => onToggle(key)}
                    label={`Select ${item.name}`}
                    name={item.name}
                    kind={fileKind(item.name, item.is_dir)}
                    where={whereIs(item.share_name, item.path)}
                    meta={<span className="num">{item.is_dir ? "Folder" : formatBytes(item.size)}</span>}
                  />
                );
              })}
            </ul>
            {group.truncated && <p className="small muted hk-more">Showing the first {group.items.length}. Clean these, then look again for more.</p>}
          </section>
        );
      })}
    </div>
  );
}

function ResultView({ outcome, remaining, onKeepGoing, onClose, onOpenTrash }: { outcome: Outcome; remaining: number; onKeepGoing: () => void; onClose: () => void; onOpenTrash: () => void }) {
  const none = outcome.trashed === 0;
  const done = useRef<HTMLButtonElement>(null);
  // The button that opened the confirmation is gone by now, so keep focus inside the panel.
  useEffect(() => done.current?.focus(), []);
  return (
    <div className="hk-result" role="status">
      {none ? (
        <span className="hk-result-warn" aria-hidden="true">
          <Icon name="warning" size={40} />
        </span>
      ) : (
        <CheckBurst />
      )}
      <h3 className="hk-result-title">{none ? "Nothing was moved" : `Freed ${formatBytes(outcome.freed)}`}</h3>
      <p className="muted">
        {none ? "None of the selected items could be moved." : `Moved ${plural(outcome.trashed, "item")} to the trash. You can restore them for 30 days.`}
      </p>
      {outcome.failed.length > 0 && (
        <div className="hk-failed error" role="alert">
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
      <div className="hk-result-actions">
        <button ref={done} type="button" className="primary" onClick={onClose}>
          Done
        </button>
        {remaining > 0 && (
          <button type="button" onClick={onKeepGoing}>
            Keep reviewing
          </button>
        )}
        <button type="button" className="ghost" onClick={onOpenTrash}>
          Open trash
        </button>
      </div>
    </div>
  );
}
