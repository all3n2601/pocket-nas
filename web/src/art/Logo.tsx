import { useId } from "react";

type Props = { size?: number; animated?: boolean; wordmark?: boolean };

export function Logo({ size = 28, animated = false, wordmark = false }: Props) {
  const gid = `flame-${useId().replace(/:/g, "")}`;
  return (
    <span className="logo" style={{ display: "inline-flex", alignItems: "center", gap: size * 0.3 }}>
      <svg width={size} height={size} viewBox="0 0 32 32" aria-hidden="true">
        <defs>
          <linearGradient id={gid} x1="16" y1="30" x2="16" y2="2" gradientUnits="userSpaceOnUse">
            <stop offset="0" stopColor="var(--accent)" />
            <stop offset="1" stopColor="var(--accent-2)" />
          </linearGradient>
        </defs>
        <path
          fill={`url(#${gid})`}
          d="M16 2c.9 4.6 7.2 8 7.2 15.6A7.2 7.2 0 0 1 16 25a7.2 7.2 0 0 1-7.2-7.4c0-3 1.6-5.2 3.2-7 .2 2.2 1.3 3.4 2.6 3.8C14.2 11 14.4 6.2 16 2Z"
        />
        <path
          className={animated ? "flicker" : undefined}
          fill="var(--bg)"
          opacity="0.88"
          d="M16 14.8c.5 2.3 3.2 3.4 3.2 6a3.2 3.2 0 0 1-6.4 0c0-1.7 1.1-2.8 1.7-3.9.5.8 1 1.1 1.4 1.1-.2-1 0-2.2.1-3.2Z"
        />
        <path d="M7 28.5h18" stroke="var(--muted)" strokeWidth="1.75" strokeLinecap="round" fill="none" opacity="0.6" />
      </svg>
      {wordmark && (
        <span className="logo-word" style={{ fontWeight: 700, fontSize: size * 0.72, letterSpacing: "-0.03em" }}>
          Hearth
        </span>
      )}
    </span>
  );
}
