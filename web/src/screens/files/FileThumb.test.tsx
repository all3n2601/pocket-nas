import { fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import { thumbUrl } from "../../api";
import type { FileEntry } from "../../types";
import { FileThumb } from "./FileThumb";

function entry(name: string, extra: Partial<FileEntry> = {}): FileEntry {
  return { name, path: `Trips/${name}`, is_dir: false, size: 9_000_000, modified_at: "2026-05-01T12:00:00Z", ...extra };
}

const originalDpr = window.devicePixelRatio;
afterEach(() => {
  Object.defineProperty(window, "devicePixelRatio", { value: originalDpr, configurable: true });
});

describe("FileThumb", () => {
  it("loads a small thumbnail, lazily, instead of the original", () => {
    Object.defineProperty(window, "devicePixelRatio", { value: 1, configurable: true });
    const { container } = render(<FileThumb shareId={2} entry={entry("IMG_1.jpg")} size={56} box={200} />);
    const img = container.querySelector("img")!;
    expect(img.getAttribute("src")).toBe(thumbUrl(2, "Trips/IMG_1.jpg", 256, "2026-05-01T12:00:00Z"));
    expect(img.getAttribute("src")).not.toContain("/download");
    expect(img).toHaveAttribute("loading", "lazy");
    expect(img).toHaveAttribute("decoding", "async");
    expect(img).toHaveAttribute("width", "56");
    expect(img).toHaveAttribute("height", "56");
  });

  it("asks for a sharper thumbnail on a high-density screen", () => {
    Object.defineProperty(window, "devicePixelRatio", { value: 2, configurable: true });
    const { container } = render(<FileThumb shareId={2} entry={entry("IMG_1.jpg")} size={56} box={200} />);
    expect(container.querySelector("img")!.getAttribute("src")).toContain("size=512");
  });

  it("falls back to the file-type icon when the thumbnail cannot be made", () => {
    const { container } = render(<FileThumb shareId={2} entry={entry("IMG_1.jpg")} size={28} />);
    fireEvent.error(container.querySelector("img")!);
    expect(container.querySelector("img")).toBeNull();
    expect(container.querySelector("svg")).not.toBeNull();
  });

  it("shows an icon, with no request, for folders and non-images", () => {
    for (const e of [entry("Photos", { is_dir: true }), entry("notes.txt"), entry("photo.heic")]) {
      const { container, unmount } = render(<FileThumb shareId={1} entry={e} size={28} />);
      expect(container.querySelector("img"), e.name).toBeNull();
      unmount();
    }
    expect(screen.queryByRole("img")).toBeNull();
  });
});
