import { useRef, type KeyboardEvent } from "react";
import { FileIcon } from "../../art/FileIcon";
import { Icon } from "../../art/Icon";
import type { SpaceItem } from "../../types";
import { formatBytes } from "../../utils";
import { plural, shortDate } from "../housekeeping/format";
import { MiddleName } from "./MiddleName";
import { categoryOf, iconKind, percent, percentValue, sortItems, SORTS, type SortKey } from "./categories";

export type RowState = "off" | "on" | "covered";

type ListProps = {
  items: SpaceItem[];
  total: number;
  sort: SortKey;
  onSort: (sort: SortKey) => void;
  stateOf: (item: SpaceItem) => RowState;
  coveredName: (item: SpaceItem) => string;
  hot: string | null;
  onHot: (path: string | null) => void;
  onOpen: (item: SpaceItem) => void;
  onToggle: (item: SpaceItem) => void;
  readOnly: boolean;
  /** Entries the server left out of the list. */
  more: { items: number; bytes: number };
  /** A heading above the list, or none when it sits inside another panel. */
  heading?: string;
  showSort?: boolean;
  label: string;
};

/** The same folder as the map, as a list anyone can use with a keyboard or a screen reader. */
export function SpaceList({ items, total, sort, onSort, stateOf, coveredName, hot, onHot, onOpen, onToggle, readOnly, more, heading, showSort = true, label }: ListProps) {
  const sorted = sortItems(items, sort);
  const biggest = Math.max(1, ...items.map((i) => i.size));
  const list = useRef<HTMLUListElement>(null);
  // Only one row is in the tab order; the arrow keys move between rows.
  const tabbable = sorted.find((i) => i.path === hot)?.path ?? sorted[0]?.path;

  function onKeyDown(event: KeyboardEvent<HTMLUListElement>) {
    const target = event.target as HTMLElement;
    if (!target.matches("[data-row-main]")) return;
    const mains = [...(list.current?.querySelectorAll<HTMLElement>("[data-row-main]") ?? [])];
    const at = mains.indexOf(target);
    const go = (to: number) => {
      event.preventDefault();
      mains[Math.max(0, Math.min(mains.length - 1, to))]?.focus();
    };
    if (event.key === "ArrowDown") go(at + 1);
    else if (event.key === "ArrowUp") go(at - 1);
    else if (event.key === "Home") go(0);
    else if (event.key === "End") go(mains.length - 1);
    else if (event.key === " " && !readOnly) {
      event.preventDefault();
      const path = target.dataset.path;
      const item = sorted.find((i) => i.path === path);
      if (item && stateOf(item) !== "covered") onToggle(item);
    }
  }

  // Browsers click a button on the key coming back up; the tick has already been handled.
  function onKeyUp(event: KeyboardEvent<HTMLUListElement>) {
    if (event.key === " " && (event.target as HTMLElement).matches("[data-row-main]")) event.preventDefault();
  }

  return (
    <div className="sp-list">
      <div className="sp-list-head">
        {heading && <h3>{heading}</h3>}
        {showSort && (
          <label className="sp-sort">
            <span>Sort by</span>
            <select value={sort} onChange={(e) => onSort(e.target.value as SortKey)}>
              {SORTS.map((s) => (
                <option key={s.value} value={s.value}>
                  {s.label}
                </option>
              ))}
            </select>
          </label>
        )}
      </div>
      <ul ref={list} className="sp-rows" aria-label={label} onKeyDown={onKeyDown} onKeyUp={onKeyUp}>
        {sorted.map((item) => {
          const state = stateOf(item);
          const cat = categoryOf(item);
          const covered = state === "covered";
          return (
            <li
              key={item.path}
              className={`sp-row sp-cat-${cat}${state !== "off" ? " is-selected" : ""}${hot === item.path ? " is-hot" : ""}${covered ? " is-covered" : ""}`}
              onPointerEnter={(e) => e.pointerType === "mouse" && onHot(item.path)}
              onPointerLeave={(e) => e.pointerType === "mouse" && onHot(null)}
              onFocus={() => onHot(item.path)}
              onBlur={() => onHot(null)}
            >
              <input
                type="checkbox"
                className="sp-tick"
                tabIndex={-1}
                checked={state !== "off"}
                disabled={readOnly || covered}
                onChange={() => onToggle(item)}
                aria-label={covered ? `${item.name} (included with ${coveredName(item)})` : `Select ${item.name}`}
              />
              <button
                type="button"
                className="sp-row-main"
                data-row-main
                data-path={item.path}
                tabIndex={item.path === tabbable ? 0 : -1}
                onClick={() => (item.is_dir ? onOpen(item) : !readOnly && !covered && onToggle(item))}
                aria-label={`${item.is_dir ? "Open folder " : ""}${item.name}, ${formatBytes(item.size)}${item.is_dir ? `, ${plural(item.files, "file")}` : ""}${state === "on" ? ", selected" : ""}${covered ? `, included with ${coveredName(item)}` : ""}`}
              >
                <span className="sp-row-icon" aria-hidden="true">
                  <FileIcon kind={iconKind(item)} size={26} />
                </span>
                <span className="sp-row-text">
                  <MiddleName className="sp-row-name" name={item.name} />
                  <span className="sp-row-sub">
                    {covered ? `Included with ${coveredName(item)}` : item.is_dir ? `${plural(item.files, "file")}` : shortDate(item.modified_at)}
                  </span>
                  <span className="sp-row-bar" aria-hidden="true">
                    <span style={{ width: `${Math.max(item.size > 0 ? 3 : 0, (item.size / biggest) * 100)}%` }} />
                  </span>
                </span>
                <span className="sp-row-size">
                  <strong>{formatBytes(item.size)}</strong>
                  <span title={`${percentValue(item.size, total).toFixed(1)}% of this folder`}>{percent(item.size, total)}</span>
                </span>
                {item.is_dir && (
                  <span className="sp-row-go" aria-hidden="true">
                    <Icon name="chevron-right" size={16} />
                  </span>
                )}
              </button>
            </li>
          );
        })}
        {more.items > 0 && (
          <li className="sp-row-more">
            And {plural(more.items, "smaller item")} that add up to {formatBytes(more.bytes)}.
          </li>
        )}
      </ul>
    </div>
  );
}
