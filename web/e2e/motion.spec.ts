import { expect, test } from "@playwright/test";
import { settled } from "./helpers";

test.describe("reduced motion", () => {
  test.use({ reducedMotion: "reduce" });

  for (const route of ["/home", "/files", "/library", "/settings"]) {
    test(`${route}: entrance elements are visible and nothing loops forever`, async ({ page }) => {
      await page.goto(route);
      await page.locator("main.frame-main").waitFor();
      await settled(page);
      const result = await page.evaluate(() => {
        const hidden = [...document.querySelectorAll(".reveal, .page-enter")].filter(
          (el) => getComputedStyle(el).opacity !== "1",
        ).length;
        const infinite = document
          .getAnimations()
          .filter((a) => a.effect?.getComputedTiming().iterations === Infinity && a.playState === "running").length;
        return { hidden, infinite };
      });
      expect(result.hidden, "elements stuck below full opacity").toBe(0);
      expect(result.infinite, "running infinite animations").toBe(0);
    });
  }
});

test.describe("with motion", () => {
  test("Home storage ring animates from empty to its value", async ({ page }) => {
    await page.goto("/home");
    const arc = page.locator(".ring-arc").first();
    await arc.waitFor();
    const read = () => arc.evaluate((el) => parseFloat(getComputedStyle(el).strokeDashoffset));
    const early = await read();
    // The arc keeps moving towards its value; poll instead of sleeping for a fixed time.
    await expect.poll(read, { timeout: 10_000 }).toBeLessThan(early);
  });

  test("pages do not stay transparent while animating in", async ({ page }) => {
    await page.goto("/files");
    await page.locator(".fcard").first().waitFor();
    await settled(page);
    const hidden = await page.evaluate(
      () => [...document.querySelectorAll(".reveal, .page-enter")].filter((el) => getComputedStyle(el).opacity !== "1").length,
    );
    expect(hidden).toBe(0);
  });

  test("hover and press transforms still apply to elements that animated in", async ({ page }) => {
    await page.goto("/home");
    const tile = page.locator(".home-tile").first();
    await tile.waitFor();
    await settled(page);
    await tile.hover();
    await expect.poll(() => tile.evaluate((el) => getComputedStyle(el).transform), { timeout: 10_000 }).not.toBe("none");
  });

  test("keyboard focus is visible on a ghost button", async ({ page }) => {
    await page.goto("/files");
    await page.locator(".fcard").first().waitFor();
    await page.getByRole("button", { name: "List" }).focus();
    await page.keyboard.press("Shift+Tab");
    await page.keyboard.press("Tab");
    const outline = await page.evaluate(() => getComputedStyle(document.activeElement as Element).outlineStyle);
    expect(outline).toBe("solid");
  });
});
