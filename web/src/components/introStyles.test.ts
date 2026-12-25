// @vitest-environment node
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

describe("intro styles", () => {
  const css = readFileSync(new URL("./intro.css", import.meta.url), "utf8");

  it("uses design tokens only, never hard-coded colours", () => {
    expect(css).not.toMatch(/#[0-9a-fA-F]{3,8}\b/);
    expect(css).not.toMatch(/\brgba?\(/);
  });

  it("is CSS-only motion that is hidden under prefers-reduced-motion", () => {
    const block = css.slice(css.indexOf("@media (prefers-reduced-motion: reduce)"));
    expect(block).toMatch(/\.intro[\s\S]*display:\s*none/);
  });
});
