import { useId } from "react";

const wrap = {
  viewBox: "0 0 160 120",
  width: 160,
  height: 120,
  fill: "none",
  "aria-hidden": true as const,
  className: "illustration",
};

export function EmptyFolder() {
  const id = useId().replace(/:/g, "");
  return (
    <svg {...wrap}>
      <defs>
        <linearGradient id={`ef-grad-${id}`} x1="30" y1="30" x2="130" y2="96" gradientUnits="userSpaceOnUse">
          <stop offset="0" stopColor="var(--accent)" stopOpacity="0.18" />
          <stop offset="1" stopColor="var(--accent-2)" stopOpacity="0.06" />
        </linearGradient>
        <radialGradient id={`ef-halo-${id}`} cx="50%" cy="50%" r="50%">
          <stop offset="0" stopColor="var(--accent)" stopOpacity="0.22" />
          <stop offset="1" stopColor="var(--accent)" stopOpacity="0" />
        </radialGradient>
      </defs>
      <circle className="ill-breathe" cx="80" cy="60" r="54" fill={`url(#ef-halo-${id})`} />
      <ellipse cx="80" cy="105" rx="44" ry="5.5" className="ill-shadow" />
      <g className="ill-float">
        <path className="ill-back" d="M32 34a8 8 0 0 1 8-8h22l8 9h50a8 8 0 0 1 8 8v44a8 8 0 0 1-8 8H40a8 8 0 0 1-8-8V34Z" />
        <rect x="44" y="39" width="72" height="14" rx="5" fill={`url(#ef-grad-${id})`} stroke="var(--line-strong)" strokeWidth="1" />
        <path className="ill-front" d="M28 53a8 8 0 0 1 8-8h88a8 8 0 0 1 8 8l-4 37a8 8 0 0 1-8 7H40a8 8 0 0 1-8-7l-4-37Z" />
        <path d="M28 53a8 8 0 0 1 8-8h88a8 8 0 0 1 8 8l-4 37a8 8 0 0 1-8 7H40a8 8 0 0 1-8-7l-4-37Z" fill={`url(#ef-grad-${id})`} />
        <circle cx="80" cy="71" r="11.5" fill="var(--accent-soft)" />
        <path className="ill-spark" d="M80 65.5v11M74.5 71h11" />
      </g>
      <circle className="ill-dot d1" cx="24" cy="31" r="3" />
      <circle className="ill-dot d2" cx="139" cy="24" r="2.2" />
      <path className="ill-spark s2" d="M141 56v6M138 59h6" />
      <path className="ill-spark s2" d="M20 68v5M17.5 70.5h5" />
    </svg>
  );
}

export function EmptyPhotos() {
  const id = useId().replace(/:/g, "");
  return (
    <svg {...wrap}>
      <defs>
        <linearGradient id={`ep-sky-${id}`} x1="50" y1="30" x2="118" y2="92" gradientUnits="userSpaceOnUse">
          <stop offset="0" stopColor="var(--accent-2)" stopOpacity="0.24" />
          <stop offset="1" stopColor="var(--accent)" stopOpacity="0.06" />
        </linearGradient>
        <radialGradient id={`ep-halo-${id}`} cx="50%" cy="50%" r="50%">
          <stop offset="0" stopColor="var(--accent-2)" stopOpacity="0.22" />
          <stop offset="1" stopColor="var(--accent-2)" stopOpacity="0" />
        </radialGradient>
      </defs>
      <circle className="ill-breathe" cx="80" cy="60" r="54" fill={`url(#ep-halo-${id})`} />
      <ellipse cx="80" cy="105" rx="44" ry="5.5" className="ill-shadow" />
      <g className="ill-float">
        <rect className="ill-back" x="42" y="21" width="68" height="62" rx="12" transform="rotate(-9 76 52)" />
        <g transform="rotate(5 84 61)">
          <rect className="ill-front" x="50" y="29" width="68" height="62" rx="12" />
          <rect x="55" y="34" width="58" height="44" rx="8" fill={`url(#ep-sky-${id})`} />
          <circle className="ill-sun" cx="72" cy="49" r="6.5" />
          <path d="m55 75 18-17 11 11 8-7 21 16H55Z" fill="var(--accent-soft)" />
          <path className="ill-hill" d="m55 75 18-17 11 11 8-7 21 16" />
        </g>
      </g>
      <circle className="ill-dot d1" cx="28" cy="40" r="2.8" />
      <circle className="ill-dot d2" cx="136" cy="78" r="2.2" />
      <path className="ill-spark s2" d="M136 30v7M132.5 33.5h7" />
    </svg>
  );
}

export function OfflineShare() {
  const id = useId().replace(/:/g, "");
  return (
    <svg {...wrap}>
      <defs>
        <linearGradient id={`os-grad-${id}`} x1="36" y1="42" x2="124" y2="86" gradientUnits="userSpaceOnUse">
          <stop offset="0" stopColor="var(--accent)" stopOpacity="0.16" />
          <stop offset="1" stopColor="var(--accent-2)" stopOpacity="0.04" />
        </linearGradient>
      </defs>
      <ellipse cx="80" cy="105" rx="44" ry="5.5" className="ill-shadow" />
      <g className="ill-float">
        <rect className="ill-front" x="34" y="42" width="92" height="44" rx="13" />
        <rect x="34" y="42" width="92" height="44" rx="13" fill={`url(#os-grad-${id})`} />
        <path className="ill-hill" d="M48 70h22M48 61h10" />
        <circle cx="106" cy="64" r="6" fill="var(--danger-soft)" />
        <circle cx="106" cy="64" r="2.8" fill="var(--danger)" />
        <path className="ill-spark" d="M80 42V26M70 26h20" />
      </g>
      <path className="ill-spark s2" d="M68 15l-5-5M92 15l5-5" />
      <circle className="ill-dot d1" cx="25" cy="54" r="2.5" />
      <circle className="ill-dot d2" cx="136" cy="36" r="2" />
    </svg>
  );
}

export function EmptyTrash() {
  const id = useId().replace(/:/g, "");
  return (
    <svg {...wrap}>
      <defs>
        <radialGradient id={`et-halo-${id}`} cx="50%" cy="50%" r="50%">
          <stop offset="0" stopColor="var(--accent)" stopOpacity="0.18" />
          <stop offset="1" stopColor="var(--accent)" stopOpacity="0" />
        </radialGradient>
      </defs>
      <circle className="ill-breathe" cx="80" cy="60" r="52" fill={`url(#et-halo-${id})`} />
      <ellipse cx="80" cy="105" rx="38" ry="5" className="ill-shadow" />
      <g className="ill-float">
        <path className="ill-back" d="M56 36h48l-4 58a8 8 0 0 1-8 7H68a8 8 0 0 1-8-7l-4-58Z" />
        <rect className="ill-front" x="48" y="30" width="64" height="10" rx="5" />
        <path className="ill-spark" d="M68 29v-5a4 4 0 0 1 4-4h16a4 4 0 0 1 4 4v5" />
        <path className="ill-hill" d="M69 52v34M80 52v34M91 52v34" opacity="0.55" />
      </g>
      <circle className="ill-dot d1" cx="35" cy="40" r="2.6" />
      <circle className="ill-dot d2" cx="128" cy="48" r="2.2" />
      <path className="ill-spark s2" d="M126 24v6M123 27h6" />
    </svg>
  );
}

export function EmptyFavorites() {
  const id = useId().replace(/:/g, "");
  return (
    <svg {...wrap}>
      <defs>
        <linearGradient id={`est-g-${id}`} x1="56" y1="28" x2="104" y2="92" gradientUnits="userSpaceOnUse">
          <stop offset="0" stopColor="var(--accent-2)" stopOpacity="0.28" />
          <stop offset="1" stopColor="var(--accent)" stopOpacity="0.08" />
        </linearGradient>
        <radialGradient id={`est-h-${id}`} cx="50%" cy="50%" r="50%">
          <stop offset="0" stopColor="var(--accent-2)" stopOpacity="0.2" />
          <stop offset="1" stopColor="var(--accent-2)" stopOpacity="0" />
        </radialGradient>
      </defs>
      <circle className="ill-breathe" cx="80" cy="60" r="52" fill={`url(#est-h-${id})`} />
      <circle cx="80" cy="60" r="36" stroke="var(--line-strong)" strokeWidth="1.2" strokeDasharray="3 5" className="ill-orbit" />
      <g className="ill-float">
        <path
          d="m80 28 9.2 18.6 20.6 3-14.9 14.5 3.5 20.5L80 74.9 61.6 84.6l3.5-20.5-14.9-14.5 20.6-3L80 28Z"
          fill={`url(#est-g-${id})`}
          stroke="var(--accent)"
          strokeWidth="2"
          strokeLinejoin="round"
        />
      </g>
      <circle className="ill-dot d1" cx="38" cy="34" r="2.8" />
      <circle className="ill-dot d2" cx="122" cy="84" r="2.4" />
      <path className="ill-spark s2" d="M128 32v6M125 35h6" />
    </svg>
  );
}

export function FilesHeroArt() {
  const id = useId().replace(/:/g, "");
  return (
    <svg viewBox="0 0 180 100" width="180" height="100" fill="none" aria-hidden="true" className="hero-art">
      <defs>
        <linearGradient id={`fha-${id}`} x1="20" y1="10" x2="160" y2="90" gradientUnits="userSpaceOnUse">
          <stop offset="0" stopColor="var(--accent)" stopOpacity="0.28" />
          <stop offset="1" stopColor="var(--accent-2)" stopOpacity="0.06" />
        </linearGradient>
      </defs>
      <g className="ill-float">
        <rect x="28" y="18" width="92" height="62" rx="12" fill="var(--surface)" stroke="var(--line-strong)" strokeWidth="1.2" transform="rotate(-6 74 49)" />
        <rect x="52" y="24" width="96" height="64" rx="12" fill={`url(#fha-${id})`} stroke="var(--accent)" strokeWidth="1.5" strokeOpacity="0.55" transform="rotate(4 100 56)" />
        <path d="M74 46h42M74 56h28M74 66h18" stroke="var(--accent)" strokeWidth="2.2" strokeLinecap="round" strokeOpacity="0.65" transform="rotate(4 100 56)" />
      </g>
      <circle className="ill-dot d1" cx="22" cy="30" r="3" />
      <circle className="ill-dot d2" cx="162" cy="22" r="2.5" />
      <path className="ill-spark s2" d="M164 68v6M161 71h6" />
    </svg>
  );
}

export function AssistantArt() {
  const id = useId().replace(/:/g, "");
  return (
    <svg viewBox="0 0 140 100" width="140" height="100" fill="none" aria-hidden="true" className="hero-art">
      <defs>
        <radialGradient id={`aa-${id}`} cx="50%" cy="50%" r="50%">
          <stop offset="0" stopColor="var(--accent-2)" stopOpacity="0.45" />
          <stop offset="0.6" stopColor="var(--accent)" stopOpacity="0.16" />
          <stop offset="1" stopColor="var(--accent)" stopOpacity="0" />
        </radialGradient>
      </defs>
      <circle className="ill-breathe" cx="70" cy="50" r="44" fill={`url(#aa-${id})`} />
      <g className="ill-orbit" style={{ transformOrigin: "70px 50px" }}>
        <circle cx="70" cy="50" r="30" stroke="var(--accent)" strokeOpacity="0.35" strokeWidth="1.2" strokeDasharray="4 6" />
        <circle cx="70" cy="20" r="3.5" fill="var(--accent-2)" />
        <circle cx="100" cy="50" r="2.8" fill="var(--accent)" />
        <circle cx="44" cy="65" r="2.5" fill="var(--accent-2)" />
      </g>
      <path
        className="ill-float"
        d="M70 32l4.2 12.2L86.4 48.4 74.2 52.6 70 64.8l-4.2-12.2-12.2-4.2 12.2-4.2L70 32Z"
        fill="var(--accent)"
        stroke="var(--accent-2)"
        strokeWidth="1.4"
        strokeLinejoin="round"
      />
    </svg>
  );
}

export function ConnectArt() {
  return (
    <svg viewBox="0 0 180 100" width="180" height="100" fill="none" aria-hidden="true" className="hero-art">
      <path className="ill-dash" d="M36 52 L90 50 L144 36" stroke="var(--accent)" strokeWidth="1.8" strokeDasharray="4 5" />
      <path className="ill-dash" d="M90 50 L144 68" stroke="var(--accent-2)" strokeWidth="1.8" strokeDasharray="4 5" />
      <g className="ill-float">
        <rect x="74" y="34" width="32" height="32" rx="10" fill="var(--surface)" stroke="var(--accent)" strokeWidth="2" />
        <path d="M84 51l6-6 6 6v6h-12v-6Z" fill="var(--accent-soft)" stroke="var(--accent)" strokeWidth="1.5" strokeLinejoin="round" />
      </g>
      <circle cx="34" cy="52" r="11" fill="var(--surface)" stroke="var(--line-strong)" strokeWidth="1.5" />
      <rect x="30" y="46" width="8" height="12" rx="2" stroke="var(--accent)" strokeWidth="1.4" />
      <circle cx="146" cy="36" r="11" fill="var(--surface)" stroke="var(--line-strong)" strokeWidth="1.5" />
      <rect x="139" y="31" width="14" height="9" rx="1.8" stroke="var(--accent)" strokeWidth="1.4" />
      <circle cx="146" cy="68" r="11" fill="var(--surface)" stroke="var(--line-strong)" strokeWidth="1.5" />
      <circle cx="146" cy="68" r="4" fill="var(--accent-2)" />
    </svg>
  );
}

export function ShieldArt() {
  const id = useId().replace(/:/g, "");
  return (
    <svg viewBox="0 0 140 100" width="140" height="100" fill="none" aria-hidden="true" className="hero-art">
      <defs>
        <linearGradient id={`sa-${id}`} x1="48" y1="16" x2="92" y2="86" gradientUnits="userSpaceOnUse">
          <stop offset="0" stopColor="var(--accent)" stopOpacity="0.28" />
          <stop offset="1" stopColor="var(--accent-2)" stopOpacity="0.06" />
        </linearGradient>
      </defs>
      <circle className="ill-breathe" cx="70" cy="50" r="38" fill={`url(#sa-${id})`} />
      <g className="ill-float">
        <path
          d="M70 16 42 27v21c0 18 11.8 33.4 28 38 16.2-4.6 28-20 28-38V27L70 16Z"
          fill="var(--surface)"
          stroke="var(--accent)"
          strokeWidth="2"
          strokeLinejoin="round"
        />
        <path
          d="M70 24 49 32.5v16c0 13.4 8.6 25 21 28.6 12.4-3.6 21-15.2 21-28.6v-16L70 24Z"
          fill={`url(#sa-${id})`}
        />
        <path d="m61 50 6.5 6.5L80 43.5" stroke="var(--accent)" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" />
      </g>
    </svg>
  );
}
