import { describe, expect, it } from "vitest";
import type { DuplicateGroup } from "../../types";
import { groupsFullySelected, isInside, itemKey, parseKey, selectAllButNewest, sumBytes, withoutNested } from "./selection";

function group(...files: [number, string][]): DuplicateGroup {
  return {
    size: 100,
    wasted: 100 * (files.length - 1),
    files: files.map(([share_id, path]) => ({ share_id, share_name: "Media", path, name: path, modified_at: "2026-01-01T00:00:00Z" })),
  };
}

describe("selection", () => {
  it("keys an item by share and path", () => {
    expect(itemKey(1, "a/b.txt")).toBe("1:a/b.txt");
  });

  it("parses a key back, even when the path contains a colon", () => {
    expect(parseKey("2:Docs/a:b.txt")).toEqual({ share_id: 2, path: "Docs/a:b.txt" });
  });

  it("selects every file but the first (newest) of each group", () => {
    const groups = [group([1, "a"], [1, "b"]), group([1, "c"], [2, "d"], [1, "e"])];
    expect([...selectAllButNewest(groups)].sort()).toEqual(["1:b", "1:e", "2:d"]);
  });

  it("selects nothing from no groups", () => {
    expect(selectAllButNewest([]).size).toBe(0);
  });

  it("finds groups where every copy is selected", () => {
    const groups = [group([1, "a"], [1, "b"]), group([1, "c"], [1, "d"])];
    const selected = new Set(["1:a", "1:b", "1:c"]);
    expect(groupsFullySelected(groups, selected)).toEqual([groups[0]]);
    expect(groupsFullySelected(groups, new Set(["1:b", "1:d"]))).toEqual([]);
  });

  it("treats the same path in another share as another file", () => {
    const groups = [group([1, "a"], [2, "a"])];
    expect(groupsFullySelected(groups, new Set(["1:a"]))).toEqual([]);
  });

  it("adds up the sizes of the selected items", () => {
    const sizes = new Map([["1:a", 10], ["1:b", 20], ["1:c", 40]]);
    expect(sumBytes(sizes, new Set(["1:a", "1:c", "9:missing"]))).toBe(50);
  });

  it("knows when an item sits inside a folder in the same share", () => {
    expect(isInside("1:__MACOSX/._a", "1:__MACOSX")).toBe(true);
    expect(isInside("1:a/b/c", "1:a")).toBe(true);
    expect(isInside("1:__MACOSX", "1:__MACOSX")).toBe(false);
    expect(isInside("1:ab/c", "1:a")).toBe(false);
    expect(isInside("2:a/b", "1:a")).toBe(false);
  });

  it("drops items inside another selected folder", () => {
    const keys = new Set(["1:__MACOSX", "1:__MACOSX/._a", "1:other.txt", "2:__MACOSX/._b"]);
    expect([...withoutNested(keys)].sort()).toEqual(["1:__MACOSX", "1:other.txt", "2:__MACOSX/._b"]);
    expect([...withoutNested(new Set(["1:a", "1:ab/c"]))].sort()).toEqual(["1:a", "1:ab/c"]);
  });
});
