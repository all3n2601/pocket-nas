import { expect, request, test, type Page } from "@playwright/test";
import { CREDS, dirsFor, instances } from "./paths.mjs";

// Trash, devices and lockout against a real server of their own. The lockout test goes
// last because it locks the account for 15 minutes.
test.describe.configure({ mode: "serial" });

let page: Page;
const problems: string[] = [];
const expectedStatus = /status of (401|429)/;

async function signIn(target: Page) {
  await target.goto("/login");
  await target.getByLabel("Username").fill(CREDS.username);
  await target.getByLabel("Password").fill(CREDS.password);
  await target.getByRole("button", { name: "Sign in" }).click();
  await expect(target).toHaveURL(/\/home$/);
}

test.beforeAll(async ({ browser }, info) => {
  const api = await request.newContext({ baseURL: `http://127.0.0.1:${instances.safety.port}` });
  const { share } = dirsFor("safety");
  const setup = await api.post("/api/v1/setup", {
    data: { ...CREDS, shares: [{ name: "Media", path: share, writable: true }], backup: { share_path: share, folder: "Camera" } },
  });
  expect(setup.ok(), await setup.text()).toBe(true);
  await api.dispose();

  const context = await browser.newContext(info.project.use as never);
  page = await context.newPage();
  page.on("pageerror", (err) => problems.push(`pageerror: ${err.message}`));
  page.on("console", (msg) => {
    if (msg.type() === "error" && !expectedStatus.test(msg.text())) problems.push(`console: ${msg.text()}`);
  });
  page.on("response", (res) => {
    if (res.status() >= 400 && res.status() !== 401 && res.status() !== 429) problems.push(`http ${res.status()} ${res.url()}`);
  });
  await signIn(page);
});

test.afterAll(async () => {
  await page.context().close();
});

const nav = (name: RegExp) => page.getByRole("navigation", { name: "Primary" }).getByRole("link", { name });

test("delete a file, find it in the trash, restore it", async () => {
  await nav(/Files/).click();
  await expect(page.getByText("hello.txt", { exact: true })).toBeVisible();
  await page.getByRole("button", { name: "Actions for hello.txt" }).click();
  await page.getByRole("menuitem", { name: /delete/i }).click();
  await page.getByRole("button", { name: "Delete", exact: true }).click();
  await expect(page.getByText("hello.txt", { exact: true })).toHaveCount(0);

  await page.getByRole("button", { name: "Trash" }).click();
  await expect(page).toHaveURL(/\/trash$/);
  await expect(page.getByText("hello.txt", { exact: true })).toBeVisible();
  await expect(page.getByText("30 days left", { exact: false })).toBeVisible();
  await page.getByRole("button", { name: "Restore hello.txt" }).click();
  await expect(page.getByText("Restored to hello.txt")).toBeVisible();

  await nav(/Files/).click();
  await expect(page.getByText("hello.txt", { exact: true })).toBeVisible();
});

test("delete forever and empty the trash", async () => {
  await nav(/Files/).click();
  for (const name of ["pic.png", "Docs"]) {
    await page.getByRole("button", { name: `Actions for ${name}` }).click();
    await page.getByRole("menuitem", { name: /delete/i }).click();
    await page.getByRole("button", { name: "Delete", exact: true }).click();
    await expect(page.getByText(name, { exact: true })).toHaveCount(0);
  }
  await page.getByRole("button", { name: "Trash" }).click();
  await page.getByRole("button", { name: "Delete pic.png forever" }).click();
  await page.getByRole("button", { name: "Yes, delete forever" }).click();
  await expect(page.getByText("pic.png", { exact: true })).toHaveCount(0);
  await expect(page.getByText("Docs", { exact: true })).toBeVisible();
  await page.getByRole("button", { name: "Empty trash" }).click();
  await page.getByRole("button", { name: "Yes, empty trash" }).click();
  await expect(page.getByText("Trash is empty.")).toBeVisible();
});

test("sign another device out from the Devices tab", async ({ browser }, info) => {
  const other = await browser.newContext(info.project.use as never);
  const otherPage = await other.newPage();
  await signIn(otherPage);

  await nav(/Settings/).click();
  await page.getByRole("tab", { name: /devices/i }).click();
  await expect(page.getByText("This device")).toBeVisible();
  const mine = page.locator("li", { hasText: "This device" });
  await expect(mine.getByRole("button")).toHaveCount(0);
  // Three sessions exist: this one, the other browser, and the API call that set the server up.
  // Both browsers have the same name ("Chrome on <this computer's OS>"); only the other one has a
  // sign-out button. The API session from setup is "Unknown device", so it is left out here.
  const otherBrowser = page.locator("li").getByRole("button", { name: /^Sign out (?!Unknown device)/ });
  await expect(otherBrowser).toHaveCount(1);
  await otherBrowser.click();
  await expect(otherBrowser).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Sign out Unknown device" })).toHaveCount(1);

  // The other browser is still open on a page. Its next request is refused and it returns to sign-in.
  await otherPage.getByRole("navigation", { name: "Primary" }).getByRole("link", { name: /Files/ }).click();
  await expect(otherPage).toHaveURL(/\/login$/);
  await other.close();
  // This device is still signed in.
  await page.reload();
  await expect(page.getByRole("tab", { name: /devices/i })).toBeVisible();
});

test("no page errors or unexpected failed requests so far", async () => {
  expect(problems).toEqual([]);
});

test("five wrong passwords lock the account, even for the right password", async ({ browser }, info) => {
  const fresh = await browser.newContext(info.project.use as never);
  const p = await fresh.newPage();
  await p.goto("/login");
  for (let i = 0; i < 5; i++) {
    await p.getByLabel("Username").fill(CREDS.username);
    await p.getByLabel("Password").fill(`wrong-password-${i}`);
    await p.getByRole("button", { name: "Sign in" }).click();
    await expect(p.getByRole("alert")).toContainText(/invalid credentials/i);
  }
  await p.getByLabel("Password").fill(CREDS.password);
  await p.getByRole("button", { name: "Sign in" }).click();
  await expect(p.getByRole("alert")).toContainText(/Too many attempts\. Try again in (a minute|\d+ minutes)\./);
  await expect(p).toHaveURL(/\/login$/);
  await fresh.close();
});
