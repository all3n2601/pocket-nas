import type { DuplicateGroup } from "../../types";

/** `"<share id>:<path>"`: one file or folder in one share. */
export type Key = string;

export function itemKey(shareId: number, path: string): Key {
  return `${shareId}:${path}`;
}

export function parseKey(key: Key): { share_id: number; path: string } {
  const colon = key.indexOf(":");
  return { share_id: Number(key.slice(0, colon)), path: key.slice(colon + 1) };
}

/** Ticks every file in every group except the first, which the server lists newest. */
export function selectAllButNewest(groups: DuplicateGroup[]): Set<Key> {
  const keys = new Set<Key>();
  for (const group of groups) {
    for (const file of group.files.slice(1)) keys.add(itemKey(file.share_id, file.path));
  }
  return keys;
}

/** Groups where every copy is ticked, i.e. the owner would be left with none. */
export function groupsFullySelected(groups: DuplicateGroup[], selected: Set<Key>): DuplicateGroup[] {
  return groups.filter((group) => group.files.length > 0 && group.files.every((f) => selected.has(itemKey(f.share_id, f.path))));
}

export function sumBytes(sizes: Map<Key, number>, selected: Set<Key>): number {
  let total = 0;
  for (const key of selected) total += sizes.get(key) ?? 0;
  return total;
}

/** True when `key` is a path inside the folder `folder`, in the same share. */
export function isInside(key: Key, folder: Key): boolean {
  const a = parseKey(key);
  const b = parseKey(folder);
  return a.share_id === b.share_id && a.path.startsWith(`${b.path}/`);
}

/** Drops items that live inside another selected folder: trashing the folder takes them along. */
export function withoutNested(keys: Set<Key>): Set<Key> {
  const all = [...keys];
  return new Set(all.filter((key) => !all.some((other) => other !== key && isInside(key, other))));
}
