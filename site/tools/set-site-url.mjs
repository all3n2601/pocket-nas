#!/usr/bin/env node
/*
 * Point the social-share and canonical URLs at your deployed address.
 *
 *   node site/tools/set-site-url.mjs https://example.com/        (or https://user.github.io/repo/)
 *   node site/tools/set-site-url.mjs --local                      (back to relative paths)
 *
 * It rewrites only the block between <!--site-url:start--> and <!--site-url:end--> in index.html:
 * og:image, og:url, twitter:image and the canonical link. Safe to run again with a different address.
 * Plain Node, no dependencies, no network.
 */
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

const file = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "index.html");
const arg = process.argv[2];
if (!arg || arg === "-h" || arg === "--help") {
  console.log("Usage: node site/tools/set-site-url.mjs <https://your.domain/[path/]> | --local");
  process.exit(arg ? 0 : 1);
}

let block;
if (arg === "--local") {
  block = `  <meta property="og:image" content="assets/og.png">
  <meta name="twitter:image" content="assets/og.png">`;
} else {
  let base;
  try { base = new URL(arg); } catch { console.error(`"${arg}" is not a full URL. Example: https://example.com/`); process.exit(1); }
  if (!/^https?:$/.test(base.protocol)) { console.error("Use an http or https address."); process.exit(1); }
  if (base.search || base.hash) { console.error("Leave the query string and #fragment off the address."); process.exit(1); }
  if (!base.pathname.endsWith("/")) base.pathname += "/";
  const page = base.href;
  const image = new URL("assets/og.png", base).href;
  block = `  <link rel="canonical" href="${page}">
  <meta property="og:url" content="${page}">
  <meta property="og:image" content="${image}">
  <meta name="twitter:image" content="${image}">`;
}

const html = readFileSync(file, "utf8");
const re = /<!--site-url:start-->[\s\S]*?<!--site-url:end-->/;
if (!re.test(html)) { console.error("Could not find the site-url markers in index.html."); process.exit(1); }
writeFileSync(file, html.replace(re, `<!--site-url:start-->\n${block}\n  <!--site-url:end-->`));
console.log(arg === "--local" ? "Reset to relative image paths." : "Updated canonical, og:url, og:image and twitter:image.");
