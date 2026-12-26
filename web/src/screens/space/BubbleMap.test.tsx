import { act, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { SpaceItem } from "../../types";
import { BubbleMap, type MapProps } from "./BubbleMap";
import { layoutBubbles } from "./bubbles";
import { placeCard } from "./HoverCard";

function item(name: string, size: number, is_dir: boolean): SpaceItem {
  return { name, path: name, is_dir, size, files: is_dir ? 4 : 1, category: is_dir ? "image" : "doc", modified_at: "2026-01-01T00:00:00Z" };
}

const items = [item("Folder", 900, true), item("report.pdf", 500, false)];

function setup(over: Partial<MapProps> = {}) {
  const props: MapProps = {
    bubbles: layoutBubbles(items, { items: 0, bytes: 0 }, 800, 500),
    width: 800,
    height: 500,
    total: 1400,
    label: "map",
    isSelected: () => false,
    isCovered: () => false,
    hot: null,
    onHot: vi.fn(),
    onOpen: vi.fn(),
    onToggle: vi.fn(),
    onOpenGroup: vi.fn(),
    leaving: null,
    arrive: "in",
    readOnly: false,
    onTap: vi.fn(),
    ...over,
  };
  render(<BubbleMap {...props} />);
  return props;
}

describe("BubbleMap", () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  it("labels bubbles with name and size, and marks folders apart from files", () => {
    setup();
    const folder = screen.getByTestId("bubble-Folder");
    expect(folder).toHaveClass("is-folder");
    expect(folder.textContent).toContain("Folder");
    expect(folder.textContent).toContain("900 B");
    expect(folder.textContent).toContain("4 files");
    expect(screen.getByTestId("bubble-report.pdf")).toHaveClass("is-file");
    expect(screen.getByRole("img", { name: "map" })).toBeInTheDocument();
  });

  it("with a mouse, a click opens a folder and ticks a file", () => {
    const p = setup();
    fireEvent.click(screen.getByTestId("bubble-Folder"));
    expect(p.onOpen).toHaveBeenCalledWith(items[0]);
    expect(p.onToggle).not.toHaveBeenCalled();
    fireEvent.click(screen.getByTestId("bubble-report.pdf"));
    expect(p.onToggle).toHaveBeenCalledWith(items[1]);
  });

  it("the corner circle ticks a folder without opening it", () => {
    const p = setup();
    fireEvent.click(screen.getByTestId("bubble-Folder").querySelector(".sp-check-hit")!);
    expect(p.onToggle).toHaveBeenCalledWith(items[0]);
    expect(p.onOpen).not.toHaveBeenCalled();
  });

  it("with a finger, a tap ticks and a long press opens", () => {
    const p = setup();
    const folder = screen.getByTestId("bubble-Folder");
    fireEvent.pointerDown(folder, { pointerType: "touch" });
    fireEvent.pointerUp(folder, { pointerType: "touch" });
    fireEvent.click(folder);
    expect(p.onTap).toHaveBeenCalledWith(items[0]);
    expect(p.onToggle).toHaveBeenCalledWith(items[0]);
    expect(p.onOpen).not.toHaveBeenCalled();

    fireEvent.pointerDown(folder, { pointerType: "touch" });
    act(() => void vi.advanceTimersByTime(700));
    expect(p.onOpen).toHaveBeenCalledWith(items[0]);
    // Letting go afterwards does not also tick it.
    fireEvent.pointerUp(folder, { pointerType: "touch" });
    fireEvent.click(folder);
    expect(p.onToggle).toHaveBeenCalledTimes(1);
  });

  it("a long press on a file does nothing special", () => {
    const p = setup();
    const file = screen.getByTestId("bubble-report.pdf");
    fireEvent.pointerDown(file, { pointerType: "touch" });
    act(() => void vi.advanceTimersByTime(700));
    expect(p.onOpen).not.toHaveBeenCalled();
  });

  it("cannot tick anything on a read-only drive", () => {
    const p = setup({ readOnly: true });
    fireEvent.click(screen.getByTestId("bubble-report.pdf"));
    expect(p.onToggle).not.toHaveBeenCalled();
    expect(screen.getByTestId("bubble-Folder").querySelector(".sp-check")).toBeNull();
    fireEvent.click(screen.getByTestId("bubble-Folder"));
    expect(p.onOpen).toHaveBeenCalled();
  });

  it("shows ticked and included bubbles, and does not tick an included one again", () => {
    const p = setup({ isSelected: (i) => i.name === "Folder", isCovered: (i) => i.name === "report.pdf" });
    expect(screen.getByTestId("bubble-Folder")).toHaveClass("is-selected");
    expect(screen.getByTestId("bubble-report.pdf")).toHaveClass("is-selected", "is-covered");
    fireEvent.click(screen.getByTestId("bubble-report.pdf"));
    expect(p.onToggle).not.toHaveBeenCalled();
  });

  it("tells the list which bubble the mouse is over, but not for touch", () => {
    const p = setup({ hot: "report.pdf" });
    expect(screen.getByTestId("bubble-report.pdf")).toHaveClass("is-hot");
    fireEvent.pointerEnter(screen.getByTestId("bubble-Folder"), { pointerType: "mouse" });
    expect(p.onHot).toHaveBeenCalledWith("Folder");
    fireEvent.pointerLeave(screen.getByTestId("bubble-Folder"), { pointerType: "mouse" });
    expect(p.onHot).toHaveBeenLastCalledWith(null);
    (p.onHot as ReturnType<typeof vi.fn>).mockClear();
    fireEvent.pointerEnter(screen.getByTestId("bubble-Folder"), { pointerType: "touch" });
    expect(p.onHot).not.toHaveBeenCalled();
  });

  it("marks the bubble being zoomed into", () => {
    setup({ leaving: "Folder" });
    expect(screen.getByTestId("bubble-Folder")).toHaveClass("is-chosen");
    expect(screen.getByTestId("bubble-report.pdf")).not.toHaveClass("is-chosen");
    expect(screen.getByRole("img", { name: "map" })).toHaveAttribute("data-leaving", "yes");
  });
});

describe("placeCard", () => {
  const box = { w: 800, h: 500 };
  const CW = 232;
  const CH = 150;
  const inside = (spot: { left: number; top: number }) => {
    expect(spot.left).toBeGreaterThanOrEqual(0);
    expect(spot.left + CW).toBeLessThanOrEqual(box.w);
    expect(spot.top).toBeGreaterThanOrEqual(0);
    expect(spot.top + CH).toBeLessThanOrEqual(box.h);
  };
  /** Does the card rectangle touch the circle? */
  const touches = (spot: { left: number; top: number }, c: { x: number; y: number; r: number }) => {
    const nx = Math.max(spot.left, Math.min(c.x, spot.left + CW));
    const ny = Math.max(spot.top, Math.min(c.y, spot.top + CH));
    return Math.hypot(nx - c.x, ny - c.y) < c.r;
  };

  it("sits outside the bubble it points at and inside the stage", () => {
    for (const c of [
      { x: 400, y: 380, r: 50 },
      { x: 400, y: 120, r: 50 },
      { x: 120, y: 250, r: 70 },
      { x: 700, y: 250, r: 70 },
      { x: 30, y: 30, r: 24 },
      { x: 770, y: 470, r: 24 },
    ]) {
      const spot = placeCard(c, [], box.w, box.h, CW, CH);
      inside(spot);
      expect(touches(spot, c), JSON.stringify(c)).toBe(false);
    }
  });

  it("keeps clear of its neighbours' words when another spot is free", () => {
    const hovered = { x: 400, y: 250, r: 60 };
    // Neighbours above and below, with room only at the sides.
    const above = { x: 400, y: 110, r: 70 };
    const below = { x: 400, y: 395, r: 70 };
    const spot = placeCard(hovered, [above, below], box.w, box.h, CW, CH);
    expect(touches(spot, hovered)).toBe(false);
    expect(touches(spot, { ...above, r: 30 })).toBe(false);
    expect(touches(spot, { ...below, r: 30 })).toBe(false);
  });

  it("slides along the edge instead of leaving the stage", () => {
    const near = placeCard({ x: 10, y: 400, r: 30 }, [], box.w, box.h, CW, CH);
    expect(near.left).toBeGreaterThanOrEqual(0);
    const far = placeCard({ x: 790, y: 400, r: 30 }, [], box.w, box.h, CW, CH);
    expect(far.left + CW).toBeLessThanOrEqual(box.w);
  });

  it("falls back to the stage when a bubble fills it", () => {
    inside(placeCard({ x: 300, y: 250, r: 240 }, [], box.w, box.h, CW, CH));
    inside(placeCard({ x: 400, y: 250, r: 400 }, [], box.w, box.h, CW, CH));
  });
});
