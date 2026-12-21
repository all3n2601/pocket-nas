import { useCallback, useEffect, useState } from "react";
import { ApiException, getShareFiles } from "../api";
import { FileIcon } from "../art/FileIcon";
import { Icon } from "../art/Icon";
import { fileKind } from "../fileKind";
import type { FileEntry } from "../types";
import "./picker.css";

type Props = {
  shareId: number;
  shareName?: string;
  mode: "file" | "folder" | "any";
  title?: string;
  onSelect: (path: string) => void;
  onClose: () => void;
};

export function SharePathPickerModal({ shareId, shareName = "Share", mode, title, onSelect, onClose }: Props) {
  const [dir, setDir] = useState("");
  const [entries, setEntries] = useState<FileEntry[]>([]);
  const [selectedFile, setSelectedFile] = useState<string | null>(null);
  const [filter, setFilter] = useState("");
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");

  const heading = title ?? (mode === "folder" ? "Choose a folder" : mode === "file" ? "Choose a file" : "Choose a file or folder");

  const load = useCallback(
    async (target: string) => {
      setLoading(true);
      setError("");
      setFilter("");
      setSelectedFile(null);
      try {
        const res = await getShareFiles(shareId, target);
        setDir(res.path);
        setEntries(res.entries);
      } catch (err) {
        setError(err instanceof ApiException ? err.message : "Could not open folder.");
      } finally {
        setLoading(false);
      }
    },
    [shareId],
  );

  useEffect(() => {
    void load("");
  }, [load]);

  useEffect(() => {
    function onKey(ev: KeyboardEvent) {
      if (ev.key === "Escape") onClose();
    }
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [onClose]);

  const parentDir = dir.includes("/") ? dir.slice(0, dir.lastIndexOf("/")) : "";
  const visible = entries.filter((e) => {
    if (mode === "folder" && !e.is_dir) return false;
    if (filter.trim() && !e.name.toLowerCase().includes(filter.trim().toLowerCase())) return false;
    return true;
  });

  const canSelect = mode === "file" ? selectedFile !== null : mode === "folder" ? true : true;
  const picked = mode === "file" ? selectedFile ?? "" : selectedFile ?? dir;

  return (
    <div className="pk-overlay" role="dialog" aria-modal="true" aria-label={heading} onClick={onClose}>
      <div className="pk-dialog" onClick={(e) => e.stopPropagation()}>
        <div className="pk-head">
          <h3>{heading}</h3>
          <button type="button" className="ghost" aria-label="Close picker" onClick={onClose}>
            <Icon name="close" size={18} />
          </button>
        </div>

        <div className="pk-bar">
          <button type="button" onClick={() => void load("")}>
            <Icon name="folder" size={14} />
            {shareName}
          </button>
          {dir && (
            <button type="button" onClick={() => void load(parentDir)}>
              <Icon name="undo" size={14} />
              Up
            </button>
          )}
          <span className="pk-path" title={dir || "/"}>
            /{dir}
          </span>
          <input
            type="text"
            className="pk-filter"
            placeholder="Filter items…"
            aria-label="Filter items"
            value={filter}
            onChange={(e) => setFilter(e.target.value)}
          />
        </div>

        <div className="pk-list" role="list">
          {loading ? (
            <p className="pk-empty">Loading…</p>
          ) : error ? (
            <p className="pk-empty error">{error}</p>
          ) : visible.length === 0 ? (
            <p className="pk-empty">{mode === "folder" ? "No subfolders here." : "This folder is empty."}</p>
          ) : (
            visible.map((entry) => {
              const isSelected = selectedFile === entry.path;
              return (
                <button
                  key={entry.path}
                  type="button"
                  className={`pk-row${isSelected ? " selected" : ""}`}
                  onClick={() => {
                    if (entry.is_dir) void load(entry.path);
                    else setSelectedFile(entry.path);
                  }}
                >
                  <FileIcon kind={fileKind(entry.name, entry.is_dir)} size={20} />
                  <span className="pk-row-copy">{entry.name}</span>
                  {entry.is_dir && <Icon name="chevron-right" size={15} />}
                </button>
              );
            })
          )}
        </div>

        <div className="pk-foot">
          <span className="pk-picked" title={picked || "(root)"}>
            {picked ? `/${picked}` : mode === "file" ? "Select a file above" : "/ (share root)"}
          </span>
          <div className="pk-foot-btns">
            <button type="button" className="ghost" onClick={onClose}>
              Cancel
            </button>
            <button type="button" className="primary" disabled={!canSelect} onClick={() => onSelect(picked)}>
              {mode === "folder" ? "Use this folder" : "Select"}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
