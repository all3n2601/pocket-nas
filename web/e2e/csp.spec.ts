import { expect, request, test, type APIRequestContext, type Page } from "@playwright/test";
import { CREDS, dirsFor, instances } from "./paths.mjs";

// The security headers (Content-Security-Policy above all) must not break the web UI that the
// server itself serves: same-origin thumbnails, the Settings panels (backup download, agent
// access), the sample files and the lightbox. A violation shows up as a `securitypolicyviolation`
// event and a console error.
test.describe.configure({ mode: "serial" });

let page: Page;
let api: APIRequestContext;
const problems: string[] = [];

test.beforeAll(async ({ browser }, info) => {
  api = await request.newContext({ baseURL: `http://127.0.0.1:${instances.csp.port}` });
  const { share } = dirsFor("csp");
  const setup = await api.post("/api/v1/setup", {
    data: { ...CREDS, shares: [{ name: "Media", path: share, writable: true }], backup: { share_path: share, folder: "Camera" } },
  });
  expect(setup.ok(), await setup.text()).toBe(true);

  const context = await browser.newContext(info.project.use as never);
  await context.addInitScript(() => {
    (window as unknown as { __csp: string[] }).__csp = [];
    document.addEventListener("securitypolicyviolation", (e) => {
      (window as unknown as { __csp: string[] }).__csp.push(`${e.violatedDirective} ${e.blockedURI}`);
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
  const violations = await page.evaluate(() => (window as unknown as { __csp: string[] }).__csp);
  expect(violations).toEqual([]);
  expect(problems).toEqual([]);
  await api.dispose();
  await page.context().close();
});

test("the page and the API carry the security headers", async () => {
  const html = await api.get("/");
  expect(html.headers()["content-security-policy"]).toContain("script-src 'self'");
  expect(html.headers()["x-content-type-options"]).toBe("nosniff");
  expect(html.headers()["x-frame-options"]).toBe("DENY");
  const json = await api.get("/healthz");
  expect(json.status()).toBe(200);
  const status = await api.get("/api/v1/setup/status");
  expect(status.headers()["content-security-policy"]).toContain("default-src 'none'");
});

test("same-origin thumbnails and the lightbox load under the policy", async () => {
  await page.goto("/files?share=1");
  const thumb = page.locator("img.thumb").first();
  await expect(thumb).toBeVisible();
  await expect.poll(() => thumb.evaluate((img: HTMLImageElement) => img.complete && img.naturalWidth > 0)).toBe(true);
  expect(await thumb.getAttribute("src")).toContain("/thumb?");
  await page.getByRole("button", { name: "pic.png", exact: true }).first().click();
  await expect(page.getByRole("dialog")).toBeVisible();
  await page.keyboard.press("Escape");
});

test("the Settings server panel downloads a database backup", async () => {
  await page.goto("/settings?section=server");
  await expect(page.getByRole("heading", { name: "Database backup" })).toBeVisible();
  const download = page.waitForEvent("download");
  await page.getByRole("button", { name: "Download backup" }).click();
  expect((await download).suggestedFilename()).toMatch(/^pocket-nas-backup-.*\.db$/);
});

test("the agent access panel works, and the endpoint is off until it is switched on", async () => {
  expect((await api.post("/mcp", { data: {} })).status()).toBe(404);
  await page.goto("/settings?section=agents");
  await expect(page.getByRole("heading", { name: "Agent access" })).toBeVisible();
  await page.getByRole("switch").first().click();
  await expect(page.getByRole("form", { name: "Create an agent token" })).toBeVisible();
  expect((await api.post("/mcp", { data: {} })).status()).toBe(401);
});

test("sample files are browsable and can be removed from Settings", async () => {
  // "Add sample files" is only offered while nothing is shared, so add them through the API.
  const added = await api.post("/api/v1/sample");
  expect(added.status()).toBe(201);
  const { share } = await added.json();
  await page.goto(`/files?share=${share.id}`);
  await expect(page.getByText("Welcome to Pocket NAS.md", { exact: true })).toBeVisible();
  await page.goto("/settings?section=folders");
  await page.getByRole("button", { name: "Remove sample files" }).click();
  await page.getByRole("button", { name: "Yes, remove them" }).click();
  await expect(page.getByRole("status")).toContainText("Sample files removed");
});
