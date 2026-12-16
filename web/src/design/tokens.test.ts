// @vitest-environment node
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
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

const SRC = fileURLToPath(new URL("..", import.meta.url));

function walk(dir: string): string[] {
  return readdirSync(dir).flatMap((name) => {
    const full = join(dir, name);
    return statSync(full).isDirectory() ? walk(full) : [full];
  });
}

const files = walk(SRC).filter((f) => /\.(css|tsx?)$/.test(f) && !f.endsWith(".test.ts") && !f.endsWith(".test.tsx"));
const cssFiles = files.filter((f) => f.endsWith(".css"));
const source = (f: string) => readFileSync(f, "utf8");

describe("legacy cleanup", () => {
  it("has no legacy stylesheet or scenery leftovers", () => {
    expect(files.some((f) => f.endsWith("/styles.css"))).toBe(false);
    for (const f of files) {
      const text = source(f);
      expect(text, f).not.toMatch(/styles\.css/);
      expect(text, f).not.toMatch(/backdrop-filter/);
      expect(text, f).not.toMatch(/scenery|\.cloud|StorageGlyph/i);
    }
  });

  it("defines every keyframes name it animates", () => {
    const css = cssFiles.map(source).join("\n");
    const defined = new Set([...css.matchAll(/@keyframes\s+([\w-]+)/g)].map((m) => m[1]));
    const used = new Set<string>();
    for (const m of css.matchAll(/animation(?:-name)?:\s*([^;]+);/g)) {
      for (const tok of m[1].split(/[\s,]+/)) {
        if (/^[a-z][\w-]*$/.test(tok) && !/^(none|infinite|both|forwards|backwards|ease|ease-in|ease-out|ease-in-out|linear|normal|reverse|alternate|paused|running)$/.test(tok) && !/^\d/.test(tok)) {
          used.add(tok);
        }
      }
    }
    const missing = [...used].filter((n) => !defined.has(n));
    expect(missing).toEqual([]);
  });
});
