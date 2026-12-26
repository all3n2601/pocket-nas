/** Small inline illustrations for the Space map's quiet moments. Colours come from the theme tokens. */

type Kind = "loading" | "looking" | "empty" | "error" | "offline";

export function Pebbles({ kind }: { kind: Kind }) {
  return (
    <svg className={`sp-art is-${kind}`} viewBox="0 0 200 140" width="200" height="140" fill="none" aria-hidden="true">
      <ellipse cx="100" cy="124" rx="62" ry="6" className="sp-art-shadow" />
      {(kind === "loading" || kind === "looking") && (
        <>
          <circle className="sp-art-b b1" cx="70" cy="76" r="38" />
          <circle className="sp-art-b b2" cx="128" cy="62" r="26" />
          <circle className="sp-art-b b3" cx="140" cy="100" r="14" />
          <circle className="sp-art-b b4" cx="98" cy="108" r="9" />
        </>
      )}
      {kind === "looking" && (
        <g className="sp-art-lens">
          <circle cx="110" cy="70" r="24" className="sp-art-glass" />
          <path d="m127 87 18 18" className="sp-art-handle" />
        </g>
      )}
      {kind === "empty" && (
        <>
          <circle cx="100" cy="68" r="44" className="sp-art-empty" />
          <circle cx="100" cy="68" r="28" className="sp-art-empty is-inner" />
          <circle cx="100" cy="68" r="4" className="sp-art-core" />
        </>
      )}
      {kind === "error" && (
        <>
          <circle cx="100" cy="68" r="44" className="sp-art-break" />
          <path d="M100 48v26" className="sp-art-mark" />
          <circle cx="100" cy="88" r="2.6" className="sp-art-core" />
        </>
      )}
      {kind === "offline" && (
        <>
          <circle cx="100" cy="68" r="44" className="sp-art-empty" />
          <path d="M80 72a20 20 0 0 1 40 0M88 78a11 11 0 0 1 24 0" className="sp-art-mark is-thin" />
          <path d="m78 96 44-56" className="sp-art-mark is-thin" />
          <circle cx="100" cy="84" r="2.4" className="sp-art-core" />
        </>
      )}
    </svg>
  );
}

/** A check that draws itself, for "all done". */
export function DoneCheck() {
  return (
    <svg className="sp-done-check" viewBox="0 0 96 96" width="96" height="96" fill="none" aria-hidden="true">
      <circle className="sp-done-halo" cx="48" cy="48" r="44" />
      <circle className="sp-done-disc" cx="48" cy="48" r="34" />
      <path className="sp-done-tick" d="m32 49 11 11 22-24" />
    </svg>
  );
}

/** A little cluster for the Tidy up page's link to the Space map. */
export function MiniMap() {
  return (
    <svg className="sp-mini" viewBox="0 0 220 120" width="220" height="120" fill="none" aria-hidden="true">
      <circle className="sp-mini-b sp-cat-video" cx="78" cy="64" r="46" />
      <circle className="sp-mini-b sp-cat-image" cx="150" cy="48" r="30" />
      <circle className="sp-mini-b sp-cat-doc" cx="176" cy="92" r="17" />
      <circle className="sp-mini-b sp-cat-archive" cx="128" cy="98" r="12" />
      <circle className="sp-mini-b sp-cat-sheet" cx="30" cy="104" r="9" />
      <circle className="sp-mini-ring" cx="78" cy="64" r="36" />
    </svg>
  );
}
