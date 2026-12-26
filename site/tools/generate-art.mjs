#!/usr/bin/env node
/*
 * Pocket NAS site art generator. Plain Node, no dependencies, no network.
 *
 *   node site/tools/generate-art.mjs
 *
 * It does two things, and the output is committed, so the site itself needs no build:
 *   1. writes standalone SVG files to site/assets/art/
 *   2. refreshes the inline copies in site/index.html, between the
 *      <!--art:NAME--> ... <!--/art:NAME--> markers.
 *
 * Why inline copies: an <img> SVG cannot read the page's CSS variables, so it cannot follow the
 * light/dark theme or take hover animations. Inline copies can. The standalone files carry their
 * own light and dark colours, so they still look right when opened on their own.
 *
 * Everything here is deterministic. Anything "random" comes from a seeded PRNG, so running the
 * script twice gives byte-identical files.
 *
 * The class rules in BASE_CSS are mirrored by hand in site/styles.css (section "Art system").
 * If you change one, change the other.
 */
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

const here = path.dirname(fileURLToPath(import.meta.url));
const OUT = path.join(here, "..", "assets", "art");
const HTML = path.join(here, "..", "index.html");
mkdirSync(OUT, { recursive: true });

/* ---------- helpers ---------- */
const n = (v) => String(+v.toFixed(2));
const rad = (d) => (d * Math.PI) / 180;
const pol = (cx, cy, r, deg) => [cx + r * Math.cos(rad(deg)), cy + r * Math.sin(rad(deg))];
const pt = ([x, y]) => `${n(x)} ${n(y)}`;
function mulberry32(a) {
  return function () {
    a |= 0; a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
function star(cx, cy, R, r, points = 5, rot = -90) {
  const out = [];
  for (let i = 0; i < points * 2; i++) out.push(pol(cx, cy, i % 2 ? r : R, rot + (i * 180) / points));
  return "M" + out.map(pt).join("L") + "Z";
}
const sparkle = (cx, cy, R) => star(cx, cy, R, R * 0.26, 4);
// Smooth closed-ish curve through points (Catmull-Rom to cubic Bezier).
function smooth(p) {
  let d = `M${pt(p[0])}`;
  for (let i = 0; i < p.length - 1; i++) {
    const p0 = p[i - 1] || p[i], p1 = p[i], p2 = p[i + 1], p3 = p[i + 2] || p2;
    const c1 = [p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6];
    const c2 = [p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6];
    d += `C${pt(c1)} ${pt(c2)} ${pt(p2)}`;
  }
  return d;
}

/* ---------- shared look ---------- */
const GRAD_DEFS = `<linearGradient id="ag" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="64" y2="64"><stop offset="0" style="stop-color:var(--art-a,#2563EB)"/><stop offset="1" style="stop-color:var(--art-b,#38BDF8)"/></linearGradient>
<linearGradient id="agb" x1="0" y1="0" x2="1" y2="1"><stop offset="0" style="stop-color:var(--art-a,#2563EB)"/><stop offset="1" style="stop-color:var(--art-b,#38BDF8)"/></linearGradient>
<linearGradient id="ag-soft" x1="0" y1="0" x2="0" y2="1"><stop offset="0" style="stop-color:var(--art-a,#2563EB);stop-opacity:.16"/><stop offset="1" style="stop-color:var(--art-b,#38BDF8);stop-opacity:.04"/></linearGradient>`;

const BASE_CSS = `svg{--art-a:#2563EB;--art-b:#38BDF8;--art-ink:#2B3652;--art-ink-2:rgba(43,54,82,.42);--art-fill:#F7F9FD;--art-soft:rgba(37,99,235,.11);--art-ok:#16A34A;--art-plate:rgba(37,99,235,.22);--art-wave:#fff;--art-line:rgba(17,19,24,.16)}
@media(prefers-color-scheme:dark){svg{--art-ink:#C3CEE6;--art-ink-2:rgba(195,206,230,.4);--art-fill:#171A22;--art-soft:rgba(96,165,250,.16);--art-ok:#34D399;--art-plate:rgba(96,165,250,.28);--art-wave:#111318;--art-line:rgba(245,247,250,.18)}}
.art *{stroke-linecap:round;stroke-linejoin:round;stroke-width:1.5}
.k{fill:none;stroke:var(--art-ink)}.k2{fill:none;stroke:var(--art-ink-2)}
.fw{fill:var(--art-fill);stroke:var(--art-ink)}.fs{fill:var(--art-soft);stroke:var(--art-ink)}
.fa{fill:url(#ag);stroke:url(#ag)}.fb{fill:url(#agb);stroke:url(#agb)}
.ac{fill:none;stroke:url(#ag);stroke-width:2.2}.acb{fill:none;stroke:url(#agb);stroke-width:2.2}
.ls{fill:var(--art-soft);stroke:url(#ag);stroke-width:2.4}
.ok{fill:var(--art-ok);stroke:none}.wl{fill:none;stroke:#fff}
.pl{fill:url(#ag-soft);stroke:var(--art-plate)}
.dd{stroke-dasharray:3 3;opacity:.55}
.hv{transform-box:fill-box;transform-origin:center;translate:var(--tx0,0) var(--ty0,0);rotate:var(--r0,0deg);scale:var(--s0,1);transition:translate .5s cubic-bezier(.22,1,.36,1),rotate .5s cubic-bezier(.22,1,.36,1),scale .5s cubic-bezier(.22,1,.36,1)}
@media(prefers-reduced-motion:no-preference){svg:hover .hv{translate:var(--tx,var(--tx0,0)) var(--ty,var(--ty0,0));rotate:var(--r,var(--r0,0deg));scale:var(--s,var(--s0,1))}}`;

const PLATE = `<rect class="pl" x="2" y="2" width="60" height="60" rx="18"/>`;

/* ---------- feature icons (64 x 64, 1.5px line work) ---------- */
const ICONS = {
  transfer: {
    title: "Browse and transfer",
    body: `<g class="hv" style="--ty:-3.5px"><rect class="fw" x="21" y="8" width="22" height="22" rx="3.5"/><path class="k2" d="M26 15h12M26 20h12M26 25h6"/></g>
<path class="fw" d="M10 22a3 3 0 0 1 3-3h9l4 4h25a3 3 0 0 1 3 3v19a3 3 0 0 1-3 3H13a3 3 0 0 1-3-3z"/>
<g class="hv" style="--ty:-2.5px"><path class="ac" d="M25 44V34m-4 4 4-4 4 4"/></g>
<g class="hv" style="--ty:2.5px"><path class="ac" d="M39 34v10m-4-4 4 4 4-4"/></g>`,
  },
  video: {
    title: "Video that seeks",
    body: `<rect class="fw" x="9" y="12" width="46" height="30" rx="7"/>
<path class="k2" d="M14 17.5h6M44 17.5h6"/>
<path class="fa hv" style="--s:1.18" d="M28 20.5v15l12.5-7.5z"/>
<path class="k2" d="M13 51h38"/>
<path class="ac pg" pathLength="1" style="--a:.55;--b:.86" d="M13 51h38"/>
<circle class="fw hv" cx="13" cy="51" r="3.3" style="--tx0:21px;--tx:32px"/>`,
  },
  search: {
    title: "Search and Recent",
    body: `<rect class="fw" x="9" y="9" width="34" height="40" rx="5"/>
<path class="k2" d="M15 18h22M15 25h22M15 32h12"/>
<g class="hv" style="--tx:-4px;--ty:-3px"><circle class="ls" cx="41" cy="38" r="12"/><path class="k2" d="M35.5 36.5a6.5 6.5 0 0 1 5-4.2"/><path class="ac" style="stroke-width:3.2" d="M50 47l7 7"/></g>`,
  },
  tidy: {
    title: "Tidy up",
    body: `<rect class="fw dd" x="12" y="13" width="26" height="32" rx="4"/>
<g class="hv" style="--tx:5px;--ty:4px"><rect class="fw" x="20" y="21" width="26" height="33" rx="4"/><path class="k2" d="M26 30h14M26 36h14M26 42h8"/></g>
<path class="fa hv" style="--r:90deg;--s:1.18" d="${sparkle(46, 15, 8.5)}"/>
<path class="fa hv" style="--r:-90deg;--s:1.3" d="${sparkle(54, 30, 4.6)}"/>`,
  },
  favorites: {
    title: "Favorites and tags",
    body: `<path class="fa hv" style="--r:-14deg;--s:1.1" d="${star(25, 25, 14.5, 6.2)}"/>
<path class="k2" d="M46 12v7M42.5 15.5h7"/>
<g class="hv" style="--r:-9deg;--tx:1px"><path class="fw" d="M32 39H45l9 9-9 9H32a3 3 0 0 1-3-3V42a3 3 0 0 1 3-3z"/><circle class="k" cx="35.5" cy="48" r="2"/></g>`,
  },
  share: {
    title: "Share links",
    body: `<g transform="rotate(-45 28 27)">
<g class="hv" style="--tx:-3px"><rect class="fw" x="5" y="20.5" width="28" height="13" rx="6.5"/><rect class="k2" x="10" y="24.5" width="14" height="5" rx="2.5"/></g>
<g class="hv" style="--tx:3px"><rect class="fw" x="23" y="20.5" width="28" height="13" rx="6.5"/><rect class="k2" x="32" y="24.5" width="14" height="5" rx="2.5"/></g>
</g>
<circle class="fw" cx="47" cy="46" r="11"/>
<g class="hv" style="transform-box:view-box;transform-origin:47px 46px;--r:300deg"><path class="ac" d="M47 39.5V46l4 2.6"/></g>
<path class="k2" d="M47 36.5v1.6M47 54v1.6M37.4 46H39M55 46h1.6"/>`,
  },
  albums: {
    title: "Albums and playlists",
    body: `<rect class="fw hv" x="16" y="9" width="28" height="34" rx="4" style="--r0:-10deg;--r:-19deg;opacity:.7"/>
<rect class="fw hv" x="20" y="10" width="28" height="34" rx="4" style="--r0:8deg;--r:16deg;opacity:.85"/>
<g class="hv" style="--ty:-1.5px"><rect class="fw" x="13" y="14" width="32" height="36" rx="4.5"/>
<circle class="fa" cx="23.5" cy="25" r="3.4"/>
<path class="fs" d="M14.5 44l9.5-11 6.5 7 4.5-4.5 8 8.5z"/></g>
<g class="hv" style="--ty:-2px;--s:1.1"><rect class="fa" x="34" y="38" width="22" height="17" rx="4.5"/><path class="wl" d="M39.5 44h6.5M39.5 49h4.5"/><path d="M50.3 43.2v6.6l4.4-3.3z" fill="#fff" stroke="#fff"/></g>`,
  },
  backup: {
    title: "Phone photo backup",
    body: `<rect class="fw" x="17" y="8" width="27" height="47" rx="7.5"/>
<path class="k2" d="M26 13h9"/>
<rect class="fs" x="22.5" y="19" width="7.5" height="7.5" rx="2"/>
<rect class="fa hv" x="31.5" y="19" width="7.5" height="7.5" rx="2" style="--ty:-4px;--tx:1.5px"/>
<rect class="fs" x="22.5" y="29" width="7.5" height="7.5" rx="2"/>
<rect class="fs" x="31.5" y="29" width="7.5" height="7.5" rx="2"/>
<rect class="fs" x="22.5" y="39" width="7.5" height="7.5" rx="2"/>
<g class="hv" style="--s:1.2"><circle class="fa" cx="46" cy="45" r="8"/><path class="wl" style="stroke-width:2" d="M42.3 45.3l2.7 2.7 4.8-5.2"/></g>
<g class="hv" style="--ty:-3px"><path class="k2" d="M53 24V12m-4.5 4.5L53 12l4.5 4.5"/></g>`,
  },
  versions: {
    title: "File versions",
    body: `<g class="hv" style="--tx:3px;--ty:-2.5px"><rect class="fw" x="28" y="7" width="24" height="30" rx="4" style="opacity:.6"/></g>
<g class="hv" style="--tx:1.5px;--ty:-1.2px"><rect class="fw" x="22" y="13" width="24" height="30" rx="4" style="opacity:.82"/></g>
<rect class="fw" x="14" y="20" width="24" height="31" rx="4"/>
<path class="k2" d="M19.5 29h13M19.5 34.5h13M19.5 40h8"/>
<circle class="fw" cx="46" cy="46" r="11"/>
<g transform="translate(36.4 36.4) scale(.8)"><g class="hv" style="--r:-80deg"><path class="ac" style="stroke-width:1.9" d="M3.5 12a8.5 8.5 0 1 0 2.6-6.1L3.5 8.5M3.5 4v4.5H8M12 8v4.5l3 1.8"/></g></g>`,
  },
  users: {
    title: "Users and activity log",
    body: `<circle class="fs" cx="42" cy="18" r="5.8"/><path class="fs" d="M32.5 37v-1a9.5 9.5 0 0 1 19 0v1z"/>
<g class="hv" style="--ty:-1.5px"><circle class="fw" cx="25" cy="17" r="6.8"/></g>
<path class="fw" d="M12.5 37.5V36a12.5 12.5 0 0 1 25 0v1.5z"/>
<path class="k2" d="M9 43.5h46"/>
<path class="ac hd" pathLength="1" d="M9 52h10.5l3.5-6.5 5 11.5 4.5-9 2.5 4H55"/>`,
  },
  disk: {
    title: "Disk health",
    body: `<path class="k2" d="M16 26a16 16 0 0 1 32 0"/>
<path class="ac" pathLength="1" style="stroke-dasharray:.62 1" d="M16 26a16 16 0 0 1 32 0"/>
<g class="hv" style="transform-box:view-box;transform-origin:32px 26px;--r0:-38deg;--r:30deg"><path class="k" d="M32 26V13.5"/></g>
<circle class="fw" cx="32" cy="26" r="2.6"/>
<rect class="fw" x="9" y="32" width="46" height="21" rx="6"/>
<rect class="k2" x="15" y="40" width="27" height="5.5" rx="2.75"/>
<rect class="fa" x="15" y="40" width="17" height="5.5" rx="2.75"/>
<circle class="ok hv" cx="48.5" cy="42.75" r="2.7" style="--s:1.35"/>`,
  },
  assistant: {
    title: "Assistant, if you want it",
    body: `<path class="fw" d="M9 12a4 4 0 0 1 4-4h22a4 4 0 0 1 4 4v14a4 4 0 0 1-4 4H22l-7 6v-6h-2a4 4 0 0 1-4-4z"/>
<path class="k2" d="M15 15.5h18M15 21.5h10"/>
<path class="fa hv" style="--r:90deg;--s:1.25" d="${sparkle(48, 14, 7.5)}"/>
<rect class="fw" x="22" y="38" width="35" height="17" rx="5"/>
<rect class="fs" x="26" y="42.5" width="8" height="8" rx="2.4"/>
<path class="k" d="M37 46.5h5.5m-2-2 2 2-2 2"/>
<g class="hv" style="--s:1.2"><circle class="fa" cx="50.5" cy="46.5" r="4.6"/><path class="wl" style="stroke-width:1.7" d="M48.3 46.6l1.6 1.6 2.9-3.2"/></g>`,
  },
};

/* ---------- scenes ---------- */
const phoneG = (x, y, s = 1) => `<g transform="translate(${x} ${y}) scale(${s})"><rect class="fw" width="26" height="48" rx="7"/><path class="k2" d="M9.5 6h7"/><rect class="fs" x="5" y="12" width="16" height="11" rx="3"/><rect class="fs" x="5" y="27" width="16" height="11" rx="3"/></g>`;
const homeG = (x, y) => `<g transform="translate(${x} ${y})"><path class="fw" d="M3 27 28 6l25 21v26a4 4 0 0 1-4 4H7a4 4 0 0 1-4-4z"/><path class="acb" d="M0 29 28 4.5 56 29"/><rect class="fs" x="14" y="29" width="28" height="17" rx="3.5"/><path class="k2" d="M22 52h12"/><circle class="ok" cx="38" cy="42" r="2"/></g>`;

const PRIVACY = {
  viewBox: "0 0 560 340",
  title: "Your files stay at home",
  desc: "A house holding your computer and a locked drive. A dotted ring of your own devices (a phone, a laptop and a browser) surrounds it. A crossed-out cloud sits outside the ring.",
  defs: `<radialGradient id="pv-glow" cx=".5" cy=".55" r=".5"><stop offset="0" style="stop-color:var(--art-a,#2563EB);stop-opacity:.2"/><stop offset="1" style="stop-color:var(--art-a,#2563EB);stop-opacity:0"/></radialGradient>`,
  body: `<ellipse cx="280" cy="190" rx="262" ry="160" fill="url(#pv-glow)" stroke="none"/>
<ellipse class="ring" cx="280" cy="186" rx="236" ry="138"/>
<g class="sat s1">${phoneG(31, 162)}</g>
<g class="sat s2"><g transform="translate(516 184)"><rect class="fw" x="-23" y="-17" width="46" height="29" rx="5"/><rect class="fs" x="-17" y="-11" width="34" height="17" rx="2.5"/><path class="fw" d="M-31 16h62l-3.5 6.5h-55z"/></g></g>
<g class="sat s3"><g transform="translate(280 48)"><rect class="fw" x="-31" y="-19" width="62" height="38" rx="7"/><path class="k2" d="M-31-8.5h62"/><circle class="k2" cx="-23.5" cy="-13.7" r="1.2"/><circle class="k2" cx="-18.5" cy="-13.7" r="1.2"/><rect class="fs" x="-24" y="-2" width="20" height="12" rx="3"/><path class="k2" d="M1 1h22M1 8h14"/></g></g>
<path class="k2" d="M128 282H432"/>
<path class="fw" d="M172 178v92a10 10 0 0 0 10 10h196a10 10 0 0 0 10-10v-92L280 98z"/>
<path class="acb" style="stroke-width:3" d="M154 192 280 90l126 102"/>
<circle class="fb" cx="280" cy="79" r="4"/>
<circle class="fs" cx="280" cy="147" r="10"/><path class="k2" d="M280 137v20M270 147h20"/>
<rect class="fw" x="196" y="192" width="68" height="46" rx="7"/>
<rect class="fs" x="203" y="199" width="54" height="32" rx="3.5"/>
<path class="k2" d="M210 208h26M210 215h18"/>
<path class="k" d="M230 238v12M216 252h28"/>
<rect class="fw" x="282" y="224" width="88" height="44" rx="10"/>
<path class="k2" d="M292 237h30M292 247h30"/>
<circle class="ok" cx="356" cy="256" r="3.4"/>
<g class="lock hv" style="--ty:-2px"><path class="k" style="stroke-width:2.4" d="M338 214v-9a10 10 0 0 1 20 0v9"/><rect class="fb" x="330" y="212" width="36" height="28" rx="8"/><circle cx="348" cy="223.5" r="3.3" fill="#fff" stroke="none"/><path class="wl" style="stroke-width:2" d="M348 226.5v5"/></g>
<g class="ghost" transform="translate(38 24) scale(3.4)"><path class="k2" style="stroke-width:.44;stroke-dasharray:1.2 1.3" d="M7 18a4.5 4.5 0 0 1-.5-9A6 6 0 0 1 18 9.5 4 4 0 0 1 17.5 18z"/></g>
<path class="k" style="stroke-width:1.5" d="M50 82 94 30"/>`,
};

const ROUTES = {
  wifi: {
    viewBox: "0 0 320 112",
    packet: "M60 76H222",
    body: `<rect class="k2" x="8" y="8" width="304" height="96" rx="26" style="stroke-dasharray:2 6"/>
${phoneG(24, 32)}
<path class="k2" d="M60 76H222" style="stroke-dasharray:1 7"/>
<g class="wifi"><path class="acb" d="M${pt(pol(142, 70, 12, -135))} A12 12 0 0 1 ${pt(pol(142, 70, 12, -45))}"/><path class="acb" d="M${pt(pol(142, 70, 24, -135))} A24 24 0 0 1 ${pt(pol(142, 70, 24, -45))}"/><path class="acb" d="M${pt(pol(142, 70, 36, -135))} A36 36 0 0 1 ${pt(pol(142, 70, 36, -45))}"/><circle class="fb" cx="142" cy="70" r="3"/></g>
${homeG(236, 28)}`,
  },
  tailscale: {
    viewBox: "0 0 320 112",
    packet: "M62 80C110 104 210 104 258 80",
    body: `<path class="k2" d="M56 66 146 40M174 40l90 26" style="stroke-dasharray:1 7"/>
<path class="k2" d="M62 80C110 104 210 104 258 80" style="stroke-dasharray:1 7"/>
<g class="node"><circle class="fw" cx="44" cy="78" r="19"/><rect class="k" x="38.5" y="68" width="11" height="20" rx="3.2"/><path class="k2" d="M42 71.5h4"/></g>
<g class="node"><circle class="fw" cx="160" cy="30" r="19"/><rect class="k" x="150" y="23" width="20" height="12.5" rx="2.5"/><path class="k" d="M146.5 39.5h27"/></g>
<g class="node"><circle class="fw" cx="276" cy="78" r="19"/><rect class="k" x="266" y="68.5" width="20" height="13.5" rx="3"/><path class="k" d="M276 82v4.5M270.5 87h11"/></g>
<g class="hv" style="--s:1.12"><circle class="fb" cx="160" cy="97" r="9.5"/><path class="k" style="stroke:#fff" d="M156.4 96v-2a3.6 3.6 0 0 1 7.2 0v2"/><rect x="154.8" y="96" width="10.4" height="7" rx="2" fill="#fff" stroke="none"/></g>`,
  },
  cloudflare: {
    viewBox: "0 0 320 112",
    packet: "M60 58H262",
    body: `${phoneG(22, 34)}
<path class="k2" d="M60 58H262" style="stroke-dasharray:1 7"/>
<path class="fw" d="M126 78a17 17 0 0 1-2-33 24 24 0 0 1 46-5 20 20 0 0 1 12 38z"/>
<circle class="k2" cx="154" cy="58" r="11"/><path class="k2" d="M143 58h22M154 47c-5 6-5 16 0 22M154 47c5 6 5 16 0 22"/>
<path class="acb" style="stroke-width:1.8" d="M126 78a17 17 0 0 1-2-33 24 24 0 0 1 46-5 20 20 0 0 1 12 38z" pathLength="1"/>
${homeG(236, 28)}`,
  },
};

/* ---------- procedural backgrounds ---------- */
function meshArt(seed = 20261226) {
  const rnd = mulberry32(seed);
  const W = 1200, H = 760, cols = 10, rows = 6;
  const pts = [];
  for (let r = 0; r < rows; r++)
    for (let c = 0; c < cols; c++) {
      const x = (c + 0.5 + (rnd() - 0.5) * 0.8) * (W / cols);
      const y = (r + 0.5 + (rnd() - 0.5) * 0.8) * (H / rows);
      pts.push([x, y]);
    }
  const seen = new Set(), edges = [];
  pts.forEach((p, i) => {
    pts
      .map((q, j) => [j, Math.hypot(p[0] - q[0], p[1] - q[1])])
      .filter(([j, d]) => j !== i && d < 230)
      .sort((a, b) => a[1] - b[1])
      .slice(0, 3)
      .forEach(([j]) => {
        const key = i < j ? `${i}-${j}` : `${j}-${i}`;
        if (!seen.has(key)) { seen.add(key); edges.push([p, pts[j]]); }
      });
  });
  const lines = edges.map(([a, b]) => `M${n(a[0])} ${n(a[1])}L${n(b[0])} ${n(b[1])}`).join("");
  const dot = (p, r) => `M${n(p[0] - r)} ${n(p[1])}a${r} ${r} 0 1 0 ${2 * r} 0a${r} ${r} 0 1 0 ${-2 * r} 0`;
  const hot = new Set();
  while (hot.size < 9) hot.add(Math.floor(rnd() * pts.length));
  const small = pts.filter((_, i) => !hot.has(i)).map((p) => dot(p, 2.2)).join("");
  const hotDots = [...hot].map((i, k) => `<path class="tw" style="--i:${k}" d="${dot(pts[i], 4.4)}"/>`).join("");
  const halos = [...hot].map((i, k) => `<circle class="tw halo" style="--i:${k}" cx="${n(pts[i][0])}" cy="${n(pts[i][1])}" r="13"/>`).join("");
  return {
    viewBox: `0 0 ${W} ${H}`,
    body: `<path class="mesh-l" d="${lines}"/><path class="mesh-d" d="${small}"/>${halos}<g class="mesh-h">${hotDots}</g>`,
  };
}

function waveArt(seed, amp = 20) {
  const rnd = mulberry32(seed);
  const ph = [rnd() * 6.28, rnd() * 6.28, rnd() * 6.28];
  const f = [1.4 + rnd() * 0.8, 3.1 + rnd(), 5.3 + rnd() * 1.5];
  const pts = [];
  const N = 20;
  for (let i = 0; i <= N; i++) {
    const x = (i / N) * 1440, t = (i / N) * Math.PI * 2;
    const y = 42 + amp * (0.58 * Math.sin(t * f[0] + ph[0]) + 0.3 * Math.sin(t * f[1] + ph[1]) + 0.12 * Math.sin(t * f[2] + ph[2]));
    pts.push([x, y]);
  }
  const line = smooth(pts);
  return { line, fill: `${line}L1440 80L0 80Z` };
}

function gridFadeArt(seed = 7) {
  const rnd = mulberry32(seed);
  const cols = 52, rows = 6, gx = 1440 / cols, gy = 14;
  let d = "";
  for (let r = 0; r < rows; r++)
    for (let c = 0; c < cols; c++) {
      const keep = 1 - r / rows;               // thins out towards the bottom
      if (rnd() < keep * 0.95) d += `M${n((c + 0.5) * gx)} ${n(8 + r * gy)}h0`;
    }
  return { viewBox: "0 0 1440 96", d };
}

/* ---------- SVG wrappers ---------- */
const attr = (s) => s.replace(/&/g, "&amp;").replace(/"/g, "&quot;");
function standalone({ viewBox, title, desc, defs = "", body, w, h, extraCss = "", decorative = false }) {
  const [, , vw, vh] = viewBox.split(" ").map(Number);
  const label = decorative
    ? `aria-hidden="true"`
    : `role="img" aria-labelledby="t${desc ? " d" : ""}"`;
  return `<svg xmlns="http://www.w3.org/2000/svg" class="art" viewBox="${viewBox}" width="${w || vw}" height="${h || vh}" ${label}>
${decorative ? "" : `<title id="t">${attr(title)}</title>\n${desc ? `<desc id="d">${attr(desc)}</desc>\n` : ""}`}<style>${BASE_CSS}${extraCss}</style>
<defs>${GRAD_DEFS}${defs}</defs>
${body}
</svg>
`;
}
function inline({ viewBox, title, desc, body, defs = "", cls = "", id, size, decorative = true }) {
  const lab = decorative
    ? `aria-hidden="true" focusable="false"`
    : `role="img" aria-labelledby="${id}-t${desc ? ` ${id}-d` : ""}"`;
  const head = decorative ? "" : `<title id="${id}-t">${attr(title)}</title>${desc ? `<desc id="${id}-d">${attr(desc)}</desc>` : ""}`;
  const dd = defs ? `<defs>${defs}</defs>` : "";
  return `<svg class="art ${cls}" viewBox="${viewBox}"${size ? ` width="${size[0]}" height="${size[1]}"` : ""} ${lab}>${head}${dd}${body}</svg>`;
}

/* ---------- assets ---------- */
const files = {};   // filename -> content
const blocks = {};  // marker name -> inline html

for (const [key, ic] of Object.entries(ICONS)) {
  const body = PLATE + ic.body;
  const common = { viewBox: "0 0 64 64", title: ic.title, body };
  files[`icon-${key}.svg`] = standalone({ ...common, w: 128, h: 128, decorative: false });
  blocks[`icon-${key}`] = inline({ ...common, cls: "art-icon", size: [64, 64] });
}

files["privacy-scene.svg"] = standalone({
  ...PRIVACY,
  extraCss: ".ring{fill:none;stroke:url(#agb);stroke-width:3;stroke-dasharray:.1 10}",
  decorative: false,
});
blocks["privacy"] = inline({ ...PRIVACY, id: "pv", cls: "scene-art", decorative: false });

for (const [key, r] of Object.entries(ROUTES)) {
  const titles = { wifi: "Phone to computer over home Wi-Fi", tailscale: "Phone, laptop and computer joined by a private Tailscale network", cloudflare: "Phone to computer through a Cloudflare tunnel" };
  const pkt = `<circle class="packet" r="4.6" style="offset-path:path('${r.packet}')" fill="url(#agb)" stroke="none"/>`;
  const packetCss = `.packet{offset-path:path('${r.packet}');offset-distance:50%}@media(prefers-reduced-motion:no-preference){.packet{animation:go 3.4s cubic-bezier(.45,0,.35,1) infinite}}@keyframes go{from{offset-distance:0%}to{offset-distance:100%}}`;
  files[`route-${key}.svg`] = standalone({ viewBox: r.viewBox, title: titles[key], body: r.body + pkt, extraCss: packetCss, decorative: false });
  blocks[`route-${key}`] = inline({ viewBox: r.viewBox, body: r.body + pkt, cls: "route-art", decorative: true });
}

{
  const m = meshArt();
  const css = ".mesh-l{fill:none;stroke:var(--art-ink);stroke-opacity:.16;stroke-width:1.2;vector-effect:non-scaling-stroke}.mesh-d{fill:var(--art-ink);fill-opacity:.28;stroke:none}.mesh-h path{fill:url(#agb);stroke:none}.halo{fill:var(--art-a);fill-opacity:.12;stroke:none}.tw{transform-box:fill-box;transform-origin:center}@media(prefers-reduced-motion:no-preference){.tw{animation:tw 5s ease-in-out infinite;animation-delay:calc(var(--i)*-.7s)}}@keyframes tw{50%{opacity:.35}}";
  files["hero-mesh.svg"] = standalone({ ...m, title: "Constellation of connected points", extraCss: css, w: 1200, h: 760, decorative: true });
  blocks["hero-mesh"] = inline({ ...m, cls: "hero-mesh", decorative: true }).replace("<svg ", '<svg preserveAspectRatio="xMidYMid slice" data-par="0.1" data-par-top ');
}

{
  const waves = [waveArt(11, 22), waveArt(23, 18), waveArt(37, 24), waveArt(41, 16)];
  let sym = "";
  waves.forEach((w, i) => {
    sym += `<symbol id="wave-${i + 1}" viewBox="0 0 1440 80" preserveAspectRatio="none"><path d="${w.fill}" stroke="none"/><path d="${w.line}" fill="none" vector-effect="non-scaling-stroke"/></symbol>\n`;
    files[`wave-${i + 1}.svg`] = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1440 80" width="1440" height="80" preserveAspectRatio="none" aria-hidden="true"><style>${BASE_CSS}</style><path d="${w.fill}" fill="var(--art-wave)" stroke="none"/><path d="${w.line}" fill="none" stroke="var(--art-line)" stroke-width="1.5"/></svg>\n`;
  });
  blocks["waves"] = sym.trim();
}

{
  const g = gridFadeArt();
  files["grid-fade.svg"] = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${g.viewBox}" width="1440" height="96" aria-hidden="true"><style>${BASE_CSS}</style><path d="${g.d}" fill="none" stroke="var(--art-ink)" stroke-opacity=".3" stroke-width="2.4" stroke-linecap="round"/></svg>\n`;
  blocks["grid-fade"] = `<svg class="art grid-fade" viewBox="${g.viewBox}" preserveAspectRatio="xMidYMid slice" aria-hidden="true" focusable="false"><path d="${g.d}"/></svg>`;
}

{
  // The connector that draws down the install steps. Stretches to the height of the list.
  const body = `<path class="steps-draw" pathLength="1" d="M20 0V100"/>`;
  const defs = `<linearGradient id="st-g" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="0" y2="100"><stop offset="0" style="stop-color:var(--art-a,#2563EB)"/><stop offset="1" style="stop-color:var(--art-b,#38BDF8)"/></linearGradient>`;
  const css = ".steps-draw{fill:none;stroke:url(#st-g);stroke-width:2.2;stroke-linecap:round}";
  files["steps-connector.svg"] = standalone({ viewBox: "0 0 40 100", title: "A line connecting the three install steps", body, defs, extraCss: css, w: 40, h: 400, decorative: true }).replace('<svg ', '<svg preserveAspectRatio="none" ');
  blocks["steps"] = inline({ viewBox: "0 0 40 100", body, defs, cls: "steps-art", decorative: true }).replace("<svg ", '<svg preserveAspectRatio="none" ');
}

{
  // Big outline of the house mark for the closing section.
  const body = `<rect class="cm-ring" pathLength="1" x="3" y="3" width="58" height="58" rx="16"/>
<path class="cm-draw" pathLength="1" d="M18.5 33 32 22l13.5 11v12.5a2 2 0 0 1-2 2h-23a2 2 0 0 1-2-2z"/>
<path class="cm-draw" pathLength="1" d="M28 47.5v-8h8v8"/>
<circle class="cm-dot" cx="32" cy="14.5" r="3"/>`;
  const css = ".cm-ring,.cm-draw{fill:none;stroke:url(#agb);stroke-width:.28;stroke-linecap:round;stroke-linejoin:round}.cm-dot{fill:url(#agb)}";
  files["closing-mark.svg"] = standalone({ viewBox: "0 0 64 64", title: "The Pocket NAS house mark, outlined", body, extraCss: css, w: 256, h: 256, decorative: true });
  blocks["closing-mark"] = inline({ viewBox: "0 0 64 64", body, cls: "closing-mark", decorative: true });
}

blocks["defs"] = GRAD_DEFS;

/* ---------- OG image source (the shipped og.png stays as it is) ---------- */
{
  const m = meshArt(99);
  files["og.svg"] = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1200 630" width="1200" height="630" role="img" aria-labelledby="t">
<title id="t">Pocket NAS: a private file server on the computer you already own</title>
<defs>
<linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#2563EB"/><stop offset="1" stop-color="#38BDF8"/></linearGradient>
<radialGradient id="glow" cx=".78" cy=".35" r=".6"><stop offset="0" stop-color="#2563EB" stop-opacity=".45"/><stop offset="1" stop-color="#2563EB" stop-opacity="0"/></radialGradient>
</defs>
<rect width="1200" height="630" fill="#090A0D"/>
<rect width="1200" height="630" fill="url(#glow)"/>
<g transform="scale(1 .83)" opacity=".9"><path d="${m.body.match(/class="mesh-l" d="([^"]+)"/)[1]}" fill="none" stroke="#C3CEE6" stroke-opacity=".13" stroke-width="1.2"/></g>
<g transform="translate(96 96)"><rect width="96" height="96" rx="24" fill="url(#g)"/>
<circle cx="48" cy="21.75" r="4.5" fill="#fff"/>
<path d="M27.75 49.5 48 33l20.25 16.5v18.75a3 3 0 0 1-3 3h-34.5a3 3 0 0 1-3-3z" fill="none" stroke="#fff" stroke-width="5.1" stroke-linejoin="round"/>
<path d="M42 71.25v-12h12v12" fill="none" stroke="#fff" stroke-width="4.5" stroke-linejoin="round" stroke-linecap="round"/></g>
<text x="216" y="164" font-family="Inter, 'SF Pro Display', 'Segoe UI', system-ui, sans-serif" font-size="44" font-weight="720" fill="#F5F7FA" letter-spacing="-1.2">Pocket NAS</text>
<text font-family="Inter, 'SF Pro Display', 'Segoe UI', system-ui, sans-serif" font-size="78" font-weight="750" fill="#F5F7FA" letter-spacing="-3">
<tspan x="96" y="356">A private file server</tspan><tspan x="96" y="446">on the computer</tspan><tspan x="96" y="536">you already own.</tspan></text>
</svg>
`;
}

/* ---------- write ---------- */
for (const [name, content] of Object.entries(files)) writeFileSync(path.join(OUT, name), content);

let html = readFileSync(HTML, "utf8");
const seenMarkers = new Set();
html = html.replace(/<!--art:([\w-]+)-->[\s\S]*?<!--\/art:\1-->/g, (full, name) => {
  seenMarkers.add(name);
  if (!(name in blocks)) { console.warn(`! no art named "${name}"`); return full; }
  return `<!--art:${name}-->${blocks[name]}<!--/art:${name}-->`;
});
for (const name of Object.keys(blocks)) if (!seenMarkers.has(name)) console.warn(`! index.html has no marker for "${name}"`);
writeFileSync(HTML, html);

let total = 0;
for (const [name, c] of Object.entries(files)) total += Buffer.byteLength(c);
console.log(`wrote ${Object.keys(files).length} files to assets/art (${(total / 1024).toFixed(1)} KB) and refreshed ${seenMarkers.size} inline blocks`);
