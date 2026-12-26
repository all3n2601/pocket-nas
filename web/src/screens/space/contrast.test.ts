// @vitest-environment node
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const tokens = readFileSync(new URL("../../design/tokens.css", import.meta.url), "utf8");
const css = readFileSync(new URL("./space.css", import.meta.url), "utf8");

type Rgb = [number, number, number];

function block(selector: string): string {
  const start = tokens.indexOf(selector);
  return tokens.slice(start, tokens.indexOf("\n}", start));
}
function hexOf(scope: string, name: string): Rgb {
  const m = scope.match(new RegExp(`${name}:\\s*(#[0-9a-fA-F]{6})`));
  if (!m) throw new Error(`${name} not found`);
  const n = parseInt(m[1].slice(1), 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
}
const mix = (a: Rgb, b: Rgb, pctA: number): Rgb => a.map((v, i) => v * pctA + b[i] * (1 - pctA)) as Rgb;
function luminance([r, g, b]: Rgb): number {
  const lin = (v: number) => {
    const c = v / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
}
function contrast(a: Rgb, b: Rgb): number {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

const CATS = ["image", "video", "audio", "doc", "sheet", "archive", "code", "other"] as const;
const themes = [
  { name: "light", scope: block(":root {"), body: 0.27, hover: 0.3, selected: 0.17 },
  { name: "dark", scope: block(':root[data-theme="dark"]'), body: 0.31, hover: 0.4, selected: 0.24 },
];

describe("Space map colours", () => {
  it("keeps the fill percentages used here in step with the stylesheet", () => {
    expect(css).toContain("fill: color-mix(in srgb, var(--c) 27%, var(--surface))");
    expect(css).toContain('[data-theme="dark"] .sp-body { fill: color-mix(in srgb, var(--c) 31%, var(--surface))');
    expect(css).toContain('[data-theme="dark"] .sp-bubble:hover .sp-body, :root[data-theme="dark"] .sp-bubble.is-hot .sp-body { fill: color-mix(in srgb, var(--c) 40%, var(--surface))');
  });

  describe.each(themes)("in the $name theme", ({ scope, body, hover, selected }) => {
    const surface = hexOf(scope, "--surface");
    const text = hexOf(scope, "--text");
    const accent = hexOf(scope, "--accent");
    // Text is drawn at a share of full strength over the bubble.
    const shown = (share: number, fill: Rgb) => mix(text, fill, share);

    it.each(CATS)("reads clearly on a %s bubble, at rest and hovered", (cat) => {
      const hue = hexOf(scope, `--sp-${cat}`);
      for (const share of [body, hover]) {
        const fill = mix(hue, surface, share);
        expect(contrast(text, fill), "name").toBeGreaterThanOrEqual(6);
        expect(contrast(shown(0.82, fill), fill), "size").toBeGreaterThanOrEqual(4.5);
        expect(contrast(shown(0.78, fill), fill), "count").toBeGreaterThanOrEqual(4.5);
      }
    });

    it("reads clearly on a ticked bubble", () => {
      const fill = mix(accent, surface, selected);
      expect(contrast(text, fill)).toBeGreaterThanOrEqual(6);
      expect(contrast(shown(0.78, fill), fill)).toBeGreaterThanOrEqual(4.5);
    });

    it.each(CATS)("tells the %s rim apart from the page", (cat) => {
      const rim = hexOf(scope, `--sp-${cat}`);
      // The rim is decoration: the label and the list say the same thing, so it only needs to be seen.
      expect(contrast(rim, hexOf(scope, "--raised"))).toBeGreaterThanOrEqual(2);
    });
  });

  it("never hard-codes a colour in the stylesheet", () => {
    expect(css).not.toMatch(/#[0-9a-fA-F]{3,8}\b/);
    expect(css).not.toMatch(/\brgba?\(/);
    expect(css).not.toMatch(/\bhsla?\(/);
    expect(css).not.toContain("backdrop-filter");
  });

  it("switches ambient motion off for people who ask for less", () => {
    const reduced = css.slice(css.indexOf("@media (prefers-reduced-motion: reduce)"));
    for (const selector of [".sp-float", ".sp-bubble", ".sp-tray", ".sp-art-b", ".sp-done-disc"]) expect(reduced).toContain(selector);
    expect(reduced).toMatch(/animation: none !important/);
    expect(reduced).toMatch(/\.sp-done-tick \{ animation: none; stroke-dashoffset: 0; \}/);
  });
});
