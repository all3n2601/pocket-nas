const wrap = { viewBox: "0 0 160 120", width: 160, height: 120, fill: "none", "aria-hidden": true as const, className: "illustration" };

export function EmptyFolder() {
  return (
    <svg {...wrap}>
      <ellipse cx="80" cy="106" rx="46" ry="6" className="ill-shadow" />
      <g className="ill-float">
        <path className="ill-back" d="M32 34a8 8 0 0 1 8-8h22l8 9h50a8 8 0 0 1 8 8v44a8 8 0 0 1-8 8H40a8 8 0 0 1-8-8V34Z" />
        <path className="ill-front" d="M28 52a8 8 0 0 1 8-8h88a8 8 0 0 1 8 8l-4 38a8 8 0 0 1-8 7H40a8 8 0 0 1-8-7l-4-38Z" />
        <path className="ill-spark" d="M80 62v14M73 69h14" />
      </g>
      <circle className="ill-dot d1" cx="26" cy="30" r="2.5" />
      <circle className="ill-dot d2" cx="138" cy="24" r="2" />
      <path className="ill-spark s2" d="M140 56v6M137 59h6" />
    </svg>
  );
}

export function EmptyPhotos() {
  return (
    <svg {...wrap}>
      <ellipse cx="80" cy="106" rx="46" ry="6" className="ill-shadow" />
      <g className="ill-float">
        <rect className="ill-back" x="44" y="22" width="68" height="62" rx="10" transform="rotate(-8 78 53)" />
        <rect className="ill-front" x="50" y="30" width="68" height="62" rx="10" transform="rotate(5 84 61)" />
        <g transform="rotate(5 84 61)">
          <circle className="ill-sun" cx="72" cy="50" r="7" />
          <path className="ill-hill" d="m54 84 20-20 12 12 8-8 18 16" />
        </g>
      </g>
      <circle className="ill-dot d1" cx="30" cy="40" r="2.5" />
      <path className="ill-spark s2" d="M136 34v6M133 37h6" />
    </svg>
  );
}

export function OfflineShare() {
  return (
    <svg {...wrap}>
      <ellipse cx="80" cy="106" rx="46" ry="6" className="ill-shadow" />
      <g className="ill-float">
        <rect className="ill-front" x="36" y="40" width="88" height="44" rx="12" />
        <path className="ill-hill" d="M48 70h18M48 62h8" />
        <circle className="ill-dot d1" cx="108" cy="62" r="4" />
      </g>
      <path className="ill-spark" d="M80 40V24M72 24h16" />
      <path className="ill-spark s2" d="M70 14l-6-6M90 14l6-6" />
    </svg>
  );
}
