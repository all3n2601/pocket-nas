import { expect, request, test, type Page } from "@playwright/test";
import { CREDS, dirsFor, instances } from "./paths.mjs";

// Tidy up against a real server: storage overview, finding and trashing a duplicate, and
// clearing junk, with the trash showing what moved.
test.describe.configure({ mode: "serial" });

let page: Page;
const problems: string[] = [];

test.beforeAll(async ({ browser }, info) => {
  const api = await request.newContext({ baseURL: `http://127.0.0.1:${instances.tidy.port}` });
  const { share } = dirsFor("tidy");
  const setup = await api.post("/api/v1/setup", {
    data: { ...CREDS, shares: [{ name: "Media", path: share, writable: true }], backup: { share_path: share, folder: "Camera" } },
  });
  expect(setup.ok(), await setup.text()).toBe(true);
  await api.dispose();

  const context = await browser.newContext(info.project.use as never);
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
  await page.getByRole("navigation", { name: "Primary" }).getByRole("link", { name: /Files/ }).click();
});

test.afterAll(async () => {
  expect(problems).toEqual([]);
  await page.context().close();
});

test("scanning shows where the space goes", async () => {
  await page.getByRole("button", { name: "Tidy up" }).click();
  await expect(page).toHaveURL(/\/housekeeping$/);
  // Straight after setup nothing may be indexed yet, and "Scan now" fills it in. On a fast machine
  // the first background scan has already finished and the total is there. Both are fine, so wait
  // for whichever shows up instead of assuming one.
  const scanNow = page.getByRole("button", { name: "Scan now" });
  const total = page.getByTestId("hk-total");
  await expect(scanNow.or(total)).toBeVisible();
  if (await scanNow.isVisible()) await scanNow.click();
  await expect(total).toContainText("files");
});

test("finds a duplicate and moves the older copy to the trash", async () => {
  await page.getByRole("button", { name: "Scan my files" }).click();
  await page.getByRole("button", { name: "Review duplicates" }).click({ timeout: 15_000 });
  const panel = page.getByRole("dialog", { name: "Duplicates" });
  await expect(panel.getByText("a-copy.bin").first()).toBeVisible();
  await expect(panel.getByText("a.bin", { exact: true }).first()).toBeVisible();
  await expect(panel.getByText("Newest", { exact: true })).toBeVisible();

  await panel.getByRole("button", { name: "Select all but the newest" }).click();
  await expect(panel.getByRole("checkbox", { name: /Select a\.bin/ })).toBeChecked();
  await expect(panel.getByRole("checkbox", { name: /Select a-copy\.bin/ })).not.toBeChecked();
  await panel.getByRole("button", { name: "Move to trash" }).click();
  const confirm = page.getByRole("alertdialog");
  await expect(confirm).toContainText("Nothing is deleted permanently");
  await confirm.getByRole("button", { name: "Move to trash" }).click();
  await expect(page.getByText(/Moved 1 item to the trash/)).toBeVisible();

  await page.getByRole("button", { name: "Open trash" }).click();
  await expect(page).toHaveURL(/\/trash$/);
  await expect(page.getByText("a.bin", { exact: true })).toBeVisible();
});

test("clears junk in one go", async () => {
  await page.goto("/housekeeping");
  await page.getByRole("button", { name: "Review junk" }).click();
  const panel = page.getByRole("dialog", { name: "Junk" });
  await expect(panel.getByRole("checkbox", { name: "Select .DS_Store" })).toBeVisible();
  await expect(panel.getByRole("checkbox", { name: "Select ~$draft.docx" })).toBeVisible();
  await expect(panel.getByRole("checkbox", { name: "Select empty" })).toBeVisible();
  await panel.getByRole("button", { name: "Select all", exact: true }).click();
  await panel.getByRole("button", { name: "Move to trash" }).click();
  await page.getByRole("alertdialog").getByRole("button", { name: "Move to trash" }).click();
  await expect(page.getByText(/Moved 3 items to the trash/)).toBeVisible();
  await page.getByRole("button", { name: "Done" }).click();
  await expect(page.getByRole("dialog")).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Review junk" })).toHaveCount(0);
});
