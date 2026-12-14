import { useEffect, useMemo, useState } from "react";
import { ApiException, getBackupLibrary, getShares, postLogout } from "../api";
import { AppShell } from "../components/AppShell";
import type { BackupAsset, Share } from "../types";
import {
  calendarKey,
  formatBytes,
  formatCalendarDate,
  isImageFilename,
  navigate,
} from "../utils";

type Props = {
  onLogout: () => void;
};

export function Library({ onLogout }: Props) {
  const [shares, setShares] = useState<Share[]>([]);
  const [items, setItems] = useState<BackupAsset[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");

  useEffect(() => {
    let cancelled = false;
    (async () => {
      try {
        const [shareList, library] = await Promise.all([
          getShares(),
          getBackupLibrary(),
        ]);
        if (cancelled) return;
        setShares(shareList);
        setItems(library.items);
      } catch (err) {
        if (!cancelled) {
          setError(
            err instanceof ApiException ? err.message : "Could not load library.",
          );
        }
      } finally {
        if (!cancelled) setLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  const dayGroups = useMemo(() => {
    const map = new Map<string, BackupAsset[]>();
    for (const item of items) {
      const key = calendarKey(item.taken_at);
      const list = map.get(key);
      if (list) list.push(item);
      else map.set(key, [item]);
    }
    const keys = [...map.keys()].sort((a, b) => b.localeCompare(a));
    return keys.map((key) => ({
      key,
      heading: formatCalendarDate(map.get(key)![0].taken_at),
      items: map.get(key)!,
    }));
  }, [items]);

  function onSelectShare(id: number) {
    navigate(`/files?share=${id}`);
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  return (
    <AppShell
      shares={shares}
      onSelectShare={onSelectShare}
      currentPath="/library"
    >
      <header className="page-header">
        <h1>Photo library</h1>
        <p className="muted" style={{ margin: 0 }}>
          Backed-up photos and videos from your devices.
        </p>
      </header>

      {error && <p className="error">{error}</p>}
      {loading ? (
        <p className="muted">Loading…</p>
      ) : items.length === 0 ? (
        <div className="empty-state">
          No backed-up photos yet. Configure backup in Settings and upload from
          your phone app.
        </div>
      ) : (
        dayGroups.map((day) => (
          <section key={day.key} className="library-day">
            <h2>{day.heading}</h2>
            <div className="library-items">
              {day.items.map((item) => (
                <article
                  key={`${item.device_id}-${item.asset_id}`}
                  className="library-item"
                >
                  <div className="library-thumb" aria-hidden>
                    {isImageFilename(item.filename) ? "Photo" : item.filename}
                  </div>
                  <div className="info">
                    <p className="filename">{item.filename}</p>
                    <p
                      className="muted"
                      style={{ fontSize: "0.88rem", margin: 0 }}
                    >
                      {item.device_name} · {formatBytes(item.size)}
                    </p>
                    <p
                      className="muted"
                      style={{ fontSize: "0.82rem", margin: "0.25rem 0 0" }}
                    >
                      {item.relative_path}
                    </p>
                  </div>
                </article>
              ))}
            </div>
          </section>
        ))
      )}

      <div className="footer-actions">
        <button type="button" className="ghost" onClick={() => void handleLogout()}>
          Sign out
        </button>
      </div>
    </AppShell>
  );
}