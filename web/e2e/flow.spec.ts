import { expect, test, type Page } from "@playwright/test";
import { CREDS, dirsFor } from "./paths.mjs";

const flowName = (project: string) => (project === "flow-phone" ? "flowPhone" : "flowDesktop");

test.describe.configure({ mode: "serial" });

let page: Page;
const problems: string[] = [];

test.beforeAll(async ({ browser }, info) => {
  const context = await browser.newContext(info.project.use as never);
  page = await context.newPage();
  page.on("pageerror", (err) => problems.push(`pageerror: ${err.message}`));
  page.on("console", (msg) => {
    if (msg.type() !== "error") return;
    // 401 is the expected answer before sign-in and for a wrong password.
    if (/status of 401/.test(msg.text())) return;
    problems.push(`console: ${msg.text()}`);
  });
  page.on("response", (res) => {
    if (res.status() >= 400 && res.status() !== 401) problems.push(`http ${res.status()} ${res.url()}`);
  });
});

test.afterAll(async () => {
  await page.context().close();
});

const nav = (name: RegExp) => page.getByRole("navigation", { name: "Primary" }).getByRole("link", { name });

test("first run: setup wizard leads to Home", async ({}, info) => {
  const { share } = dirsFor(flowName(info.project.name));
  await page.goto("/");
  await expect(page).toHaveURL(/\/setup$/);
  await page.getByLabel("Username").fill(CREDS.username);
  await page.getByLabel("Password", { exact: true }).fill(CREDS.password);
  await page.getByLabel("Confirm password").fill(CREDS.password);
  await page.getByRole("button", { name: "Next" }).click();
  await expect(page.getByRole("heading", { name: "Choose what to share" })).toBeVisible();
  await page.getByLabel("Folder path").fill(share);
  await page.getByLabel("Share name", { exact: true }).fill("Media");
  await page.getByRole("button", { name: "Add", exact: true }).click();
  await expect(page.getByText("Shares to create")).toBeVisible();
  await page.getByRole("button", { name: "Next" }).click();
  await expect(page.getByLabel("Folder name")).toHaveValue("Camera");
  await page.getByRole("button", { name: "Finish" }).click();
  await expect(page).toHaveURL(/\/home$/);
  await expect(page.getByRole("heading", { level: 1 })).toContainText(/Good (morning|afternoon|evening)/);
  await expect(page.locator(".storage-ring").first()).toBeVisible();
});

test("sign out, reject a wrong password, sign back in", async () => {
  await page.getByRole("button", { name: "Sign out" }).click();
  await expect(page).toHaveURL(/\/login$/);
  await page.getByLabel("Username").fill(CREDS.username);
  await page.getByLabel("Password").fill("not the password");
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page.getByRole("alert")).toContainText(/invalid credentials/i);
  await page.getByLabel("Password").fill(CREDS.password);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).toHaveURL(/\/home$/);
});

test("files: browse, create, rename, delete, upload, preview, download", async () => {
  await nav(/Files/).click();
  await expect(page).toHaveURL(/\/files/);
  for (const name of ["hello.txt", "pic.png", "Docs"]) await expect(page.getByText(name, { exact: true })).toBeVisible();

  await page.getByRole("button", { name: /new folder/i }).click();
  await page.getByLabel("Folder name").fill("New");
  await page.getByRole("button", { name: "Create" }).click();
  await expect(page.getByText("New", { exact: true })).toBeVisible();

  await page.getByRole("button", { name: "Actions for New" }).click();
  await page.getByRole("menuitem", { name: /rename/i }).click();
  await page.getByLabel("New name for New").fill("Renamed");
  await page.keyboard.press("Enter");
  await expect(page.getByText("Renamed", { exact: true })).toBeVisible();

  await page.getByRole("button", { name: "Actions for Renamed" }).click();
  await page.getByRole("menuitem", { name: /delete/i }).click();
  await page.getByRole("button", { name: "Delete", exact: true }).click();
  await expect(page.getByText("Renamed", { exact: true })).toHaveCount(0);

  await page.locator('input[type="file"]').setInputFiles({ name: "up.txt", mimeType: "text/plain", buffer: Buffer.from("uploaded") });
  await expect(page.getByText("up.txt", { exact: true }).first()).toBeVisible();
  await expect(page.getByRole("status", { name: "Uploads" })).toContainText(/finished/i);

  await page.getByRole("button", { name: "pic.png", exact: true }).click();
  await expect(page.getByRole("dialog", { name: "pic.png" })).toBeVisible();
  await page.keyboard.press("Escape");
  await expect(page.getByRole("dialog")).toHaveCount(0);

  const res = await page.request.get("/api/v1/shares/1/download?path=hello.txt");
  expect(res.ok()).toBe(true);
  expect(await res.text()).toBe("hello from pocket nas\n");

  await page.getByRole("button", { name: "List" }).click();
  await expect(page.getByRole("table")).toBeVisible();
  await page.getByRole("button", { name: "Grid" }).click();
});

test("settings: write switch controls the Files toolbar", async () => {
  await nav(/Settings/).click();
  const sw = page.getByRole("switch", { name: /allow writes for media/i });
  await expect(sw).toHaveAttribute("aria-checked", "true");
  await sw.click();
  await expect(sw).toHaveAttribute("aria-checked", "false");
  await nav(/Files/).click();
  await expect(page.getByText("hello.txt", { exact: true })).toBeVisible();
  await expect(page.getByRole("button", { name: /upload/i })).toHaveCount(0);
  await nav(/Settings/).click();
  await page.getByRole("switch", { name: /allow writes for media/i }).click();
  await expect(page.getByRole("switch", { name: /allow writes for media/i })).toHaveAttribute("aria-checked", "true");
});

test("photos: empty state", async () => {
  await nav(/Photos/).click();
  await expect(page.getByText(/no backed-up photos yet/i)).toBeVisible();
});

test("theme toggle flips and persists across reload", async () => {
  const before = await page.evaluate(() => document.documentElement.dataset.theme);
  await page.getByRole("button", { name: /switch to (light|dark) mode/i }).click();
  const after = await page.evaluate(() => document.documentElement.dataset.theme);
  expect(after).not.toBe(before);
  await page.reload();
  expect(await page.evaluate(() => document.documentElement.dataset.theme)).toBe(after);
});

test("no page errors, console errors or failed requests along the way", async () => {
  expect(problems).toEqual([]);
});
