import type { SpaceItem } from "../../types";
import { packCircles } from "./pack";

export const GROUP_ID = "__smaller";

/** Kept clear around the cluster so a hover ring, the tick badge and the 'Biggest' tag are never cut off by the stage. */
const EDGE = 20;

type Place = { x: number; y: number; r: number };

export type ItemBubble = Place & { kind: "item"; id: string; item: SpaceItem };
/** Everything too small to be a bubble of its own, folded into one. */
export type GroupBubble = Place & {
  kind: "group";
  id: typeof GROUP_ID;
  items: SpaceItem[];
  /** Entries the server left out of the list (its long tail). They have no names to show. */
  unlisted: number;
  count: number;
  bytes: number;
};
export type Bubble = ItemBubble | GroupBubble;

export type BubbleOptions = {
  /** Smallest bubble worth drawing, in pixels. Anything smaller joins the group. Default 24. */
  minRadius?: number;
  /** Most bubbles drawn at once, besides the group. Default depends on the room. */
  maxBubbles?: number;
};

export type Other = { items: number; bytes: number; files?: number };

/** Biggest first, then by name so equal sizes keep a steady order. */
export function bySize(a: SpaceItem, b: SpaceItem): number {
  return b.size - a.size || a.name.localeCompare(b.name);
}

/**
 * Turns one folder's children into bubbles that fit `width` x `height`.
 * Items too small to read as a bubble (or beyond what the room can hold) are folded into
 * a single "smaller items" bubble. Empty items get no bubble: the list still shows them.
 */
export function layoutBubbles(items: SpaceItem[], other: Other, width: number, height: number, options: BubbleOptions = {}): Bubble[] {
  const minRadius = options.minRadius ?? 24;
  const room = Math.floor((0.6 * width * height) / (Math.PI * minRadius * minRadius));
  const limit = Math.max(4, Math.min(options.maxBubbles ?? 40, room));

  const sorted = items.filter((i) => i.size > 0).sort(bySize);
  let shown = sorted.slice(0, limit);
  let folded = sorted.slice(limit);
  const unlisted = other.items;

  for (let round = 0; round < 14; round++) {
    const groupBytes = folded.reduce((n, i) => n + i.size, 0) + other.bytes;
    const hasGroup = folded.length + unlisted > 0 && groupBytes > 0;
    // A group is drawn no smaller than the smallest bubble beside it and no bigger than the
    // biggest, so a long tail of similar items cannot crowd everything else out.
    const smallest = shown.length ? shown[shown.length - 1].size : groupBytes;
    const biggest = shown.length ? shown[0].size : groupBytes;
    const inputs = shown.map((i) => ({ id: i.path, value: i.size }));
    if (hasGroup) inputs.push({ id: GROUP_ID, value: Math.min(Math.max(groupBytes, smallest * 0.8), Math.max(biggest, smallest * 0.8)) });
    const packed = packCircles(inputs, width, height, { margin: EDGE });

    const tooSmall = shown.filter((_, k) => packed[k].r < minRadius);
    if (tooSmall.length === 0 || shown.length <= 1 || round === 13) {
      return packed
        .filter((c) => c.r > 0)
        .map((c) => {
          if (c.id === GROUP_ID && folded.length === 1 && unlisted === 0) {
            // One lonely small item reads better under its own name than as "1 smaller".
            return { kind: "item", id: folded[0].path, x: c.x, y: c.y, r: c.r, item: folded[0] } as ItemBubble;
          }
          if (c.id === GROUP_ID) {
            return { kind: "group", id: GROUP_ID, x: c.x, y: c.y, r: c.r, items: folded, unlisted, count: folded.length + unlisted, bytes: groupBytes } as GroupBubble;
          }
          return { kind: "item", id: c.id, x: c.x, y: c.y, r: c.r, item: shown[inputs.findIndex((p) => p.id === c.id)] } as ItemBubble;
        });
    }
    // Fold the smallest first. When most bubbles are too small, folding them all at once would
    // leave one anonymous blob, so fold half and look again: the rest grow as room frees up.
    const fold = tooSmall.length * 2 <= shown.length ? tooSmall : tooSmall.slice(-Math.max(1, Math.ceil(tooSmall.length / 2)));
    folded = [...fold, ...folded].sort(bySize);
    shown = shown.filter((i) => !fold.includes(i));
  }
  return [];
}
