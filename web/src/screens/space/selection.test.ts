import { describe, expect, it } from "vitest";
import type { SpaceItem } from "../../types";
import { addAll, chunk, coveredBy, EMPTY, keyOf, pickedFrom, remove, toggle, totals, without } from "./selection";

function pick(path: string, size: number, is_dir = false, shareId = 1) {
  const item: SpaceItem = { name: path.split("/").pop()!, path, is_dir, size, files: is_dir ? 5 : 1, category: "other", modified_at: "2026-01-01T00:00:00Z" };
  return pickedFrom(shareId, item);
}

describe("selection", () => {
  it("ticks and unticks", () => {
    const photo = pick("Photos/a.jpg", 100);
    const one = toggle(EMPTY, photo);
    expect([...one.keys()]).toEqual([keyOf(1, "Photos/a.jpg")]);
    expect(toggle(one, photo).size).toBe(0);
  });

  it("keeps items from different folders and shares together", () => {
    let s = toggle(EMPTY, pick("Photos/a.jpg", 100));
    s = toggle(s, pick("Videos/b.mp4", 900));
    s = toggle(s, pick("Photos/a.jpg", 7, false, 2));
    expect(s.size).toBe(3);
    expect(totals(s)).toEqual({ count: 3, bytes: 1007, files: 3 });
  });

  it("lets a folder win over what is inside it", () => {
    let s = toggle(EMPTY, pick("Photos/2019/a.jpg", 100));
    s = toggle(s, pick("Photos/2019/Trip", 500, true));
    s = toggle(s, pick("Photos/2019", 650, true));
    expect([...s.keys()]).toEqual([keyOf(1, "Photos/2019")]);
    expect(totals(s).bytes).toBe(650);
  });

  it("will not tick something already inside a ticked folder", () => {
    const folder = pick("Photos", 1000, true);
    const s = toggle(EMPTY, folder);
    const child = pick("Photos/a.jpg", 100);
    expect(coveredBy(s, child)?.name).toBe("Photos");
    expect(toggle(s, child)).toBe(s);
  });

  it("does not mistake a similarly named neighbour for a parent", () => {
    const s = toggle(EMPTY, pick("Photos", 1000, true));
    expect(coveredBy(s, pick("Photos 2/a.jpg", 1))).toBeNull();
    expect(coveredBy(s, pick("Photos/x", 1, false, 2))).toBeNull();
    expect(toggle(s, pick("Photos 2", 5, true)).size).toBe(2);
  });

  it("brings the file back into play when the folder is unticked", () => {
    const folder = pick("Photos", 1000, true);
    let s = toggle(EMPTY, folder);
    s = toggle(s, folder);
    expect(toggle(s, pick("Photos/a.jpg", 100)).size).toBe(1);
  });

  it("adds many at once, folders first", () => {
    const s = addAll(EMPTY, [pick("Photos/a.jpg", 1), pick("Photos", 10, true), pick("Docs/n.txt", 2)]);
    expect([...s.keys()].sort()).toEqual([keyOf(1, "Docs/n.txt"), keyOf(1, "Photos")]);
    expect(addAll(s, [pick("Docs/n.txt", 2)])).toEqual(s);
  });

  it("removes and prunes by key", () => {
    const a = pick("a", 1);
    const b = pick("b", 2);
    const s = toggle(toggle(EMPTY, a), b);
    expect(remove(s, a.key).size).toBe(1);
    expect(remove(s, "1:nope")).toBe(s);
    expect(without(s, [a.key, b.key]).size).toBe(0);
    expect(without(s, ["1:zzz"])).toBe(s);
  });

  it("totals nothing as zero", () => {
    expect(totals(EMPTY)).toEqual({ count: 0, bytes: 0, files: 0 });
  });
});

describe("chunk", () => {
  it("keeps order and never exceeds the size", () => {
    const runs = chunk(Array.from({ length: 1201 }, (_, i) => i), 500);
    expect(runs.map((r) => r.length)).toEqual([500, 500, 201]);
    expect(runs.flat()[1200]).toBe(1200);
    expect(chunk([], 500)).toEqual([]);
    expect(chunk([1, 2, 3], 5)).toEqual([[1, 2, 3]]);
  });
});
