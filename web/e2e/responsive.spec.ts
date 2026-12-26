import { expect, test } from "@playwright/test";
import fs from "node:fs";
import path from "node:path";
import { settled } from "./helpers";
import { workRoot } from "./paths.mjs";

const ROUTES = [
  { path: "/home", ready: ".storage-ring" },
  { path: "/files", ready: ".fcard" },
  { path: "/library", ready: ".lib-tile" },
  { path: "/settings", ready: ".st-folder" },
  { path: "/trash", ready: ".empty-state" },
] as const;
const WIDTHS = [360, 1280];

const shots = path.join(workRoot, "..", "screens");
fs.mkdirSync(shots, { recursive: true });

for (const width of WIDTHS) {
  for (const route of ROUTES) {
    test(`${route.path} at ${width}px has no horizontal scroll and nothing hidden under the tab bar`, async ({ page }, info) => {
      await page.setViewportSize({ width, height: width < 768 ? 740 : 800 });
      const errors: string[] = [];
      page.on("pageerror", (e) => errors.push(e.message));
      await page.goto(route.path);
      await page.locator(route.ready).first().waitFor();
      await settled(page); // let entrance animations and rings settle

      const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
      expect(overflow, "horizontal overflow in px").toBeLessThanOrEqual(0);

      const scheme = info.project.name.replace("responsive-", "");
      await page.screenshot({ path: path.join(shots, `${scheme}-${width}-${route.path.slice(1)}.png`), fullPage: false });

      if (width < 768) {
        await page.evaluate(() => window.scrollTo(0, document.body.scrollHeight));
        const gap = await page.evaluate(() => {
          const main = document.querySelector("main.frame-main");
          const tabs = document.querySelector(".rail-nav");
          if (!main || !tabs) return Number.NEGATIVE_INFINITY;
          const last = [...main.querySelectorAll("*")].filter((el) => el.getBoundingClientRect().height > 0).pop();
          const bottom = last ? last.getBoundingClientRect().bottom : 0;
          return tabs.getBoundingClientRect().top - bottom;
        });
        expect(gap, "space between last content and tab bar").toBeGreaterThanOrEqual(0);
      }

      expect(errors).toEqual([]);
    });
  }
}

for (const width of WIDTHS) {
  test(`the Devices tab at ${width}px fits the screen`, async ({ page }, info) => {
    await page.setViewportSize({ width, height: width < 768 ? 740 : 800 });
    await page.goto("/settings");
    await page.getByRole("tab", { name: /devices/i }).click();
    await page.getByText("This device").waitFor();
    await settled(page);
    expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0);
    const scheme = info.project.name.replace("responsive-", "");
    await page.screenshot({ path: path.join(shots, `${scheme}-${width}-devices.png`) });
  });
}

for (const width of WIDTHS) {
  test(`every Settings section at ${width}px fits and the folder list is on screen`, async ({ page }, info) => {
    await page.setViewportSize({ width, height: width < 768 ? 740 : 800 });
    await page.goto("/settings");
    await page.locator(".st-folder").first().waitFor();
    // The section list and the first folder are visible without scrolling.
    const viewport = page.viewportSize()!;
    const folderBox = await page.locator(".st-folder").first().boundingBox();
    expect(folderBox!.y + folderBox!.height).toBeLessThanOrEqual(viewport.height);
    const scheme = info.project.name.replace("responsive-", "");
    for (const label of ["Folders", "Phone backup", "Devices", "Appearance", "Server"]) {
      await page.getByRole("tab", { name: label }).click();
      await settled(page);
      expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth), `${label} overflow`).toBeLessThanOrEqual(0);
      await page.screenshot({ path: path.join(shots, `${scheme}-${width}-settings-${label.toLowerCase().replace(/ /g, "-")}.png`) });
    }
  });
}

for (const width of WIDTHS) {
  test(`a very long folder name and path in Settings do not widen the page at ${width}px`, async ({ page }) => {
    await page.route(/\/api\/v1\/shares$/, (route) =>
      route.fulfill({
        json: [
          {
            id: 1,
            name: "Family_Photos_Archive_2019_to_2024_Backup_Of_Everything_We_Ever_Took",
            path: `D:/${"deep-folder-name/".repeat(12)}end`,
            writable: true,
            online: true,
          },
        ],
      }),
    );
    await page.setViewportSize({ width, height: width < 768 ? 740 : 800 });
    await page.goto("/settings");
    await page.locator(".st-folder").first().waitFor();
    await settled(page);
    expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0);
  });
}

test("login and setup-free pages render without overflow at 360px", async ({ browser }, info) => {
  const context = await browser.newContext({ baseURL: info.project.use.baseURL, storageState: { cookies: [], origins: [{ origin: new URL(String(info.project.use.baseURL)).origin, localStorage: [{ name: "pocket-nas-intro", value: "off" }] }] }, viewport: { width: 360, height: 740 }, colorScheme: info.project.use.colorScheme });
  const page = await context.newPage();
  await page.goto("/login");
  await page.getByRole("button", { name: "Sign in" }).waitFor();
  await settled(page);
  expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0);
  const scheme = info.project.name.replace("responsive-", "");
  await page.screenshot({ path: path.join(shots, `${scheme}-360-login.png`) });
  await context.close();
});

// A Linux host reports device nodes as disk names and the e2e share lives in a deep folder. Home must
// stay inside the screen for both.
for (const width of WIDTHS) {
  test(`Home with long disk names and a long share path fits at ${width}px`, async ({ page }) => {
    await page.route(/\/api\/v1\/disks$/, (route) =>
      route.fulfill({
        json: [
          { name: "/dev/nvme0n1p13", path: "/boot", total_bytes: 988_000_000, free_bytes: 841_000_000, kind: "internal", online: true },
          { name: "/dev/nvme0n1p15", path: "/boot/efi", total_bytes: 104_000_000, free_bytes: 98_000_000, kind: "internal", online: true },
        ],
      }),
    );
    await page.route(/\/api\/v1\/shares$/, (route) =>
      route.fulfill({
        json: [
          { id: 1, name: "Media", path: "/home/runner/work/pocket-nas/pocket-nas/web/test-results/e2e-work/shared/media", writable: true, online: true },
        ],
      }),
    );
    await page.setViewportSize({ width, height: width < 768 ? 740 : 800 });
    await page.goto("/home");
    await page.locator(".home-share-card").first().waitFor();
    await settled(page);
    expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0);
  });
}
