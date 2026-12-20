import { useEffect, useId, useState } from "react";
import type { Disk } from "../types";
import { ringGeometry } from "./ringGeometry";

type Props = { used: number; total: number; kind: Disk["kind"]; label: string };

const R = 40;

export function StorageRing({ used, total, kind, label }: Props) {
  const uid = useId().replace(/:/g, "");
  const gid = `ring-${uid}`;
  const { percent, circumference, dashOffset } = ringGeometry(used, total, R);
  const rounded = Math.round(percent);
  const [armed, setArmed] = useState(false);

  useEffect(() => {
    const frame = requestAnimationFrame(() => setArmed(true));
    return () => cancelAnimationFrame(frame);
  }, []);

  const critical = percent >= 90;
  return (
    <div
      className={`storage-ring${critical ? " is-critical" : ""}`}
      data-kind={kind}
      role="img"
      aria-label={`${label}: ${rounded}% used`}
    >
      <svg viewBox="0 0 96 96" width="100%" height="100%" aria-hidden="true">
        <defs>
          <linearGradient id={gid} x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" stopColor={critical ? "var(--danger)" : "var(--accent)"} />
            <stop offset="1" stopColor={critical ? "#FB7185" : "var(--accent-2)"} />
          </linearGradient>
        </defs>
        <circle className="ring-halo" cx="48" cy="48" r={R - 7} />
        <circle className="ring-track" cx="48" cy="48" r={R} />
        <circle
          className="ring-arc"
          cx="48"
          cy="48"
          r={R}
          stroke={`url(#${gid})`}
          strokeDasharray={circumference}
          strokeDashoffset={armed ? dashOffset : circumference}
          transform="rotate(-90 48 48)"
        />
      </svg>
      <span className="ring-value num">{rounded}%</span>
    </div>
  );
}
