import { Icon } from "../../art/Icon";
import { Skeleton } from "../../ui/Skeleton";
import { formatBytes } from "../../utils";
import { CATEGORIES, CategoryIcon, type CategoryId } from "./categories";
import { plural } from "./format";

export type CardData =
  | { status: "loading" }
  | { status: "unscanned" }
  | { status: "scanning" }
  | { status: "empty" }
  | { status: "ready"; items: number; itemWord: string; bytes: number; more: boolean; note?: string };

type Props = {
  data: Record<CategoryId, CardData>;
  libraryBytes: number;
  onReview: (id: CategoryId) => void;
};

const TOKEN: Record<CategoryId, string> = {
  duplicates: "var(--cat-dup)",
  large: "var(--cat-large)",
  old: "var(--cat-old)",
  junk: "var(--cat-junk)",
};

export function CategoryCards({ data, libraryBytes, onReview }: Props) {
  return (
    <ul className="hk-cards" aria-label="Categories">
      {CATEGORIES.map((c, i) => {
        const d = data[c.id];
        const ready = d.status === "ready";
        const share = ready && libraryBytes > 0 ? Math.min(100, Math.max(2, (d.bytes / libraryBytes) * 100)) : 0;
        return (
          <li key={c.id} className={`hk-card card${ready ? " is-ready" : ""}`} style={{ "--cat": TOKEN[c.id], "--i": i } as React.CSSProperties}>
            <span className="hk-card-icon" aria-hidden="true">
              <CategoryIcon id={c.id} />
            </span>
            <h3>{c.title}</h3>
            <p className="hk-card-blurb muted">{c.blurb}</p>
            <div className="hk-card-figure">
              {d.status === "loading" && <Skeleton width="5rem" height="1.7rem" />}
              {d.status === "scanning" && <span className="hk-card-state muted">Scanning…</span>}
              {d.status === "unscanned" && <span className="hk-card-state muted">Not scanned yet</span>}
              {d.status === "empty" && (
                <span className="hk-card-state hk-card-clear">
                  <Icon name="check" size={16} /> Nothing to clear
                </span>
              )}
              {d.status === "ready" && (
                <>
                  <strong className="hk-card-size num">{d.more ? `${formatBytes(d.bytes)}+` : formatBytes(d.bytes)}</strong>
                  <span className="small muted num">
                    {d.more ? "First " : ""}
                    {plural(d.items, d.itemWord)}
                    {d.note ? ` · ${d.note}` : ""}
                  </span>
                </>
              )}
            </div>
            <div className="hk-card-bar" aria-hidden="true">
              <span style={{ width: `${share}%` }} />
            </div>
            {ready ? (
              <button type="button" className="hk-card-review" aria-label={`Review ${c.title.toLowerCase()}`} onClick={() => onReview(c.id)} data-category={c.id}>
                Review <Icon name="chevron-right" size={16} />
              </button>
            ) : (
              <span className="hk-card-review-spacer" />
            )}
          </li>
        );
      })}
    </ul>
  );
}
