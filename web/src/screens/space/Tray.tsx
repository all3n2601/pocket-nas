import { useState } from "react";
import { Icon } from "../../art/Icon";
import { formatBytes } from "../../utils";
import { plural } from "../housekeeping/format";
import type { Key, Picked, Selection } from "./selection";
import { totals } from "./selection";

type Props = {
  selection: Selection;
  disabled: boolean;
  onRemove: (key: Key) => void;
  onClear: () => void;
  onMove: () => void;
  error: string;
};

/** The bar that follows you around: what is ticked, how much it frees, and the one button that acts on it. */
export function Tray({ selection, disabled, onRemove, onClear, onMove, error }: Props) {
  // On a phone the list of what is ticked folds away so the map stays in view.
  const [open, setOpen] = useState(false);
  if (selection.size === 0) return null;
  const { count, bytes } = totals(selection);
  const picked: Picked[] = [...selection.values()];
  return (
    <section className={`sp-tray${open ? " is-open" : ""}`} aria-label="Selected items">
      <button type="button" className="sp-tray-sum" aria-expanded={open} aria-controls="sp-chips" onClick={() => setOpen((o) => !o)}>
        <span className="sp-tray-sum-text" aria-live="polite">
          <strong>{plural(count, "item")}</strong>
          <span>{formatBytes(bytes)} will be freed</span>
        </span>
        <span className="sp-tray-fold" aria-hidden="true">
          <Icon name="chevron-down" size={18} />
        </span>
      </button>
      <ul id="sp-chips" className="sp-chips" aria-label="Items to move to the trash">
        {picked.map((p) => (
          <li key={p.key} className="sp-chip">
            <Icon name={p.isDir ? "folder" : "file-text"} size={14} />
            <span className="sp-chip-name" title={p.path}>
              {p.name}
            </span>
            <span className="sp-chip-size">{formatBytes(p.bytes)}</span>
            <button type="button" aria-label={`Remove ${p.name} from the selection`} onClick={() => onRemove(p.key)}>
              <Icon name="close" size={13} />
            </button>
          </li>
        ))}
      </ul>
      <button type="button" className="ghost sp-tray-clear" onClick={onClear}>
        Clear
      </button>
      <button type="button" className="primary sp-tray-move" onClick={onMove} disabled={disabled}>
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
