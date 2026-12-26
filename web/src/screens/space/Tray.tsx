import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import { Icon } from "../../art/Icon";
import { formatBytes } from "../../utils";
import { plural } from "../housekeeping/format";
import { prefersReducedMotion } from "../housekeeping/hooks";
import { CountBytes } from "./CountBytes";
import { MiddleName } from "./MiddleName";
import type { Key, Picked, Selection } from "./selection";
import { totals } from "./selection";

type Props = {
  selection: Selection;
  disabled: boolean;
  onRemove: (key: Key) => void;
  onClear: () => void;
  onMove: () => void;
  error: string;
  /** Tells the page how tall the tray is (0 once it is on its way out), so the map can make room. */
  onHeight?: (px: number) => void;
};

const LEAVE_MS = 220;

/** The bar that follows you around: what is ticked, how much it frees, and the one button that acts on it. */
export function Tray({ selection, disabled, onRemove, onClear, onMove, error, onHeight }: Props) {
  // On a phone the list of what is ticked folds away so the map stays in view.
  const [open, setOpen] = useState(false);
  const empty = selection.size === 0;
  // The tray slides away rather than vanishing, so it keeps what it last showed until it is gone.
  const [present, setPresent] = useState(!empty);
  const last = useRef<Selection>(selection);
  if (!empty) last.current = selection;
  const shownSelection = empty ? last.current : selection;
  const node = useRef<HTMLElement | null>(null);

  useEffect(() => {
    if (!empty) {
      setPresent(true);
      return;
    }
    if (prefersReducedMotion()) {
      setPresent(false);
      return;
    }
    const t = window.setTimeout(() => setPresent(false), LEAVE_MS);
    return () => window.clearTimeout(t);
  }, [empty]);

  // Report the height so the page can reserve it; zero as soon as the tray starts to leave.
  const report = useCallback(() => onHeight?.(node.current && !empty ? Math.ceil(node.current.getBoundingClientRect().height) : 0), [onHeight, empty]);
  const attach = useCallback(
    (el: HTMLElement | null) => {
      node.current = el;
    },
    [],
  );
  useLayoutEffect(() => {
    report();
    const el = node.current;
    if (!el || typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver(report);
    observer.observe(el);
    return () => observer.disconnect();
  }, [report, present]);
  useEffect(() => () => onHeight?.(0), [onHeight]);

  if (empty && !present) return null;
  const { count, bytes } = totals(shownSelection);
  const picked: Picked[] = [...shownSelection.values()];
  return (
    <section ref={attach} className={`sp-tray${open ? " is-open" : ""}${empty ? " is-leaving" : ""}`} aria-label="Selected items" aria-hidden={empty ? true : undefined}>
      <button type="button" className="sp-tray-sum" aria-expanded={open} aria-controls="sp-chips" onClick={() => setOpen((o) => !o)} tabIndex={empty ? -1 : undefined}>
        <span className="sp-tray-sum-text" aria-live="polite">
          <strong>{plural(count, "item")}</strong>
          <span>
            <CountBytes value={bytes} /> will be freed
          </span>
        </span>
        <span className="sp-tray-fold" aria-hidden="true">
          <Icon name="chevron-down" size={18} />
        </span>
      </button>
      <ul id="sp-chips" className="sp-chips" aria-label="Items to move to the trash">
        {picked.map((p) => (
          <li key={p.key} className="sp-chip">
            <Icon name={p.isDir ? "folder" : "file-text"} size={14} />
            <MiddleName className="sp-chip-name" name={p.name} title={p.path} />
            <span className="sp-chip-size">{formatBytes(p.bytes)}</span>
            <button type="button" aria-label={`Remove ${p.name} from the selection`} onClick={() => onRemove(p.key)} tabIndex={empty ? -1 : undefined}>
              <Icon name="close" size={13} />
            </button>
          </li>
        ))}
      </ul>
      <button type="button" className="ghost sp-tray-clear" onClick={onClear} tabIndex={empty ? -1 : undefined}>
        Clear
      </button>
      <button type="button" className="primary sp-tray-move" onClick={onMove} disabled={disabled || empty}>
        <Icon name="trash" size={18} /> Move to trash
      </button>
      {error && (
        <p className="sp-tray-error" role="alert">
          {error}
        </p>
      )}
    </section>
  );
}
