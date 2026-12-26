/**
 * Circle packing for the Space map: a pure function, no DOM.
 *
 * Each value becomes a circle whose area is proportional to it. Circles are placed
 * largest first, each touching two circles already placed, at the open spot nearest
 * the middle (stretched to the shape of the box so a wide stage fills out sideways).
 * Nothing overlaps by construction; the finished cluster is scaled to fit the box and
 * centred in it. The same input always gives the same output.
 */

export type PackInput = { id: string; value: number };
export type PackedCircle = { id: string; x: number; y: number; r: number };
export type PackOptions = {
  /** Space kept free around the whole cluster, in pixels. Default 8. */
  margin?: number;
  /** Least space left between two circles, in pixels. Default 4. */
  gap?: number;
  /** The biggest circle never grows past this share of the shorter side. Default 0.46. */
  maxRadius?: number;
};

type Unit = { i: number; r: number; x: number; y: number };

const TOLERANCE = 1e-9;

function place(radii: { i: number; r: number }[], gap: number, aspect: number): Unit[] {
  const placed: Unit[] = [];
  for (const { i, r } of radii) {
    if (placed.length === 0) {
      placed.push({ i, r, x: 0, y: 0 });
      continue;
    }
    if (placed.length === 1) {
      placed.push({ i, r, x: placed[0].r + r + gap, y: 0 });
      continue;
    }
    let best: { x: number; y: number; score: number } | null = null;
    for (let a = 0; a < placed.length; a++) {
      for (let b = a + 1; b < placed.length; b++) {
        const A = placed[a];
        const B = placed[b];
        const r1 = A.r + r + gap;
        const r2 = B.r + r + gap;
        const dx = B.x - A.x;
        const dy = B.y - A.y;
        const d = Math.hypot(dx, dy);
        if (d === 0 || d > r1 + r2 || d < Math.abs(r1 - r2)) continue;
        const along = (r1 * r1 - r2 * r2 + d * d) / (2 * d);
        const h2 = r1 * r1 - along * along;
        const h = h2 > 0 ? Math.sqrt(h2) : 0;
        const mx = A.x + (dx * along) / d;
        const my = A.y + (dy * along) / d;
        for (const sign of [1, -1]) {
          const x = mx + (sign * h * -dy) / d;
          const y = my + (sign * h * dx) / d;
          if (!fits(placed, x, y, r, gap)) continue;
          const score = (x * x) / aspect + y * y * aspect;
          if (best === null || score < best.score - TOLERANCE * (1 + best.score)) best = { x, y, score };
        }
      }
    }
    // Two circles always leave room somewhere; this is only a safety net.
    if (best === null) {
      const far = placed.reduce((m, c) => Math.max(m, Math.hypot(c.x, c.y) + c.r), 0);
      best = { x: far + r + gap, y: 0, score: 0 };
    }
    placed.push({ i, r, x: best.x, y: best.y });
  }
  return placed;
}

function fits(placed: Unit[], x: number, y: number, r: number, gap: number): boolean {
  for (const c of placed) {
    const need = c.r + r + gap;
    const dx = c.x - x;
    const dy = c.y - y;
    if (dx * dx + dy * dy < need * need * (1 - TOLERANCE)) return false;
  }
  return true;
}

export function packCircles(items: PackInput[], width: number, height: number, options: PackOptions = {}): PackedCircle[] {
  const margin = options.margin ?? 8;
  const gapPx = options.gap ?? 4;
  const maxFraction = options.maxRadius ?? 0.46;
  const cx = width / 2;
  const cy = height / 2;

  const out: PackedCircle[] = items.map((item) => ({ id: item.id, x: cx, y: cy, r: 0 }));
  const live = items
    .map((item, i) => ({ i, r: item.value > 0 && Number.isFinite(item.value) ? Math.sqrt(item.value) : 0 }))
    .filter((c) => c.r > 0)
    .sort((a, b) => b.r - a.r || a.i - b.i);
  if (live.length === 0 || width <= 0 || height <= 0) return out;

  const aspect = Math.min(3, Math.max(1 / 3, width / height));
  const availW = Math.max(1, width - 2 * margin);
  const availH = Math.max(1, height - 2 * margin);
  const biggest = live[0].r;

  const scaleOf = (cluster: Unit[]) => {
    const minX = Math.min(...cluster.map((c) => c.x - c.r));
    const maxX = Math.max(...cluster.map((c) => c.x + c.r));
    const minY = Math.min(...cluster.map((c) => c.y - c.r));
    const maxY = Math.max(...cluster.map((c) => c.y + c.r));
    const fit = Math.min(availW / (maxX - minX), availH / (maxY - minY));
    const scale = Math.min(fit, (maxFraction * Math.min(width, height)) / biggest);
    return { scale, minX, maxX, minY, maxY };
  };

  // First pass without a gap tells how much the cluster shrinks; the second keeps a real
  // pixel gap after that shrinking.
  const arrange = (stretch: number) => {
    const rough = scaleOf(place(live, 0, stretch));
    let cluster = place(live, gapPx / rough.scale, stretch);
    let fitted = scaleOf(cluster);
    if (fitted.scale < rough.scale) {
      cluster = place(live, gapPx / fitted.scale, stretch);
      fitted = scaleOf(cluster);
    }
    return { cluster, fitted };
  };
  // A box much wider than tall (or the reverse) is filled best by a cluster stretched to match,
  // and how much is best depends on the sizes. Try a few and keep the one that comes out biggest.
  let chosen = arrange(aspect);
  for (const stretch of [aspect ** 1.5, aspect ** 2]) {
    if (stretch === aspect || stretch > 9 || stretch < 1 / 9) continue;
    const next = arrange(stretch);
    if (next.fitted.scale > chosen.fitted.scale * 1.04) chosen = next;
  }
  const { cluster, fitted } = chosen;

  const { scale, minX, maxX, minY, maxY } = fitted;
  const offsetX = cx - ((minX + maxX) / 2) * scale;
  const offsetY = cy - ((minY + maxY) / 2) * scale;
  for (const c of cluster) {
    out[c.i] = { id: items[c.i].id, x: c.x * scale + offsetX, y: c.y * scale + offsetY, r: c.r * scale };
  }
  return out;
}
