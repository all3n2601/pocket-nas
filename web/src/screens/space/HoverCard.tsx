import type { CSSProperties } from "react";
import type { SpaceItem } from "../../types";
import { formatBytes } from "../../utils";
import { plural, shortDate } from "../housekeeping/format";
import type { Bubble } from "./bubbles";
import { CATEGORY_LABEL, categoryOf, percent } from "./categories";

type Props = { bubble: Bubble; total: number; width: number; height: number; touch: boolean };

const CARD_W = 244;
const GAP = 12;
const PAD = 8;

const clamp = (n: number, lo: number, hi: number) => Math.max(lo, Math.min(hi, n));

/** Puts the card beside the bubble on whichever side has room, or over it when the bubble fills the stage. */
export function placeCard(bubble: { x: number; y: number; r: number }, width: number, height: number, cardH: number): CSSProperties {
  const { x, y, r } = bubble;
  const midX = clamp(x, CARD_W / 2 + PAD, width - CARD_W / 2 - PAD);
  const midY = clamp(y - cardH / 2, PAD, Math.max(PAD, height - cardH - PAD));
  if (y - r - GAP - cardH >= PAD) return { left: midX, top: y - r - GAP, transform: "translate(-50%, -100%)" };
  if (y + r + GAP + cardH <= height - PAD) return { left: midX, top: y + r + GAP, transform: "translateX(-50%)" };
  if (x + r + GAP + CARD_W <= width - PAD) return { left: x + r + GAP, top: midY };
  if (x - r - GAP - CARD_W >= PAD) return { left: x - r - GAP - CARD_W, top: midY };
  return { left: midX - CARD_W / 2, top: midY };
}

/** The card that follows a hovered bubble: name, size, share of the folder, and when it changed. */
export function HoverCard({ bubble, total, width, height, touch }: Props) {
  const style: CSSProperties = { width: CARD_W, ...placeCard(bubble, width, height, bubble.kind === "group" ? 132 : 178) };

  if (bubble.kind === "group") {
    return (
      <div className="sp-hover" style={style} aria-hidden="true" data-testid="hover-card">
        <p className="sp-hover-name">{bubble.count} smaller items</p>
        <p className="sp-hover-size">{formatBytes(bubble.bytes)}</p>
        <p className="sp-hover-line">{percent(bubble.bytes, total)} of this folder</p>
        <p className="sp-hover-hint">Too small to show one by one. {touch ? "Tap" : "Click"} to see them.</p>
      </div>
    );
  }
  const item: SpaceItem = bubble.item;
  const cat = categoryOf(item);
  return (
    <div className={`sp-hover sp-cat-${cat}`} style={style} aria-hidden="true" data-testid="hover-card">
      <p className="sp-hover-name">{item.name}</p>
      <p className="sp-hover-size">{formatBytes(item.size)}</p>
      <p className="sp-hover-line">{percent(item.size, total)} of this folder</p>
      <p className="sp-hover-line">
        <span className="sp-dot" /> {item.is_dir ? `${plural(item.files, "file")}, mostly ${CATEGORY_LABEL[cat].toLowerCase()}` : CATEGORY_LABEL[cat]}
      </p>
      {item.modified_at && <p className="sp-hover-line">Changed {shortDate(item.modified_at)}</p>}
      <p className="sp-hover-hint">{item.is_dir ? (touch ? "Hold to open" : "Click to open") : touch ? "Tap to select" : "Click to select"}</p>
    </div>
  );
}
