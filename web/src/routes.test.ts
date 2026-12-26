import { describe, expect, it } from "vitest";
import { isIntroRoute, readRoute, type Route } from "./routes";

describe("readRoute", () => {
  it.each<Route>(["/setup", "/login", "/home", "/files", "/library", "/settings", "/trash", "/search", "/housekeeping", "/space", "/favorites", "/connect", "/assistant", "/system"])(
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

describe("isIntroRoute", () => {
  it.each(["/", "/setup", "/login", "/home", "/files", "/settings"])("allows %s", (path) => {
    expect(isIntroRoute(path)).toBe(true);
  });

  it.each(["/s/abc", "/u/abc", "/share/abc", "/files/extra", "/nope"])("rejects %s", (path) => {
    expect(isIntroRoute(path)).toBe(false);
  });
});
