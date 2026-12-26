import { convertedStreamUrl, downloadUrl, THUMB_SIZES, type ThumbSize } from "../../api";

const DIRECT_VIDEO_EXT = /\.(mp4|mov|m4v|webm)$/i;
const CONVERTIBLE_VIDEO_EXT = /\.(mkv|avi)$/i;

/** Formats browsers play straight from the download route. */
export function isDirectVideoFilename(name: string): boolean {
  return DIRECT_VIDEO_EXT.test(name);
}

/** Formats that need the server's converter when ffmpeg is available. */
export function isConvertibleVideoFilename(name: string): boolean {
  return CONVERTIBLE_VIDEO_EXT.test(name);
}

export function isVideoFilename(name: string): boolean {
  return isDirectVideoFilename(name) || isConvertibleVideoFilename(name);
}

export function mediaUrl(shareId: number, path: string): string {
  return `${downloadUrl(shareId, path)}&inline=true`;
}

/**
 * Smallest thumbnail size that still fills a square box of `boxPx` CSS pixels on a screen
 * with `dpr` device pixels per CSS pixel. A box that needs more than the largest size gets the largest.
 */
export function thumbSizeFor(boxPx: number, dpr: number = 1): ThumbSize {
  const need = Math.ceil(boxPx * Math.max(1, Number.isFinite(dpr) ? dpr : 1));
  return THUMB_SIZES.find((size) => size >= need) ?? THUMB_SIZES[THUMB_SIZES.length - 1];
}

/**
 * URLs to try for a video. Direct formats play from the download route first and
 * fall back to the converted stream when playback fails and transcoding exists;
 * MKV/AVI use the converted stream directly. Without transcoding, MKV/AVI are not
 * opened as videos (they keep downloading as before).
 */
export function videoPlaybackUrls(
  shareId: number,
  path: string,
  name: string,
  transcoding: boolean,
): { src: string; fallbackSrc?: string } {
  const direct = mediaUrl(shareId, path);
  if (isConvertibleVideoFilename(name)) {
    return { src: transcoding ? convertedStreamUrl(shareId, path) : direct };
  }
  if (isDirectVideoFilename(name) && transcoding) {
    return { src: direct, fallbackSrc: convertedStreamUrl(shareId, path) };
  }
  return { src: direct };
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
