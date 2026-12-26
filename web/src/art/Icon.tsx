export const ICON_NAMES = [
  "disk", "folder", "photo", "settings", "lock", "check", "more", "download", "rename",
  "trash", "upload", "sun", "moon", "plus", "home", "grid", "list", "search", "close",
  "chevron-right", "chevron-down", "logout", "warning", "cloud", "monitor", "phone", "undo", "star", "tag",
  "sparkles", "link", "shield", "copy", "file-text", "bubbles", "arrow-left", "refresh",
] as const;

export type IconName = (typeof ICON_NAMES)[number];

type Props = { name: IconName; size?: number };

export function Icon({ name, size = 20 }: Props) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.75}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {glyph(name)}
    </svg>
  );
}

function glyph(name: IconName) {
  switch (name) {
    case "disk":
      return (<><rect x="3" y="5" width="18" height="14" rx="3.5" /><path d="M3 14h18M7 17h.01M11 17h3" /></>);
    case "folder":
      return <path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7Z" />;
    case "photo":
      return (<><rect x="3" y="4.5" width="18" height="15" rx="3.5" /><circle cx="9" cy="10" r="1.5" /><path d="m21 16-4.5-4.5L8 19.5" /></>);
    case "settings":
      return (<><path d="M4 7h9M17 7h3M4 17h3M11 17h9" /><circle cx="15" cy="7" r="2" /><circle cx="9" cy="17" r="2" /></>);
    case "lock":
      return (<><rect x="5" y="11" width="14" height="9" rx="2.5" /><path d="M8 11V8a4 4 0 0 1 8 0v3" /></>);
    case "check":
      return <path d="m5 12.5 4.5 4.5L19 7.5" />;
    case "more":
      return (<><circle cx="5.5" cy="12" r="1" /><circle cx="12" cy="12" r="1" /><circle cx="18.5" cy="12" r="1" /></>);
    case "download":
      return <path d="M12 4v11M7.5 10.5 12 15l4.5-4.5M5 19h14" />;
    case "upload":
      return <path d="M12 16V5M7.5 9.5 12 5l4.5 4.5M5 19h14" />;
    case "rename":
      return <path d="m4 20 1-4L16.5 4.5a2.1 2.1 0 0 1 3 3L8 19l-4 1ZM14.5 6.5l3 3" />;
    case "trash":
      return <path d="M5 7h14M10 7V5h4v2M7 7l1 12h8l1-12M10 11v5M14 11v5" />;
    case "sun":
      return (<><circle cx="12" cy="12" r="4" /><path d="M12 3v2M12 19v2M3 12h2M19 12h2M5.6 5.6 7 7M17 17l1.4 1.4M5.6 18.4 7 17M17 7l1.4-1.4" /></>);
    case "moon":
      return <path d="M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5Z" />;
    case "plus":
      return <path d="M12 5v14M5 12h14" />;
    case "home":
      return <path d="M4 11.5 12 5l8 6.5V19a1 1 0 0 1-1 1h-4v-5H9v5H5a1 1 0 0 1-1-1v-7.5Z" />;
    case "grid":
      return (<><rect x="4" y="4" width="6.5" height="6.5" rx="1.8" /><rect x="13.5" y="4" width="6.5" height="6.5" rx="1.8" /><rect x="4" y="13.5" width="6.5" height="6.5" rx="1.8" /><rect x="13.5" y="13.5" width="6.5" height="6.5" rx="1.8" /></>);
    case "list":
      return <path d="M9 6h11M9 12h11M9 18h11M4.5 6h.01M4.5 12h.01M4.5 18h.01" />;
    case "search":
      return (<><circle cx="11" cy="11" r="6" /><path d="m20 20-4.2-4.2" /></>);
    case "close":
      return <path d="M6 6l12 12M18 6 6 18" />;
    case "chevron-right":
      return <path d="m9 6 6 6-6 6" />;
    case "chevron-down":
      return <path d="m6 9 6 6 6-6" />;
    case "logout":
      return <path d="M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3M10 17l5-5-5-5M15 12H4" />;
    case "warning":
      return <path d="M12 4 3 19h18L12 4ZM12 10v4M12 17h.01" />;
    case "monitor":
      return (<><rect x="3" y="4" width="18" height="12" rx="2.5" /><path d="M8 20h8M12 16v4" /></>);
    case "phone":
      return (<><rect x="7" y="3" width="10" height="18" rx="2.5" /><path d="M11 18h2" /></>);
    case "undo":
      return <path d="M9 14 4 9l5-5M4 9h10.5a5.5 5.5 0 0 1 0 11H11" />;
    case "cloud":
      return <path d="M7 18a4 4 0 0 1-.6-7.96A6 6 0 0 1 18 9.5 4.25 4.25 0 0 1 17.5 18H7Z" />;
    case "star":
      return <path d="m12 3.5 2.6 5.3 5.9.8-4.3 4.1 1 5.8L12 16.8l-5.2 2.7 1-5.8-4.3-4.1 5.9-.8L12 3.5Z" />;
    case "tag":
      return (<><path d="M3.5 12.2V5a1.5 1.5 0 0 1 1.5-1.5h7.2l8.3 8.3a2 2 0 0 1 0 2.8l-5.9 5.9a2 2 0 0 1-2.8 0L3.5 12.2Z" /><circle cx="8" cy="8" r="1.2" /></>);
    case "sparkles":
      return (<><path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8L12 3Z" /><path d="M19 15l.9 2.1L22 18l-2.1.9L19 21l-.9-2.1L16 18l2.1-.9L19 15Z" /></>);
    case "link":
      return (<><path d="M10 13a5 5 0 0 0 7.07 0l2.83-2.83a5 5 0 0 0-7.07-7.07L11.2 4.7" /><path d="M14 11a5 5 0 0 0-7.07 0L4.1 13.83a5 5 0 0 0 7.07 7.07l1.6-1.6" /></>);
    case "shield":
      return <path d="M12 3 4.5 6.2v5.6c0 4.6 3.2 8.7 7.5 9.9 4.3-1.2 7.5-5.3 7.5-9.9V6.2L12 3Z" />;
    case "copy":
      return (<><rect x="9" y="9" width="11" height="11" rx="2.5" /><path d="M5 15V6.5A2.5 2.5 0 0 1 7.5 4H16" /></>);
    case "bubbles":
      return (<><circle cx="9" cy="14.5" r="5.5" /><circle cx="17.5" cy="8" r="3.5" /><circle cx="18" cy="17.5" r="2" /></>);
    case "arrow-left":
      return <path d="M19 12H5M11 6l-6 6 6 6" />;
    case "refresh":
      return <path d="M20 11a8 8 0 0 0-14.3-4.5L4 9M4 4v5h5M4 13a8 8 0 0 0 14.3 4.5L20 15M20 20v-5h-5" />;
    case "file-text":
      return (<><path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8l-5-5Z" /><path d="M14 3v5h5M9 13h6M9 17h4" /></>);
  }
}
