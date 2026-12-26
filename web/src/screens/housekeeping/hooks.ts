import { useEffect, useRef, useState, type RefObject } from "react";

export function prefersReducedMotion(): boolean {
  // Outside a real browser (tests) there is nothing to animate.
  if (typeof window === "undefined" || typeof window.matchMedia !== "function") return true;
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches;
}

/**
 * Eases a number toward `target`, starting from whatever it shows now.
 * Jumps straight there when the reader prefers reduced motion.
 */
export function useCountUp(target: number, ms = 900): number {
  const [shown, setShown] = useState(() => (prefersReducedMotion() ? target : 0));
  const from = useRef(shown);
  useEffect(() => {
    if (prefersReducedMotion() || from.current === target) {
      from.current = target;
      setShown(target);
      return;
    }
    const start = performance.now();
    const origin = from.current;
    let frame = 0;
    const tick = (now: number) => {
      const t = Math.min(1, (now - start) / ms);
      const eased = 1 - Math.pow(1 - t, 3);
      const next = origin + (target - origin) * eased;
      from.current = next;
      setShown(next);
      if (t < 1) frame = requestAnimationFrame(tick);
    };
    frame = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(frame);
  }, [target, ms]);
  return shown;
}

const FOCUSABLE = 'a[href], button:not(:disabled), input:not(:disabled), select:not(:disabled), textarea:not(:disabled), [tabindex]:not([tabindex="-1"])';

/**
 * Modal behaviour for a dialog element: focus moves in when it mounts, Tab stays inside,
 * Escape closes it, and focus goes back to where it came from when it unmounts.
 */
export function useDialog(ref: RefObject<HTMLElement | null>, onClose: () => void, options: { lockScroll?: boolean; fallback?: () => HTMLElement | null } = {}) {
  const close = useRef(onClose);
  close.current = onClose;
  const fallback = useRef(options.fallback);
  fallback.current = options.fallback;
  const lockScroll = options.lockScroll ?? false;

  useEffect(() => {
    const node = ref.current;
    if (!node) return;
    const opener = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const first = node.querySelector<HTMLElement>("[data-autofocus]") ?? node.querySelector<HTMLElement>(FOCUSABLE) ?? node;
    first.focus();

    const previousOverflow = document.body.style.overflow;
    if (lockScroll) document.body.style.overflow = "hidden";

    function onKey(ev: KeyboardEvent) {
      if (!node) return;
      if (ev.key === "Escape") {
        ev.stopPropagation();
        ev.preventDefault();
        close.current();
        return;
      }
      if (ev.key !== "Tab") return;
      const items = [...node.querySelectorAll<HTMLElement>(FOCUSABLE)];
      if (items.length === 0) {
        ev.preventDefault();
        return;
      }
      const head = items[0];
      const tail = items[items.length - 1];
      const active = document.activeElement;
      if (ev.shiftKey && (active === head || !node.contains(active))) {
        ev.preventDefault();
        tail.focus();
      } else if (!ev.shiftKey && (active === tail || !node.contains(active))) {
        ev.preventDefault();
        head.focus();
      }
    }
    node.addEventListener("keydown", onKey);
    return () => {
      node.removeEventListener("keydown", onKey);
      if (lockScroll) document.body.style.overflow = previousOverflow;
      const back = opener && document.contains(opener) ? opener : fallback.current?.();
      back?.focus();
    };
  }, [ref, lockScroll]);
}
