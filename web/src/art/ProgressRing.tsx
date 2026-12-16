import { ringGeometry } from "./ringGeometry";

type Props = { value: number | null; size?: number; label?: string };

const R = 9;

export function ProgressRing({ value, size = 24, label }: Props) {
  const determinate = value !== null && Number.isFinite(value);
  const g = ringGeometry(determinate ? value : 0, 1, R);
  const pct = Math.round(g.percent);
  return (
    <span
      className={`progress-ring${determinate ? "" : " indeterminate"}`}
      role="progressbar"
      aria-label={label ?? (determinate ? "Progress" : "Loading")}
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={determinate ? pct : undefined}
      style={{ width: size, height: size }}
    >
      <svg viewBox="0 0 24 24" width={size} height={size} aria-hidden="true">
        <circle className="pr-track" cx="12" cy="12" r={R} />
        <circle
          className="pr-arc"
          cx="12"
          cy="12"
          r={R}
          strokeDasharray={g.circumference}
          strokeDashoffset={determinate ? g.dashOffset : g.circumference * 0.72}
          transform="rotate(-90 12 12)"
        />
      </svg>
    </span>
  );
}
