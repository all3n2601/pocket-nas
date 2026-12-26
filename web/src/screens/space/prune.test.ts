import { describe, expect, it } from "vitest";
import type { SpaceFolder, SpaceItem } from "../../types";
import { pruneFolder } from "./prune";
import type { Picked } from "./selection";

function item(path: string, size: number, files: number, is_dir: boolean): SpaceItem {
  return { name: path.split("/").pop()!, path, is_dir, size, files, category: "other", modified_at: "2026-01-01T00:00:00Z" };
}
function folder(path: string, items: SpaceItem[]): SpaceFolder {
  return {
    share_id: 1, share_name: "Media", path, parent: path ? "" : null,
    total_bytes: items.reduce((n, i) => n + i.size, 0) + 40, total_files: items.reduce((n, i) => n + i.files, 0) + 4,
    items, truncated: true, other: { items: 4, bytes: 40, files: 4 }, read_only: false, online: true, indexed: true, scanned_at: null,
  };
}
function moved(path: string, bytes: number, files: number, isDir: boolean, shareId = 1): Picked {
  return { key: `${shareId}:${path}`, shareId, path, name: path.split("/").pop()!, isDir, bytes, files };
}

const root = folder("", [item("Photos", 500, 5, true), item("big.mkv", 900, 1, false)]);

describe("pruneFolder", () => {
  it("drops a moved child and lowers the totals", () => {
    const out = pruneFolder(root, [moved("big.mkv", 900, 1, false)]);
    expect(out.items.map((i) => i.name)).toEqual(["Photos"]);
    expect(out.total_bytes).toBe(root.total_bytes - 900);
    expect(out.total_files).toBe(root.total_files - 1);
  });

  it("shrinks a folder when something deeper inside it moved", () => {
    const out = pruneFolder(root, [moved("Photos/2019/Trip", 200, 2, true)]);
    const photos = out.items.find((i) => i.name === "Photos")!;
    expect([photos.size, photos.files]).toEqual([300, 3]);
    expect(out.items).toHaveLength(2);
    expect(out.total_bytes).toBe(root.total_bytes - 200);
  });

  it("works from inside a subfolder and ignores other folders and shares", () => {
    const inside = folder("Photos", [item("Photos/2019", 400, 4, true), item("Photos/c.jpg", 100, 1, false)]);
    const out = pruneFolder(inside, [moved("Photos/c.jpg", 100, 1, false), moved("Docs/n.txt", 5, 1, false), moved("Photos/x.jpg", 7, 1, false, 2)]);
    expect(out.items.map((i) => i.name)).toEqual(["2019"]);
    expect(out.total_bytes).toBe(inside.total_bytes - 100);
  });

  it("does not take 'Photos 2' for something inside 'Photos'", () => {
    const inside = folder("Photos", [item("Photos/a", 10, 1, false)]);
    expect(pruneFolder(inside, [moved("Photos 2/a", 10, 1, false)])).toBe(inside);
  });

  it("accounts for items that were only in the unlisted tail", () => {
    const out = pruneFolder(root, [moved("tiny.txt", 6, 1, false)]);
    expect(out.other).toEqual({ items: 3, bytes: 34, files: 3 });
    expect(out.items).toHaveLength(2);
    const last = pruneFolder(folder("", []), [moved("a", 40, 4, false)]);
    expect(last.truncated).toBe(true);
  });

  it("returns the same object when nothing applies", () => {
    expect(pruneFolder(root, [])).toBe(root);
    expect(pruneFolder(root, [moved("Elsewhere/x", 1, 1, false, 9)])).toBe(root);
  });

  it("never goes below zero", () => {
    const out = pruneFolder(root, [moved("Photos/a", 99999, 99, false)]);
    expect(out.items.find((i) => i.name === "Photos")!.size).toBe(0);
    expect(out.total_bytes).toBe(0);
  });
});
