import { isIntroRoute } from "./routes";

export const INTRO_PREF_KEY = "pocket-nas-intro";
const SEEN_KEY = "pocket-nas-intro-seen";

/** "Show intro animation" setting: on unless the user turned it off in this browser. */
export function readIntroPref(): boolean {
  try {
    return localStorage.getItem(INTRO_PREF_KEY) !== "off";
  } catch {
    return true;
  }
}

export function writeIntroPref(on: boolean): void {
  try {
    localStorage.setItem(INTRO_PREF_KEY, on ? "on" : "off");
  } catch {
    // storage blocked: the choice only lasts until reload
  }
}

export function hasSeenIntro(): boolean {
  try {
    return sessionStorage.getItem(SEEN_KEY) === "1";
  } catch {
    return false;
  }
}

export function markIntroSeen(): void {
  try {
    sessionStorage.setItem(SEEN_KEY, "1");
  } catch {
    // storage blocked: may replay on reload, which is harmless
  }
}

function prefersReducedMotion(): boolean {
  return typeof window.matchMedia === "function" && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
}

export function shouldPlayIntro(pathname: string): boolean {
  return isIntroRoute(pathname) && readIntroPref() && !prefersReducedMotion() && !hasSeenIntro();
}
