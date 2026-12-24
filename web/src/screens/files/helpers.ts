import { downloadUrl } from "../../api";

const VIDEO_EXT = /\.(mp4|mov|m4v|webm)$/i;

export function isVideoFilename(name: string): boolean {
  return VIDEO_EXT.test(name);
}

export function mediaUrl(shareId: number, path: string): string {
  return `${downloadUrl(shareId, path)}&inline=true`;
}

const VIEW_KEY = "pocket-nas-files-view";
export type ViewMode = "grid" | "list";

export function readView(): ViewMode {
  try {
    return localStorage.getItem(VIEW_KEY) === "list" ? "list" : "grid";
  } catch {
    return "grid";
  }
}

export function saveView(view: ViewMode): void {
  try {
    localStorage.setItem(VIEW_KEY, view);
  } catch {
    // storage blocked: the choice only lasts for this visit
  }
}
