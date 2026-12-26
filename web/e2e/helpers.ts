import type { Page } from "@playwright/test";

/**
 * Resolves once every finite animation and transition on the page has finished (animations that
 * loop forever are ignored). Use it instead of a fixed `waitForTimeout`, which is too short on a
 * slow machine and wastes time on a fast one.
 */
export async function settled(page: Page, timeout = 10_000): Promise<void> {
  await page.waitForFunction(
    () =>
      document
        .getAnimations()
        .every(
          (a) =>
            a.effect?.getComputedTiming().iterations === Infinity ||
            (a.playState !== "running" && a.playState !== "pending"),
        ),
    undefined,
    { timeout },
  );
}
