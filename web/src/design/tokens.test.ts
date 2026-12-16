// @vitest-environment node
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const tokens = readFileSync(new URL("./tokens.css", import.meta.url), "utf8");
const base = readFileSync(new URL("./base.css", import.meta.url), "utf8");

describe("design tokens", () => {
  it.each([
    "#14110F", "#1D1916", "#26211D", "#F4EEE8", "#A89C90",
    "#FAF6F1", "#FFFFFF", "#F3ECE4", "#2A211B", "#7A6C60",
    "#FF7A3D", "#FFB347", "#4CB782", "#E5584F",
  ])("defines %s", (hex) => {
    expect(tokens.toUpperCase()).toContain(hex.toUpperCase());
  });

  it("defines radii and a dark theme block", () => {
    expect(tokens).toContain("--radius-sm: 12px");
    expect(tokens).toContain("--radius-md: 16px");
    expect(tokens).toContain("--radius-lg: 24px");
    expect(tokens).toContain(':root[data-theme="dark"]');
  });

  it("never uses backdrop blur", () => {
    expect(tokens + base).not.toContain("backdrop-filter");
  });

  it("resolves entrance animations under reduced motion", () => {
    const block = base.slice(base.indexOf("@media (prefers-reduced-motion: reduce)"));
    expect(block).toContain(".reveal");
    expect(block).toMatch(/\.reveal[\s\S]*animation:\s*none/);
    expect(block).toMatch(/\.reveal[\s\S]*opacity:\s*1/);
    expect(block).toMatch(/\.pressable[\s\S]*transition:\s*none/);
  });
});
