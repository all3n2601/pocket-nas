import { expect, request, test, type Page, type Response } from "@playwright/test";
import { CREDS, dirsFor, instances } from "./paths.mjs";

// Video playback against a real server: ranged reads, seeking, and the fallback for a file the
// browser cannot decode.
test.describe.configure({ mode: "serial" });

let page: Page;
const downloads: Response[] = [];
const problems: string[] = [];

test.beforeAll(async ({ browser }, info) => {
  const api = await request.newContext({ baseURL: `http://127.0.0.1:${instances.stream.port}` });
  const { share } = dirsFor("stream");
  const setup = await api.post("/api/v1/setup", {
    data: { ...CREDS, shares: [{ name: "Media", path: share, writable: true }], backup: { share_path: share, folder: "Camera" } },
  });
  expect(setup.ok(), await setup.text()).toBe(true);
  await api.dispose();

  const context = await browser.newContext(info.project.use as never);
  page = await context.newPage();
  page.on("pageerror", (err) => problems.push(`pageerror: ${err.message}`));
  page.on("response", (res) => {
    if (res.url().includes("/download")) downloads.push(res);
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

test("plays a video and seeks", async () => {
  await page.getByRole("button", { name: "clip.webm", exact: true }).click();
  const video = page.locator(".lightbox video");
  await expect(video).toBeVisible();
  await expect.poll(() => video.evaluate((v: HTMLVideoElement) => v.readyState)).toBeGreaterThanOrEqual(2);
  await video.evaluate((v: HTMLVideoElement) => {
    v.currentTime = 2;
  });
  await expect.poll(() => video.evaluate((v: HTMLVideoElement) => v.currentTime)).toBeGreaterThan(1.5);
  expect(await video.evaluate((v: HTMLVideoElement) => v.error)).toBeNull();
});

test("the server answers the player with byte ranges", async () => {
  const partial = downloads.filter((res) => res.status() === 206);
  expect(partial.length).toBeGreaterThan(0);
  expect(await partial[0].headerValue("content-range")).toMatch(/^bytes \d+-\d+\/\d+$/);
  expect(await partial[0].headerValue("accept-ranges")).toBe("bytes");
  await page.keyboard.press("Escape");
});

test("a video that cannot be decoded offers a download", async () => {
  await page.getByRole("button", { name: "broken.mp4", exact: true }).click();
  // With ffmpeg on the machine the player first tries a background conversion, which fails for a
  // file that is not a video ("Could not convert this video"). Without it, the browser's own
  // decode error shows. Either way the original is offered as a download.
  await expect(page.getByRole("alert")).toContainText(/This video can't be played in your browser\.|Could not convert this video\./);
  const link = page.getByRole("link", { name: /^Download (original )?instead$/ });
  await expect(link).toHaveAttribute("href", /\/api\/v1\/shares\/1\/download\?path=broken\.mp4/);
});
