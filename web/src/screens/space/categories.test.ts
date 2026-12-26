import { describe, expect, it } from "vitest";
import type { SpaceItem } from "../../types";
import { categoryOf, percent, sortItems } from "./categories";

function it_(name: string, size: number, modified: string): SpaceItem {
  return { name, path: name, is_dir: false, size, files: 1, category: "other", modified_at: modified };
}

describe("sortItems", () => {
  const items = [it_("b.txt", 10, "2020-01-01T00:00:00Z"), it_("a.txt", 30, "2022-01-01T00:00:00Z"), it_("c10.txt", 30, "2021-01-01T00:00:00Z"), it_("c2.txt", 5, "2019-01-01T00:00:00Z")];
  const names = (s: SpaceItem[]) => s.map((i) => i.name);

  it("biggest first, ties by name", () => {
    expect(names(sortItems(items, "size"))).toEqual(["a.txt", "c10.txt", "b.txt", "c2.txt"]);
  });
  it("by name, counting numbers as numbers", () => {
    expect(names(sortItems(items, "name"))).toEqual(["a.txt", "b.txt", "c2.txt", "c10.txt"]);
  });
  it("newest and oldest", () => {
    expect(names(sortItems(items, "newest"))).toEqual(["a.txt", "c10.txt", "b.txt", "c2.txt"]);
    expect(names(sortItems(items, "oldest"))).toEqual(["c2.txt", "b.txt", "c10.txt", "a.txt"]);
  });
  it("leaves the original alone", () => {
    const before = names(items);
    sortItems(items, "name");
    expect(names(items)).toEqual(before);
  });
});

describe("percent", () => {
  it("rounds, and never shows a sliver as 0%", () => {
    expect(percent(1, 3)).toBe("33%");
    expect(percent(1, 1000)).toBe("under 1%");
    expect(percent(0, 10)).toBe("0%");
    expect(percent(5, 0)).toBe("0%");
    expect(percent(10, 10)).toBe("100%");
  });
});

describe("categoryOf", () => {
  it("falls back to other for kinds it does not know", () => {
    expect(categoryOf({ category: "image" })).toBe("image");
    expect(categoryOf({ category: "hologram" as never })).toBe("other");
  });
});
