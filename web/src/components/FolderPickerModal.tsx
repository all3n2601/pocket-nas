import { useCallback, useEffect, useState } from "react";
import { ApiException, browseHostFolders, type HostBrowseResult } from "../api";
import { Icon } from "../art/Icon";
import "./picker.css";

type Props = {
  title?: string;
  initialPath?: string;
  onSelect: (path: string, name: string) => void;
  onClose: () => void;
};

export function FolderPickerModal({ title = "Choose a folder", initialPath = "", onSelect, onClose }: Props) {
  const [data, setData] = useState<HostBrowseResult | null>(null);
  const [filter, setFilter] = useState("");
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");

  const load = useCallback(async (target: string) => {
    setLoading(true);
    setError("");
    setFilter("");
    try {
      setData(await browseHostFolders(target));
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not open folder.");
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void load(initialPath);
  }, [initialPath, load]);

  useEffect(() => {
    function onKey(ev: KeyboardEvent) {
      if (ev.key === "Escape") onClose();
    }
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [onClose]);

  const currentPath = data?.path ?? "";
  const currentName = currentPath
    ? currentPath.replace(/[\\/]+$/, "").split(/[\\/]/).pop() || currentPath
    : "";
  const visible = (data?.entries ?? []).filter((e) =>
    filter.trim() === "" ? true : e.name.toLowerCase().includes(filter.trim().toLowerCase()),
  );

  return (
    <div className="pk-overlay" role="dialog" aria-modal="true" aria-label={title} onClick={onClose}>
      <div className="pk-dialog" onClick={(e) => e.stopPropagation()}>
        <div className="pk-head">
          <h3>{title}</h3>
          <button type="button" className="ghost" aria-label="Close picker" onClick={onClose}>
            <Icon name="close" size={18} />
          </button>
        </div>

        <div className="pk-bar">
          <button type="button" onClick={() => void load("")}>
            <Icon name="disk" size={14} />
            Drives
          </button>
          {currentPath && data?.parent != null && (
            <button type="button" onClick={() => void load(data.parent || "")}>
              <Icon name="undo" size={14} />
              Up
            </button>
          )}
          <span className="pk-path" title={currentPath || "This computer"}>
            {currentPath || "This computer"}
          </span>
          <input
            type="text"
            className="pk-filter"
            placeholder="Filter folders…"
            aria-label="Filter folders"
            value={filter}
            onChange={(e) => setFilter(e.target.value)}
          />
        </div>

        <div className="pk-list" role="list">
          {loading ? (
            <p className="pk-empty">Loading folders…</p>
          ) : error ? (
            <p className="pk-empty error">{error}</p>
          ) : visible.length === 0 ? (
            <p className="pk-empty">No subfolders here. You can select this folder below.</p>
          ) : (
            visible.map((entry) => (
              <button key={entry.path} type="button" className="pk-row" onClick={() => void load(entry.path)}>
                <Icon name={entry.kind ? "disk" : "folder"} size={18} />
                <span className="pk-row-copy">{entry.name}</span>
                {entry.kind && <span className="pk-row-kind">{entry.kind}</span>}
                <Icon name="chevron-right" size={15} />
              </button>
            ))
          )}
        </div>

        <div className="pk-foot">
          <span className="pk-picked" title={currentPath}>
            {currentPath || "Open a drive or folder first"}
          </span>
          <div className="pk-foot-btns">
            <button type="button" className="ghost" onClick={onClose}>
              Cancel
            </button>
            <button
              type="button"
              className="primary"
              disabled={!currentPath}
              onClick={() => onSelect(currentPath, currentName)}
            >
              Select folder
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
