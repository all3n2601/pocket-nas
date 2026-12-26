// Wipes and recreates the e2e work dirs and fixture files. Run before playwright.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { dirsFor, instances, workRoot } from "./paths.mjs";
import { gradient, makePng } from "./png.mjs";

fs.rmSync(workRoot, { recursive: true, force: true });
for (const name of Object.keys(instances)) {
  const { data, share } = dirsFor(name);
  fs.mkdirSync(data, { recursive: true });
  fs.mkdirSync(path.join(share, "Docs"), { recursive: true });
  fs.writeFileSync(path.join(share, "hello.txt"), "hello from pocket nas\n");
  fs.writeFileSync(path.join(share, "pic.png"), makePng(96, 96, gradient(0)));
  fs.writeFileSync(path.join(share, "Docs", "note.txt"), "a note\n");
  if (name === "tidy") {
    const same = Buffer.alloc(5120, "dupe-content-");
    fs.mkdirSync(path.join(share, "photos"), { recursive: true });
    fs.mkdirSync(path.join(share, "backup"), { recursive: true });
    fs.mkdirSync(path.join(share, "old", "empty"), { recursive: true });
    fs.writeFileSync(path.join(share, "photos", "a.bin"), same);
    fs.writeFileSync(path.join(share, "backup", "a-copy.bin"), same);
    fs.utimesSync(path.join(share, "photos", "a.bin"), new Date("2020-01-01T00:00:00Z"), new Date("2020-01-01T00:00:00Z"));
    fs.writeFileSync(path.join(share, "unique.bin"), Buffer.alloc(3072, "unique-"));
    fs.writeFileSync(path.join(share, ".DS_Store"), "junk");
    // Office lock files sit next to the document, so inside a folder.
    fs.mkdirSync(path.join(share, "docs"), { recursive: true });
    fs.writeFileSync(path.join(share, "docs", "~$draft.docx"), "lock");
  }
  if (name === "space") {
    // A small library with clearly different sizes: Videos is the biggest folder, 2019 sits inside Photos.
    const put = (rel, kb) => {
      const file = path.join(share, rel);
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, Buffer.alloc(kb * 1024, "x"));
    };
    put("Videos/holiday.mp4", 900);
    put("Videos/birthday.mov", 500);
    put("Photos/2019/beach.jpg", 300);
    put("Photos/2019/dinner.jpg", 200);
    put("Photos/cover.png", 150);
    put("Backups/old-laptop.zip", 250);
    put("notes.txt", 4);
  }
  if (name === "search") {
    fs.mkdirSync(path.join(share, "Reports"), { recursive: true });
    fs.mkdirSync(path.join(share, "Notes"), { recursive: true });
    fs.writeFileSync(path.join(share, "Reports", "budget-2023.csv"), "item,cost\nrent,1200\n");
    fs.writeFileSync(path.join(share, "Notes", "ideas.md"), "the quarterly budget review is on friday\n");
  }
  if (name === "stream") {
    fs.copyFileSync(path.join(path.dirname(fileURLToPath(import.meta.url)), "fixtures", "clip.webm"), path.join(share, "clip.webm"));
    fs.writeFileSync(path.join(share, "broken.mp4"), "this is not a video\n");
  }
  if (name === "shared") {
    fs.writeFileSync(path.join(share, `${"long-name-".repeat(20)}.txt`), "long\n");
    fs.writeFileSync(path.join(share, "résumé final ✓.pdf"), "%PDF-1.4\n");
    fs.writeFileSync(path.join(share, "report.xlsx"), "x");
    fs.writeFileSync(path.join(share, "song.mp3"), "x");
    fs.writeFileSync(path.join(share, "clip.mp4"), "x");
    fs.writeFileSync(path.join(share, "archive.zip"), "x");
    fs.writeFileSync(path.join(share, "main.rs"), "fn main() {}\n");
    for (let i = 1; i <= 6; i++) fs.writeFileSync(path.join(share, `photo-${i}.png`), makePng(96, 96, gradient(i * 25)));
  }
}
console.log("e2e fixtures ready in", workRoot);
