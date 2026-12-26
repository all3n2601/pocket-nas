/**
 * Labels for the bubbles: a pure function, no DOM.
 *
 * Given a bubble's radius and what it wants to say, decides how the words sit inside the circle:
 * a font that scales with the bubble, a name wrapped onto up to two lines that stay inside the
 * circle (and inside the inner ring of a folder), the size and file count below it when they
 * fit, and, when the name is simply too long, an ellipsis in the middle that keeps the file
 * extension. A bubble too small to carry a readable name carries none: the hover card and the
 * list still say what it is.
 */

export type LabelInput = {
  name: string;
  sizeText: string;
  /** "42 files" and the like. Left out when empty. */
  meta: string;
  r: number;
  /** Folders and groups draw an inner ring that the words must stay inside. */
  ring: boolean;
  /** Room for a small folder glyph above the name. */
  glyph: boolean;
};

export type LabelPlan = {
  /** The name, one or two lines. */
  lines: string[];
  font: number;
  /** Baselines, relative to the middle of the bubble. */
  nameY: number[];
  sizeFont: number;
  sizeY: number | null;
  metaFont: number;
  metaY: number | null;
  /** Top of the folder glyph, or null when there is none. */
  glyphY: number | null;
  truncated: boolean;
};

const MIN_R = 26;
const MIN_FONT = 10.5;
/** Fewest characters of a name worth showing when part of it has to go. */
const MIN_KEPT = 8;
/** Names this short are never cut: a stub of "Downloads" reads worse than nothing. */
const SHORT_NAME = 12;
const GLYPH_SLOT = 19;

const NARROW = "iljI.,:;'|!` ";
const THIN = "tfr()[]/\\-\"";

/** How wide text will be, near enough: a per-letter estimate of the semibold UI font. */
export function textWidth(text: string, font: number): number {
  let em = 0;
  for (const ch of text) {
    if (ch === "…") em += 0.9;
    else if (NARROW.includes(ch)) em += 0.29;
    else if (THIN.includes(ch)) em += 0.4;
    else if (ch === "m") em += 0.92;
    else if (ch === "w") em += 0.8;
    else if (ch === "M") em += 0.9;
    else if (ch === "W") em += 1;
    else if (ch >= "A" && ch <= "Z") em += 0.68;
    else if (ch >= "0" && ch <= "9") em += 0.6;
    else if (ch.charCodeAt(0) >= 0x2e80) em += 1.05;
    else em += 0.57;
  }
  return em * font * 1.03;
}

/** Where a line may break: after a space, a dash, an underscore or a slash. */
function pieces(name: string): string[] {
  const out: string[] = [];
  let cur = "";
  for (const ch of name) {
    cur += ch;
    if (" -_/".includes(ch)) {
      out.push(cur);
      cur = "";
    }
  }
  if (cur) out.push(cur);
  return out;
}

/** Shortens `text` to `width`, dropping the middle but keeping the extension, or the end of a folder name. */
export function ellipsize(text: string, font: number, width: number): string {
  if (textWidth(text, font) <= width) return text;
  const ext = text.match(/\.[A-Za-z0-9]{1,6}$/);
  const tail = ext ? Math.min(text.length - 1, ext[0].length + 2) : 0;
  for (let head = text.length - tail - 1; head >= 1; head--) {
    const candidate = `${text.slice(0, head).trimEnd()}…${text.slice(text.length - tail)}`;
    if (textWidth(candidate, font) <= width) return candidate;
  }
  return "";
}

/** Greedy wrap into the given line widths. `rest` is whatever did not fit. */
function wrap(name: string, font: number, widths: number[], hardCut: boolean): { lines: string[]; rest: string } {
  const parts = pieces(name);
  const lines: string[] = [];
  let at = 0;
  for (const width of widths) {
    let cur = "";
    while (at < parts.length && textWidth((cur + parts[at]).trimEnd(), font) <= width) cur += parts[at++];
    if (cur === "" && at < parts.length && hardCut) {
      // One piece wider than the line: take what fits and carry the rest.
      const word = parts[at];
      let take = word.length - 1;
      while (take > 0 && textWidth(word.slice(0, take), font) > width) take--;
      if (take > 0) {
        cur = word.slice(0, take);
        parts[at] = word.slice(take);
      }
    }
    if (cur === "") break;
    lines.push(cur.trimEnd());
    if (at >= parts.length) break;
  }
  return { lines, rest: parts.slice(at).join("") };
}

type Extras = { size: boolean; meta: boolean };

function attempt(o: LabelInput, base: number, scale: number, extras: Extras, nameLines: number, truncate: boolean): LabelPlan | null {
  const font = Math.max(MIN_FONT, base * scale);
  const gap = font * 1.3;
  const sizeFont = Math.max(10, font * 0.9);
  const metaFont = Math.max(10, font * 0.82);
  const sizeGap = sizeFont * 1.3;
  const metaGap = metaFont * 1.3;
  const glyph = o.glyph ? GLYPH_SLOT : 0;
  const total = glyph + nameLines * gap + (extras.size ? sizeGap : 0) + (extras.meta ? metaGap : 0);
  const reach = (o.ring ? o.r * 0.86 : o.r) - 4;

  // Width the circle leaves at a given slot, judged at its far edge from the middle.
  const room = (top: number, height: number) => {
    const far = Math.max(Math.abs(top), Math.abs(top + height));
    return far >= reach ? 0 : 2 * Math.sqrt(reach * reach - far * far) - 2;
  };

  let y = -total / 2;
  const glyphY = glyph ? y : null;
  y += glyph;
  const widths: number[] = [];
  const nameTops: number[] = [];
  for (let i = 0; i < nameLines; i++) {
    nameTops.push(y);
    widths.push(room(y, gap));
    y += gap;
  }
  if (glyph && room(glyphY ?? 0, glyph) < 14) return null;
  if (widths.some((w) => w < font * 2)) return null;

  let lines: string[];
  let truncated = false;
  const wrapped = wrap(o.name, font, widths, false);
  if (wrapped.rest === "" && wrapped.lines.length > 0) {
    lines = wrapped.lines;
  } else if (!truncate) {
    return null;
  } else {
    const head = wrap(o.name, font, widths.slice(0, nameLines - 1), false);
    const taken = head.lines.length === nameLines - 1 ? head.lines : [];
    const used = taken.join("");
    const left = taken.length === nameLines - 1 ? head.rest : o.name.slice(used.length);
    const last = ellipsize(left, font, widths[nameLines - 1]);
    const kept = last.replace("…", "").length + used.length;
    // A short name is either all there or not shown; a long one must keep a good share of itself.
    if (last === "" || o.name.length <= SHORT_NAME || kept < Math.max(MIN_KEPT, o.name.length * 0.5)) return null;
    lines = [...taken, last];
    truncated = true;
  }

  const nameY = nameTops.map((t) => t + gap / 2 + font * 0.36);
  let sizeY: number | null = null;
  if (extras.size) {
    if (textWidth(o.sizeText, sizeFont) > room(y, sizeGap)) return null;
    sizeY = y + sizeGap / 2 + sizeFont * 0.36;
    y += sizeGap;
  }
  let metaY: number | null = null;
  if (extras.meta) {
    if (textWidth(o.meta, metaFont) > room(y, metaGap)) return null;
    metaY = y + metaGap / 2 + metaFont * 0.36;
  }
  return { lines, font, nameY, sizeFont, sizeY, metaFont, metaY, glyphY, truncated };
}

/** How the words sit in a bubble, or null when it is too small to say anything readable. */
export function planLabel(o: LabelInput): LabelPlan | null {
  if (o.r < MIN_R || !o.name) return null;
  const base = Math.max(11, Math.min(22, o.r * 0.17));
  const ladder: Extras[] = [];
  if (o.meta) ladder.push({ size: true, meta: true });
  ladder.push({ size: true, meta: false }, { size: false, meta: false });

  // Everything, in full, as large as it will go; then a little smaller before leaving things out.
  for (const extras of ladder) {
    for (const scale of [1, 0.93, 0.86]) {
      for (const nameLines of [1, 2]) {
        const plan = attempt(o, base, scale, extras, nameLines, false);
        if (plan) return plan;
      }
    }
  }
  // The name itself is too long: keep both ends of it.
  for (const extras of ladder) {
    const plan = attempt(o, base, 0.93, extras, 2, true) ?? attempt(o, base, 0.93, extras, 1, true);
    if (plan) return plan;
  }
  return null;
}
