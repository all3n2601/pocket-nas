// @vitest-environment node
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const css = readFileSync(new URL("./space.css", import.meta.url), "utf8");

// The stylesheet is where the "nothing sits behind the tray" promise lives, so pin its shape.
describe("Space map layout rules", () => {
  it("makes the stage and the list leave room for the tray", () => {
    expect(css).toMatch(/\.sp-split \{[^}]*--stage-h: clamp\([^}]*var\(--tray-room\)/);
    expect(css).toMatch(/\.sp-page \{ --tray-h: 0px; --tray-room: 0px;/);
    expect(css).toMatch(/@media \(max-width: 1099px\)[\s\S]*\.sp-page \{ padding-bottom: var\(--tray-room\); \}/);
  });

  it("lets the stage resize smoothly, and the list scroll on its own with a clear last row", () => {
    expect(css).toMatch(/\.sp-stage \{[^}]*transition: height/);
    expect(css).toMatch(/\.sp-list-col \{[^}]*overflow-y: auto/);
    expect(css).toContain('.sp-list-col[data-more="yes"]::after { opacity: 1; }');
    expect(css).toMatch(/\.sp-list-col \.sp-rows \{ padding-bottom: 0\.5rem; \}/);
  });

  it("never lets the hover card take the pointer", () => {
    expect(css).toMatch(/\.sp-hover \{[^}]*pointer-events: none/);
  });

  it("slides the tray out as well as in, and switches that off for reduced motion", () => {
    expect(css).toContain("@keyframes sp-sink");
    expect(css).toMatch(/\.sp-tray\.is-leaving \{ animation: sp-sink/);
    const reduced = css.slice(css.indexOf("@media (prefers-reduced-motion: reduce)"));
    for (const selector of [".sp-hint", ".sp-stage", ".sp-hover", ".sp-list-col"]) expect(reduced).toContain(selector);
  });
});
