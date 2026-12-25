import fs from "node:fs";
import path from "node:path";
import { request } from "@playwright/test";
import { CREDS, dirsFor, instances, sharedAuthFile } from "./paths.mjs";
import { gradient, makePng } from "./png.mjs";

// Signs the shared server up through the API and fills the photo library, so the
// responsive and motion specs start from a populated, logged-in app.
export default async function globalSetup() {
  const shared = dirsFor("shared");
  const ctx = await request.newContext({ baseURL: `http://127.0.0.1:${instances.shared.port}` });
  const setup = await ctx.post("/api/v1/setup", {
    data: {
      ...CREDS,
      shares: [{ name: "Media", path: shared.share, writable: true }],
      backup: { share_path: shared.share, folder: "Camera" },
    },
  });
  if (!setup.ok()) throw new Error(`shared setup failed: ${setup.status()} ${await setup.text()}`);

  const days = ["2026-05-01", "2026-05-01", "2026-04-28", "2026-04-28", "2026-04-02", "2026-03-15"];
  for (const [i, day] of days.entries()) {
    const res = await ctx.post("/api/v1/backup/upload", {
      multipart: {
        asset_id: `asset-${i}`,
        device_id: "phone-1",
        device_name: "Pixel",
        filename: `IMG_${1000 + i}.png`,
        taken_at: `${day}T1${i % 10}:00:00Z`,
        file: { name: `IMG_${1000 + i}.png`, mimeType: "image/png", buffer: makePng(96, 96, gradient(i * 30)) },
      },
    });
    if (!res.ok()) throw new Error(`backup upload failed: ${res.status()} ${await res.text()}`);
  }
  fs.mkdirSync(path.dirname(sharedAuthFile), { recursive: true });
  await ctx.storageState({ path: sharedAuthFile });
  // Keep the launch intro out of the way of the responsive and motion specs.
  const auth = JSON.parse(fs.readFileSync(sharedAuthFile, "utf8"));
  auth.origins.push({ origin: `http://127.0.0.1:${instances.shared.port}`, localStorage: [{ name: "pocket-nas-intro", value: "off" }] });
  fs.writeFileSync(sharedAuthFile, JSON.stringify(auth));
  await ctx.dispose();
}
