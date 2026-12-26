import { describe, expect, it } from "vitest";
import type { SpaceItem } from "../../types";
import { GROUP_ID, layoutBubbles, type GroupBubble } from "./bubbles";

function item(name: string, size: number, is_dir = false): SpaceItem {
  return { name, path: `Root/${name}`, is_dir, size, files: is_dir ? 3 : 1, category: "other", modified_at: "2026-01-01T00:00:00Z" };
}
const none = { items: 0, bytes: 0 };

describe("layoutBubbles", () => {
  it("draws one bubble per item when everything is big enough", () => {
    const out = layoutBubbles([item("a", 900), item("b", 800), item("c", 700)], none, 900, 560);
    expect(out.map((b) => b.id).sort()).toEqual(["Root/a", "Root/b", "Root/c"]);
    expect(out.every((b) => b.kind === "item")).toBe(true);
  });

  it("makes the biggest item the biggest bubble", () => {
    const out = layoutBubbles([item("small", 10), item("big", 1000), item("mid", 200)], none, 900, 560, { minRadius: 1 });
    const r = Object.fromEntries(out.map((b) => [b.id, b.r]));
    expect(r["Root/big"]).toBeGreaterThan(r["Root/mid"]);
    expect(r["Root/mid"]).toBeGreaterThan(r["Root/small"]);
  });

  it("folds tiny items into one 'smaller items' bubble", () => {
    const items = [item("huge", 5_000_000_000), item("a", 40), item("b", 30), item("c", 20), item("d", 5)];
    const out = layoutBubbles(items, none, 900, 560);
    const group = out.find((b): b is GroupBubble => b.kind === "group");
    expect(group).toBeDefined();
    expect(group!.items.map((i) => i.name)).toEqual(["a", "b", "c", "d"]);
    expect(group!.count).toBe(4);
    expect(group!.bytes).toBe(95);
    expect(out.filter((b) => b.kind === "item").map((b) => b.id)).toEqual(["Root/huge"]);
    expect(group!.r).toBeGreaterThan(0);
  });

  it("counts what the server left out in the group", () => {
    const out = layoutBubbles([item("a", 500), item("b", 400)], { items: 12, bytes: 60 }, 900, 560);
    const group = out.find((b): b is GroupBubble => b.kind === "group")!;
    expect(group.unlisted).toBe(12);
    expect(group.count).toBe(12);
    expect(group.bytes).toBe(60);
  });

  it("gives empty items no bubble", () => {
    const out = layoutBubbles([item("a", 500), item("zero", 0)], none, 900, 560);
    expect(out.map((b) => b.id)).toEqual(["Root/a"]);
  });

  it("returns nothing for an empty folder", () => {
    expect(layoutBubbles([], none, 900, 560)).toEqual([]);
    expect(layoutBubbles([item("zero", 0)], none, 900, 560)).toEqual([]);
  });

  it("keeps the biggest alone instead of folding everything into one blob", () => {
    const items = Array.from({ length: 60 }, (_, i) => item(`f${i}`, 1000));
    const out = layoutBubbles(items, none, 358, 300);
    expect(out.length).toBeGreaterThan(2);
    expect(out.some((b) => b.kind === "item")).toBe(true);
    const group = out.find((b) => b.kind === "group");
    const shown = out.filter((b) => b.kind === "item").length;
    expect(shown + ((group as GroupBubble | undefined)?.count ?? 0)).toBe(60);
  });

  it("never lets bubbles overlap or leave the stage, and every bubble can be read or tapped", () => {
    const items = Array.from({ length: 80 }, (_, i) => item(`f${i}`, Math.round(1e9 / (i + 1) ** 1.7) + 1, i % 3 === 0));
    for (const [w, h] of [[900, 560], [358, 420]]) {
      const out = layoutBubbles(items, { items: 5, bytes: 100 }, w, h);
      for (const b of out) {
        expect(b.r, `${w} r`).toBeGreaterThanOrEqual(20);
        expect(b.x - b.r).toBeGreaterThanOrEqual(0);
        expect(b.x + b.r).toBeLessThanOrEqual(w);
        expect(b.y - b.r).toBeGreaterThanOrEqual(0);
        expect(b.y + b.r).toBeLessThanOrEqual(h);
      }
      for (let a = 0; a < out.length; a++) {
        for (let b = a + 1; b < out.length; b++) {
          expect(Math.hypot(out[a].x - out[b].x, out[a].y - out[b].y)).toBeGreaterThanOrEqual(out[a].r + out[b].r - 1e-6);
        }
      }
      expect(out.some((b) => b.id === GROUP_ID)).toBe(true);
    }
  });

  it("is deterministic", () => {
    const items = [item("a", 500), item("b", 400), item("c", 10), item("d", 5)];
    expect(layoutBubbles(items, none, 900, 560)).toEqual(layoutBubbles([...items].reverse(), none, 900, 560));
  });
});
