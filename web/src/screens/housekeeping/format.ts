import { formatBytes } from "../../utils";

export function plural(n: number, word: string): string {
  if (n === 1) return `${n} ${word}`;
  return /[^aeiou]y$/.test(word) ? `${n} ${word.slice(0, -1)}ies` : `${n} ${word}s`;
}

function parentOf(path: string): string {
  const slash = path.lastIndexOf("/");
  return slash < 0 ? "" : path.slice(0, slash);
}

/** "Media / Photos/2019": the share, then the folder the item sits in. */
export function whereIs(shareName: string, path: string): string {
  const folder = parentOf(path);
  return folder ? `${shareName} / ${folder}` : shareName;
}

/** "Mar 1, 2018". The index stores UTC instants, so show them as the reader's calendar day. */
export function shortDate(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return iso;
  return d.toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" });
}

export type ByteParts = { value: number; unit: string; digits: number };

/** A byte count split into a number and its unit, so the number can animate inside one unit. */
export function byteParts(bytes: number): ByteParts {
  const [num, unit = "B"] = formatBytes(bytes).split(" ");
  const dot = num.indexOf(".");
  return { value: Number(num), unit, digits: dot < 0 ? 0 : num.length - dot - 1 };
}
