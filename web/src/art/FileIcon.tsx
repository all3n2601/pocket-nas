import type { FileKind } from "../fileKind";

type Props = { kind: FileKind; size?: number };

const SHEET = "M8 3h10l6 6v18a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2Z";
const FOLD = "M18 3v4a2 2 0 0 0 2 2h4";

export function FileIcon({ kind, size = 32 }: Props) {
  return (
    <svg
      className="file-icon"
      data-kind={kind}
      width={size}
      height={size}
      viewBox="0 0 30 32"
      fill="none"
      aria-hidden="true"
    >
      {kind === "folder" ? (
        <>
          <path className="fi-back" d="M2 8a3 3 0 0 1 3-3h6l3 3h11a3 3 0 0 1 3 3v13a3 3 0 0 1-3 3H5a3 3 0 0 1-3-3V8Z" />
          <path className="fi-front" d="M2 13a3 3 0 0 1 3-3h20a3 3 0 0 1 3 3v11a3 3 0 0 1-3 3H5a3 3 0 0 1-3-3V13Z" />
        </>
      ) : (
        <>
          <path className="fi-sheet" d={SHEET} />
          <path className="fi-fold" d={FOLD} />
          {mark(kind)}
        </>
      )}
    </svg>
  );
}

function mark(kind: FileKind) {
  const p = { className: "fi-mark", strokeWidth: 1.75, strokeLinecap: "round" as const, strokeLinejoin: "round" as const };
  switch (kind) {
    case "image":
      return (<g {...p}><circle cx="12" cy="17" r="1.6" /><path d="m9 26 5-5 3 3 2-2 3 4" /></g>);
    case "video":
      return <path className="fi-fill" d="M11 15.5v8l7-4-7-4Z" />;
    case "audio":
      return (<g {...p}><path d="M13 24v-8l7-1.5V22" /><circle cx="11.5" cy="24" r="1.6" /><circle cx="18.5" cy="22" r="1.6" /></g>);
    case "doc":
      return <path {...p} d="M10 16h10M10 20h10M10 24h6" />;
    case "sheet":
      return (<g {...p}><rect x="10" y="15" width="12" height="10" rx="1.5" /><path d="M10 20h12M16 15v10" /></g>);
    case "archive":
      return <path {...p} d="M15 10v3M15 15v2M15 19v2M12 21h6v4a3 3 0 0 1-6 0v-4Z" />;
    case "code":
      return <path {...p} d="m13 17-3 3.5 3 3.5M19 17l3 3.5-3 3.5" />;
    default:
      return <path {...p} d="M10 20h10" />;
  }
}
