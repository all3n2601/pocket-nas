import { expect, request, test, type APIRequestContext, type Page } from "@playwright/test";
import { CREDS, dirsFor, instances } from "./paths.mjs";

// Search against a real server: names, text inside files, filters, opening a result, and
// picking up files added after the first scan.
test.describe.configure({ mode: "serial" });

let page: Page;
let api: APIRequestContext;
const problems: string[] = [];

test.beforeAll(async ({ browser }, info) => {
  api = await request.newContext({ baseURL: `http://127.0.0.1:${instances.search.port}` });
  const { share } = dirsFor("search");
  const setup = await api.post("/api/v1/setup", {
    data: { ...CREDS, shares: [{ name: "Media", path: share, writable: true }], backup: { share_path: share, folder: "Camera" } },
  });
  expect(setup.ok(), await setup.text()).toBe(true);

  const context = await browser.newContext(info.project.use as never);
  page = await context.newPage();
  page.on("pageerror", (err) => problems.push(`pageerror: ${err.message}`));
  page.on("console", (msg) => {
    // The signed-out check at page load answers 401; that is expected.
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
  await api.dispose();
  await page.context().close();
});

test("search finds names and text inside files and highlights the match", async () => {
  // Exact: the desktop rail also has a "Quick search" button, which a plain "Search" substring matches.
  await page.getByRole("button", { name: "Search", exact: true }).click();
  await expect(page).toHaveURL(/\/search$/);
  await expect(page.getByText("Recent files", { exact: true })).toBeVisible();
  await page.getByRole("button", { name: "Rescan now" }).click();
  await expect(page.getByText(/Indexed \d+ files/)).toBeVisible();

  await page.getByRole("searchbox", { name: "Search files" }).fill("budg");
  await expect(page).toHaveURL(/\/search\?q=budg$/);
  await expect(page.getByRole("button", { name: /budget-2023\.csv/ })).toBeVisible();
  const ideas = page.getByRole("button", { name: /ideas\.md/ });
  await expect(ideas).toBeVisible();
  await expect(ideas.locator("mark")).toHaveText("budget");
});

test("kind chips narrow the results", async () => {
  await page.getByRole("button", { name: "Sheets" }).click();
  await expect(page.getByRole("button", { name: /budget-2023\.csv/ })).toBeVisible();
  await expect(page.getByRole("button", { name: /ideas\.md/ })).toHaveCount(0);
  await page.getByRole("button", { name: "All" }).click();
  await expect(page.getByRole("button", { name: /ideas\.md/ })).toBeVisible();
});

test("opening a result lands in its folder", async () => {
  await page.getByRole("button", { name: /ideas\.md/ }).click();
  await expect(page).toHaveURL(/\/files\?share=1&path=Notes$/);
  await expect(page.getByRole("navigation", { name: "Folder" })).toContainText("Notes");
  await expect(page.getByRole("button", { name: "ideas.md", exact: true })).toBeVisible();
});

test("files added later appear after a rescan, and an empty query lists recent files", async () => {
  const upload = await api.post("/api/v1/shares/1/upload", {
    multipart: { file: { name: "zebra-notes.txt", mimeType: "text/plain", buffer: Buffer.from("stripes forever") } },
  });
  expect(upload.ok(), await upload.text()).toBe(true);

  await page.goto("/search");
  await page.getByRole("button", { name: "Rescan now" }).click();
  await expect(page.getByRole("button", { name: /zebra-notes\.txt/ })).toBeVisible(); // newest first
  await page.getByRole("searchbox", { name: "Search files" }).fill("stripes");
  await expect(page.getByRole("button", { name: /zebra-notes\.txt/ })).toBeVisible();
  await expect(page.getByRole("button", { name: /budget-2023\.csv/ })).toHaveCount(0);
  await page.getByRole("searchbox", { name: "Search files" }).fill("");
  await expect(page.getByText("Recent files", { exact: true })).toBeVisible();
});
