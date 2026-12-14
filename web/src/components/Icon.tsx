type Name =
  | "mark"
  | "disk"
  | "folder"
  | "photo"
  | "settings"
  | "lock"
  | "check"
  | "more"
  | "download"
  | "rename"
  | "trash"
  | "upload"
  | "sun"
  | "moon"
  | "plus";

type Props = {
  name: Name;
  size?: number;
};

export function Icon({ name, size = 20 }: Props) {
  const props = {
    width: size,
    height: size,
    viewBox: "0 0 24 24",
    fill: "none",
    stroke: "currentColor",
    strokeWidth: 1.6,
    strokeLinecap: "round" as const,
    strokeLinejoin: "round" as const,
    "aria-hidden": true,
  };

  switch (name) {
    case "mark":
      return (
        <svg {...props}>
          <path d="M4 14.5 12 4l8 10.5" />
          <path d="M7 13.5V20h10v-6.5" />
          <circle cx="12" cy="16.5" r="1.2" fill="currentColor" stroke="none" />
        </svg>
      );
    case "disk":
      return (
        <svg {...props}>
          <rect x="3" y="6" width="18" height="12" rx="2" />
          <path d="M3 10h18" />
          <circle cx="16.5" cy="14.5" r="1.4" />
        </svg>
      );
    case "folder":
      return (
        <svg {...props}>
          <path d="M3 8.5V18a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V10a2 2 0 0 0-2-2h-6l-1.6-2H5a2 2 0 0 0-2 2.5Z" />
        </svg>
      );
    case "photo":
      return (
        <svg {...props}>
          <rect x="3.5" y="5" width="17" height="14" rx="2" />
          <circle cx="9" cy="10" r="1.4" />
          <path d="m6.5 16 3.2-3.2 2.2 2.1L15 11l2.5 5" />
        </svg>
      );
    case "settings":
      return (
        <svg {...props}>
          <circle cx="12" cy="12" r="3" />
          <path d="M12 3.5v2.2M12 18.3v2.2M4.8 6.2l1.6 1.6M17.6 16.2l1.6 1.6M3.5 12h2.2M18.3 12h2.2M4.8 17.8l1.6-1.6M17.6 7.8l1.6-1.6" />
        </svg>
      );
    case "lock":
      return (
        <svg {...props}>
          <rect x="5" y="10" width="14" height="10" rx="2" />
          <path d="M8 10V7.5a4 4 0 0 1 8 0V10" />
        </svg>
      );
    case "check":
      return (
        <svg {...props}>
          <circle cx="12" cy="12" r="8" />
          <path d="m8.5 12.2 2.3 2.3 4.7-5" />
        </svg>
      );
    case "more":
      return (
        <svg {...props}>
          <circle cx="6" cy="12" r="1.35" fill="currentColor" stroke="none" />
          <circle cx="12" cy="12" r="1.35" fill="currentColor" stroke="none" />
          <circle cx="18" cy="12" r="1.35" fill="currentColor" stroke="none" />
        </svg>
      );
    case "download":
      return (
        <svg {...props}>
          <path d="M12 4v10" />
          <path d="m8 11 4 4 4-4" />
          <path d="M5 19h14" />
        </svg>
      );
    case "rename":
      return (
        <svg {...props}>
          <path d="M4 20h4L18 10l-4-4L4 16v4Z" />
          <path d="m13 7 4 4" />
        </svg>
      );
    case "trash":
      return (
        <svg {...props}>
          <path d="M5 7h14" />
          <path d="M9 7V5h6v2" />
          <path d="m7 7 1 13h8l1-13" />
        </svg>
      );
    case "upload":
      return (
        <svg {...props}>
          <path d="M12 16V6" />
          <path d="m8 9 4-4 4 4" />
          <path d="M5 19h14" />
        </svg>
      );
    case "sun":
      return (
        <svg {...props}>
          <circle cx="12" cy="12" r="3.2" />
          <path d="M12 3.5v2.2M12 18.3v2.2M4.8 6.2l1.6 1.6M17.6 16.2l1.6 1.6M3.5 12h2.2M18.3 12h2.2M4.8 17.8l1.6-1.6M17.6 7.8l1.6-1.6" />
        </svg>
      );
    case "moon":
      return (
        <svg {...props}>
          <path d="M15 4.5a7 7 0 1 0 4.2 12.4A8 8 0 0 1 15 4.5Z" />
        </svg>
      );
    case "plus":
      return (
        <svg {...props}>
          <path d="M12 5v14M5 12h14" />
        </svg>
      );
  }
}
