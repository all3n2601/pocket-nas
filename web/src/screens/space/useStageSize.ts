import { useLayoutEffect, useState } from "react";

export type Size = { w: number; h: number };

/** Where there is no layout engine (tests), the stage is this big. */
const FALLBACK: Size = { w: 900, h: 560 };

/**
 * The pixel size of an element, kept up to date as the window or layout changes.
 * Hand `ref` to the element; it may appear late, after data has loaded.
 */
export function useStageSize(): { ref: (node: HTMLElement | null) => void; size: Size } {
  const [node, setNode] = useState<HTMLElement | null>(null);
  const [size, setSize] = useState<Size>(FALLBACK);
  useLayoutEffect(() => {
    if (!node) return;
    const measure = () => {
      const box = node.getBoundingClientRect();
      if (box.width > 0 && box.height > 0) {
        setSize((cur) => (Math.abs(cur.w - box.width) < 0.5 && Math.abs(cur.h - box.height) < 0.5 ? cur : { w: Math.round(box.width), h: Math.round(box.height) }));
      }
    };
    measure();
    if (typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver(measure);
    observer.observe(node);
    return () => observer.disconnect();
  }, [node]);
  return { ref: setNode, size };
}

/** True while the media query matches. False where matchMedia does not exist. */
export function useMediaQuery(query: string): boolean {
  const [matches, setMatches] = useState(() => typeof window !== "undefined" && typeof window.matchMedia === "function" && window.matchMedia(query).matches);
  useLayoutEffect(() => {
    if (typeof window === "undefined" || typeof window.matchMedia !== "function") return;
    const list = window.matchMedia(query);
    const update = () => setMatches(list.matches);
    update();
    list.addEventListener("change", update);
    return () => list.removeEventListener("change", update);
  }, [query]);
  return matches;
}
