import { useCallback, useEffect, useState } from "react";
import { ApiException, deleteTrashItem, emptyTrash, getTrash, postLogout, restoreTrash } from "../api";
import { FileIcon } from "../art/FileIcon";
import { Icon } from "../art/Icon";
import { EmptyTrash } from "../art/Illustrations";
import { AppShell } from "../components/AppShell";
import { fileKind } from "../fileKind";
import { Skeleton } from "../ui/Skeleton";
import type { TrashItem } from "../types";
import { daysLeft, formatBytes, timeAgo } from "../utils";
import "./trash.css";

type Props = { onLogout: () => void };

function message(err: unknown, fallback: string): string {
  return err instanceof ApiException ? err.message : fallback;
}

function whereFrom(item: TrashItem): string {
  const slash = item.original_path.lastIndexOf("/");
  return slash > 0 ? `${item.share_name} / ${item.original_path.slice(0, slash)}` : item.share_name;
}

export function Trash({ onLogout }: Props) {
  const [items, setItems] = useState<TrashItem[] | null>(null);
  const [retention, setRetention] = useState(30);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [busy, setBusy] = useState(false);
  const [confirm, setConfirm] = useState<string | "all" | null>(null);

  const load = useCallback(async () => {
    try {
      const data = await getTrash();
      setItems(data.items);
      setRetention(data.retention_days);
    } catch (err) {
      setItems((cur) => cur ?? []);
      setError(message(err, "Could not load the trash."));
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  async function restore(item: TrashItem) {
    setError("");
    setNotice("");
    setConfirm(null);
    setBusy(true);
    try {
      const { path } = await restoreTrash(item.id);
      setItems((cur) => (cur ?? []).filter((i) => i.id !== item.id));
      setNotice(`Restored to ${path}`);
    } catch (err) {
      setError(message(err, "Could not restore that item."));
    } finally {
      setBusy(false);
    }
  }

  async function removeForever(item: TrashItem) {
    setError("");
    setNotice("");
    setBusy(true);
    try {
      await deleteTrashItem(item.id);
      setItems((cur) => (cur ?? []).filter((i) => i.id !== item.id));
      setConfirm(null);
    } catch (err) {
      setError(message(err, "Could not delete that item."));
    } finally {
      setBusy(false);
    }
  }

  async function emptyAll() {
    setError("");
    setNotice("");
    setBusy(true);
    try {
      const count = await emptyTrash();
      setConfirm(null);
      setNotice(`Deleted ${count} ${count === 1 ? "item" : "items"} forever.`);
      await load();
    } catch (err) {
      setError(message(err, "Could not empty the trash."));
    } finally {
      setBusy(false);
    }
  }

  const count = items?.length ?? 0;

  return (
    <AppShell shares={[]} onSelectShare={() => {}} currentPath="/trash" onLogout={() => void handleLogout()}>
      <header className="page-header reveal tr-head">
        <div>
          <span className="eyebrow">Recovery</span>
          <h1>Trash</h1>
          <p className="muted">Items are deleted forever after {retention} days.</p>
        </div>
        {confirm === "all" ? (
          <div className="tr-confirm" role="group" aria-label="Confirm emptying the trash">
            <span>Delete everything in the trash forever?</span>
            <button type="button" className="danger" disabled={busy} onClick={() => void emptyAll()}>
              Yes, empty trash
            </button>
            <button type="button" className="ghost" onClick={() => setConfirm(null)}>
              Cancel
            </button>
          </div>
        ) : (
          <button type="button" className="danger" disabled={busy || count === 0} onClick={() => setConfirm("all")}>
            <Icon name="trash" size={16} /> Empty trash
          </button>
        )}
      </header>

      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
      {notice && (
        <p className="notice" role="status">
          <Icon name="check" size={16} /> {notice}
        </p>
      )}

      {items === null ? (
        <div className="tr-list card" aria-busy="true">
          {[0, 1, 2].map((n) => (
            <div key={n} className="tr-row">
              <Skeleton width="32px" height="32px" radius="8px" />
              <Skeleton width="45%" height="1rem" />
            </div>
          ))}
        </div>
      ) : items.length === 0 ? (
        <div className="empty-state">
          <EmptyTrash />
          <p>Trash is empty.</p>
          <p className="small">Deleted files wait here for 30 days, so you can bring them back.</p>
        </div>
      ) : (
        <ul className="tr-list card">
          {items.map((item) => (
            <li key={item.id} className="tr-row">
              <FileIcon kind={fileKind(item.name, item.is_dir)} size={32} />
              <span className="tr-copy">
                <strong className="trunc" title={item.name}>
                  {item.name}
                </strong>
                <span className="small muted trunc">{whereFrom(item)}</span>
                <span className="small muted num">
                  {formatBytes(item.size)} · Deleted {timeAgo(item.deleted_at)} · {daysLeft(item.expires_at)} days left
                </span>
              </span>
              {confirm === item.id ? (
                <span className="tr-actions" role="group" aria-label={`Confirm deleting ${item.name}`}>
                  <button type="button" className="danger" disabled={busy} onClick={() => void removeForever(item)}>
                    Yes, delete forever
                  </button>
                  <button type="button" className="ghost" onClick={() => setConfirm(null)}>
                    Cancel
                  </button>
                </span>
              ) : (
                <span className="tr-actions">
                  <button type="button" disabled={busy} aria-label={`Restore ${item.name}`} onClick={() => void restore(item)}>
                    <Icon name="undo" size={16} /> Restore
                  </button>
                  <button
                    type="button"
                    className="ghost danger"
                    disabled={busy}
                    aria-label={`Delete ${item.name} forever`}
                    onClick={() => setConfirm(item.id)}
                  >
                    <Icon name="trash" size={16} />
                  </button>
                </span>
              )}
            </li>
          ))}
        </ul>
      )}
    </AppShell>
  );
}
