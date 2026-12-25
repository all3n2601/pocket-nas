// @vitest-environment node
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

describe("wizard styles", () => {
  const css = readFileSync(new URL("./wizard.css", import.meta.url), "utf8");

  it("uses design tokens only, never hard-coded colours", () => {
    expect(css).not.toMatch(/#[0-9a-fA-F]{3,8}\b/);
    expect(css).not.toMatch(/\brgba?\(/);
  });

  it("switches every animation and transition off under prefers-reduced-motion", () => {
    const block = css.slice(css.indexOf("@media (prefers-reduced-motion: reduce)"));
    expect(block).toMatch(/\.cw-root[\s\S]*animation:\s*none\s*!important/);
    expect(block).toMatch(/\.cw-root[\s\S]*transition:\s*none\s*!important/);
    expect(css).toMatch(/\.cw-reduced[\s\S]*animation:\s*none\s*!important/);
  });
});

