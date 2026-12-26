export type CategoryId = "duplicates" | "large" | "old" | "junk";

export const CATEGORIES: { id: CategoryId; title: string; blurb: string }[] = [
  { id: "duplicates", title: "Duplicates", blurb: "Files that are exactly the same. Keep one copy, clear the rest." },
  { id: "large", title: "Large files", blurb: "The files taking up the most room." },
  { id: "old", title: "Old files", blurb: "Files nobody has touched in a long while." },
  { id: "junk", title: "Junk", blurb: "Hidden leftovers, temp files and empty folders." },
];

export function categoryTitle(id: CategoryId): string {
  return CATEGORIES.find((c) => c.id === id)?.title ?? id;
}

/** One line icon per category, drawn like the rest of the app's icons (24px grid, 1.75 stroke). */
export function CategoryIcon({ id, size = 22 }: { id: CategoryId; size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.75} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      {glyph(id)}
    </svg>
  );
}

function glyph(id: CategoryId) {
  switch (id) {
    case "duplicates":
      return (
        <>
          <rect x="8.5" y="8.5" width="11.5" height="11.5" rx="3" />
          <path d="M15.5 8.5V6.5A2.5 2.5 0 0 0 13 4H6.5A2.5 2.5 0 0 0 4 6.5V13A2.5 2.5 0 0 0 6.5 15.5h2" />
          <path d="m12 14.2 1.9 1.9 3.3-3.6" />
        </>
      );
    case "large":
      return (
        <>
          <path d="M4 14.5V18a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3.5" />
          <path d="M12 4v10.5M8 10.5l4 4 4-4" />
        </>
      );
    case "old":
      return (
        <>
          <circle cx="12" cy="12" r="8.25" />
          <path d="M12 7.5V12l3 2" />
        </>
      );
    case "junk":
      return (
        <>
          <path d="M14.5 3.5 11 9" />
          <path d="M8.2 9.6 5 20h14l-2.6-8.4a2 2 0 0 0-1.9-1.4H10a2 2 0 0 0-1.8 1.4Z" />
          <path d="M9 14.5 8.2 20M12.5 14.5V20M16 14.5l.8 5.5" />
        </>
      );
  }
}
