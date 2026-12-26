#!/usr/bin/env node
// Generates the sample library for the Pocket NAS demo. Called by demo.sh / demo.ps1.
//
//   node scripts/demo-media.mjs <media-dir>
//
// Everything is generated locally: no downloads, no personal content. Images are
// procedural gradients, audio is a synthesised tune, text files are invented. A tiny
// video is made only when `ffmpeg` is on PATH (or POCKET_NAS_FFMPEG points at it).
//
// SAFETY: <media-dir> must contain the marker file `.pocket-nas-demo-media`, or be
// empty / missing. The shell wrappers guarantee that; it is checked again here so this
// file can never write into somebody's real folder when run by hand.

import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { spawnSync } from "node:child_process";

const MARKER = ".pocket-nas-demo-media";
const target = process.argv[2];
if (!target) {
  console.error("usage: node scripts/demo-media.mjs <media-dir>");
  process.exit(2);
}
const root = path.resolve(target);
if (fs.existsSync(root)) {
  const entries = fs.readdirSync(root);
  if (entries.length > 0 && !entries.includes(MARKER)) {
    console.error(`Refusing to write into ${root}: it is not empty and is not a demo media folder.`);
    process.exit(3);
  }
}
fs.mkdirSync(root, { recursive: true });
fs.writeFileSync(path.join(root, MARKER), "Created by scripts/demo.sh. Safe to delete with: scripts/demo.sh --reset\n");

// ---------- helpers ----------

let seed = 20260101;
function rand() {
  // mulberry32: deterministic, so every run produces the same library.
  seed |= 0;
  seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
}

const crcTable = new Uint32Array(256).map((_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
function crc32(buf) {
  let crc = 0xffffffff;
  for (const byte of buf) crc = crcTable[(crc ^ byte) & 0xff] ^ (crc >>> 8);
  return (crc ^ 0xffffffff) >>> 0;
}
function chunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(body));
  return Buffer.concat([len, body, crc]);
}
function png(w, h, color) {
  const stride = w * 3 + 1;
  const raw = Buffer.alloc(stride * h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const [r, g, b] = color(x, y);
      const o = y * stride + 1 + x * 3;
      raw[o] = r;
      raw[o + 1] = g;
      raw[o + 2] = b;
    }
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(w, 0);
  ihdr.writeUInt32BE(h, 4);
  ihdr[8] = 8;
  ihdr[9] = 2;
  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    chunk("IHDR", ihdr),
    chunk("IDAT", zlib.deflateSync(raw)),
    chunk("IEND", Buffer.alloc(0)),
  ]);
}
const clamp = (v) => Math.max(0, Math.min(255, Math.round(v)));
const mix = (a, b, t) => a + (b - a) * t;

// A few "scenes": sky-to-ground gradients with a sun and rolling hills. Abstract, no people.
const PALETTES = [
  { top: [255, 190, 120], bottom: [90, 60, 120], sun: [255, 240, 200] }, // sunset
  { top: [90, 160, 230], bottom: [30, 90, 90], sun: [255, 255, 235] }, // day hills
  { top: [20, 30, 70], bottom: [10, 10, 25], sun: [230, 235, 255] }, // night
  { top: [200, 230, 240], bottom: [110, 150, 120], sun: [255, 250, 220] }, // morning mist
  { top: [250, 150, 150], bottom: [70, 50, 110], sun: [255, 230, 190] }, // pink dusk
  { top: [120, 200, 170], bottom: [20, 70, 80], sun: [255, 255, 230] }, // lagoon
];
function scene(index, w = 480, h = 320) {
  const p = PALETTES[index % PALETTES.length];
  const phase = (index * 0.9) % (Math.PI * 2);
  const sunX = w * (0.2 + ((index * 37) % 60) / 100);
  const sunY = h * (0.22 + ((index * 13) % 20) / 100);
  return png(w, h, (x, y) => {
    const t = y / h;
    let c = [mix(p.top[0], p.bottom[0], t), mix(p.top[1], p.bottom[1], t), mix(p.top[2], p.bottom[2], t)];
    const d = Math.hypot(x - sunX, y - sunY);
    if (d < 34) c = [p.sun[0], p.sun[1], p.sun[2]];
    else if (d < 90) {
      const g = 1 - (d - 34) / 56;
      c = c.map((v, i) => mix(v, p.sun[i], g * 0.45));
    }
    const hill = h * 0.68 + Math.sin(x / 55 + phase) * 22 + Math.sin(x / 23 + phase * 2) * 6;
    if (y > hill) {
      const shade = 0.55 + 0.3 * ((y - hill) / (h - hill));
      c = [p.bottom[0] * shade, p.bottom[1] * shade * 1.05, p.bottom[2] * shade];
    }
    return [clamp(c[0]), clamp(c[1]), clamp(c[2])];
  });
}
function plain(w, h, hue) {
  return png(w, h, (x, y) => [clamp(60 + x * 0.3 + hue), clamp(90 + y * 0.4), clamp(140 + ((x + y + hue) % 90))]);
}

function put(rel, data, when) {
  const full = path.join(root, rel);
  fs.mkdirSync(path.dirname(full), { recursive: true });
  fs.writeFileSync(full, data);
  if (when) fs.utimesSync(full, when, when);
}
function daysAgo(n) {
  return new Date(Date.now() - n * 86400_000);
}
const years = (n) => daysAgo(Math.round(365.25 * n));

/** A big file without writing gigabytes: a sparse file with a real header. */
function big(rel, bytes, label, when) {
  const full = path.join(root, rel);
  fs.mkdirSync(path.dirname(full), { recursive: true });
  const fd = fs.openSync(full, "w");
  fs.writeSync(fd, Buffer.from(`${label}\nGenerated placeholder for the Pocket NAS demo. Not a real file.\n`));
  fs.ftruncateSync(fd, bytes);
  fs.closeSync(fd);
  if (when) fs.utimesSync(full, when, when);
}

/** Pseudo-random bytes, so a "large" duplicate really is a content duplicate. */
function noise(bytes) {
  const buf = Buffer.alloc(bytes);
  for (let i = 0; i < bytes; i++) buf[i] = (rand() * 256) | 0;
  return buf;
}

const MB = 1024 * 1024;

// ---------- Photos share ----------

const photoNames = [
  ["Trips/Lisbon 2026", "Lisbon rooftops", 0],
  ["Trips/Lisbon 2026", "Tram 28", 1],
  ["Trips/Lisbon 2026", "Harbour at night", 2],
  ["Trips/Lisbon 2026", "Morning coffee", 3],
  ["Trips/Hiking weekend", "Ridge sunrise", 4],
  ["Trips/Hiking weekend", "Lake stop", 5],
  ["Trips/Hiking weekend", "Trail marker", 1],
  ["Family dinner", "Table setup", 0],
  ["Family dinner", "Dessert", 4],
  ["Garden", "Tomatoes", 5],
  ["Garden", "First frost", 3],
  ["Garden", "Greenhouse", 1],
];
photoNames.forEach(([dir, name, idx], i) => {
  put(`Photos/${dir}/${name}.png`, scene(idx + i), daysAgo(10 + i * 9));
});
// Camera roll as the phone app would leave it.
for (let i = 0; i < 6; i++) {
  put(`Photos/Camera/IMG_${2031 + i}.png`, scene(i + 2, 400, 300), daysAgo(i + 1));
}
// Deliberate duplicates: same photo copied by hand, and one forgotten in Downloads.
put("Photos/Camera/IMG_2033 copy.png", scene(4, 400, 300), daysAgo(2));
put("Photos/Camera/IMG_2031 (1).png", scene(2, 400, 300), daysAgo(0));
put("Photos/Trips/Lisbon 2026/Tram 28 - edited.png", scene(1 + 1, 480, 320), daysAgo(40));
put("Photos/Trips/Lisbon 2026/Tram 28 - backup.png", scene(1 + 1, 480, 320), daysAgo(41));
put("Photos/Wallpapers/aurora.png", plain(640, 360, 30), years(3));
put("Photos/Wallpapers/aurora-old.png", plain(640, 360, 30), years(3));
put("Photos/Camera/.DS_Store", "demo junk\n");
put("Photos/Trips/.DS_Store", "demo junk\n");
put("Photos/Trips/Lisbon 2026/Thumbs.db", "demo junk\n");

// A pretend phone camera roll. It lives outside every share; demo-seed.mjs uploads it through
// the real backup API so the Photos timeline has something in it.
for (let i = 0; i < 8; i++) {
  put(`.phone-roll/PHONE_${String(100 + i)}.png`, scene(i + 7, 520, 340), daysAgo(i * 3));
}

// ---------- Documents share ----------

const csvRows = ["date,category,description,amount"];
const cats = ["Groceries", "Transport", "Utilities", "Fun", "Health", "Books"];
for (let i = 0; i < 120; i++) {
  const cat = cats[i % cats.length];
  const amount = (8 + rand() * 90).toFixed(2);
  csvRows.push(`2026-${String(1 + (i % 12)).padStart(2, "0")}-${String(1 + ((i * 7) % 27)).padStart(2, "0")},${cat},Sample ${cat.toLowerCase()} entry ${i + 1},${amount}`);
}
const budget = csvRows.join("\n") + "\n";
put("Documents/Finance/Household budget 2026.csv", budget, daysAgo(20));
put("Documents/Finance/Household budget 2026 (copy).csv", budget, daysAgo(19));
put("Documents/Finance/Receipts/electricity-march.txt", "Electricity, March\nAmount: 61.40\nPaid by card.\nThis is invented sample text for the demo.\n".repeat(30), daysAgo(280));
put("Documents/Finance/Receipts/internet-march.txt", "Internet, March\nAmount: 39.99\nPaid by card.\nThis is invented sample text for the demo.\n".repeat(30), daysAgo(278));
put(
  "Documents/Notes/Trip planning.md",
  `# Trip planning

Ideas for the autumn trip. Everything here is invented sample text for the Pocket NAS demo.

## Packing list

- Passport and printed tickets
- Walking shoes
- Phone charger and a **power bank**
- Camera roll backup before leaving (Pocket NAS does this on Wi-Fi)

## Budget

The quarterly budget review is on Friday. Keep receipts in the Finance folder.

## Places to see

1. Old town and the harbour
2. The ridge walk at sunrise
3. A long lunch, no schedule
`,
  daysAgo(6),
);
put(
  "Documents/Notes/Meeting notes.md",
  `# Weekly sync

Attendees: sample people only.

- Review the quarterly budget
- Decide who brings snacks
- Backup plan for the photo archive: Pocket NAS, nothing in the cloud

Action items:

- [ ] Send the invoice summary
- [ ] Book the venue
`,
  daysAgo(3),
);
put("Documents/Notes/Reading list.txt", "Books to read this year (invented list):\n- The Quiet Harbour\n- Maps of Small Rooms\n- Gardens in Winter\n- A Short History of Tea\n", daysAgo(90));
put("Documents/Notes/ideas.txt", "Project ideas: a seed library, a street map of local bakeries, a shared recipe book.\nThe quarterly budget idea board lives in the Finance folder.\n", daysAgo(15));
put("Documents/Projects/readme.md", "# Garden planner\n\nA tiny sample project. Plant tomatoes after the last frost.\n\n```\nbeds: 4\nsun: south\n```\n", daysAgo(120));
put("Documents/Projects/plan.json", JSON.stringify({ project: "Garden planner", beds: 4, crops: ["tomato", "basil", "beans"], year: 2026 }, null, 2) + "\n", daysAgo(100));
put("Documents/Old drafts/obsolete-notes.txt", "An old draft nobody needs any more. Safe to move to the trash in the demo.\n".repeat(20), years(3));
put("Documents/Old drafts/letter-2022.txt", "Dear neighbour, thanks for watering the plants. (Invented sample letter.)\n".repeat(25), years(4));
put("Documents/Old drafts/archive-2021.txt", "Archive notes from 2021. Invented sample text.\n".repeat(40), years(5));
// Junk, deliberately.
put("Documents/Projects/.DS_Store", "demo junk\n");
put("Documents/Finance/~$Household budget.xlsx", "lock\n");
put("Documents/Notes/download.crdownload", "unfinished\n");
put("Documents/Projects/empty-todo.txt", "");
fs.mkdirSync(path.join(root, "Documents", "Old drafts", "empty folder"), { recursive: true });
// A duplicate that lives in another share too (a reminder that duplicates cross shares).
put("Media/Downloads/Household budget 2026.csv", budget, daysAgo(18));

// ---------- Media share (audio, video, large files) ----------

function wav(seconds, notes) {
  const rate = 22050;
  const total = Math.floor(seconds * rate);
  const data = Buffer.alloc(total * 2);
  const noteLen = Math.floor(total / notes.length);
  for (let i = 0; i < total; i++) {
    const f = notes[Math.min(notes.length - 1, Math.floor(i / noteLen))];
    const pos = (i % noteLen) / noteLen;
    const env = Math.min(1, pos * 12) * Math.pow(1 - pos, 0.6);
    const s = Math.sin((2 * Math.PI * f * i) / rate) * 0.5 + Math.sin((2 * Math.PI * f * 2 * i) / rate) * 0.15;
    data.writeInt16LE(Math.round(s * env * 0.6 * 32767), i * 2);
  }
  const header = Buffer.alloc(44);
  header.write("RIFF", 0);
  header.writeUInt32LE(36 + data.length, 4);
  header.write("WAVEfmt ", 8);
  header.writeUInt32LE(16, 16);
  header.writeUInt16LE(1, 20);
  header.writeUInt16LE(1, 22);
  header.writeUInt32LE(rate, 24);
  header.writeUInt32LE(rate * 2, 28);
  header.writeUInt16LE(2, 32);
  header.writeUInt16LE(16, 34);
  header.write("data", 36);
  header.writeUInt32LE(data.length, 40);
  return Buffer.concat([header, data]);
}
const C = 261.63, D = 293.66, E = 329.63, F = 349.23, G = 392.0, A = 440.0, B = 493.88;
put("Media/Music/Morning tune (generated).wav", wav(12, [C, E, G, E, C, E, G, A, G, E, D, C]), daysAgo(30));
put("Media/Music/Slow walk (generated).wav", wav(12, [A, G, E, D, E, G, A, B, A, G, E, C]), daysAgo(31));
put("Media/Music/Evening (generated).wav", wav(10, [D, F, A, F, D, F, A, G, F, D]), daysAgo(32));

let video = false;
const ffmpeg = process.env.POCKET_NAS_FFMPEG?.trim() || "ffmpeg";
const probe = spawnSync(ffmpeg, ["-version"], { stdio: "ignore" });
if (probe.status === 0) {
  const out = path.join(root, "Media", "Videos", "Test pattern (generated).mp4");
  fs.mkdirSync(path.dirname(out), { recursive: true });
  const run = spawnSync(
    ffmpeg,
    [
      "-y", "-loglevel", "error",
      "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24:duration=20",
      "-f", "lavfi", "-i", "sine=frequency=440:duration=20",
      "-c:v", "libx264", "-preset", "veryfast", "-crf", "30", "-pix_fmt", "yuv420p",
      "-c:a", "aac", "-b:a", "64k", "-shortest", "-movflags", "+faststart",
      out,
    ],
    { stdio: "ignore" },
  );
  video = run.status === 0 && fs.existsSync(out);
  if (video) fs.utimesSync(out, daysAgo(5), daysAgo(5));
}

// Large-ish files for Tidy up. Sparse, so they cost almost no real disk space.
big("Media/Downloads/ubuntu-installer.iso", 740 * MB, "Placeholder installer image", daysAgo(200));
big("Media/Downloads/screen-recording-march.mov", 320 * MB, "Placeholder screen recording", daysAgo(150));
big("Media/Backups/laptop-backup-2023.zip", 160 * MB, "Placeholder backup archive", years(3));
big("Media/Backups/old-project-files.tar", 36 * MB, "Placeholder archive", years(2));
// A large file that is a real duplicate (same bytes twice), so Duplicates shows a big saving.
const dupBlob = noise(12 * MB);
put("Media/Downloads/conference-talk.bin", dupBlob, daysAgo(60));
put("Media/Backups/conference-talk.bin", dupBlob, daysAgo(59));
put("Media/Music/.DS_Store", "demo junk\n");
put("Media/Downloads/Thumbs.db", "demo junk\n");
put("Media/Downloads/setup.partial", "unfinished download\n");

// Empty folder to show the junk finder.
fs.mkdirSync(path.join(root, "Media", "Downloads", "temp-extract"), { recursive: true });

// ---------- summary (read by the wrappers) ----------

let count = 0;
(function walk(dir) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (e.isDirectory()) walk(path.join(dir, e.name));
    else if (e.name !== MARKER) count++;
  }
})(root);
console.log(`Generated ${count} sample files in ${root}${video ? " (including a generated video)" : " (no ffmpeg found: skipped the sample video)"}.`);
fs.writeFileSync(path.join(root, ".video"), video ? "1" : "0");
