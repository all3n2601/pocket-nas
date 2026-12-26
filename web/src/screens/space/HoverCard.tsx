import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties } from "react";
import type { SpaceItem } from "../../types";
import { formatBytes } from "../../utils";
import { plural, shortDate } from "../housekeeping/format";
import type { Bubble } from "./bubbles";
import { CATEGORY_LABEL, categoryOf, percent } from "./categories";

type Props = { bubble: Bubble | undefined; bubbles: Bubble[]; total: number; width: number; height: number; touch: boolean };

const CARD_W = 236;
const GAP = 10;
const PAD = 8;
/** Before it is measured, a card is about this tall. */
const GUESS_H = 128;
/** How long the card waits before going away, so moving between two bubbles does not make it blink. */
const LINGER_MS = 110;

type Circle = { x: number; y: number; r: number };
export type Spot = { left: number; top: number };

const clamp = (n: number, lo: number, hi: number) => Math.max(lo, Math.min(hi, n));

/** The part of a bubble that carries its words: covering this hides what the bubble says. */
function labelBox(b: Circle): { w: number; h: number } {
  return { w: Math.min(b.r * 1.5, 190), h: Math.min(b.r * 0.9, 56) };
}

/**
 * Where to put a card of `cw` x `ch` for a hovered bubble: outside it, as near as is tidy, where it
 * covers the least of its neighbours (their words most of all), and always inside the stage.
 */
export function placeCard(hovered: Circle, others: Circle[], width: number, height: number, cw = CARD_W, ch = GUESS_H): Spot {
  const reach = hovered.r * 1.04 + 6;
  const maxLeft = Math.max(PAD, width - cw - PAD);
  const maxTop = Math.max(PAD, height - ch - PAD);

  const spots: Spot[] = [];
  // Right beside the bubble, all the way round it, as near as the card can sit without touching.
  for (let deg = 0; deg < 360; deg += 22.5) {
    const dx = Math.cos((deg * Math.PI) / 180);
    const dy = Math.sin((deg * Math.PI) / 180);
    const support = (Math.abs(dx) * cw) / 2 + (Math.abs(dy) * ch) / 2;
    const cx = hovered.x + dx * (reach + GAP + support);
    const cy = hovered.y + dy * (reach + GAP + support);
    spots.push({ left: clamp(cx - cw / 2, PAD, maxLeft), top: clamp(cy - ch / 2, PAD, maxTop) });
  }
  // And anywhere else on the stage: a crowded map often has its only free room in a corner.
  const cols = 9;
  const rows = 7;
  for (let i = 0; i <= cols; i++) for (let j = 0; j <= rows; j++) spots.push({ left: PAD + ((maxLeft - PAD) * i) / cols, top: PAD + ((maxTop - PAD) * j) / rows });

  let best: { spot: Spot; score: number } | null = null;
  for (const spot of spots) {
    const { left, top } = spot;
    // Mildly prefer being near the bubble, so the card still reads as belonging to it.
    let score = Math.hypot(left + cw / 2 - hovered.x, top + ch / 2 - hovered.y) / 45;
    for (let i = 0; i < 9; i++) {
      for (let j = 0; j < 7; j++) {
        const px = left + ((i + 0.5) * cw) / 9;
        const py = top + ((j + 0.5) * ch) / 7;
        if (Math.hypot(px - hovered.x, py - hovered.y) < reach) score += 40;
        for (const o of others) {
          if (Math.hypot(px - o.x, py - o.y) >= o.r) continue;
          const box = labelBox(o);
          score += Math.abs(px - o.x) < box.w / 2 && Math.abs(py - o.y) < box.h / 2 ? 8 : 1.5;
        }
      }
    }
    if (best === null || score < best.score - 1e-9) best = { spot, score };
  }
  return best?.spot ?? { left: PAD, top: PAD };
}

/** The card that follows a hovered bubble: name, size, share of the folder, and when it changed. */
export function HoverCard({ bubble, bubbles, total, width, height, touch }: Props) {
  const ref = useRef<HTMLDivElement>(null);
  const [shown, setShown] = useState<Bubble | null>(bubble ?? null);
  const [visible, setVisible] = useState(!!bubble);
  const [tall, setTall] = useState(GUESS_H);
  // The first spot after being hidden is jumped to; later ones are glided to.
  const [glide, setGlide] = useState(false);
  const wasVisible = useRef(!!bubble);

  useEffect(() => {
    if (bubble) {
      setGlide(wasVisible.current);
      setShown(bubble);
      setVisible(true);
      wasVisible.current = true;
      return;
    }
    let gone = 0;
    const t = window.setTimeout(() => {
      setVisible(false);
      wasVisible.current = false;
      gone = window.setTimeout(() => setShown(null), 180);
    }, LINGER_MS);
    return () => {
      window.clearTimeout(t);
      window.clearTimeout(gone);
    };
  }, [bubble]);

  useLayoutEffect(() => {
    const h = ref.current?.offsetHeight ?? 0;
    if (h > 0) setTall((cur) => (Math.abs(cur - h) < 1 ? cur : h));
  }, [shown]);

  if (!shown) return null;
  // The bubble may have moved or gone since (the map was redrawn): use where it is now.
  const live = bubbles.find((b) => b.id === shown.id) ?? shown;
  // On a short stage the card drops its "Click to ..." line, which the bubble's own look already says.
  const compact = height < 360;
  const cw = Math.min(compact ? 216 : CARD_W, Math.max(120, width - 2 * PAD));
  const spot = placeCard(
    live,
    bubbles.filter((b) => b.id !== live.id),
    width,
    height,
    cw,
    tall,
  );
  const style: CSSProperties = {
    width: cw,
    transform: `translate(${Math.round(spot.left)}px, ${Math.round(spot.top)}px)`,
    opacity: visible ? 1 : 0,
  };
  const cls = `sp-hover${glide ? "" : " is-jump"}`;

  if (live.kind === "group") {
    return (
      <div ref={ref} className={cls} style={style} aria-hidden="true" data-testid="hover-card" data-visible={visible}>
        <p className="sp-hover-name">{live.count} smaller items</p>
        <p className="sp-hover-size">
          {formatBytes(live.bytes)} <span>{percent(live.bytes, total)} of this folder</span>
        </p>
        <p className="sp-hover-hint">{compact ? `${touch ? "Tap" : "Click"} to see them.` : `Too small to show one by one. ${touch ? "Tap" : "Click"} to see them.`}</p>
      </div>
    );
  }
  const item: SpaceItem = live.item;
  const cat = categoryOf(item);
  return (
    <div ref={ref} className={`${cls} sp-cat-${cat}`} style={style} aria-hidden="true" data-testid="hover-card" data-visible={visible}>
      <p className="sp-hover-name">{item.name}</p>
      <p className="sp-hover-size">
        {formatBytes(item.size)} <span>{percent(item.size, total)} of this folder</span>
      </p>
      <p className="sp-hover-line">
        <span className="sp-dot" /> {item.is_dir ? `${plural(item.files, "file")}, mostly ${CATEGORY_LABEL[cat].toLowerCase()}` : CATEGORY_LABEL[cat]}
      </p>
      {item.modified_at && <p className="sp-hover-line">Changed {shortDate(item.modified_at)}</p>}
      {!compact && <p className="sp-hover-hint">{item.is_dir ? (touch ? "Hold to open" : "Click to open") : touch ? "Tap to select" : "Click to select"}</p>}
    </div>
  );
}
