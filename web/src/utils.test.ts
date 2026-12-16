import { describe, expect, it } from "vitest";
import { calendarKey, formatBytes, formatDate, isImageFilename } from "./utils";

describe("utils", () => {
  it("formats bytes", () => {
    expect(formatBytes(0)).toBe("0 B");
    expect(formatBytes(1536)).toBe("1.50 KB");
    expect(formatBytes(1024 ** 4 * 5)).toBe("5.00 TB");
  });

  it("detects image filenames", () => {
    expect(isImageFilename("a.JPG")).toBe(true);
    expect(isImageFilename(".png")).toBe(false);
    expect(isImageFilename("a.heic")).toBe(false);
  });

  it("builds a YYYY-MM-DD calendar key", () => {
    expect(calendarKey("2026-03-05T10:00:00Z")).toMatch(/^\d{4}-\d{2}-\d{2}$/);
  });

  it("returns unparseable dates unchanged", () => {
    expect(formatDate("garbage")).toBe("garbage");
  });
});
