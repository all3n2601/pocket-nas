import { FormEvent, useCallback, useEffect, useState } from "react";
import {
  ApiException,
  createTag,
  deleteTag,
  getFavorites,
  getShares,
  getTagItems,
  getTags,
  postLogout,
  removeFavorite,
  untagItem,
} from "../api";
import { FileIcon } from "../art/FileIcon";
import { Icon } from "../art/Icon";
import { EmptyFavorites } from "../art/Illustrations";
import { AppShell } from "../components/AppShell";
import { fileKind } from "../fileKind";
import { Skeleton } from "../ui/Skeleton";
import type { FavoriteItem, Share, Tag, TagColor } from "../types";
import { formatBytes, navigate, timeAgo } from "../utils";
import "./favorites.css";

type Props = { onLogout: () => void };

export const TAG_COLORS: { id: TagColor; label: string }[] = [
  { id: "cobalt", label: "Cobalt" },
  { id: "sky", label: "Sky" },
  { id: "violet", label: "Violet" },
  { id: "emerald", label: "Emerald" },
  { id: "rose", label: "Rose" },
  { id: "amber", label: "Amber" },
  { id: "slate", label: "Slate" },
];

function parentDir(path: string): string {
  const slash = path.lastIndexOf("/");
  return slash < 0 ? "" : path.slice(0, slash);
}

function openItem(item: FavoriteItem) {
  const dir = item.is_dir ? item.path : parentDir(item.path);
  const q = new URLSearchParams({ share: String(item.share_id) });
  if (dir) q.set("path", dir);
  navigate(`/files?${q}`);
}

export function Favorites({ onLogout }: Props) {
  const [shares, setShares] = useState<Share[]>([]);
  const [favorites, setFavorites] = useState<FavoriteItem[] | null>(null);
  const [tags, setTags] = useState<Tag[] | null>(null);
  const [activeTagId, setActiveTagId] = useState<number | null>(null);
  const [tagItems, setTagItems] = useState<FavoriteItem[] | null>(null);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [newName, setNewName] = useState("");
  const [newColor, setNewColor] = useState<TagColor>("cobalt");
  const [creating, setCreating] = useState(false);

  const loadAll = useCallback(async () => {
    try {
      const [s, f, t] = await Promise.all([getShares(), getFavorites(), getTags()]);
      setShares(s);
      setFavorites(f);
      setTags(t);
    } catch (err) {
      setFavorites((cur) => cur ?? []);
      setTags((cur) => cur ?? []);
      setError(err instanceof ApiException ? err.message : "Could not load favorites and tags.");
    }
  }, []);

  useEffect(() => {
    void loadAll();
  }, [loadAll]);

  useEffect(() => {
    if (activeTagId === null) {
      setTagItems(null);
      return;
    }
    let cancelled = false;
    setTagItems(null);
    getTagItems(activeTagId)
      .then((res) => {
        if (!cancelled) setTagItems(res.items);
      })
      .catch((err) => {
        if (!cancelled) {
          setTagItems([]);
          setError(err instanceof ApiException ? err.message : "Could not load tag items.");
        }
      });
    return () => {
      cancelled = true;
    };
  }, [activeTagId]);

  async function onCreateTag(event: FormEvent) {
    event.preventDefault();
    const trimmed = newName.trim();
    if (!trimmed) return;
    setError("");
    setNotice("");
    setCreating(true);
    try {
      const created = await createTag(trimmed, newColor);
      setTags((cur) => [...(cur ?? []), created].sort((a, b) => a.name.localeCompare(b.name)));
      setNewName("");
      setNotice(`Created tag "${created.name}".`);
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not create tag.");
    } finally {
      setCreating(false);
    }
  }

  async function onDeleteTag(tag: Tag) {
    setError("");
    setNotice("");
    try {
      await deleteTag(tag.id);
      setTags((cur) => (cur ?? []).filter((t) => t.id !== tag.id));
      if (activeTagId === tag.id) setActiveTagId(null);
      setNotice(`Deleted tag "${tag.name}".`);
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not delete tag.");
    }
  }

  async function onUnstar(item: FavoriteItem) {
    setError("");
    try {
      await removeFavorite(item.share_id, item.path);
      setFavorites((cur) => (cur ?? []).filter((f) => !(f.share_id === item.share_id && f.path === item.path)));
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not remove favorite.");
    }
  }

  async function onUntag(item: FavoriteItem) {
    if (activeTagId === null) return;
    setError("");
    try {
      await untagItem(activeTagId, item.share_id, item.path);
      setTagItems((cur) => (cur ?? []).filter((i) => !(i.share_id === item.share_id && i.path === item.path)));
      setTags((cur) =>
        (cur ?? []).map((t) => (t.id === activeTagId ? { ...t, count: Math.max(0, t.count - 1) } : t)),
      );
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not remove tag.");
    }
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  const activeTag = tags?.find((t) => t.id === activeTagId) ?? null;
  const shown = activeTagId === null ? favorites : tagItems;

  return (
    <AppShell
      shares={shares}
      onSelectShare={(id) => navigate(`/files?share=${id}`)}
      currentPath="/favorites"
      onLogout={() => void handleLogout()}
    >
      <header className="st-hero reveal">
        <div>
          <span className="eyebrow">Organize</span>
          <h1>Favorites &amp; tags</h1>
          <p className="muted">Star important files and group items across shares with color-coded tags.</p>
        </div>
        <div className="st-hero-meta">
          <span className="chip">{favorites?.length ?? 0} starred</span>
          <span className="chip">{tags?.length ?? 0} tags</span>
        </div>
      </header>

      {error && (
        <p className="st-banner error" role="alert">
          <Icon name="warning" size={16} />
          <span>{error}</span>
        </p>
      )}
      {notice && (
        <p className="st-banner notice" role="status">
          <Icon name="check" size={16} />
          <span>{notice}</span>
        </p>
      )}

      <div className="fv-layout">
        <aside className="fv-sidebar card">
          <div className="fv-filter-list">
            <button
              type="button"
              className={`fv-filter-btn${activeTagId === null ? " on" : ""}`}
              onClick={() => setActiveTagId(null)}
            >
              <Icon name="star" size={17} />
              <span>Starred</span>
              <span className="fv-count num">{favorites?.length ?? 0}</span>
            </button>
          </div>

          <p className="fv-side-label">Tags</p>
          {tags === null ? (
            <div className="stack">
              <Skeleton width="100%" height="34px" radius="10px" />
              <Skeleton width="80%" height="34px" radius="10px" />
            </div>
          ) : tags.length === 0 ? (
            <p className="muted small fv-empty-tags">No tags yet. Create one below.</p>
          ) : (
            <ul className="fv-tag-list">
              {tags.map((tag) => (
                <li key={tag.id} className="fv-tag-row">
                  <button
                    type="button"
                    className={`fv-filter-btn${activeTagId === tag.id ? " on" : ""}`}
                    onClick={() => setActiveTagId(tag.id)}
                  >
                    <span className={`tag-dot tag-${tag.color}`} aria-hidden="true" />
                    <span className="trunc">{tag.name}</span>
                    <span className="fv-count num">{tag.count}</span>
                  </button>
                  <button
                    type="button"
                    className="ghost fv-tag-del"
                    aria-label={`Delete tag ${tag.name}`}
                    title={`Delete tag ${tag.name}`}
                    onClick={() => void onDeleteTag(tag)}
                  >
                    <Icon name="close" size={14} />
                  </button>
                </li>
              ))}
            </ul>
          )}

          <form className="fv-new-tag" onSubmit={(e) => void onCreateTag(e)}>
            <label htmlFor="new-tag-name">New tag</label>
            <input
              id="new-tag-name"
              type="text"
              placeholder="Taxes, Vacation…"
              value={newName}
              maxLength={40}
              onChange={(e) => setNewName(e.target.value)}
            />
            <div className="fv-swatches" role="group" aria-label="Tag color">
              {TAG_COLORS.map((c) => (
                <button
                  key={c.id}
                  type="button"
                  className={`fv-swatch tag-${c.id}${newColor === c.id ? " on" : ""}`}
                  aria-label={c.label}
                  aria-pressed={newColor === c.id}
                  onClick={() => setNewColor(c.id)}
                />
              ))}
            </div>
            <button type="submit" className="primary fv-create-btn" disabled={creating || !newName.trim()}>
              <Icon name="plus" size={15} />
              Create tag
            </button>
          </form>
        </aside>

        <section className="fv-content">
          <div className="fv-head">
            <h2>
              {activeTag ? (
                <>
                  <span className={`tag-dot tag-${activeTag.color}`} aria-hidden="true" />
                  {activeTag.name}
                </>
              ) : (
                <>
                  <Icon name="star" size={18} />
                  Starred items
                </>
              )}
            </h2>
            {shown && <span className="small muted num">{shown.length} {shown.length === 1 ? "item" : "items"}</span>}
          </div>

          {shown === null ? (
            <div className="card fv-list-card">
              {[0, 1, 2].map((n) => (
                <div key={n} className="fv-item-skel">
                  <Skeleton width="32px" height="32px" radius="8px" />
                  <Skeleton width="45%" height="1rem" />
                </div>
              ))}
            </div>
          ) : shown.length === 0 ? (
            <div className="empty-state card">
              <EmptyFavorites />
              <h3>{activeTag ? `No items tagged "${activeTag.name}"` : "No favorites yet"}</h3>
              <p>
                {activeTag
                  ? "Open any share in Files and apply this tag from the item menu."
                  : "Click the star on any file or folder in Files to pin it here for quick access."}
              </p>
              <button type="button" className="primary" onClick={() => navigate("/files")}>
                Browse files
              </button>
            </div>
          ) : (
            <ul className="fv-items card">
              {shown.map((item) => {
                const dir = parentDir(item.path);
                return (
                  <li key={`${item.share_id}:${item.path}`} className="fv-item">
                    <button type="button" className="fv-item-open" onClick={() => openItem(item)}>
                      <FileIcon kind={fileKind(item.name, item.is_dir)} size={30} />
                      <span className="fv-item-copy">
                        <strong className="trunc" title={item.name}>
                          {item.name}
                        </strong>
                        <span className="small muted trunc">
                          {dir ? `${item.share_name} / ${dir}` : item.share_name}
                        </span>
                      </span>
                      <span className="small muted num fv-item-meta">
                        {item.is_dir ? "Folder" : formatBytes(item.size)}
                        {item.modified_at ? ` · ${timeAgo(item.modified_at)}` : ""}
                      </span>
                    </button>
                    <button
                      type="button"
                      className="ghost fv-remove"
                      aria-label={activeTag ? `Remove tag from ${item.name}` : `Unstar ${item.name}`}
                      title={activeTag ? "Remove tag" : "Remove favorite"}
                      onClick={() => void (activeTag ? onUntag(item) : onUnstar(item))}
                    >
                      <Icon name="close" size={16} />
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
        </section>
      </div>
    </AppShell>
  );
}
