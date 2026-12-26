import { describe, expect, it } from "vitest";
import { ellipsize, planLabel, textWidth, type LabelInput } from "./labels";

const base = (over: Partial<LabelInput>): LabelInput => ({ name: "Photos", sizeText: "9.87 GB", meta: "692 files", r: 80, ring: true, glyph: true, ...over });

describe("labels", () => {
  it("scales the font with the bubble", () => {
    const small = planLabel(base({ name: "Music", r: 40, glyph: false, meta: "" }));
    const big = planLabel(base({ name: "Music", r: 160 }));
    expect(small && big).toBeTruthy();
    expect(big!.font).toBeGreaterThan(small!.font);
    expect(small!.font).toBeGreaterThanOrEqual(10.5);
  });

  it("says nothing in a bubble too small to read", () => {
    expect(planLabel(base({ r: 20, ring: false }))).toBeNull();
    // And never a stub of a long name.
    expect(planLabel(base({ name: "iPhone Backup 2022 (final) copy.zip", r: 27, ring: false, glyph: false, meta: "" }))).toBeNull();
  });

  it("wraps a long name onto two lines rather than cutting it", () => {
    const plan = planLabel(base({ name: "iPhone Backup 2022 (final) copy.zip", r: 120, ring: false, glyph: false, meta: "" }));
    expect(plan).not.toBeNull();
    expect(plan!.lines.join(" ")).toBe("iPhone Backup 2022 (final) copy.zip");
    expect(plan!.lines.length).toBeLessThanOrEqual(2);
    expect(plan!.truncated).toBe(false);
  });

  it("cuts the middle of a name that cannot fit and keeps the extension", () => {
    const name = "Install macOS Ventura 13.6.1 - the complete installer for older machines.dmg";
    const plan = planLabel(base({ name, r: 70, ring: false, glyph: false, meta: "" }));
    expect(plan).not.toBeNull();
    expect(plan!.truncated).toBe(true);
    const text = plan!.lines.join(" ");
    expect(text).toContain("…");
    expect(text.endsWith(".dmg")).toBe(true);
    expect(text.startsWith("Install")).toBe(true);
  });

  it("keeps every line inside the circle", () => {
    for (const r of [34, 48, 64, 90, 140]) {
      for (const name of ["Backups", "Laptop-2023.tar.gz", "Install macOS Ventura 13.6.1.dmg", "ubuntu-24.04-desktop-amd64.iso"]) {
        const plan = planLabel(base({ name, r, ring: false, glyph: false, meta: "" }));
        if (!plan) continue;
        plan.lines.forEach((line, k) => {
          const y = Math.max(Math.abs(plan.nameY[k] - plan.font), Math.abs(plan.nameY[k] + plan.font * 0.4));
          const chord = 2 * Math.sqrt(Math.max(0, r * r - y * y));
          expect(textWidth(line, plan.font), `${name} at r=${r}`).toBeLessThanOrEqual(chord);
        });
      }
    }
  });

  it("puts size and count under the name when there is room", () => {
    const plan = planLabel(base({ r: 110 }));
    expect(plan!.sizeY).not.toBeNull();
    expect(plan!.metaY).not.toBeNull();
    expect(plan!.glyphY).not.toBeNull();
    expect(plan!.sizeY!).toBeGreaterThan(plan!.nameY[plan!.nameY.length - 1]);
    expect(plan!.metaY!).toBeGreaterThan(plan!.sizeY!);
  });

  it("ellipsize keeps a file's ending, and a folder loses only its end", () => {
    expect(ellipsize("short.txt", 12, 400)).toBe("short.txt");
    const file = ellipsize("a-very-long-file-name-indeed.pdf", 12, 100);
    expect(file.startsWith("a-very")).toBe(true);
    expect(file.endsWith("d.pdf") || file.endsWith(".pdf")).toBe(true);
    const dir = ellipsize("A long folder name here", 12, 80);
    expect(dir.endsWith("…")).toBe(true);
  });
});
