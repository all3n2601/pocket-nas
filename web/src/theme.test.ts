import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { applyTheme, readTheme } from "./theme";

function mockSystem(dark: boolean) {
  vi.stubGlobal(
    "matchMedia",
    vi.fn().mockImplementation((q: string) => ({ matches: dark && q.includes("dark"), media: q })),
  );
}

describe("theme", () => {
  beforeEach(() => {
    localStorage.clear();
    document.documentElement.removeAttribute("data-theme");
    document.documentElement.style.colorScheme = "";
  });
  afterEach(() => vi.unstubAllGlobals());

  it("follows the system when nothing is saved", () => {
    mockSystem(true);
    expect(readTheme()).toBe("dark");
    mockSystem(false);
    expect(readTheme()).toBe("light");
  });

  it("saved choice wins over the system", () => {
    mockSystem(true);
    localStorage.setItem("pocket-nas-theme", "light");
    expect(readTheme()).toBe("light");
  });

  it("ignores a corrupt saved value", () => {
    mockSystem(true);
    localStorage.setItem("pocket-nas-theme", "purple");
    expect(readTheme()).toBe("dark");
  });

  it("applyTheme sets dataset, color-scheme and storage", () => {
    applyTheme("dark");
    expect(document.documentElement.dataset.theme).toBe("dark");
    expect(document.documentElement.style.colorScheme).toBe("dark");
    expect(localStorage.getItem("pocket-nas-theme")).toBe("dark");
  });

  it("survives blocked storage", () => {
    mockSystem(false);
    vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => {
      throw new Error("blocked");
    });
    vi.spyOn(Storage.prototype, "setItem").mockImplementation(() => {
      throw new Error("blocked");
    });
    expect(readTheme()).toBe("light");
    expect(() => applyTheme("dark")).not.toThrow();
    expect(document.documentElement.dataset.theme).toBe("dark");
    vi.restoreAllMocks();
  });
});
