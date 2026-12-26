import type { SpaceItem } from "../../types";

/** `"<share id>:<path>"`: one file or folder in one share. */
export type Key = string;

export type Picked = {
  key: Key;
  shareId: number;
  path: string;
  name: string;
  isDir: boolean;
  bytes: number;
  files: number;
};

/** What the owner has ticked, in the order they ticked it. Survives moving between folders. */
export type Selection = ReadonlyMap<Key, Picked>;

export const EMPTY: Selection = new Map();

export function keyOf(shareId: number, path: string): Key {
  return `${shareId}:${path}`;
}

export function pickedFrom(shareId: number, item: SpaceItem): Picked {
  return { key: keyOf(shareId, item.path), shareId, path: item.path, name: item.name, isDir: item.is_dir, bytes: item.size, files: item.files };
}

function inside(child: Picked, folder: Picked): boolean {
  return child.shareId === folder.shareId && child.path.startsWith(`${folder.path}/`);
}

/** The ticked folder that already takes this item along with it, if any. */
export function coveredBy(selection: Selection, item: Picked): Picked | null {
  for (const other of selection.values()) {
    if (other.key !== item.key && other.isDir && inside(item, other)) return other;
  }
  return null;
}

/**
 * Ticks or unticks one item. A folder wins over what is inside it: ticking a folder drops
 * anything inside it that was ticked, and an item inside a ticked folder cannot be ticked
 * on its own (it already goes with the folder).
 */
export function toggle(selection: Selection, item: Picked): Selection {
  const next = new Map(selection);
  if (next.has(item.key)) {
    next.delete(item.key);
    return next;
  }
  if (coveredBy(selection, item)) return selection;
  if (item.isDir) {
    for (const other of selection.values()) if (inside(other, item)) next.delete(other.key);
  }
  next.set(item.key, item);
  return next;
}

export function remove(selection: Selection, key: Key): Selection {
  if (!selection.has(key)) return selection;
  const next = new Map(selection);
  next.delete(key);
  return next;
}

/** Ticks several items at once, with the same folder-wins rule as `toggle`. Ticked ones stay ticked. */
export function addAll(selection: Selection, items: Picked[]): Selection {
  let next = selection;
  // Folders first, so files inside them are recognised as already covered.
  for (const item of [...items].sort((a, b) => Number(b.isDir) - Number(a.isDir) || a.path.length - b.path.length)) {
    if (!next.has(item.key)) next = toggle(next, item);
  }
  return next;
}

export type Totals = { count: number; bytes: number; files: number };

export function totals(selection: Selection): Totals {
  let bytes = 0;
  let files = 0;
  for (const item of selection.values()) {
    bytes += item.bytes;
    files += item.files;
  }
  return { count: selection.size, bytes, files };
}

/** Takes out items the server no longer has (after they moved to the trash). */
export function without(selection: Selection, keys: Iterable<Key>): Selection {
  const next = new Map(selection);
  for (const key of keys) next.delete(key);
  return next.size === selection.size ? selection : next;
}

/** Splits a long list into runs no longer than `size`, in order. */
export function chunk<T>(items: readonly T[], size: number): T[][] {
  const runs: T[][] = [];
  for (let at = 0; at < items.length; at += size) runs.push(items.slice(at, at + size));
  return runs;
}
