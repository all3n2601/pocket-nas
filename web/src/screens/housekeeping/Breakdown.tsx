import { FileIcon } from "../../art/FileIcon";
import type { FileKind } from "../../fileKind";
import type { StorageSummary } from "../../types";
import { formatBytes, navigate } from "../../utils";
import { Icon } from "../../art/Icon";
import { MiniMap } from "../space/Art";
import { plural } from "./format";

const KIND_LABELS: Record<string, string> = {
  video: "Videos",
  image: "Images",
  audio: "Audio",
  doc: "Documents",
  sheet: "Spreadsheets",
  archive: "Archives",
  code: "Code",
  other: "Other",
};

const FILE_KINDS = new Set<string>(["image", "video", "audio", "doc", "sheet", "archive", "code"]);

function pct(part: number, whole: number): string {
  return `${Math.max(2, Math.round((part / Math.max(1, whole)) * 100))}%`;
}

/** Where the space goes: by file type, then the biggest folders of each share. */
export function Breakdown({ summary }: { summary: StorageSummary }) {
  const biggest = Math.max(1, ...summary.by_kind.map((k) => k.bytes));
  const folderShares = summary.shares.filter((s) => s.folders.length > 0);
  return (
    <section className="hk-breakdown" aria-labelledby="hk-breakdown-title">
      <header className="hk-section-head">
        <h2 id="hk-breakdown-title">Where your space goes</h2>
        <p className="hk-total muted" data-testid="hk-total">
          <strong>{formatBytes(summary.bytes)}</strong> in {plural(summary.files, "file")}
        </p>
      </header>
      <a
        className="sp-link"
        href="/space"
        onClick={(e) => {
          if (e.metaKey || e.ctrlKey || e.shiftKey || e.button !== 0) return;
          e.preventDefault();
          navigate("/space");
        }}
      >
        <span className="sp-link-text">
          <h3>See it as a map</h3>
          <p>Every folder becomes a bubble, sized by how much room it takes. Open one to look inside, then tick what you do not need.</p>
          <span className="sp-link-cta">
            Open Space map <Icon name="chevron-right" size={16} />
          </span>
        </span>
        <MiniMap />
      </a>
      <div className="hk-breakdown-grid">
        <div className="card hk-panelcard">
          <h3>By type</h3>
          <ul className="hk-bars">
            {summary.by_kind.map((k) => (
              <li key={k.kind}>
                <span className="hk-bar-icon" aria-hidden="true">
                  <FileIcon kind={(FILE_KINDS.has(k.kind) ? k.kind : "other") as FileKind} size={22} />
                </span>
                <span className="hk-kind">{KIND_LABELS[k.kind] ?? k.kind}</span>
                <span className="hk-meter" aria-hidden="true">
                  <span style={{ width: pct(k.bytes, biggest) }} />
                </span>
                <span className="num small hk-bar-size">{formatBytes(k.bytes)}</span>
              </li>
            ))}
          </ul>
        </div>
        {folderShares.map((share) => (
          <div key={share.share_id} className="card hk-panelcard">
            <h3>Biggest folders in {share.share_name}</h3>
            <ul className="hk-bars">
              {share.folders.map((f) => (
                <li key={f.name}>
                  <span className="hk-bar-icon" aria-hidden="true">
                    <FileIcon kind="folder" size={22} />
                  </span>
                  <span className="hk-kind trunc" title={f.name}>
                    {f.name}
                  </span>
                  <span className="hk-meter" aria-hidden="true">
                    <span style={{ width: pct(f.bytes, share.folders[0].bytes) }} />
                  </span>
                  <span className="num small hk-bar-size">
                    {formatBytes(f.bytes)}
                    <span className="muted"> · {plural(f.files, "file")}</span>
                  </span>
                </li>
              ))}
            </ul>
          </div>
        ))}
      </div>
    </section>
  );
}
