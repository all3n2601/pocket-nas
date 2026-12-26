import type { SpaceFolder } from "../../types";
import type { Picked } from "./selection";

/**
 * What a folder looks like once `moved` items have gone to the trash. The file index trails
 * the disk by a little, so the screen shows this straight away instead of asking again.
 */
export function pruneFolder(folder: SpaceFolder, moved: Picked[]): SpaceFolder {
  const prefix = folder.path ? `${folder.path}/` : "";
  let items = folder.items;
  let other = folder.other;
  let bytes = 0;
  let files = 0;
  for (const m of moved) {
    if (m.shareId !== folder.share_id || !m.path.startsWith(prefix)) continue;
    const rest = m.path.slice(prefix.length);
    const first = rest.split("/")[0];
    const childPath = prefix + first;
    const listed = items.some((i) => i.path === childPath);
    if (rest === first) {
      if (listed) items = items.filter((i) => i.path !== childPath);
      else other = { items: Math.max(0, other.items - 1), bytes: Math.max(0, other.bytes - m.bytes), files: Math.max(0, other.files - m.files) };
    } else if (listed) {
      items = items.map((i) => (i.path === childPath ? { ...i, size: Math.max(0, i.size - m.bytes), files: Math.max(0, i.files - m.files) } : i));
    } else {
      other = { ...other, bytes: Math.max(0, other.bytes - m.bytes), files: Math.max(0, other.files - m.files) };
    }
    bytes += m.bytes;
    files += m.files;
  }
  if (bytes === 0 && files === 0 && items === folder.items) return folder;
  return {
    ...folder,
    items,
    other,
    truncated: other.items > 0,
    total_bytes: Math.max(0, folder.total_bytes - bytes),
    total_files: Math.max(0, folder.total_files - files),
  };
}
