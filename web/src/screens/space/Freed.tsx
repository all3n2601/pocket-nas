import { useRef } from "react";
import { formatBytes } from "../../utils";
import { useCountUp, useDialog } from "../housekeeping/hooks";
import { plural } from "../housekeeping/format";
import { DoneCheck } from "./Art";

export type Result = {
  trashed: number;
  freed: number;
  failed: { path: string; name: string; reason: string }[];
};

type Props = { result: Result; onDone: () => void; onOpenTrash: () => void };

/** Plain words for the short messages the server sends back. */
export function reasonFor(error: string): string {
  switch (error) {
    case "not found":
      return "it is already gone";
    case "share is read-only":
      return "this drive is read-only";
    case "share is offline":
      return "this drive is offline";
    case "folder is not empty":
      return "the folder has changed";
    default:
      return error || "something went wrong";
  }
}

/** The "all done" card. The map behind it has already updated. */
export function Freed({ result, onDone, onOpenTrash }: Props) {
  const ref = useRef<HTMLDivElement>(null);
  useDialog(ref, onDone);
  const shown = useCountUp(result.freed, 1100);
  const ok = result.trashed > 0;
  return (
    <div className="hk-confirm-scrim" onMouseDown={(e) => e.target === e.currentTarget && onDone()}>
      <div ref={ref} className="hk-confirm sp-freed" role="dialog" aria-modal="true" aria-labelledby="sp-freed-title" aria-describedby="sp-freed-body">
        {ok ? <DoneCheck /> : null}
        <h3 id="sp-freed-title">{ok ? `Freed ${formatBytes(Math.round(shown))}` : "Nothing was moved"}</h3>
        <div id="sp-freed-body" className="hk-confirm-body">
          {ok && (
            <p>
              Moved {plural(result.trashed, "item")} to the trash. Nothing is gone for good: you can bring things back from the trash for 30 days.
            </p>
          )}
          {result.failed.length > 0 && (
            <div className="sp-failed" role="alert">
              <p>
                {ok ? `${plural(result.failed.length, "item")} could not be moved:` : "These items could not be moved:"}
              </p>
              <ul>
                {result.failed.slice(0, 4).map((f) => (
                  <li key={f.path}>
                    <strong>{f.name}</strong>, {f.reason}
                  </li>
                ))}
                {result.failed.length > 4 && <li>and {plural(result.failed.length - 4, "more item")}</li>}
              </ul>
            </div>
          )}
        </div>
        <div className="hk-confirm-actions">
          {ok && (
            <button type="button" className="ghost" onClick={onOpenTrash}>
              Open trash
            </button>
          )}
          <button type="button" className="primary" data-autofocus onClick={onDone}>
            {ok ? "Keep tidying" : "Close"}
          </button>
        </div>
      </div>
    </div>
  );
}
