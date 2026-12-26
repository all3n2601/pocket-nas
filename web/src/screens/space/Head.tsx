import { forwardRef } from "react";
import { Icon } from "../../art/Icon";
import type { Share, SpaceCategory, SpaceFolder } from "../../types";
import { formatBytes, timeAgo } from "../../utils";
import { plural } from "../housekeeping/format";
import { CATEGORY_LABEL, percent } from "./categories";

type Crumb = { label: string; path: string };

type Props = {
  data: SpaceFolder;
  rootLabel: string;
  crumbs: Crumb[];
  /** Bytes in the whole share, to say how much of it this folder is. */
  rootTotal: number | null;
  shares: Share[];
  onShare: (id: number) => void;
  onGo: (path: string) => void;
  onBack: () => void;
  scanning: boolean;
  onScan: () => void;
  legend: SpaceCategory[];
  /** Nothing to total up yet (empty or still being scanned), so leave the big number out. */
  bare?: boolean;
};

export const Head = forwardRef<HTMLHeadingElement, Props>(function Head(
  { data, rootLabel, crumbs, rootTotal, shares, onShare, onGo, onBack, scanning, onScan, legend, bare },
  headingRef,
) {
  const atRoot = data.parent === null;
  const title = atRoot ? "What is taking up space" : (crumbs[crumbs.length - 1]?.label ?? rootLabel);
  const multi = shares.length > 1;
  const wholeName = multi ? data.share_name : "your files";
  return (
    <div className="sp-head">
      <div className="sp-nav">
        <button type="button" className="ghost sp-back" onClick={onBack} disabled={atRoot} aria-label={atRoot ? "Back (you are at the top)" : "Back to the folder above"}>
          <Icon name="arrow-left" size={18} /> Back
        </button>
        <nav aria-label="Where you are" className="sp-crumbs">
          <ol>
            {crumbs.map((c, i) => {
              const last = i === crumbs.length - 1;
              return (
                <li key={c.path || "root"}>
                  {last ? (
                    <span aria-current="page">{c.label}</span>
                  ) : (
                    <button type="button" onClick={() => onGo(c.path)}>
                      {c.label}
                    </button>
                  )}
                  {!last && <Icon name="chevron-right" size={14} />}
                </li>
              );
            })}
          </ol>
        </nav>
        <button type="button" className="ghost sp-scan" onClick={onScan} disabled={scanning} aria-label={scanning ? "Scanning your files" : "Scan again"}>
          <span className={scanning ? "sp-spin" : undefined}>
            <Icon name="refresh" size={16} />
          </span>
          <span className="sp-scan-label">{scanning ? "Scanning…" : "Scan again"}</span>
        </button>
      </div>

      {multi && (
        <div className="sp-shares" role="group" aria-label="Choose a drive">
          {shares.map((s) => (
            <button key={s.id} type="button" className={s.id === data.share_id ? "is-on" : ""} aria-pressed={s.id === data.share_id} onClick={() => onShare(s.id)}>
              <Icon name="disk" size={15} /> {s.name}
              {!s.online && <span className="badge">offline</span>}
            </button>
          ))}
        </div>
      )}

      {bare ? <h2 id="sp-folder" ref={headingRef} tabIndex={-1} className="sr-only">{title}</h2> : (
      <div className="sp-summary">
        <div className="sp-summary-main">
          <h2 id="sp-folder" ref={headingRef} tabIndex={-1} className="sp-title">
            {title}
          </h2>
          <p className="sp-big" data-testid="sp-total">
            {formatBytes(data.total_bytes)}
          </p>
          <p className="sp-sub">
            <span>
              {plural(data.total_files, "file").replace(/^\d+/, (n) => Number(n).toLocaleString())}
              {atRoot ? "" : rootTotal ? `, ${percent(data.total_bytes, rootTotal)} of ${wholeName}` : ""}
            </span>
            {data.scanned_at && (
              <span className="sp-fresh">
                <span className="live-dot" aria-hidden="true" /> Checked {timeAgo(data.scanned_at).toLowerCase()}
              </span>
            )}
          </p>
        </div>
        {legend.length > 0 && (
          <ul className="sp-legend" aria-label="What the colours mean">
            {legend.map((c) => (
              <li key={c} className={`sp-cat-${c}`}>
                <span className="sp-dot" aria-hidden="true" /> {CATEGORY_LABEL[c]}
              </li>
            ))}
          </ul>
        )}
      </div>
      )}
    </div>
  );
});
