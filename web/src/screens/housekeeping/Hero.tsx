import { Icon } from "../../art/Icon";
import { Skeleton } from "../../ui/Skeleton";
import { formatBytes } from "../../utils";
import { IdleArt, ReclaimRing } from "./Art";
import { byteParts, plural } from "./format";
import { useCountUp } from "./hooks";

export type HeroState =
  | { kind: "loading" }
  | { kind: "failed" }
  | { kind: "empty-index" }
  | { kind: "idle" }
  | { kind: "scanning"; done: number; total: number }
  | { kind: "ready"; dupBytes: number; junkBytes: number; dupCopies: number; junkItems: number; libraryBytes: number; reviewBytes: number }
  | { kind: "tidy" };

type Props = {
  state: HeroState;
  /** Bytes moved to the trash during this visit. */
  freed: number;
  onScan: () => void;
  onIndexScan: () => void;
  onReview: () => void;
  onRetry: () => void;
};

function Amount({ bytes, testId }: { bytes: number; testId?: string }) {
  const shown = useCountUp(bytes);
  // Counting up stays in the final unit; counting down follows the unit it is passing through.
  const parts = byteParts(Math.max(shown, bytes));
  const scale = parts.value === 0 ? 1 : Math.max(shown, bytes) / parts.value;
  const value = shown / scale;
  const final = formatBytes(bytes);
  return (
    <>
      <span className="hk-amount num" aria-hidden="true">
        <span className="hk-amount-value">{value.toFixed(parts.digits)}</span>
        <span className="hk-amount-unit">{parts.unit}</span>
      </span>
      {/* Screen readers get the final figure, not every step of the count. */}
      <span className="sr-only" data-testid={testId}>
        {final}
      </span>
    </>
  );
}

export function Hero({ state, freed, onScan, onIndexScan, onReview, onRetry }: Props) {
  if (state.kind === "loading") {
    return (
      <section className="hk-hero card" aria-busy="true" aria-label="Summary">
        <div className="hk-hero-slot">
          <Skeleton width="200px" height="200px" radius="50%" />
        </div>
        <div className="hk-hero-copy">
          <Skeleton width="55%" height="1.6rem" />
          <Skeleton width="85%" height="1rem" />
          <Skeleton width="150px" height="2.6rem" radius="12px" />
        </div>
      </section>
    );
  }

  if (state.kind === "failed") {
    return (
      <section className="hk-hero card" aria-label="Summary">
        <div className="hk-hero-slot">
          <ReclaimRing mode="segments" label="Nothing to show yet">
            <span className="hk-ring-icon">
              <Icon name="warning" size={44} />
            </span>
          </ReclaimRing>
        </div>
        <div className="hk-hero-copy">
          <h2>Could not check your files</h2>
          <p className="muted">Pocket NAS could not reach the file index. Check the connection and try again.</p>
          <div className="hk-hero-actions">
            <button type="button" className="primary" onClick={onRetry}>
              Try again
            </button>
          </div>
        </div>
      </section>
    );
  }

  if (state.kind === "empty-index") {
    return (
      <section className="hk-hero card" aria-label="Summary">
        <div className="hk-hero-slot">
          <IdleArt />
        </div>
        <div className="hk-hero-copy">
          <h2>Nothing indexed yet</h2>
          <p className="muted">
            Scan your shares once so Pocket NAS can see what is taking up space. Nothing to scan yet? Add a folder in
            Settings first, or try the sample files from Home.
          </p>
          <div className="hk-hero-actions">
            <button type="button" className="primary" onClick={onIndexScan}>
              Scan now
            </button>
          </div>
        </div>
      </section>
    );
  }

  if (state.kind === "idle") {
    return (
      <section className="hk-hero card" aria-label="Summary">
        <div className="hk-hero-slot">
          <IdleArt />
        </div>
        <div className="hk-hero-copy">
          <h2>Find what you can clear</h2>
          <p className="muted">
            Pocket NAS looks for duplicate files, junk, and files that are big or old. Nothing changes until you review it, and anything you clear goes to the trash first.
          </p>
          <div className="hk-hero-actions">
            <button type="button" className="primary hk-cta" onClick={onScan}>
              <Icon name="sparkles" size={18} /> Scan my files
            </button>
          </div>
        </div>
      </section>
    );
  }

  if (state.kind === "scanning") {
    const hashing = state.total > 0;
    const progress = hashing ? state.done / state.total : null;
    return (
      <section className="hk-hero card" aria-label="Summary" aria-busy="true">
        <div className="hk-hero-slot">
          <ReclaimRing mode="progress" progress={progress} label={hashing ? `Scanning: ${Math.round((progress ?? 0) * 100)}% done` : "Scanning"}>
            <span className="hk-ring-percent num" aria-hidden="true">
              {hashing ? `${Math.round((progress ?? 0) * 100)}%` : <Icon name="search" size={40} />}
            </span>
          </ReclaimRing>
        </div>
        <div className="hk-hero-copy">
          <h2>Scanning your files</h2>
          <p className="muted" role="status">
            {hashing ? `Hashing ${state.done} of ${state.total} files…` : "Preparing…"}
          </p>
          <p className="small muted">{hashing ? "Comparing what is inside each file, not just its name." : "Refreshing the file index first."}</p>
        </div>
      </section>
    );
  }

  if (state.kind === "tidy") {
    return (
      <section className="hk-hero card is-tidy" aria-label="Summary">
        <div className="hk-hero-slot">
          <ReclaimRing mode="done" label="All tidy" />
        </div>
        <div className="hk-hero-copy">
          <h2>Everything is tidy</h2>
          <p className="muted">
            No duplicates or junk to clear right now.
            {freed > 0 && ` You freed ${formatBytes(freed)} on this visit.`}
          </p>
          <div className="hk-hero-actions">
            <button type="button" onClick={onScan}>
              Scan again
            </button>
          </div>
        </div>
      </section>
    );
  }

  const total = state.dupBytes + state.junkBytes;
  const pct = state.libraryBytes > 0 ? (total / state.libraryBytes) * 100 : 0;
  const pctText = pct < 1 ? "less than 1%" : `${Math.round(pct)}%`;
  return (
    <section className="hk-hero card is-ready" aria-label="Summary">
      <div className="hk-hero-slot">
        <ReclaimRing
          mode="segments"
          label={`${formatBytes(total)} can be reclaimed`}
          segments={[
            { id: "duplicates", value: state.dupBytes, color: "var(--cat-dup)" },
            { id: "junk", value: state.junkBytes, color: "var(--cat-junk)" },
          ]}
        >
          <Amount bytes={total} testId="hk-reclaimable" />
          <span className="hk-ring-caption">can be reclaimed</span>
        </ReclaimRing>
      </div>
      <div className="hk-hero-copy">
        <h2>Ready to tidy up</h2>
        <ul className="hk-legend">
          {state.dupBytes > 0 && (
            <li>
              <i style={{ background: "var(--cat-dup)" }} aria-hidden="true" />
              <span>{plural(state.dupCopies, "extra copy")}</span>
              <strong className="num">{formatBytes(state.dupBytes)}</strong>
            </li>
          )}
          {state.junkItems > 0 && (
            <li>
              <i style={{ background: "var(--cat-junk)" }} aria-hidden="true" />
              <span>{plural(state.junkItems, "junk item")}</span>
              <strong className="num">{formatBytes(state.junkBytes)}</strong>
            </li>
          )}
        </ul>
        <p className="muted">
          That is {pctText} of your {formatBytes(state.libraryBytes)} library. Anything you clear goes to the trash first, so you can undo it for 30 days.
          {state.reviewBytes > 0 && ` Large and old files add up to ${formatBytes(state.reviewBytes)} more to look through.`}
        </p>
        <div className="hk-hero-actions">
          <button type="button" className="primary hk-cta" onClick={onReview}>
            Review and clean
          </button>
          <button type="button" className="ghost" onClick={onScan}>
            Scan again
          </button>
        </div>
      </div>
    </section>
  );
}
