import { useEffect, useId, useState, type ReactNode } from "react";

export type RingSegment = { id: string; value: number; color: string };

const R = 92;
const C = 2 * Math.PI * R;

type RingProps = {
  /** `segments`: a full ring split between categories. `progress`: one arc, `null` when the amount is unknown. `done`: full, with a check. */
  mode: "segments" | "progress" | "done";
  segments?: RingSegment[];
  progress?: number | null;
  label: string;
  children?: ReactNode;
};

/**
 * The big gauge in the hero. In `segments` mode the ring is always a full circle
 * and each category takes its share of what can be reclaimed.
 */
export function ReclaimRing({ mode, segments = [], progress = null, label, children }: RingProps) {
  const uid = useId().replace(/:/g, "");
  const [armed, setArmed] = useState(false);
  useEffect(() => {
    const frame = requestAnimationFrame(() => setArmed(true));
    return () => cancelAnimationFrame(frame);
  }, []);

  const live = segments.filter((s) => s.value > 0);
  const total = live.reduce((sum, s) => sum + s.value, 0);
  // A thin slice still needs to be visible, so every non-empty segment gets at least 4%.
  const shares = live.map((s) => Math.max(0.04, s.value / Math.max(1, total)));
  const norm = shares.reduce((a, b) => a + b, 0) || 1;
  const gap = live.length > 1 ? 7 : 0;
  let offset = 0;
  const arcs = live.map((s, i) => {
    const full = (shares[i] / norm) * C;
    const len = Math.max(1, full - gap);
    const arc = { id: s.id, color: s.color, len, start: offset };
    offset += full;
    return arc;
  });

  const determinate = mode === "progress" && progress !== null;
  return (
    <div className={`hk-ring hk-ring-${mode}${mode === "progress" && !determinate ? " is-indeterminate" : ""}`} role="img" aria-label={label}>
      <svg viewBox="0 0 220 220" aria-hidden="true">
        <defs>
          <linearGradient id={`hk-g-${uid}`} x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" stopColor="var(--accent)" />
            <stop offset="1" stopColor="var(--accent-2)" />
          </linearGradient>
        </defs>
        <circle className="hk-ring-track" cx="110" cy="110" r={R} />
        <g transform="rotate(-90 110 110)">
          {mode === "segments" &&
            arcs.map((a) => (
              <circle
                key={a.id}
                className="hk-ring-arc"
                cx="110"
                cy="110"
                r={R}
                stroke={a.color}
                strokeDasharray={`${armed ? a.len : 0} ${C}`}
                strokeDashoffset={-a.start}
              />
            ))}
          {mode === "progress" && (
            <circle
              className="hk-ring-arc hk-ring-run"
              cx="110"
              cy="110"
              r={R}
              stroke={`url(#hk-g-${uid})`}
              strokeDasharray={`${determinate ? Math.max(0.02, progress as number) * C : C * 0.24} ${C}`}
            />
          )}
          {mode === "done" && (
            <circle className="hk-ring-arc" cx="110" cy="110" r={R} stroke="var(--success)" strokeDasharray={`${armed ? C : 0} ${C}`} />
          )}
        </g>
        {mode === "done" && <path className="hk-ring-check" d="m81 112 20 20 40-44" />}
      </svg>
      {children && <div className="hk-ring-center">{children}</div>}
    </div>
  );
}

/** Idle illustration: a magnifier over a few files, with a sparkle. Drawn with theme colours only. */
export function IdleArt() {
  return (
    <svg className="hk-idle-art" viewBox="0 0 220 220" role="img" aria-label="A magnifying glass over a stack of files" fill="none">
      <circle className="hk-art-halo" cx="110" cy="112" r="92" />
      <g className="hk-art-sheets">
        <rect className="hk-art-sheet back" x="52" y="58" width="78" height="98" rx="12" transform="rotate(-8 91 107)" />
        <rect className="hk-art-sheet mid" x="64" y="52" width="78" height="98" rx="12" transform="rotate(4 103 101)" />
        <rect className="hk-art-sheet front" x="78" y="60" width="78" height="98" rx="12" />
        <path className="hk-art-line" d="M94 86h46M94 102h46M94 118h28" />
      </g>
      <g className="hk-art-lens">
        <circle className="hk-art-glass" cx="146" cy="136" r="30" />
        <path className="hk-art-handle" d="m168 158 22 22" />
        <path className="hk-art-glint" d="M131 126a17 17 0 0 1 11-9" />
      </g>
      <path className="hk-art-spark" d="M46 66v14M39 73h14" />
      <path className="hk-art-spark s2" d="M182 70v10M177 75h10" />
      <circle className="hk-art-dot" cx="60" cy="168" r="4" />
    </svg>
  );
}

/** The satisfying tick for the "Freed" result. */
export function CheckBurst() {
  return (
    <svg className="hk-burst" viewBox="0 0 120 120" aria-hidden="true" fill="none">
      <circle className="hk-burst-pulse" cx="60" cy="60" r="44" />
      <circle className="hk-burst-ring" cx="60" cy="60" r="44" />
      <path className="hk-burst-check" d="m40 62 14 14 27-30" />
    </svg>
  );
}
