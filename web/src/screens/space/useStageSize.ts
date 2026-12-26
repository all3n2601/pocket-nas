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

/**
 * Sizes the map to the window: whatever height is left below where the map starts, less the
 * hint, the card's padding and (when something is ticked) the tray, so the whole map and the
 * line beneath it are on screen at once. Written to `--fit-h` on the element, outside React.
 */
export function useFitHeight(trayRoom: number, enabled: boolean): (node: HTMLElement | null) => void {
  const [node, setNode] = useState<HTMLElement | null>(null);
  useLayoutEffect(() => {
    if (!node) return;
    if (!enabled) {
      node.style.removeProperty("--fit-h");
      return;
    }
    const fit = () => {
      const top = node.getBoundingClientRect().top + window.scrollY;
      const below = 35 + 24 + (trayRoom > 0 ? trayRoom + 14 : 28);
      node.style.setProperty("--fit-h", `${Math.max(0, Math.floor(window.innerHeight - top - below))}px`);
    };
    fit();
    window.addEventListener("resize", fit);
    if (typeof ResizeObserver === "undefined") return () => window.removeEventListener("resize", fit);
    const observer = new ResizeObserver(fit);
    const page = node.closest(".sp-page");
    if (page) observer.observe(page);
    return () => {
      window.removeEventListener("resize", fit);
      observer.disconnect();
    };
  }, [node, trayRoom, enabled]);
  return setNode;
}

/** True while there is more to scroll to below what a scrolling element shows. */
export function useMoreBelow(node: HTMLElement | null): boolean {
  const [more, setMore] = useState(false);
  useLayoutEffect(() => {
    if (!node) return;
    const look = () => setMore(node.scrollHeight - node.scrollTop - node.clientHeight > 4);
    look();
    node.addEventListener("scroll", look, { passive: true });
    if (typeof ResizeObserver === "undefined") return () => node.removeEventListener("scroll", look);
    const observer = new ResizeObserver(look);
    observer.observe(node);
    if (node.firstElementChild) observer.observe(node.firstElementChild);
    return () => {
      node.removeEventListener("scroll", look);
      observer.disconnect();
    };
  }, [node]);
  return more;
}
