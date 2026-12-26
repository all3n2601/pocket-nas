#!/usr/bin/env node
// Seeds a freshly started demo server through the public HTTP API only (API.md).
// Called by demo.sh / demo.ps1; needs Node 20+ (built-in fetch).
//
//   node scripts/demo-seed.mjs <base-url> <media-dir> <username> <password>
//
// It completes first-run setup, then creates shares, tags, favorites, an album, a
// playlist, share links and one trashed file, and waits for the search index and the
// duplicate scan. It never touches the filesystem except through the server.

import fs from "node:fs";

const [base, mediaDir, username, password] = process.argv.slice(2);
if (!base || !mediaDir || !username || !password) {
  console.error("usage: node scripts/demo-seed.mjs <base-url> <media-dir> <username> <password>");
  process.exit(2);
}

const api = `${base.replace(/\/$/, "")}/api/v1`;
let token = "";

async function call(method, route, body, { expect } = {}) {
  const res = await fetch(`${api}${route}`, {
    method,
    headers: {
      ...(body === undefined ? {} : { "content-type": "application/json" }),
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  let data = null;
  try {
    data = text ? JSON.parse(text) : null;
  } catch {
    data = text;
  }
  const ok = expect ? expect.includes(res.status) : res.ok;
  if (!ok) {
    throw new Error(`${method} ${route} -> ${res.status} ${typeof data === "string" ? data : JSON.stringify(data)}`);
  }
  return data;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const step = (msg) => console.log(`  - ${msg}`);

async function until(label, fn, timeoutMs = 90_000) {
  const start = Date.now();
  for (;;) {
    const value = await fn();
    if (value) return value;
    if (Date.now() - start > timeoutMs) throw new Error(`timed out waiting for ${label}`);
    await sleep(400);
  }
}

// 1. Wait for the server.
await until("the server to answer", async () => {
  try {
    const res = await fetch(`${base.replace(/\/$/, "")}/healthz`);
    return res.ok;
  } catch {
    return false;
  }
}, 30_000);

// 2. First-run setup. Refuse to continue if something else already set this server up.
const status = await call("GET", "/setup/status");
if (!status.setup_required) {
  throw new Error("this server is already set up; the demo needs a brand-new data folder");
}
const sep = mediaDir.includes("\\") ? "\\" : "/";
const sharePath = (name) => `${mediaDir.replace(/[\\/]$/, "")}${sep}${name}`;
const setup = await call("POST", "/setup", {
  username,
  password,
  device_name: "Demo browser",
  shares: [
    { name: "Photos", path: sharePath("Photos"), writable: true },
    { name: "Documents", path: sharePath("Documents"), writable: true },
    { name: "Media", path: sharePath("Media"), writable: true },
  ],
  backup: { share_path: sharePath("Photos"), folder: "Camera" },
});
token = setup.token;
step(`setup done: account "${username}", 3 shares, phone backup to Photos/Camera`);

const shares = await call("GET", "/shares");
const id = Object.fromEntries(shares.map((s) => [s.name, s.id]));

// 2b. Pretend phone backup: upload the generated camera roll through the real backup API.
const rollDir = `${mediaDir.replace(/[\\/]$/, "")}${sep}.phone-roll`;
const roll = fs.readdirSync(rollDir).filter((f) => f.endsWith(".png")).sort();
for (const [i, name] of roll.entries()) {
  const form = new FormData();
  form.set("asset_id", `demo-asset-${i + 1}`);
  form.set("device_id", "demo-phone");
  form.set("device_name", "Demo phone");
  form.set("filename", name.replace("PHONE_", "IMG_"));
  form.set("taken_at", new Date(Date.now() - Math.floor(i / 3) * 4 * 86400_000 - (i % 3) * 3600_000).toISOString().replace(/\.\d+Z$/, "Z"));
  form.set("file", new Blob([fs.readFileSync(`${rollDir}${sep}${name}`)], { type: "image/png" }), name);
  const res = await fetch(`${api}/backup/upload`, { method: "POST", headers: { authorization: `Bearer ${token}` }, body: form });
  if (!res.ok) throw new Error(`POST /backup/upload -> ${res.status} ${await res.text()}`);
}
step(`phone backup simulated: ${roll.length} photos from "Demo phone" in the Photos timeline`);

// 3. Tags and favorites.
const tag = async (name, color, items) => {
  const t = await call("POST", "/tags", { name, color });
  for (const [share, p] of items) await call("POST", `/tags/${t.id}/items`, { share_id: id[share], path: p });
  return t;
};
await tag("Lisbon 2026", "sky", [
  ["Photos", "Trips/Lisbon 2026/Lisbon rooftops.png"],
  ["Photos", "Trips/Lisbon 2026/Tram 28.png"],
  ["Photos", "Trips/Lisbon 2026/Harbour at night.png"],
  ["Documents", "Notes/Trip planning.md"],
]);
await tag("Receipts", "amber", [
  ["Documents", "Finance/Receipts/electricity-march.txt"],
  ["Documents", "Finance/Receipts/internet-march.txt"],
]);
await tag("To review", "rose", [
  ["Documents", "Finance/Household budget 2026.csv"],
  ["Documents", "Notes/Meeting notes.md"],
]);
step("3 tags with items");

const favorites = [
  ["Photos", "Trips/Lisbon 2026/Harbour at night.png"],
  ["Photos", "Trips/Hiking weekend/Ridge sunrise.png"],
  ["Documents", "Notes/Trip planning.md"],
  ["Documents", "Finance/Household budget 2026.csv"],
  ["Media", "Music/Morning tune (generated).wav"],
];
for (const [share, p] of favorites) await call("POST", "/favorites", { share_id: id[share], path: p });
step(`${favorites.length} favorites`);

// 4. Albums and a playlist.
const lisbon = await call("POST", "/albums", { name: "Lisbon 2026", description: "Sample trip photos (generated)" });
for (const n of ["Lisbon rooftops", "Tram 28", "Harbour at night", "Morning coffee"]) {
  await call("POST", `/albums/${lisbon.id}/items`, { share_id: id.Photos, path: `Trips/Lisbon 2026/${n}.png` });
}
const garden = await call("POST", "/albums", { name: "Garden", description: "" });
for (const n of ["Tomatoes", "First frost", "Greenhouse"]) {
  await call("POST", `/albums/${garden.id}/items`, { share_id: id.Photos, path: `Garden/${n}.png` });
}
const mix = await call("POST", "/playlists", { name: "Demo mix" });
for (const n of ["Morning tune", "Slow walk", "Evening"]) {
  await call("POST", `/playlists/${mix.id}/items`, { share_id: id.Media, path: `Music/${n} (generated).wav` });
}
step("2 albums and 1 playlist (these show in the phone / Mac app, there is no web screen yet)");

// 5. Share links: one download link, one upload link.
const dl = await call("POST", "/share-links", {
  share_id: id.Photos,
  path: "Trips/Lisbon 2026/Harbour at night.png",
  mode: "download",
  expires_in_hours: 24,
});
const up = await call("POST", "/share-links", { share_id: id.Photos, path: "Trips", mode: "upload", expires_in_hours: 24 });
step("a download link and an upload link (24 hours)");

// 6. Put one file in the trash so the Trash screen has something to restore.
await call("DELETE", `/shares/${id.Documents}/files?path=${encodeURIComponent("Old drafts/obsolete-notes.txt")}`, undefined, { expect: [204] });
step("1 file in the trash (Old drafts/obsolete-notes.txt)");

// 7. Search index, then duplicate scan.
await call("POST", "/index/rescan");
const idx = await until("the search index", async () => {
  const s = await call("GET", "/index/status");
  return !s.scanning && s.scanned_at && s.files > 0 ? s : null;
});
step(`search index ready: ${idx.files} entries`);

await call("POST", "/housekeeping/duplicates/scan", undefined, { expect: [200, 202] });
const dup = await until("the duplicate scan", async () => {
  const d = await call("GET", "/housekeeping/duplicates");
  return !d.scanning && d.scanned_at ? d : null;
});
const mb = (dup.wasted_bytes / 1048576).toFixed(1);
step(`duplicate scan done: ${dup.groups.length} groups, ${mb} MB wasted`);

// Machine-readable lines for the wrapper scripts.
console.log(`LINK_DOWNLOAD=${base.replace(/\/$/, "")}/api/v1/public/links/${dl.token}/download`);
console.log(`LINK_UPLOAD=${base.replace(/\/$/, "")}/api/v1/public/links/${up.token}/upload`);
console.log(`DUP_GROUPS=${dup.groups.length}`);
