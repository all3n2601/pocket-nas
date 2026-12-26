import { expect, request, test, type Page } from "@playwright/test";
import { CREDS, dirsFor, instances } from "./paths.mjs";

// Space map against a real server: see where the space goes, drill into a folder, tick things
// from two folders, move them to the trash and see them in the trash.
test.describe.configure({ mode: "serial" });

let page: Page;
const problems: string[] = [];

test.beforeAll(async ({ browser }, info) => {
  const api = await request.newContext({ baseURL: `http://127.0.0.1:${instances.space.port}` });
  const { share } = dirsFor("space");
  const setup = await api.post("/api/v1/setup", {
    data: { ...CREDS, shares: [{ name: "Media", path: share, writable: true }], backup: { share_path: share, folder: "Camera" } },
  });
  expect(setup.ok(), await setup.text()).toBe(true);
  await api.dispose();

  const context = await browser.newContext(info.project.use as never);
  // A blocked script, style, image or request is a Content-Security-Policy violation: report each one
  // as a console error so it fails the run, even after a full page load.
  await context.addInitScript(() => {
    document.addEventListener("securitypolicyviolation", (e) => {
      console.error(`csp violation: ${e.violatedDirective} ${e.blockedURI}`);
    });
  });
  page = await context.newPage();
  page.on("pageerror", (err) => problems.push(`pageerror: ${err.message}`));
  page.on("console", (msg) => {
    if (msg.type() === "error" && !/status of 401/.test(msg.text())) problems.push(`console: ${msg.text()}`);
  });
  await page.goto("/login");
  await page.getByLabel("Username").fill(CREDS.username);
  await page.getByLabel("Password").fill(CREDS.password);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).toHaveURL(/\/home$/);
});

test.afterAll(async () => {
  expect(problems).toEqual([]);
  await page.context().close();
});

test("opens from the sidebar and shows where the space goes", async () => {
  await page.getByRole("navigation", { name: "Primary" }).getByRole("link", { name: /Files/ }).click();
  await page.getByRole("link", { name: /Space map/ }).first().click();
  await expect(page).toHaveURL(/\/space$/);
  await expect(page.getByTestId("sp-total")).toBeVisible({ timeout: 20_000 });
  await expect(page.getByTestId("bubble-Videos")).toBeVisible();
  await expect(page.getByTestId("bubble-Photos")).toBeVisible();
  await expect(page.getByRole("button", { name: /^Open folder Videos,/ })).toBeVisible();
});

test("drills into a folder and back through the breadcrumb", async () => {
  await page.getByRole("button", { name: /^Open folder Photos,/ }).click();
  await expect(page.getByRole("heading", { level: 2, name: "Photos" })).toBeVisible();
  await page.getByRole("button", { name: /^Open folder 2019,/ }).click();
  await expect(page.getByRole("heading", { level: 2, name: "2019" })).toBeVisible();
  await expect(page.getByRole("checkbox", { name: "Select beach.jpg" })).toBeVisible();
  await page.getByRole("navigation", { name: "Where you are" }).getByRole("button", { name: "Your files" }).click();
  await expect(page.getByRole("button", { name: /^Open folder Videos,/ })).toBeVisible();
});

test("ticks items from two folders and moves them to the trash", async () => {
  await page.getByRole("button", { name: /^Open folder Photos,/ }).click();
  await expect(page.getByRole("heading", { level: 2, name: "Photos" })).toBeVisible();
  await page.getByRole("checkbox", { name: "Select cover.png" }).check();
  await page.getByRole("navigation", { name: "Where you are" }).getByRole("button", { name: "Your files" }).click();
  await page.getByRole("button", { name: /^Open folder Backups,/ }).click();
  await expect(page.getByRole("heading", { level: 2, name: "Backups" })).toBeVisible();
  await page.getByRole("checkbox", { name: "Select old-laptop.zip" }).check();

  // The picks from both folders wait in the tray.
  await expect(page.getByText("2 items")).toBeVisible();
  await page.getByRole("button", { name: "Move to trash" }).click();
  const confirm = page.getByRole("alertdialog");
  await expect(confirm).toContainText("Nothing is deleted permanently");
  await confirm.getByRole("button", { name: "Move to trash" }).click();

  await expect(page.getByText(/^Freed /)).toBeVisible();
  await page.getByRole("button", { name: "Open trash" }).click();
  await expect(page).toHaveURL(/\/trash$/);
  await expect(page.getByText("cover.png", { exact: true })).toBeVisible();
  await expect(page.getByText("old-laptop.zip", { exact: true })).toBeVisible();
});
