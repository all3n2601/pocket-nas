import type { FileKind } from "../../fileKind";
import type { SpaceCategory, SpaceItem } from "../../types";

export const CATEGORY_LABEL: Record<SpaceCategory, string> = {
  image: "Photos and images",
  video: "Videos",
  audio: "Music and audio",
  doc: "Documents",
  sheet: "Spreadsheets",
  archive: "Archives",
  code: "Code",
  other: "Other files",
};

const KNOWN = new Set<string>(Object.keys(CATEGORY_LABEL));

/** The server's category, or "other" for anything this version does not know yet. */
export function categoryOf(item: Pick<SpaceItem, "category">): SpaceCategory {
  return KNOWN.has(item.category) ? item.category : "other";
}

export function iconKind(item: SpaceItem): FileKind {
  return item.is_dir ? "folder" : categoryOf(item);
}

/** What a folder mostly holds, in plain words, for the hover card and list. */
export function describeKind(item: SpaceItem): string {
  const label = CATEGORY_LABEL[categoryOf(item)];
  return item.is_dir ? `Folder, mostly ${label.toLowerCase()}` : label;
}

/** "12%", or "under 1%" for a sliver, so a bar is never labelled "0%". */
export function percent(part: number, whole: number): string {
  if (whole <= 0 || part <= 0) return "0%";
  const p = (part / whole) * 100;
  if (p < 1) return "under 1%";
  return `${Math.round(p)}%`;
}

export function percentValue(part: number, whole: number): number {
  return whole > 0 ? Math.min(100, (part / whole) * 100) : 0;
}

export type SortKey = "size" | "name" | "newest" | "oldest";

export const SORTS: { value: SortKey; label: string }[] = [
  { value: "size", label: "Biggest first" },
  { value: "name", label: "Name" },
  { value: "newest", label: "Newest first" },
  { value: "oldest", label: "Oldest first" },
];

export function sortItems(items: SpaceItem[], sort: SortKey): SpaceItem[] {
  const copy = [...items];
  const time = (i: SpaceItem) => Date.parse(i.modified_at) || 0;
  const name = (a: SpaceItem, b: SpaceItem) => a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: "base" });
  switch (sort) {
    case "name":
      return copy.sort((a, b) => name(a, b));
    case "newest":
      return copy.sort((a, b) => time(b) - time(a) || name(a, b));
    case "oldest":
      return copy.sort((a, b) => time(a) - time(b) || name(a, b));
    default:
      return copy.sort((a, b) => b.size - a.size || name(a, b));
  }
}
