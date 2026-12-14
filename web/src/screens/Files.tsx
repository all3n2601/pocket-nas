import { FormEvent, useCallback, useEffect, useRef, useState } from "react";
import {
  ApiException,
  deleteFile,
  downloadUrl,
  getShareFiles,
  getShares,
  mkdir,
  postLogout,
  renameFile,
  uploadFile,
} from "../api";
import { AppShell } from "../components/AppShell";
import { Icon } from "../components/Icon";
import type { FileEntry, Share } from "../types";
import { formatBytes, formatDate } from "../utils";

type ViewMode = "grid" | "list";
type MediaKind = "image" | "video" | "file";

function fileKind(name: string): MediaKind {
  const lower = name.toLowerCase();
  if (/\.(jpe?g|png|gif|webp)$/.test(lower)) return "image";
  if (/\.(mp4|mov|m4v|webm)$/.test(lower)) return "video";
  return "file";
}

function extensionLabel(name: string): string {
  const dot = name.lastIndexOf(".");
  if (dot <= 0 || dot === name.length - 1) return "FILE";
  return name.slice(dot + 1, dot + 5).toUpperCase();
}

function mediaUrl(shareId: number, path: string): string {
  return `${downloadUrl(shareId, path)}&inline=true`;
}

function FileFace({
  shareId,
  entry,
  small,
}: {
  shareId: number;
  entry: FileEntry;
  small?: boolean;
}) {
  const [failed, setFailed] = useState(false);
  const size = small ? " small" : "";
  if (entry.is_dir) {
    return (
      <span className={`face folder${size}`}>
        <Icon name="folder" size={small ? 18 : 42} />
      </span>
    );
  }
  const kind = fileKind(entry.name);
  if (kind === "image" && !failed) {
    return (
      <img
        className={`face-img${size}`}
        alt=""
        src={mediaUrl(shareId, entry.path)}
        onError={() => setFailed(true)}
      />
    );
  }
  if (kind === "video") {
    return (
      <span className={`face video${size}`}>
        <span className="play-mark" />
      </span>
    );
  }
  return <span className={`face file${size}`}>{extensionLabel(entry.name)}</span>;
}

type Props = {
  onLogout: () => void;
};

function readShareIdFromUrl(): number | null {
  const raw = new URLSearchParams(window.location.search).get("share");
  if (!raw) return null;
  const id = Number(raw);
  return Number.isFinite(id) ? id : null;
}

function setShareInUrl(id: number): void {
  const url = new URL(window.location.href);
  url.pathname = "/files";
  url.searchParams.set("share", String(id));
  window.history.replaceState(null, "", url.pathname + url.search);
}

export function Files({ onLogout }: Props) {
  const [shares, setShares] = useState<Share[]>([]);
  const [activeShareId, setActiveShareId] = useState<number | null>(null);
  const [dirPath, setDirPath] = useState("");
  const [entries, setEntries] = useState<FileEntry[]>([]);
  const [view, setView] = useState<ViewMode>("grid");
  const [openFile, setOpenFile] = useState<FileEntry | null>(null);
  const [menuPath, setMenuPath] = useState<string | null>(null);
  const [menuConfirm, setMenuConfirm] = useState(false);
  const [loading, setLoading] = useState(true);
  const [listError, setListError] = useState("");
  const [actionError, setActionError] = useState("");
  const [busy, setBusy] = useState(false);
  const [uploadLabel, setUploadLabel] = useState("");
  const [newFolderOpen, setNewFolderOpen] = useState(false);
  const [newFolderName, setNewFolderName] = useState("");
  const [renamingPath, setRenamingPath] = useState<string | null>(null);
  const [renameValue, setRenameValue] = useState("");
  const [confirmDelete, setConfirmDelete] = useState<FileEntry | null>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);

  const activeShare = shares.find((s) => s.id === activeShareId) ?? null;
  const canMutate =
    activeShare?.online === true && activeShare?.writable === true;

  const loadDirectory = useCallback(async (shareId: number, path: string) => {
    setListError("");
    setLoading(true);
    try {
      const data = await getShareFiles(shareId, path);
      setDirPath(data.path);
      setEntries(data.entries);
    } catch (err) {
      setEntries([]);
      setListError(
        err instanceof ApiException ? err.message : "Could not load files.",
      );
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      try {
        const list = await getShares();
        if (cancelled) return;
        setShares(list);
        const fromUrl = readShareIdFromUrl();
        const pick =
          list.find((s) => s.id === fromUrl)?.id ?? list[0]?.id ?? null;
        setActiveShareId(pick);
        if (pick != null) {
          setShareInUrl(pick);
          await loadDirectory(pick, "");
        } else {
          setLoading(false);
        }
      } catch (err) {
        if (!cancelled) {
          setListError(
            err instanceof ApiException ? err.message : "Could not load shares.",
          );
          setLoading(false);
        }
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [loadDirectory]);

  const onSelectShare = useCallback(
    (id: number) => {
      setActiveShareId(id);
      setShareInUrl(id);
      setDirPath("");
      setConfirmDelete(null);
      setRenamingPath(null);
      setNewFolderOpen(false);
      setActionError("");
      void loadDirectory(id, "");
    },
    [loadDirectory],
  );

  const openDir = useCallback(
    (entry: FileEntry) => {
      if (activeShareId == null || !entry.is_dir) return;
      setOpenFile(null);
      setConfirmDelete(null);
      setRenamingPath(null);
      void loadDirectory(activeShareId, entry.path);
    },
    [activeShareId, loadDirectory],
  );

  const openEntry = useCallback(
    (entry: FileEntry) => {
      if (entry.is_dir) {
        openDir(entry);
        return;
      }
      const kind = fileKind(entry.name);
      if (kind === "image" || kind === "video") {
        setOpenFile(entry);
        return;
      }
      if (activeShareId != null) {
        window.location.assign(downloadUrl(activeShareId, entry.path));
      }
    },
    [activeShareId, openDir],
  );

  const breadcrumbParts = dirPath ? dirPath.split("/") : [];

  function navigateBreadcrumb(index: number) {
    if (activeShareId == null) return;
    if (index < 0) {
      void loadDirectory(activeShareId, "");
      return;
    }
    const path = breadcrumbParts.slice(0, index + 1).join("/");
    void loadDirectory(activeShareId, path);
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  async function onUploadChange(files: FileList | null) {
    if (!files?.length || activeShareId == null || !canMutate) return;
    setActionError("");
    setBusy(true);
    try {
      for (let i = 0; i < files.length; i++) {
        const file = files[i];
        setUploadLabel(`Uploading ${file.name}…`);
        await uploadFile(activeShareId, dirPath, file);
      }
      await loadDirectory(activeShareId, dirPath);
    } catch (err) {
      setActionError(
        err instanceof ApiException ? err.message : "Upload failed.",
      );
    } finally {
      setUploadLabel("");
      setBusy(false);
      if (fileInputRef.current) fileInputRef.current.value = "";
    }
  }

  async function submitNewFolder(e: FormEvent) {
    e.preventDefault();
    if (activeShareId == null || !canMutate) return;
    const name = newFolderName.trim();
    if (!name) return;
    const path = dirPath ? `${dirPath}/${name}` : name;
    setActionError("");
    setBusy(true);
    try {
      await mkdir(activeShareId, path);
      setNewFolderOpen(false);
      setNewFolderName("");
      await loadDirectory(activeShareId, dirPath);
    } catch (err) {
      setActionError(
        err instanceof ApiException ? err.message : "Could not create folder.",
      );
    } finally {
      setBusy(false);
    }
  }

  function startRename(entry: FileEntry) {
    setConfirmDelete(null);
    setRenamingPath(entry.path);
    setRenameValue(entry.name);
  }

  async function commitRename(entry: FileEntry) {
    if (activeShareId == null || !canMutate) return;
    const trimmed = renameValue.trim();
    if (!trimmed || trimmed === entry.name) {
      setRenamingPath(null);
      return;
    }
    const parent = entry.path.includes("/")
      ? entry.path.slice(0, entry.path.lastIndexOf("/"))
      : "";
    const to = parent ? `${parent}/${trimmed}` : trimmed;
    setActionError("");
    setBusy(true);
    try {
      await renameFile(activeShareId, entry.path, to);
      setRenamingPath(null);
      await loadDirectory(activeShareId, dirPath);
    } catch (err) {
      setActionError(
        err instanceof ApiException ? err.message : "Rename failed.",
      );
    } finally {
      setBusy(false);
    }
  }

  async function confirmDeleteEntry() {
    if (!confirmDelete || activeShareId == null || !canMutate) return;
    setActionError("");
    setBusy(true);
    try {
      await deleteFile(activeShareId, confirmDelete.path);
      setConfirmDelete(null);
      await loadDirectory(activeShareId, dirPath);
    } catch (err) {
      setActionError(
        err instanceof ApiException ? err.message : "Delete failed.",
      );
    } finally {
      setBusy(false);
    }
  }

  useEffect(() => {
    if (!menuPath) return;
    function close(ev: MouseEvent) {
      const target = ev.target;
      if (target instanceof Element && target.closest(".more")) return;
      setMenuPath(null);
      setMenuConfirm(false);
    }
    document.addEventListener("mousedown", close);
    return () => document.removeEventListener("mousedown", close);
  }, [menuPath]);

  function toggleMenu(path: string) {
    setMenuConfirm(false);
    setMenuPath((current) => (current === path ? null : path));
  }

  function renderMenu(entry: FileEntry) {
    if (activeShareId == null) return null;
    if (entry.is_dir && !canMutate) return null;
    const open = menuPath === entry.path;
    return (
      <div className="more">
        <button
          type="button"
          className="more-btn"
          aria-label={`Actions for ${entry.name}`}
          aria-expanded={open}
          onClick={() => toggleMenu(entry.path)}
        >
          <Icon name="more" size={18} />
        </button>
        {open && (
          <div className="more-menu" role="menu">
            {menuConfirm ? (
              <>
                <p className="more-note">Delete {entry.name}?</p>
                <button
                  type="button"
                  className="danger"
                  disabled={busy}
                  onClick={() => void confirmDeleteEntry()}
                >
                  <Icon name="trash" size={16} />
                  Delete
                </button>
                <button type="button" onClick={() => setMenuConfirm(false)}>
                  Cancel
                </button>
              </>
            ) : (
              <>
                {!entry.is_dir && (
                  <a role="menuitem" href={downloadUrl(activeShareId, entry.path)} download>
                    <Icon name="download" size={16} />
                    Download
                  </a>
                )}
                {canMutate && (
                  <button
                    type="button"
                    role="menuitem"
                    onClick={() => {
                      setMenuPath(null);
                      startRename(entry);
                    }}
                  >
                    <Icon name="rename" size={16} />
                    Rename
                  </button>
                )}
                {canMutate && (
                  <button
                    type="button"
                    className="danger"
                    role="menuitem"
                    onClick={() => {
                      setConfirmDelete(entry);
                      setMenuConfirm(true);
                    }}
                  >
                    <Icon name="trash" size={16} />
                    Delete
                  </button>
                )}
              </>
            )}
          </div>
        )}
      </div>
    );
  }

  return (
    <AppShell
      shares={shares}
      activeShareId={activeShareId ?? undefined}
      onSelectShare={onSelectShare}
      currentPath="/files"
    >
      <header className="page-header">
        <h1>{dirPath ? breadcrumbParts[breadcrumbParts.length - 1] : activeShare?.name ?? "Files"}</h1>
        {activeShare && !activeShare.writable && <p className="muted">Read-only</p>}
      </header>

      {!activeShareId ? (
        <div className="empty-state">
          No shares configured. Open Settings to add one.
        </div>
      ) : (
        <>
          <div className="toolbar">
            {canMutate && (
              <>
                <button
                  type="button"
                  className="tool"
                  disabled={busy}
                  onClick={() => fileInputRef.current?.click()}
                >
                  <Icon name="upload" size={18} />
                  Upload
                </button>
                <input
                  ref={fileInputRef}
                  type="file"
                  className="sr-only"
                  multiple
                  onChange={(ev) => void onUploadChange(ev.target.files)}
                />
                <button
                  type="button"
                  className="tool"
                  disabled={busy}
                  onClick={() => {
                    setNewFolderOpen((v) => !v);
                    setNewFolderName("");
                  }}
                >
                  <Icon name="folder" size={18} />
                  New folder
                </button>
              </>
            )}
            <div className="view-toggle">
              <button
                type="button"
                className={view === "grid" ? "active" : ""}
                onClick={() => setView("grid")}
              >
                Grid
              </button>
              <button
                type="button"
                className={view === "list" ? "active" : ""}
                onClick={() => setView("list")}
              >
                List
              </button>
            </div>
          </div>

          {uploadLabel && <p className="progress-text">{uploadLabel}</p>}
          {actionError && <p className="error">{actionError}</p>}
          {listError && <p className="error">{listError}</p>}

          {newFolderOpen && canMutate && (
            <form
              className="inline-form"
              onSubmit={(e) => void submitNewFolder(e)}
            >
              <div className="field">
                <label htmlFor="new-folder-name">Folder name</label>
                <input
                  id="new-folder-name"
                  type="text"
                  value={newFolderName}
                  onChange={(ev) => setNewFolderName(ev.target.value)}
                  autoFocus
                />
              </div>
              <button type="submit" className="primary" disabled={busy}>
                Create
              </button>
              <button
                type="button"
                className="ghost"
                onClick={() => setNewFolderOpen(false)}
              >
                Cancel
              </button>
            </form>
          )}

          <nav className="crumbs" aria-label="Folder">
            <button
              type="button"
              className={dirPath ? "crumb" : "crumb current"}
              onClick={() => navigateBreadcrumb(-1)}
            >
              {activeShare?.name ?? "Files"}
            </button>
            {breadcrumbParts.map((part, i) => (
              <span key={`${part}-${i}`} className="crumb-step">
                <span className="crumb-chevron" aria-hidden="true">
                  ›
                </span>
                <button
                  type="button"
                  className={i === breadcrumbParts.length - 1 ? "crumb current" : "crumb"}
                  onClick={() => navigateBreadcrumb(i)}
                >
                  {part}
                </button>
              </span>
            ))}
          </nav>

          {activeShare && !activeShare.online ? (
            <div className="offline-banner">
              This share is offline. Its disk path is missing or unreachable.
              File uploads and changes are disabled until the disk is available
              again.
            </div>
          ) : loading ? (
            <p className="muted">Loading…</p>
          ) : entries.length === 0 ? (
            <div className="empty-state">This folder is empty.</div>
          ) : view === "grid" ? (
            <div className="file-grid">
              {entries.map((entry) => (
                <div
                  key={entry.path}
                  className={`file-grid-item${entry.is_dir ? " dir" : ""}`}
                >
                  <div
                    className="file-preview"
                    onClick={() => openEntry(entry)}
                    onKeyDown={(ev) => {
                      if (ev.key === "Enter" || ev.key === " ") {
                        ev.preventDefault();
                        openEntry(entry);
                      }
                    }}
                    role="button"
                    tabIndex={0}
                  >
                    {activeShareId != null && (
                      <FileFace shareId={activeShareId} entry={entry} />
                    )}
                  </div>
                  <div className="file-card-foot">
                    <div className="file-card-copy">
                      {renamingPath === entry.path ? (
                        <div className="rename-inline">
                          <input
                            type="text"
                            value={renameValue}
                            onChange={(ev) => setRenameValue(ev.target.value)}
                            onKeyDown={(ev) => {
                              if (ev.key === "Enter") void commitRename(entry);
                              if (ev.key === "Escape") setRenamingPath(null);
                            }}
                          />
                          <button type="button" onClick={() => void commitRename(entry)}>
                            Save
                          </button>
                        </div>
                      ) : (
                        <>
                          <div className="name">{entry.name}</div>
                          <p className="meta">
                            {entry.is_dir ? "Folder" : formatBytes(entry.size)}
                          </p>
                        </>
                      )}
                    </div>
                    {renderMenu(entry)}
                  </div>
                </div>
              ))}
            </div>
          ) : (
            <table className="file-table">
              <thead>
                <tr>
                  <th>Name</th>
                  <th>Size</th>
                  <th>Modified</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {entries.map((entry) => (
                  <tr
                    key={entry.path}
                    className={entry.is_dir ? "dir-row" : undefined}
                    onClick={() => entry.is_dir && openDir(entry)}
                  >
                    <td>
                      <div className="file-row-name">
                        {activeShareId != null && renamingPath !== entry.path && (
                          <FileFace shareId={activeShareId} entry={entry} small />
                        )}
                        <div>
                      {renamingPath === entry.path ? (
                        <div
                          className="rename-inline"
                          onClick={(ev) => ev.stopPropagation()}
                        >
                          <input
                            type="text"
                            value={renameValue}
                            onChange={(ev) => setRenameValue(ev.target.value)}
                            onKeyDown={(ev) => {
                              if (ev.key === "Enter") void commitRename(entry);
                              if (ev.key === "Escape") setRenamingPath(null);
                            }}
                          />
                          <button
                            type="button"
                            onClick={() => void commitRename(entry)}
                          >
                            Save
                          </button>
                          <button
                            type="button"
                            className="ghost"
                            onClick={() => setRenamingPath(null)}
                          >
                            Cancel
                          </button>
                        </div>
                      ) : (
                        <button type="button" className="name-button" onClick={() => openEntry(entry)}>
                          {entry.name}
                        </button>
                      )}
                        </div>
                      </div>
                    </td>
                    <td>{entry.is_dir ? "—" : formatBytes(entry.size)}</td>
                    <td>
                      {entry.is_dir ? "—" : formatDate(entry.modified_at)}
                    </td>
                    <td onClick={(ev) => ev.stopPropagation()}>
                      {renderMenu(entry)}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}

        </>
      )}

      {openFile && activeShareId != null && (
        <div className="lightbox" role="dialog" aria-label={openFile.name}>
          <button type="button" className="lightbox-close" onClick={() => setOpenFile(null)}>
            Close
          </button>
          {fileKind(openFile.name) === "video" ? (
            <video src={mediaUrl(activeShareId, openFile.path)} controls autoPlay />
          ) : (
            <img src={mediaUrl(activeShareId, openFile.path)} alt={openFile.name} />
          )}
          <p className="lightbox-name">{openFile.name}</p>
        </div>
      )}

      <div className="footer-actions">
        <button type="button" className="ghost" onClick={() => void handleLogout()}>
          Sign out
        </button>
      </div>
    </AppShell>
  );
}