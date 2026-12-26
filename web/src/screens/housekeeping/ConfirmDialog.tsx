import { useRef } from "react";
import { Icon } from "../../art/Icon";
import { formatBytes } from "../../utils";
import { plural } from "./format";
import { useDialog } from "./hooks";
import type { ConfirmInfo } from "./model";

type Props = { info: ConfirmInfo; busy: boolean; onConfirm: () => void; onCancel: () => void };

function sample(names: string[]): string {
  if (names.length === 0) return "";
  const shown = names.slice(0, 3);
  const rest = names.length - shown.length;
  const list = shown.join(", ");
  return rest > 0 ? `${list} and ${plural(rest, "more item")}` : list;
}

export function ConfirmDialog({ info, busy, onConfirm, onCancel }: Props) {
  const ref = useRef<HTMLDivElement>(null);
  useDialog(ref, onCancel);
  return (
    <div className="hk-confirm-scrim" onMouseDown={(e) => e.target === e.currentTarget && onCancel()}>
      <div ref={ref} className="hk-confirm" role="alertdialog" aria-modal="true" aria-labelledby="hk-confirm-title" aria-describedby="hk-confirm-body">
        <span className="hk-confirm-icon" aria-hidden="true">
          <Icon name="trash" size={22} />
        </span>
        <h3 id="hk-confirm-title">
          Move {plural(info.count, "item")} to the trash?
        </h3>
        <div id="hk-confirm-body" className="hk-confirm-body">
          <p>
            {formatBytes(info.bytes)} will leave your library, including {sample(info.names)}.
          </p>
          {info.folders.length > 0 && (
            <p>
              {info.folders.length === 1 ? "The folder" : "The folders"} {info.folders.join(", ")} will move with everything inside.
            </p>
          )}
          <p className="hk-confirm-undo">
            <Icon name="undo" size={16} /> Nothing is deleted permanently. Items stay in the trash for 30 days, and you can restore them from there.
          </p>
        </div>
        <div className="hk-confirm-actions">
          <button type="button" data-autofocus onClick={onCancel}>
            Cancel
          </button>
          <button type="button" className="hk-danger" disabled={busy} onClick={onConfirm}>
            Move to trash
          </button>
        </div>
      </div>
    </div>
  );
}
