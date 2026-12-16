import { describe, expect, it } from "vitest";
import { calendarKey, daysLeft, formatBytes, formatDate, isImageFilename, lockoutMessage, timeAgo } from "./utils";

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

  it("words the lockout message", () => {
    expect(lockoutMessage(1)).toBe("Too many attempts. Try again in a minute.");
    expect(lockoutMessage(30)).toBe("Too many attempts. Try again in a minute.");
    expect(lockoutMessage(60)).toBe("Too many attempts. Try again in a minute.");
    expect(lockoutMessage(61)).toBe("Too many attempts. Try again in 2 minutes.");
    expect(lockoutMessage(900)).toBe("Too many attempts. Try again in 15 minutes.");
    expect(lockoutMessage(0)).toBe("Too many attempts. Try again in a minute.");
  });

  it("says how long ago something happened", () => {
    const now = new Date("2026-05-10T12:00:00Z");
    const ago = (ms: number) => new Date(now.getTime() - ms).toISOString();
    expect(timeAgo(ago(20_000), now)).toBe("Just now");
    expect(timeAgo(ago(60_000), now)).toBe("1 minute ago");
    expect(timeAgo(ago(5 * 60_000), now)).toBe("5 minutes ago");
    expect(timeAgo(ago(60 * 60_000), now)).toBe("1 hour ago");
    expect(timeAgo(ago(3 * 3_600_000), now)).toBe("3 hours ago");
    expect(timeAgo(ago(86_400_000), now)).toBe("1 day ago");
    expect(timeAgo(ago(2 * 86_400_000), now)).toBe("2 days ago");
    expect(timeAgo("garbage", now)).toBe("garbage");
    expect(timeAgo(new Date(now.getTime() + 5000).toISOString(), now)).toBe("Just now");
  });

  it("counts whole days left, rounding up and never below zero", () => {
    const now = new Date("2026-05-10T12:00:00Z");
    expect(daysLeft("2026-06-09T12:00:00Z", now)).toBe(30);
    expect(daysLeft("2026-05-10T13:00:00Z", now)).toBe(1);
    expect(daysLeft("2026-05-09T12:00:00Z", now)).toBe(0);
    expect(daysLeft("garbage", now)).toBe(0);
  });
});
