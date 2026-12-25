import { afterEach, describe, expect, it, vi } from "vitest";
import { INTRO_PREF_KEY, hasSeenIntro, markIntroSeen, readIntroPref, shouldPlayIntro, writeIntroPref } from "./intro";

function mockReducedMotion(reduced: boolean) {
  vi.stubGlobal(
    "matchMedia",
    vi.fn().mockImplementation((q: string) => ({ matches: reduced && q.includes("reduce"), media: q })),
  );
}

afterEach(() => {
  vi.unstubAllGlobals();
  localStorage.clear();
  sessionStorage.clear();
});

describe("intro preference", () => {
  it("defaults to on", () => {
    expect(readIntroPref()).toBe(true);
  });

  it("persists the choice in localStorage", () => {
    writeIntroPref(false);
    expect(localStorage.getItem(INTRO_PREF_KEY)).toBe("off");
    expect(readIntroPref()).toBe(false);
    writeIntroPref(true);
    expect(readIntroPref()).toBe(true);
  });

  it("survives blocked storage", () => {
    vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => {
      throw new Error("blocked");
    });
    expect(readIntroPref()).toBe(true);
    vi.restoreAllMocks();
  });
});

describe("intro session flag", () => {
  it("is unset until marked", () => {
    expect(hasSeenIntro()).toBe(false);
    markIntroSeen();
    expect(hasSeenIntro()).toBe(true);
  });

  it("lives in sessionStorage, not localStorage", () => {
    markIntroSeen();
    expect(localStorage.length).toBe(0);
    expect(sessionStorage.length).toBe(1);
  });
});

describe("shouldPlayIntro", () => {
  it("plays on a fresh session for app routes", () => {
    mockReducedMotion(false);
    for (const p of ["/", "/home", "/login", "/setup", "/files"]) expect(shouldPlayIntro(p), p).toBe(true);
  });

  it("does not play twice in a session", () => {
    mockReducedMotion(false);
    markIntroSeen();
    expect(shouldPlayIntro("/home")).toBe(false);
  });

  it("does not play when switched off", () => {
    mockReducedMotion(false);
    writeIntroPref(false);
    expect(shouldPlayIntro("/home")).toBe(false);
  });

  it("does not play under reduced motion", () => {
    mockReducedMotion(true);
    expect(shouldPlayIntro("/home")).toBe(false);
  });

  it("does not play on public link pages", () => {
    mockReducedMotion(false);
    for (const p of ["/s/abc123", "/u/abc123", "/share/abc", "/public/x"]) expect(shouldPlayIntro(p), p).toBe(false);
  });

  it("copes with a browser without matchMedia", () => {
    vi.stubGlobal("matchMedia", undefined);
    expect(shouldPlayIntro("/home")).toBe(true);
  });
});
