import { Icon } from "../../art/Icon";
import { ProgressRing } from "../../art/ProgressRing";

export type UploadItem = { id: number; name: string; state: "queued" | "uploading" | "done" | "error" | "skipped" };

export function UploadTray({ items }: { items: UploadItem[] }) {
  if (items.length === 0) return null;
  const finished = items.filter((i) => i.state === "done" || i.state === "error" || i.state === "skipped").length;
  return (
    <div className="upload-tray card" role="status" aria-label="Uploads">
      <p className="upload-title">
        {finished === items.length ? "Uploads finished" : `Uploading ${finished + 1} of ${items.length}`}
      </p>
      <ul>
        {items.map((item) => (
          <li key={item.id} className={`up-${item.state}`}>
            <span className="up-state">
              {item.state === "uploading" && <ProgressRing value={null} size={20} label={`Uploading ${item.name}`} />}
              {item.state === "queued" && <Icon name="upload" size={18} />}
              {item.state === "done" && <Icon name="check" size={18} />}
              {item.state === "error" && <Icon name="warning" size={18} />}
              {item.state === "skipped" && <Icon name="close" size={18} />}
            </span>
            <span className="trunc" title={item.name}>
              {item.name}
            </span>
            <span className="muted small">
              {item.state === "queued" ? "Waiting" : item.state === "done" ? "Done" : item.state === "error" ? "Failed" : item.state === "skipped" ? "Skipped" : ""}
            </span>
          </li>
        ))}
      </ul>
    </div>
  );
}
