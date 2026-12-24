import { useId } from "react";

type Props = { size?: number; animated?: boolean; wordmark?: boolean };

export function Logo({ size = 28, animated = false, wordmark = false }: Props) {
  const uid = useId().replace(/:/g, "");
  const bgId = `pocket-nas-bg-${uid}`;
  const sheenId = `pocket-nas-sheen-${uid}`;

  return (
    <span className="logo" style={{ display: "inline-flex", alignItems: "center", gap: size * 0.34 }}>
      <svg width={size} height={size} viewBox="0 0 32 32" aria-hidden="true" className="logo-mark">
        <defs>
          <linearGradient id={bgId} x1="4" y1="28" x2="28" y2="4" gradientUnits="userSpaceOnUse">
            <stop offset="0" stopColor="#1D4ED8" />
            <stop offset="0.55" stopColor="var(--accent)" />
            <stop offset="1" stopColor="var(--accent-2)" />
          </linearGradient>
          <linearGradient id={sheenId} x1="16" y1="2" x2="16" y2="18" gradientUnits="userSpaceOnUse">
            <stop offset="0" stopColor="#FFFFFF" stopOpacity="0.34" />
            <stop offset="1" stopColor="#FFFFFF" stopOpacity="0" />
          </linearGradient>
        </defs>
        <rect x="2" y="2" width="28" height="28" rx="9" fill={`url(#${bgId})`} />
        <rect x="2.75" y="2.75" width="26.5" height="26.5" rx="8.25" fill="none" stroke={`url(#${sheenId})`} strokeWidth="1.2" />
        <path
          d="M9.5 16.4 16 10.6l6.5 5.8v5.8a1.8 1.8 0 0 1-1.8 1.8h-9.4a1.8 1.8 0 0 1-1.8-1.8v-5.8Z"
          fill="#FFFFFF"
          fillOpacity="0.18"
          stroke="#FFFFFF"
          strokeWidth="1.65"
          strokeLinejoin="round"
        />
        <rect
          className={animated ? "flicker" : undefined}
          x="13.5"
          y="16.4"
          width="5"
          height="7.6"
          rx="2.5"
          fill="#FFFFFF"
          fillOpacity="0.96"
        />
        <circle cx="16" cy="7.3" r="1.45" fill="#FFFFFF" fillOpacity="0.9" />
      </svg>
      {wordmark && (
        <span className="logo-word" style={{ fontWeight: 720, fontSize: size * 0.68, letterSpacing: "-0.035em" }}>
          Pocket NAS
        </span>
      )}
    </span>
  );
}
