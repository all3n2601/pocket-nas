import { FormEvent, useCallback, useEffect, useRef, useState } from "react";
import {
  addFavorite,
  ApiException,
  bulkDelete,
  createFileSnapshot,
  deleteFile,
  downloadUrl,
  downloadZipSelection,
  folderZipUrl,
  getCapabilities,
  getFolderMeta,
  getShareFiles,
  getShares,
  getTags,
  getTextPreview,
  mkdir,
  postLogout,
  removeFavorite,
  renameFile,
  tagItem,
  untagItem,
  uploadFile,
} from "../api";
import { Icon } from "../art/Icon";
import { EmptyFolder, FilesHeroArt, OfflineShare } from "../art/Illustrations";
import { AppShell } from "../components/AppShell";
import { NoSharesState } from "../components/NoSharesState";
import type { FileEntry, Share, Tag, TagSummary } from "../types";
import { isImageFilename, formatBytes, formatDate, navigate } from "../utils";
import { Skeleton } from "../ui/Skeleton";
import { FileThumb } from "./files/FileThumb";
import {
  isConvertibleVideoFilename,
  isVideoFilename,
  mediaUrl,
  readView,
  saveView,
  videoPlaybackUrls,
  type ViewMode,
} from "./files/helpers";
import { Lightbox } from "./files/Lightbox";
import { UploadTray, type UploadItem } from "./files/UploadTray";
import "./files/files.css";

type Props = {
  onLogout: () => void;
};

function readPathFromUrl(): string {
  return new URLSearchParams(window.location.search).get("path") ?? "";
}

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
  const [view, setView] = useState<ViewMode>(readView);
  const [openFile, setOpenFile] = useState<FileEntry | null>(null);
  const [openKind, setOpenKind] = useState<"image" | "video" | "audio" | "text">("image");
  const [openText, setOpenText] = useState("");
  const [videoTranscoding, setVideoTranscoding] = useState(false);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [notice, setNotice] = useState("");
  const [menuPath, setMenuPath] = useState<string | null>(null);
  const [menuConfirm, setMenuConfirm] = useState(false);
  const [loading, setLoading] = useState(true);
  const [listError, setListError] = useState("");
  const [actionError, setActionError] = useState("");
  const [busy, setBusy] = useState(false);
  const [uploads, setUploads] = useState<UploadItem[]>([]);
  const [newFolderOpen, setNewFolderOpen] = useState(false);
  const [newFolderName, setNewFolderName] = useState("");
  const [renamingPath, setRenamingPath] = useState<string | null>(null);
  const [renameValue, setRenameValue] = useState("");
  const [confirmDelete, setConfirmDelete] = useState<FileEntry | null>(null);
  const [favorites, setFavorites] = useState<Set<string>>(new Set());
  const [itemTags, setItemTags] = useState<Record<string, TagSummary[]>>({});
  const [allTags, setAllTags] = useState<Tag[]>([]);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const metaRequestRef = useRef(0);

  const activeShare = shares.find((s) => s.id === activeShareId) ?? null;
  const canMutate =
    activeShare?.online === true && activeShare?.writable === true;

  const loadDirectory = useCallback(async (shareId: number, path: string): Promise<boolean> => {
    setListError("");
    setNotice("");
    setSelected(new Set());
    setLoading(true);
    const reqId = ++metaRequestRef.current;
    try {
      const data = await getShareFiles(shareId, path);
      if (reqId !== metaRequestRef.current) return false;
      setDirPath(data.path);
      setEntries(data.entries);
      void Promise.all([getFolderMeta(shareId, data.path), getTags()])
        .then(([meta, tags]) => {
          if (reqId !== metaRequestRef.current) return;
          setFavorites(new Set(meta?.favorites ?? []));
          setItemTags(meta?.item_tags ?? {});
          setAllTags(tags ?? []);
        })
        .catch(() => {
          // Non-critical metadata: ignore so browsing still works if unavailable.
        });
      return true;
    } catch (err) {
      if (reqId !== metaRequestRef.current) return false;
      setEntries([]);
      setListError(
        err instanceof ApiException ? err.message : "Could not load files.",
      );
      return false;
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    let cancelled = false;
    void getCapabilities()
      .then((caps) => {
        if (!cancelled) setVideoTranscoding(caps?.video_transcoding === true);
      })
      .catch(() => {
        if (!cancelled) setVideoTranscoding(false);
      });
    (async () => {
      try {
        const list = await getShares();
        if (cancelled) return;
        setShares(list);
        const fromUrl = readShareIdFromUrl();
        const startPath = readPathFromUrl();
        const pick =
          list.find((s) => s.id === fromUrl)?.id ?? list[0]?.id ?? null;
        setActiveShareId(pick);
        if (pick != null) {
          setShareInUrl(pick);
          // A folder named in the address (from search) opens directly; a stale one falls back to the root.
          const opened = await loadDirectory(pick, startPath);
          if (!opened && startPath) await loadDirectory(pick, "");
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
      if (isImageFilename(entry.name)) {
        setOpenKind("image");
        setOpenFile(entry);
        return;
      }
      if (isVideoFilename(entry.name)) {
        if (isConvertibleVideoFilename(entry.name) && !videoTranscoding) {
          if (activeShareId != null) window.location.assign(downloadUrl(activeShareId, entry.path));
          return;
        }
        setOpenKind("video");
        setOpenFile(entry);
        return;
      }
      if (/\.(mp3|m4a|wav|flac|ogg|aac)$/i.test(entry.name)) {
        setOpenKind("audio");
        setOpenFile(entry);
        return;
      }
      if (activeShareId != null && /\.(txt|md|json|csv|log|rs|ts|tsx|js|jsx|py|toml|ya?ml|css|html|xml|sh|ini|cfg)$/i.test(entry.name)) {
        void getTextPreview(activeShareId, entry.path)
          .then((res) => {
            setOpenText(res.content + (res.truncated ? "\n\n… (truncated preview)" : ""));
            setOpenKind("text");
            setOpenFile(entry);
          })
          .catch(() => {
            window.location.assign(downloadUrl(activeShareId, entry.path));
          });
        return;
      }
      if (activeShareId != null) {
        window.location.assign(downloadUrl(activeShareId, entry.path));
      }
    },
    [activeShareId, openDir, videoTranscoding],
  );

  function toggleSelect(path: string) {
    setSelected((cur) => {
      const next = new Set(cur);
      if (next.has(path)) next.delete(path);
      else next.add(path);
      return next;
    });
  }

  async function onBulkDelete() {
    if (activeShareId == null || selected.size === 0 || !canMutate) return;
    setBusy(true);
    setActionError("");
    setNotice("");
    try {
      const res = await bulkDelete(activeShareId, [...selected]);
      setSelected(new Set());
      setNotice(`Moved ${res.trashed} ${res.trashed === 1 ? "item" : "items"} to trash.`);
      await loadDirectory(activeShareId, dirPath);
    } catch (err) {
      setActionError(err instanceof ApiException ? err.message : "Bulk delete failed.");
    } finally {
      setBusy(false);
    }
  }

  async function onBulkZip() {
    if (activeShareId == null || selected.size === 0) return;
    setBusy(true);
    setActionError("");
    try {
      await downloadZipSelection(activeShareId, [...selected], activeShare?.name ?? "pocket-nas-files");
    } catch (err) {
      setActionError(err instanceof ApiException ? err.message : "Zip download failed.");
    } finally {
      setBusy(false);
    }
  }

  async function onSnapshot(entry: FileEntry) {
    if (activeShareId == null || entry.is_dir) return;
    setMenuPath(null);
    setActionError("");
    setNotice("");
    try {
      await createFileSnapshot(activeShareId, entry.path, "Manual snapshot");
      setNotice(`Saved snapshot of ${entry.name}.`);
    } catch (err) {
      setActionError(err instanceof ApiException ? err.message : "Could not save snapshot.");
    }
  }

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
    const batch = Array.from(files);
    const stamp = Date.now();
    const items: UploadItem[] = batch.map((f, i) => ({ id: stamp + i, name: f.name, state: "queued" }));
    setUploads(items);
    const mark = (id: number, state: UploadItem["state"]) =>
      setUploads((cur) => cur.map((u) => (u.id === id ? { ...u, state } : u)));
    try {
      for (let i = 0; i < batch.length; i++) {
        mark(items[i].id, "uploading");
        try {
          await uploadFile(activeShareId, dirPath, batch[i]);
        } catch (err) {
          mark(items[i].id, "error");
          throw err;
        }
        mark(items[i].id, "done");
      }
      await loadDirectory(activeShareId, dirPath);
    } catch (err) {
      setUploads((cur) => cur.map((u) => (u.state === "queued" ? { ...u, state: "skipped" } : u)));
      setActionError(err instanceof ApiException ? err.message : "Upload failed.");
    } finally {
      setBusy(false);
      if (fileInputRef.current) fileInputRef.current.value = "";
    }
  }

  useEffect(() => {
    if (uploads.length === 0 || uploads.some((u) => u.state === "queued" || u.state === "uploading")) return;
    const t = window.setTimeout(() => setUploads([]), 3500);
    return () => window.clearTimeout(t);
  }, [uploads]);

  function changeView(next: ViewMode) {
    setView(next);
    saveView(next);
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
    function onKey(ev: KeyboardEvent) {
      if (ev.key === "Escape") {
        setMenuPath(null);
        setMenuConfirm(false);
      }
    }
    document.addEventListener("mousedown", close);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", close);
      document.removeEventListener("keydown", onKey);
    };
  }, [menuPath]);

  function toggleMenu(path: string) {
    setMenuConfirm(false);
    setMenuPath((current) => (current === path ? null : path));
  }

  async function toggleFavorite(entry: FileEntry) {
    if (activeShareId == null) return;
    const isFav = favorites.has(entry.path);
    setActionError("");
    setFavorites((cur) => {
      const next = new Set(cur);
      if (isFav) next.delete(entry.path);
      else next.add(entry.path);
      return next;
    });
    try {
      if (isFav) await removeFavorite(activeShareId, entry.path);
      else await addFavorite(activeShareId, entry.path);
    } catch (err) {
      setFavorites((cur) => {
        const next = new Set(cur);
        if (isFav) next.add(entry.path);
        else next.delete(entry.path);
        return next;
      });
      setActionError(err instanceof ApiException ? err.message : "Could not update favorite.");
    }
  }

  async function toggleTag(entry: FileEntry, tag: Tag) {
    if (activeShareId == null) return;
    const current = itemTags[entry.path] ?? [];
    const has = current.some((t) => t.id === tag.id);
    setActionError("");
    setItemTags((prev) => ({
      ...prev,
      [entry.path]: has
        ? current.filter((t) => t.id !== tag.id)
        : [...current, { id: tag.id, name: tag.name, color: tag.color }].sort((a, b) => a.name.localeCompare(b.name)),
    }));
    try {
      if (has) await untagItem(tag.id, activeShareId, entry.path);
      else await tagItem(tag.id, activeShareId, entry.path);
    } catch (err) {
      setItemTags((prev) => ({ ...prev, [entry.path]: current }));
      setActionError(err instanceof ApiException ? err.message : "Could not update tag.");
    }
  }

  function renderMenu(entry: FileEntry) {
    if (activeShareId == null) return null;
    const open = menuPath === entry.path;
    const isFav = favorites.has(entry.path);
    const attached = itemTags[entry.path] ?? [];
    return (
      <div className="more">
        <button
          type="button"
          className="more-btn"
          aria-label={`Actions for ${entry.name}`}
          aria-haspopup="menu"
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
                <button
                  type="button"
                  role="menuitem"
                  onClick={() => {
                    setMenuPath(null);
                    void toggleFavorite(entry);
                  }}
                >
                  <Icon name="star" size={16} />
                  {isFav ? "Unstar" : "Star"}
                </button>
                {allTags.length > 0 && (
                  <div className="more-tags" role="group" aria-label={`Tags for ${entry.name}`}>
                    <span className="more-tags-label">Tags</span>
                    <div className="more-tags-list">
                      {allTags.map((tag) => {
                        const on = attached.some((t) => t.id === tag.id);
                        return (
                          <button
                            key={tag.id}
                            type="button"
                            className={`more-tag-chip tag-${tag.color}${on ? " on" : ""}`}
                            aria-pressed={on}
                            onClick={() => void toggleTag(entry, tag)}
                          >
                            <span className={`tag-dot tag-${tag.color}`} aria-hidden="true" />
                            {tag.name}
                          </button>
                        );
                      })}
                    </div>
                  </div>
                )}
                {!entry.is_dir && (
                  <>
                    <a role="menuitem" href={downloadUrl(activeShareId, entry.path)} download>
                      <Icon name="download" size={16} />
                      Download
                    </a>
                    <button type="button" role="menuitem" onClick={() => void onSnapshot(entry)}>
                      <Icon name="shield" size={16} />
                      Save snapshot
                    </button>
                  </>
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

  const offline = activeShare !== null && !activeShare.online;
  const crumbs = breadcrumbParts;
  const openVideo =
    openFile && openKind === "video" && activeShareId != null
      ? videoPlaybackUrls(activeShareId, openFile.path, openFile.name, videoTranscoding)
      : null;

  function nameBlock(entry: FileEntry) {
    const isFav = favorites.has(entry.path);
    const attached = itemTags[entry.path] ?? [];
    return (
      <span className="file-name-wrap">
        <span className="trunc" title={entry.name}>
          {entry.name}
        </span>
        {isFav && (
          <span className="fav-mark" title="Starred" aria-label="Starred">
            <Icon name="star" size={13} />
          </span>
        )}
        {attached.length > 0 && (
          <span className="file-tag-dots" aria-hidden="true">
            {attached.slice(0, 3).map((tag) => (
              <span key={tag.id} className={`tag-dot tag-${tag.color}`} title={tag.name} />
            ))}
          </span>
        )}
      </span>
    );
  }

  function renameBox(entry: FileEntry) {
    return (
      <div className="rename-inline" onClick={(ev) => ev.stopPropagation()}>
        <input
          type="text"
          aria-label={`New name for ${entry.name}`}
          value={renameValue}
          autoFocus
          onChange={(ev) => setRenameValue(ev.target.value)}
          onKeyDown={(ev) => {
            if (ev.key === "Enter") void commitRename(entry);
            if (ev.key === "Escape") setRenamingPath(null);
          }}
        />
        <button type="button" onClick={() => void commitRename(entry)}>
          Save
        </button>
        <button type="button" className="ghost" onClick={() => setRenamingPath(null)}>
          Cancel
        </button>
      </div>
    );
  }

  return (
    <AppShell
      shares={shares}
      activeShareId={activeShareId ?? undefined}
      onSelectShare={onSelectShare}
      currentPath="/files"
      onLogout={() => void handleLogout()}
    >
      <header className="files-hero card reveal">
        <div className="files-hero-copy">
          <span className="eyebrow">
            <span className={`live-dot${offline ? " off" : ""}`} aria-hidden="true" />
            {offline ? "Share offline" : "File browser"}
          </span>
          <h1 className="trunc" title={dirPath ? crumbs[crumbs.length - 1] : activeShare?.name ?? "Files"}>
            {dirPath ? crumbs[crumbs.length - 1] : activeShare?.name ?? "Files"}
          </h1>
          <div className="files-hero-meta">
            {activeShare && (
              <span className="chip">
                {entries.length} {entries.length === 1 ? "item" : "items"}
              </span>
            )}
            {activeShare && !activeShare.writable && (
              <span className="chip">
                <Icon name="lock" size={12} /> Read-only
              </span>
            )}
          </div>
        </div>
        <div className="files-hero-art">
          <FilesHeroArt />
        </div>
      </header>

      {!activeShareId ? (
        loading ? (
          <div className="empty-state">
            <EmptyFolder />
            <p>Loading…</p>
            {listError && <p className="error">{listError}</p>}
          </div>
        ) : (
          <>
            <NoSharesState />
            {listError && <p className="error">{listError}</p>}
          </>
        )
      ) : (
        <>
          <div className="toolbar">
            <nav className="crumbs" aria-label="Folder">
              <button type="button" className={dirPath ? "crumb" : "crumb current"} onClick={() => navigateBreadcrumb(-1)}>
                {activeShare?.name ?? "Files"}
              </button>
              {crumbs.map((part, i) => (
                <span key={`${part}-${i}`} className="crumb-step">
                  <Icon name="chevron-right" size={14} />
                  <button
                    type="button"
                    className={i === crumbs.length - 1 ? "crumb current" : "crumb"}
                    onClick={() => navigateBreadcrumb(i)}
                  >
                    {part}
                  </button>
                </span>
              ))}
            </nav>
            <div className="toolbar-actions">
              {canMutate && (
                <>
                  <button type="button" className="tool" disabled={busy} onClick={() => fileInputRef.current?.click()}>
                    <Icon name="upload" size={18} />
                    Upload
                  </button>
                  <input
                    ref={fileInputRef}
                    type="file"
                    className="sr-only"
                    aria-label="Upload files"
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
                    <Icon name="plus" size={18} />
                    New folder
                  </button>
                </>
              )}
              <button type="button" className="tool" onClick={() => navigate("/housekeeping")}>
                <Icon name="disk" size={18} />
                Tidy up
              </button>
              <a className="tool tool-link" href={folderZipUrl(activeShareId, dirPath)} download>
                <Icon name="download" size={16} />
                ZIP
              </a>
              <button type="button" className="tool" onClick={() => navigate("/search")}>
                <Icon name="search" size={18} />
                Search
              </button>
              <button type="button" className="tool" onClick={() => navigate("/trash")}>
                <Icon name="trash" size={18} />
                Trash
              </button>
              <div className="view-toggle" role="group" aria-label="View">
                <button type="button" aria-pressed={view === "grid"} className={view === "grid" ? "active" : ""} onClick={() => changeView("grid")}>
                  <Icon name="grid" size={16} />
                  Grid
                </button>
                <button type="button" aria-pressed={view === "list"} className={view === "list" ? "active" : ""} onClick={() => changeView("list")}>
                  <Icon name="list" size={16} />
                  List
                </button>
              </div>
            </div>
          </div>

          {actionError && <p className="error" role="alert">{actionError}</p>}
          {notice && <p className="notice" role="status"><Icon name="check" size={15} /> {notice}</p>}
          {listError && !offline && <p className="error" role="alert">{listError}</p>}

          {newFolderOpen && canMutate && (
            <form className="inline-form" onSubmit={(e) => void submitNewFolder(e)}>
              <div className="field">
                <label htmlFor="new-folder-name">Folder name</label>
                <input id="new-folder-name" type="text" value={newFolderName} onChange={(ev) => setNewFolderName(ev.target.value)} autoFocus />
              </div>
              <button type="submit" className="primary" disabled={busy}>
                Create
              </button>
              <button type="button" className="ghost" onClick={() => setNewFolderOpen(false)}>
                Cancel
              </button>
            </form>
          )}

          {offline ? (
            <div className="empty-state offline-banner">
              <OfflineShare />
              <p>
                This share is offline. Its disk path is missing or unreachable. File uploads and changes are disabled until the disk is
                available again.
              </p>
            </div>
          ) : loading ? (
            <div className={view === "grid" ? "file-grid" : "file-skel-list"} aria-busy="true">
              {Array.from({ length: view === "grid" ? 8 : 6 }, (_, n) =>
                view === "grid" ? (
                  <div key={n} className="fcard">
                    <Skeleton width="100%" height="120px" radius="12px" />
                    <Skeleton width="70%" height="0.9rem" />
                  </div>
                ) : (
                  <Skeleton key={n} width="100%" height="44px" radius="12px" />
                ),
              )}
            </div>
          ) : entries.length === 0 && !listError ? (
            <div className="empty-state">
              <EmptyFolder />
              <p>This folder is empty.</p>
              <p className="small">
                {canMutate
                  ? "Use Upload to add files, or New folder to start organizing."
                  : "This share is read-only, so files can only be added on the disk itself."}
              </p>
            </div>
          ) : view === "grid" ? (
            <div className="file-grid">
              {entries.map((entry, i) => (
                <div key={entry.path} className={`fcard reveal${selected.has(entry.path) ? " is-selected" : ""}`} style={{ "--i": Math.min(i, 12), position: "relative" } as React.CSSProperties}>
                  <input
                    type="checkbox"
                    className="fcard-check"
                    aria-label={`Select ${entry.name}`}
                    checked={selected.has(entry.path)}
                    onChange={() => toggleSelect(entry.path)}
                  />
                  <div
                    className="fcard-preview"
                    onClick={() => openEntry(entry)}
                    onKeyDown={(ev) => {
                      if (ev.key === "Enter" || ev.key === " ") {
                        ev.preventDefault();
                        openEntry(entry);
                      }
                    }}
                    role="button"
                    aria-label={entry.name}
                    tabIndex={0}
                  >
                    {activeShareId != null && <FileThumb shareId={activeShareId} entry={entry} size={56} box={200} />}
                  </div>
                  <div className="fcard-foot">
                    <div className="fcard-copy">
                      {renamingPath === entry.path ? (
                        renameBox(entry)
                      ) : (
                        <>
                          <div className="name">{nameBlock(entry)}</div>
                          <p className="meta">{entry.is_dir ? "Folder" : formatBytes(entry.size)}</p>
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
                  <tr key={entry.path} className={`${entry.is_dir ? "dir-row" : ""}${selected.has(entry.path) ? " is-selected" : ""}`}>
                    <td>
                      <div className="file-row-name">
                        <input
                          type="checkbox"
                          className="bulk-check"
                          aria-label={`Select ${entry.name}`}
                          checked={selected.has(entry.path)}
                          onChange={() => toggleSelect(entry.path)}
                        />
                        {activeShareId != null && renamingPath !== entry.path && <FileThumb shareId={activeShareId} entry={entry} size={28} />}
                        {renamingPath === entry.path ? (
                          renameBox(entry)
                        ) : (
                          <button type="button" className="name-button" onClick={() => openEntry(entry)}>
                            {nameBlock(entry)}
                          </button>
                        )}
                      </div>
                    </td>
                    <td className="num">{entry.is_dir ? "—" : formatBytes(entry.size)}</td>
                    <td className="num">{entry.is_dir ? "—" : formatDate(entry.modified_at)}</td>
                    <td>{renderMenu(entry)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </>
      )}

      <UploadTray items={uploads} />

      {selected.size > 0 && activeShareId != null && (
        <div className="bulk-bar" role="region" aria-label="Selected files">
          <strong>{selected.size} selected</strong>
          <div className="bulk-actions">
            <button type="button" disabled={busy} onClick={() => void onBulkZip()}>
              <Icon name="download" size={15} />
              Download ZIP
            </button>
            {canMutate && (
              <button type="button" className="danger" disabled={busy} onClick={() => void onBulkDelete()}>
                <Icon name="trash" size={15} />
                Delete to trash
              </button>
            )}
            <button type="button" className="ghost" onClick={() => setSelected(new Set())}>
              Clear
            </button>
          </div>
        </div>
      )}

      {openFile && activeShareId != null && (
        <Lightbox
          name={openFile.name}
          src={openVideo?.src ?? mediaUrl(activeShareId, openFile.path)}
          fallbackSrc={openVideo?.fallbackSrc}
          convert={videoTranscoding ? { shareId: activeShareId, path: openFile.path } : undefined}
          startsConverting={
            openKind === "video" &&
            videoTranscoding &&
            isConvertibleVideoFilename(openFile.name)
          }
          downloadHref={downloadUrl(activeShareId, openFile.path)}
          kind={openKind}
          textContent={openText}
          onClose={() => setOpenFile(null)}
        />
      )}
    </AppShell>
  );
}
