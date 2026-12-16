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

test("the overview shows where the space goes", async () => {
  await page.getByRole("button", { name: "Tidy up" }).click();
  await expect(page).toHaveURL(/\/housekeeping$/);
  // Straight after setup nothing is indexed yet; "Scan now" fills it in.
  await page.getByRole("button", { name: "Scan now" }).click();
  await expect(page.getByTestId("hk-total")).toContainText("files");
});

test("finds a duplicate and moves the older copy to the trash", async () => {
  await page.getByRole("tab", { name: "Duplicates" }).click();
  await page.getByRole("button", { name: "Find duplicates" }).click();
  await expect(page.getByText("a-copy.bin")).toBeVisible({ timeout: 15_000 });
  await expect(page.getByText("a.bin", { exact: true })).toBeVisible();
  await expect(page.getByText("Newest", { exact: true })).toBeVisible();

  await page.getByRole("button", { name: "Select all but the newest" }).click();
  await expect(page.getByRole("checkbox", { name: "Select a.bin" })).toBeChecked();
  await expect(page.getByRole("checkbox", { name: "Select a-copy.bin" })).not.toBeChecked();
  await page.getByRole("button", { name: /Move 1 item/ }).click();
  await page.getByRole("button", { name: "Yes, move to trash" }).click();
  await expect(page.getByText(/Moved 1 item to the trash/)).toBeVisible();

  await page.getByRole("button", { name: "Open trash" }).click();
  await expect(page).toHaveURL(/\/trash$/);
  await expect(page.getByText("a.bin", { exact: true })).toBeVisible();
});

test("clears junk in one go", async () => {
  await page.goto("/housekeeping");
  await page.getByRole("tab", { name: "Junk" }).click();
  await expect(page.getByRole("checkbox", { name: "Select .DS_Store" })).toBeVisible();
  await expect(page.getByRole("checkbox", { name: "Select ~$draft.docx" })).toBeVisible();
  await expect(page.getByRole("checkbox", { name: "Select empty" })).toBeVisible();
  for (const label of ["System clutter", "Temporary and partial files", "Empty folders"]) {
    await page.getByRole("button", { name: `Select all in ${label}` }).click();
  }
  await page.getByRole("button", { name: /Move 3 items/ }).click();
  await page.getByRole("button", { name: "Yes, move to trash" }).click();
  await expect(page.getByText(/Moved 3 items to the trash/)).toBeVisible();
  await expect(page.getByRole("checkbox", { name: "Select .DS_Store" })).toHaveCount(0);
  await expect(page.getByText("No junk found")).toBeVisible();
});
