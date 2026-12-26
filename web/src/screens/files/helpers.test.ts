import { describe, expect, it } from "vitest";
import { convertedStreamUrl, downloadUrl, thumbUrl } from "../../api";
import {
  isConvertibleVideoFilename,
  isDirectVideoFilename,
  isVideoFilename,
  mediaUrl,
  thumbSizeFor,
  videoPlaybackUrls,
} from "./helpers";

describe("video filename helpers", () => {
  it("classifies direct and convertible video extensions", () => {
    for (const name of ["clip.mp4", "CLIP.MOV", "a.m4v", "b.webm"]) {
      expect(isDirectVideoFilename(name), name).toBe(true);
      expect(isConvertibleVideoFilename(name), name).toBe(false);
      expect(isVideoFilename(name), name).toBe(true);
    }
    for (const name of ["movie.mkv", "OLD.AVI"]) {
      expect(isDirectVideoFilename(name), name).toBe(false);
      expect(isConvertibleVideoFilename(name), name).toBe(true);
      expect(isVideoFilename(name), name).toBe(true);
    }
    for (const name of ["photo.jpg", "notes.txt", "mkv"]) {
      expect(isVideoFilename(name), name).toBe(false);
    }
  });

  it("uses the converted stream for MKV and AVI only when transcoding exists", () => {
    const enabled = videoPlaybackUrls(3, "Trips/clip.mkv", "clip.mkv", true);
    expect(enabled).toEqual({ src: convertedStreamUrl(3, "Trips/clip.mkv") });
    const disabled = videoPlaybackUrls(3, "Trips/clip.avi", "clip.avi", false);
    expect(disabled).toEqual({ src: mediaUrl(3, "Trips/clip.avi") });
  });

  it("tries direct playback first and falls back to the converted stream", () => {
    const urls = videoPlaybackUrls(3, "Trips/clip.mp4", "clip.mp4", true);
    expect(urls.src).toBe(`${downloadUrl(3, "Trips/clip.mp4")}&inline=true`);
    expect(urls.fallbackSrc).toBe(convertedStreamUrl(3, "Trips/clip.mp4"));
  });

  it("keeps direct formats without a fallback when transcoding is unavailable", () => {
    const urls = videoPlaybackUrls(3, "Trips/clip.webm", "clip.webm", false);
    expect(urls).toEqual({ src: `${downloadUrl(3, "Trips/clip.webm")}&inline=true` });
    expect(urls.fallbackSrc).toBeUndefined();
  });

  it("encodes paths in the converted stream URL", () => {
    expect(convertedStreamUrl(1, "résumé clip.mkv")).toBe(
      "/api/v1/shares/1/stream?path=r%C3%A9sum%C3%A9+clip.mkv",
    );
  });
});

describe("thumbnail helpers", () => {
  it("builds the thumb URL with an encoded path, a size and an optional version", () => {
    expect(thumbUrl(3, "Trips/a b&c.jpg", 256)).toBe("/api/v1/shares/3/thumb?path=Trips%2Fa+b%26c.jpg&size=256");
    expect(thumbUrl(1, "x.png", 128, "2026-05-01T12:00:00Z")).toBe(
      "/api/v1/shares/1/thumb?path=x.png&size=128&v=2026-05-01T12%3A00%3A00Z",
    );
    expect(thumbUrl(1, "x.png", 512, "")).not.toContain("v=");
    // The thumbnail is never the original download.
    expect(thumbUrl(1, "x.png", 256)).not.toContain("/download");
  });

  it("picks the smallest allowed size that fills the box at the screen's pixel ratio", () => {
    expect(thumbSizeFor(28, 1)).toBe(128);
    expect(thumbSizeFor(28, 2)).toBe(128);
    expect(thumbSizeFor(48, 3)).toBe(256);
    expect(thumbSizeFor(128, 1)).toBe(128);
    expect(thumbSizeFor(129, 1)).toBe(256);
    expect(thumbSizeFor(200, 1)).toBe(256);
    expect(thumbSizeFor(200, 2)).toBe(512);
    expect(thumbSizeFor(400, 2)).toBe(512);
    expect(thumbSizeFor(5000, 3)).toBe(512);
  });

  it("ignores a missing or odd pixel ratio", () => {
    expect(thumbSizeFor(100)).toBe(128);
    expect(thumbSizeFor(100, 0)).toBe(128);
    expect(thumbSizeFor(100, Number.NaN)).toBe(128);
    expect(thumbSizeFor(100, 0.5)).toBe(128);
  });
});
