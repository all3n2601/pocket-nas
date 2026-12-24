import { describe, expect, it } from "vitest";
import { convertedStreamUrl, downloadUrl } from "../../api";
import {
  isConvertibleVideoFilename,
  isDirectVideoFilename,
  isVideoFilename,
  mediaUrl,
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
