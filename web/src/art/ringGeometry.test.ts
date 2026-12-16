import { describe, expect, it } from "vitest";
import { ringGeometry } from "./ringGeometry";

describe("ringGeometry", () => {
  it("computes percent and clamps", () => {
    expect(ringGeometry(50, 100, 40).percent).toBe(50);
    expect(ringGeometry(0, 0, 40).percent).toBe(0);
    expect(ringGeometry(150, 100, 40).percent).toBe(100);
    expect(ringGeometry(-5, 100, 40).percent).toBe(0);
    expect(ringGeometry(Number.NaN, 100, 40).percent).toBe(0);
    expect(ringGeometry(5, Number.POSITIVE_INFINITY, 40).percent).toBe(0);
  });

  it("derives circumference and dash offset", () => {
    const g = ringGeometry(25, 100, 40);
    expect(g.circumference).toBe(2 * Math.PI * 40);
    expect(g.dashOffset).toBeCloseTo(g.circumference * 0.75);
  });
});
