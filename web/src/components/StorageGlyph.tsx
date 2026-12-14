import { useEffect, useId, useState } from "react";
import type { Disk } from "../types";

type Props = {
  kind: Disk["kind"];
  usedPercent: number;
};

export function StorageGlyph({ kind, usedPercent }: Props) {
  const pct = Math.max(0, Math.min(100, usedPercent));
  const [drawn, setDrawn] = useState(0);
  const clipId = `bay-${useId().replace(/:/g, "")}`;
  const external = kind === "external";
  const accent = external ? "#f0a202" : kind === "unknown" ? "#5b6b7c" : "#2f6fed";
  const wash = external ? "#fff4dc" : kind === "unknown" ? "#eef2f6" : "#e7f0ff";

  useEffect(() => {
    const frame = requestAnimationFrame(() => setDrawn(pct));
    return () => cancelAnimationFrame(frame);
  }, [pct]);

  return (
    <svg
      className={`storage-glyph ${external ? "is-external" : "is-internal"}`}
      viewBox="0 0 96 72"
      aria-hidden="true"
    >
      <rect x="2" y="10" width="60" height="52" rx="12" fill={wash} stroke={accent} strokeWidth="1.6" />
      <clipPath id={clipId}>
        <rect x="8" y="16" width="48" height="40" rx="8" />
      </clipPath>
      <g clipPath={`url(#${clipId})`}>
        <rect
          className="level"
          x="8"
          y="16"
          width="48"
          height="40"
          fill={accent}
          opacity="0.34"
          style={{ transform: `scaleY(${drawn / 100})` }}
        />
      </g>
      {external ? (
        <>
          <rect x="60" y="28" width="12" height="16" rx="2" fill={accent} />
          <path className="stream" d="M74 36h14" stroke={accent} strokeWidth="2.2" strokeLinecap="round" />
        </>
      ) : (
        <>
          <g className="platter">
            <circle cx="32" cy="36" r="13" fill="#fff" stroke={accent} strokeWidth="1.5" />
            <circle cx="32" cy="36" r="6.5" fill="none" stroke={accent} strokeWidth="1.2" />
            <path
              d="M32 24.2v5.4M32 42.4v5.4M20.2 36h5.4M38.4 36h5.4"
              stroke={accent}
              strokeWidth="1.2"
              strokeLinecap="round"
            />
          </g>
          <circle cx="32" cy="36" r="2.2" fill={accent} />
          <path d="M46 20c7 7 7 25 0 32" fill="none" stroke={accent} strokeWidth="1.5" strokeLinecap="round" />
        </>
      )}
      <circle className="led" cx="54" cy="18" r="2.2" fill="#22a06b" />
      <circle cx="80" cy="36" r="13" fill="#fff" stroke="#e6edf5" strokeWidth="4" />
      <circle
        className="arc"
        cx="80"
        cy="36"
        r="13"
        fill="none"
        stroke={accent}
        strokeWidth="4"
        strokeLinecap="round"
        pathLength={100}
        style={{ strokeDasharray: `${drawn} 100` }}
        transform="rotate(-90 80 36)"
      />
    </svg>
  );
}
