import { expect, test, type Page } from "@playwright/test";
import { CREDS } from "./paths.mjs";

// First run with the opt-in sample files: tick the box in setup, look around, then remove them.
test.describe.configure({ mode: "serial" });

let page: Page;
const problems: string[] = [];

test.beforeAll(async ({ browser }, info) => {
  const context = await browser.newContext(info.project.use as never);
  page = await context.newPage();
  page.on("pageerror", (err) => problems.push(`pageerror: ${err.message}`));
  page.on("console", (msg) => {
    if (msg.type() === "error" && !/status of 401/.test(msg.text())) problems.push(`console: ${msg.text()}`);
  });
});

test.afterAll(async () => {
  expect(problems).toEqual([]);
  await page.context().close();
});

const nav = (name: RegExp) => page.getByRole("navigation", { name: "Primary" }).getByRole("link", { name });

test("setup with only the sample folder, ticked on purpose", async () => {
  await page.goto("/");
  await expect(page).toHaveURL(/\/setup$/);
  await page.getByLabel("Username").fill(CREDS.username);
  await page.getByLabel("Password", { exact: true }).fill(CREDS.password);
  await page.getByLabel("Confirm password").fill(CREDS.password);
  await page.getByRole("button", { name: "Next" }).click();

  const box = page.getByRole("checkbox", { name: /Add a sample folder/ });
  await expect(box).not.toBeChecked();
  // Without the box or a disk, the wizard does not move on.
  await page.getByRole("button", { name: "Next" }).click();
  await expect(page.getByRole("alert")).toContainText("Turn on at least one disk");
  await box.check();
  await page.getByRole("button", { name: "Next" }).click();
  await expect(page.getByLabel("Backup share")).toHaveValue("__sample__");
  await page.getByRole("button", { name: "Finish" }).click();
  await expect(page).toHaveURL(/\/home$/);
  await expect(page.getByText("Sample files").first()).toBeVisible();
});

test("the sample files are browsable and searchable at once", async () => {
  await nav(/Files/).click();
  await expect(page.getByText("Welcome to Pocket NAS.md", { exact: true })).toBeVisible();
  for (const folder of ["Photos", "Documents", "Projects"]) {
    await expect(page.getByText(folder, { exact: true }).first()).toBeVisible();
  }
  await page.goto("/search?q=lemon");
  await expect(page.getByText("Lemon pasta.md").first()).toBeVisible();
});

test("tidy up finds the junk and duplicates that were put there on purpose", async () => {
  await page.goto("/housekeeping");
  await page.getByRole("button", { name: "Scan my files" }).click();
  await expect(page.getByRole("button", { name: "Review junk" })).toBeVisible({ timeout: 30_000 });
  await expect(page.getByRole("button", { name: "Review duplicates" })).toBeVisible();
});

test("removing the sample files leaves a friendly empty first-run state", async () => {
  await page.goto("/settings?section=folders");
  await page.getByRole("button", { name: "Remove sample files" }).click();
  await page.getByRole("button", { name: "Yes, remove them" }).click();
  await expect(page.getByRole("status")).toContainText("Sample files removed");
  await page.goto("/home");
  await expect(page.getByRole("heading", { name: "No folders shared yet" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Try it with sample files" })).toBeVisible();
});

test("the empty state can bring them back, and nothing was made before the click", async () => {
  await page.getByRole("button", { name: "Try it with sample files" }).click();
  await expect(page).toHaveURL(/\/files\?share=/);
  await expect(page.getByText("Welcome to Pocket NAS.md", { exact: true })).toBeVisible();
});
