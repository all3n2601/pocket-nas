import { describe, expect, it } from "vitest";
import { packCircles, type PackInput } from "./pack";

const W = 900;
const H = 560;

function inputs(values: number[]): PackInput[] {
  return values.map((value, i) => ({ id: `n${i}`, value }));
}

function seeded(seed: number) {
  let s = seed;
  return () => {
    s = (s * 1664525 + 1013904223) % 4294967296;
    return s / 4294967296;
  };
}

describe("packCircles", () => {
  it("returns nothing for nothing", () => {
    expect(packCircles([], W, H)).toEqual([]);
  });

  it("centres a single circle and keeps it inside the box", () => {
    const [c] = packCircles(inputs([5000]), W, H);
    expect(c.x).toBeCloseTo(W / 2);
    expect(c.y).toBeCloseTo(H / 2);
    expect(c.r).toBeGreaterThan(0);
    expect(c.r).toBeLessThanOrEqual(Math.min(W, H) / 2);
  });

  it("gives zero and negative values no area and leaves the others alone", () => {
    const out = packCircles(inputs([100, 0, 50, -3, Number.NaN]), W, H);
    expect(out.map((c) => c.id)).toEqual(["n0", "n1", "n2", "n3", "n4"]);
    expect([out[1].r, out[3].r, out[4].r]).toEqual([0, 0, 0]);
    expect(out[0].r).toBeGreaterThan(out[2].r);
    expect(out[2].r).toBeGreaterThan(0);
  });

  it("copes with all zeros and with a box of no size", () => {
    expect(packCircles(inputs([0, 0]), W, H).every((c) => c.r === 0)).toBe(true);
    expect(packCircles(inputs([4, 9]), 0, 0).every((c) => c.r === 0)).toBe(true);
  });

  it("makes area proportional to value", () => {
    const [a, b] = packCircles(inputs([400, 100]), W, H);
    expect(a.r / b.r).toBeCloseTo(2, 5);
  });

  it("is deterministic", () => {
    const values = inputs([900, 40, 300, 300, 12, 77, 5000, 1]);
    expect(packCircles(values, W, H)).toEqual(packCircles(values, W, H));
  });

  it("keeps input order and ids", () => {
    const out = packCircles(inputs([1, 100, 10]), W, H);
    expect(out.map((c) => c.id)).toEqual(["n0", "n1", "n2"]);
  });

  it("sizes never go the wrong way round", () => {
    const values = [1, 900, 25, 400, 400, 3, 70, 16];
    const out = packCircles(inputs(values), W, H);
    for (let a = 0; a < values.length; a++) {
      for (let b = 0; b < values.length; b++) {
        if (values[a] > values[b]) expect(out[a].r).toBeGreaterThan(out[b].r);
        if (values[a] === values[b]) expect(out[a].r).toBeCloseTo(out[b].r, 9);
      }
    }
  });

  it.each([
    ["two", 2],
    ["a handful", 7],
    ["a few dozen", 40],
    ["a lot", 120],
  ])("never overlaps and stays inside the box with %s", (_label, n) => {
    for (const [w, h] of [[W, H], [358, 420], [1200, 400], [300, 900]]) {
      const rand = seeded(n * 7 + w);
      const values = Array.from({ length: n }, () => Math.round(Math.exp(rand() * 12)) + 1);
      const out = packCircles(inputs(values), w, h, { margin: 8, gap: 4 });
      for (const c of out) {
        expect(c.x - c.r, `${w}x${h} left`).toBeGreaterThanOrEqual(8 - 1e-6);
        expect(c.x + c.r, `${w}x${h} right`).toBeLessThanOrEqual(w - 8 + 1e-6);
        expect(c.y - c.r, `${w}x${h} top`).toBeGreaterThanOrEqual(8 - 1e-6);
        expect(c.y + c.r, `${w}x${h} bottom`).toBeLessThanOrEqual(h - 8 + 1e-6);
      }
      for (let a = 0; a < out.length; a++) {
        for (let b = a + 1; b < out.length; b++) {
          const gap = Math.hypot(out[a].x - out[b].x, out[a].y - out[b].y) - out[a].r - out[b].r;
          expect(gap, `${w}x${h} ${a}/${b}`).toBeGreaterThan(-1e-6);
        }
      }
    }
  });

  it("leaves a visible gap between neighbours", () => {
    const out = packCircles(inputs([100, 90, 80, 70, 60, 50]), W, H, { gap: 6 });
    let tightest = Infinity;
    for (let a = 0; a < out.length; a++) {
      for (let b = a + 1; b < out.length; b++) {
        tightest = Math.min(tightest, Math.hypot(out[a].x - out[b].x, out[a].y - out[b].y) - out[a].r - out[b].r);
      }
    }
    expect(tightest).toBeGreaterThan(5.9);
  });

  it("spreads sideways in a wide box and upward in a tall one", () => {
    const values = inputs([500, 400, 300, 250, 200, 150, 100, 80, 60]);
    const extent = (w: number, h: number) => {
      const out = packCircles(values, w, h);
      return {
        wide: Math.max(...out.map((c) => c.x + c.r)) - Math.min(...out.map((c) => c.x - c.r)),
        tall: Math.max(...out.map((c) => c.y + c.r)) - Math.min(...out.map((c) => c.y - c.r)),
      };
    };
    const wide = extent(1200, 400);
    expect(wide.wide).toBeGreaterThan(wide.tall);
    const tall = extent(400, 1200);
    expect(tall.tall).toBeGreaterThan(tall.wide);
  });

  it("uses the room it is given", () => {
    const out = packCircles(inputs([300, 280, 260, 240, 220, 200, 180, 160]), W, H);
    const used = out.reduce((sum, c) => sum + Math.PI * c.r * c.r, 0);
    expect(used / (W * H)).toBeGreaterThan(0.3);
  });

  it("copes with sizes that differ by nine orders of magnitude", () => {
    const out = packCircles(inputs([5e11, 3e9, 40_000, 12, 1]), W, H);
    expect(out[0].r).toBeGreaterThan(out[1].r);
    expect(out.every((c) => Number.isFinite(c.x) && Number.isFinite(c.y) && Number.isFinite(c.r))).toBe(true);
  });
});
