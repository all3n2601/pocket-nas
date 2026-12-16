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
  fs.writeFileSync(path.join(share, "hello.txt"), "hello from hearth\n");
  fs.writeFileSync(path.join(share, "pic.png"), makePng(96, 96, gradient(0)));
  fs.writeFileSync(path.join(share, "Docs", "note.txt"), "a note\n");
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
