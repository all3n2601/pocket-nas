export type ThemeName = "light" | "dark";

const KEY = "pocket-nas-theme";
const META_COLOR: Record<ThemeName, string> = { light: "#F6F7F9", dark: "#090A0D" };

export function readTheme(): ThemeName {
  try {
    const saved = localStorage.getItem(KEY);
    if (saved === "dark" || saved === "light") return saved;
  } catch {
    // storage blocked: fall through to system preference
  }
  return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
}

export function applyTheme(theme: ThemeName): void {
  const root = document.documentElement;
  root.dataset.theme = theme;
  root.style.colorScheme = theme;
  try {
    localStorage.setItem(KEY, theme);
  } catch {
    // storage blocked: theme still applies for this session
  }
  document.querySelector('meta[name="theme-color"]')?.setAttribute("content", META_COLOR[theme]);
}
