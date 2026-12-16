import { describe, expect, it } from "vitest";
import { calendarKey, dateFilterToAfter, dateYearsAgo, daysLeft, formatBytes, formatDate, highlightParts, isImageFilename, lockoutMessage, timeAgo } from "./utils";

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

describe("search helpers", () => {
  it("splits a snippet into plain and matched parts", () => {
    expect(highlightParts("a \u0002b\u0003 c")).toEqual([
      { text: "a ", match: false },
      { text: "b", match: true },
      { text: " c", match: false },
    ]);
  });

  it("returns one plain part when there are no markers", () => {
    expect(highlightParts("just text")).toEqual([{ text: "just text", match: false }]);
    expect(highlightParts("")).toEqual([]);
  });

  it("tolerates an unclosed marker", () => {
    expect(highlightParts("x \u0002open")).toEqual([
      { text: "x ", match: false },
      { text: "open", match: true },
    ]);
  });

  it("turns a date filter into an after-date in UTC", () => {
    const now = new Date("2026-12-16T10:00:00Z");
    expect(dateFilterToAfter("any", now)).toBeUndefined();
    expect(dateFilterToAfter("today", now)).toBe("2026-12-16");
    expect(dateFilterToAfter("week", now)).toBe("2026-12-09");
    expect(dateFilterToAfter("month", now)).toBe("2026-11-16");
    expect(dateFilterToAfter("year", now)).toBe("2025-12-16");
  });
});

describe("dateYearsAgo", () => {
  it("gives a UTC date that many years back", () => {
    const now = new Date("2026-12-16T10:00:00Z");
    expect(dateYearsAgo(1, now)).toBe("2025-12-16");
    expect(dateYearsAgo(5, now)).toBe("2021-12-16");
  });

  it("handles 29 February", () => {
    expect(dateYearsAgo(1, new Date("2028-02-29T10:00:00Z"))).toBe("2027-03-01");
  });
});
