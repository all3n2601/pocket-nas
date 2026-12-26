import { act, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { SpaceItem } from "../../types";
import { BubbleMap, type MapProps } from "./BubbleMap";
import { layoutBubbles, type Bubble } from "./bubbles";
import { Hint } from "./Hint";
import { HoverCard } from "./HoverCard";
import { MiddleName } from "./MiddleName";
import { pickedFrom, toggle, EMPTY, type Selection } from "./selection";
import { Tray } from "./Tray";

function item(name: string, size: number, is_dir = false): SpaceItem {
  return { name, path: name, is_dir, size, files: is_dir ? 4 : 1, category: "other", modified_at: "2026-01-01T00:00:00Z" };
}

function mapProps(items: SpaceItem[], over: Partial<MapProps> = {}): MapProps {
  return {
    bubbles: layoutBubbles(items, { items: 0, bytes: 0 }, 800, 500),
    width: 800,
    height: 500,
    total: items.reduce((n, i) => n + i.size, 0),
    label: "map",
    isSelected: () => false,
    isCovered: () => false,
    hot: null,
    onHot: vi.fn(),
    onOpen: vi.fn(),
    onToggle: vi.fn(),
    onOpenGroup: vi.fn(),
    leaving: null,
    arrive: "none",
    readOnly: false,
    onTap: vi.fn(),
    ...over,
  };
}

describe("the biggest bubble", () => {
  it("wears a tag, and only one bubble does", () => {
    render(<BubbleMap {...mapProps([item("big.zip", 9_000_000), item("mid.zip", 4_000_000), item("small.zip", 1_000_000)])} />);
    const tags = document.querySelectorAll(".sp-crown");
    expect(tags).toHaveLength(1);
    expect(screen.getByTestId("bubble-big.zip").querySelector(".sp-crown")).not.toBeNull();
    expect(tags[0].textContent).toBe("Biggest");
  });

  it("is left off when there is nothing to compare it with", () => {
    render(<BubbleMap {...mapProps([item("only.zip", 9_000_000)])} />);
    expect(document.querySelector(".sp-crown")).toBeNull();
  });
});

describe("labels on the map", () => {
  it("wraps a long file name and keeps its ending", () => {
    render(<BubbleMap {...mapProps([item("iPhone Backup 2022 (final) copy.zip", 9_000_000), item("b.zip", 2_000_000)])} />);
    const lines = [...screen.getByTestId("bubble-iPhone Backup 2022 (final) copy.zip").querySelectorAll(".sp-name")].map((t) => t.textContent);
    expect(lines.length).toBeGreaterThan(0);
    expect(lines.join(" ")).toBe("iPhone Backup 2022 (final) copy.zip");
  });

  it("draws no ring or half-name on a bubble too small to carry them", () => {
    const small = item("a-rather-long-file-name.txt", 60);
    render(<BubbleMap {...mapProps([item("huge.bin", 100_000_000), small, item("folder", 50_000, true)], { bubbles: [{ kind: "item", id: small.path, x: 100, y: 100, r: 28, item: small }] satisfies Bubble[] })} />);
    const bubble = screen.getByTestId("bubble-a-rather-long-file-name.txt");
    expect(bubble.querySelectorAll(".sp-name")).toHaveLength(0);
  });

  it("gives a folder too small for a ring its words instead", () => {
    const folder = item("Downloads", 5_000_000, true);
    render(<BubbleMap {...mapProps([folder], { bubbles: [{ kind: "item", id: folder.path, x: 100, y: 100, r: 36, item: folder }] satisfies Bubble[] })} />);
    const bubble = screen.getByTestId("bubble-Downloads");
    expect(bubble.querySelector(".sp-ring")).toBeNull();
    expect(bubble.textContent).toContain("Downloads");
  });
});

describe("MiddleName", () => {
  it("leaves short names alone and keeps the whole name for a screen reader", () => {
    render(<MiddleName name="a.txt" />);
    expect(screen.getByText("a.txt")).toBeInTheDocument();
    render(<MiddleName name="iPhone Backup 2022 (final) copy.zip" />);
    expect(screen.getByText("iPhone Backup 2022 (final) copy.zip")).toHaveClass("sr-only");
    const tail = document.querySelector(".sp-mid-tail");
    expect(tail?.textContent?.endsWith(".zip")).toBe(true);
    expect(document.querySelector(".sp-mid-head")?.textContent).toMatch(/^iPhone Backup/);
  });
});

describe("Hint", () => {
  it("tells you what to do, then what you are about to free", () => {
    const { rerender } = render(<Hint touch={false} readOnly={false} count={0} bytes={0} />);
    expect(screen.getByText(/Click a folder to open it, tick the circle to select it/)).toBeInTheDocument();
    rerender(<Hint touch={false} readOnly={false} count={1} bytes={3_650_722_201} />);
    expect(screen.getByText(/Ready to free/)).toHaveTextContent(/3\.40 GB\. Tick more, or move it to the trash\./);
    rerender(<Hint touch readOnly={false} count={0} bytes={0} />);
    expect(screen.getByText(/Tap a bubble to select it/)).toBeInTheDocument();
    rerender(<Hint touch={false} readOnly count={0} bytes={0} />);
    expect(screen.getByText("Click a folder to open it.")).toBeInTheDocument();
  });
});

/** Pretends the reader does, or does not, ask for reduced motion. */
function motion(reduce: boolean): () => void {
  const original = window.matchMedia;
  window.matchMedia = ((query: string) => ({ matches: reduce && /reduced-motion/.test(query), media: query, addEventListener: () => {}, removeEventListener: () => {} })) as never;
  return () => {
    window.matchMedia = original;
  };
}

function picked(...names: string[]): Selection {
  return names.reduce((s, n) => toggle(s, pickedFrom(1, item(n, 1_000_000))), EMPTY);
}

describe("Tray", () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  const props = { disabled: false, onRemove: vi.fn(), onClear: vi.fn(), onMove: vi.fn(), error: "" };

  it("tells the page how much room it takes, and none once it leaves", () => {
    const onHeight = vi.fn();
    const { rerender } = render(<Tray {...props} selection={picked("a.zip")} onHeight={onHeight} />);
    expect(onHeight).toHaveBeenCalled();
    rerender(<Tray {...props} selection={EMPTY} onHeight={onHeight} />);
    expect(onHeight).toHaveBeenLastCalledWith(0);
  });

  it("slides away before it goes, when motion is welcome", () => {
    const restore = motion(false);
    try {
      const { rerender } = render(<Tray {...props} selection={picked("a.zip")} />);
      rerender(<Tray {...props} selection={EMPTY} />);
      const leaving = document.querySelector(".sp-tray");
      expect(leaving).toHaveClass("is-leaving");
      expect(leaving).toHaveAttribute("aria-hidden", "true");
      act(() => void vi.advanceTimersByTime(400));
      expect(document.querySelector(".sp-tray")).toBeNull();
    } finally {
      restore();
    }
  });

  it("goes at once when the reader asks for less motion", () => {
    const restore = motion(true);
    try {
      const { rerender } = render(<Tray {...props} selection={picked("a.zip")} />);
      rerender(<Tray {...props} selection={EMPTY} />);
      expect(document.querySelector(".sp-tray")).toBeNull();
    } finally {
      restore();
    }
  });
});

describe("HoverCard", () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  const a = item("a.zip", 9_000_000);
  const b = item("b.zip", 4_000_000);
  const bubbles = layoutBubbles([a, b], { items: 0, bytes: 0 }, 800, 500);
  const card = (hot: Bubble | undefined) => <HoverCard bubble={hot} bubbles={bubbles} total={13_000_000} width={800} height={500} touch={false} />;

  it("stays through the gap between two bubbles and then goes", () => {
    const { rerender } = render(card(bubbles[0]));
    expect(screen.getByTestId("hover-card")).toHaveAttribute("data-visible", "true");
    rerender(card(undefined));
    act(() => void vi.advanceTimersByTime(40));
    expect(screen.getByTestId("hover-card")).toHaveAttribute("data-visible", "true");
    rerender(card(bubbles[1]));
    act(() => void vi.advanceTimersByTime(300));
    expect(screen.getByTestId("hover-card")).toHaveTextContent("b.zip");
    expect(screen.getByTestId("hover-card")).toHaveAttribute("data-visible", "true");
    rerender(card(undefined));
    act(() => void vi.advanceTimersByTime(150));
    expect(screen.getByTestId("hover-card")).toHaveAttribute("data-visible", "false");
    act(() => void vi.advanceTimersByTime(400));
    expect(screen.queryByTestId("hover-card")).toBeNull();
  });

  it("never takes the pointer", () => {
    render(card(bubbles[0]));
    fireEvent.pointerEnter(screen.getByTestId("hover-card"));
    expect(screen.getByTestId("hover-card")).toHaveAttribute("aria-hidden", "true");
  });
});
