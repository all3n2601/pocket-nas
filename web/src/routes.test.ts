import { describe, expect, it } from "vitest";
import { readRoute, type Route } from "./routes";

describe("readRoute", () => {
  it.each<Route>(["/setup", "/login", "/home", "/files", "/library", "/settings", "/trash", "/search", "/housekeeping", "/favorites", "/connect", "/assistant", "/system"])(
    "round-trips %s",
    (path) => {
      expect(readRoute(path)).toBe(path);
    },
  );

  it("falls back to /home for unknown paths", () => {
    expect(readRoute("/nope")).toBe("/home");
    expect(readRoute("/")).toBe("/home");
  });
});
