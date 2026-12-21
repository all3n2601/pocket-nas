import { useEffect, useMemo, useState } from "react";
import { ApiException, downloadUrl, getBackupLibrary, getBackupSettings, getShares, postLogout } from "../api";
import { FileIcon } from "../art/FileIcon";
import { EmptyPhotos } from "../art/Illustrations";
import { AppShell } from "../components/AppShell";
import { fileKind } from "../fileKind";
import { Skeleton } from "../ui/Skeleton";
import type { BackupAsset, FileEntry, Share } from "../types";
import { calendarKey, formatBytes, formatCalendarDate, isImageFilename, navigate } from "../utils";
import { FileThumb } from "./files/FileThumb";
import { isVideoFilename, mediaUrl } from "./files/helpers";
import { Lightbox } from "./files/Lightbox";
import "./library.css";

type Props = {
  onLogout: () => void;
};

function toEntry(item: BackupAsset): FileEntry {
  return {
    name: item.filename,
    path: item.relative_path,
    is_dir: false,
    size: item.size,
    modified_at: item.taken_at,
  };
}

export function Library({ onLogout }: Props) {
  const [shares, setShares] = useState<Share[]>([]);
  const [items, setItems] = useState<BackupAsset[]>([]);
  const [backupShareId, setBackupShareId] = useState<number | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [open, setOpen] = useState<BackupAsset | null>(null);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      try {
        const [shareList, library, backup] = await Promise.all([
          getShares(),
          getBackupLibrary(),
          getBackupSettings().catch(() => null),
        ]);
        if (cancelled) return;
        setShares(shareList);
        setItems(library.items);
        setBackupShareId(backup?.share_id ?? null);
      } catch (err) {
        if (!cancelled) {
          setError(err instanceof ApiException ? err.message : "Could not load library.");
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

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  function tile(item: BackupAsset) {
    const viewable = isImageFilename(item.filename) || isVideoFilename(item.filename);
    const face =
      backupShareId !== null ? (
        <FileThumb shareId={backupShareId} entry={toEntry(item)} size={48} />
      ) : (
        <FileIcon kind={fileKind(item.filename, false)} size={48} />
      );
    const caption = (
      <span className="lib-cap">
        <span className="trunc" title={item.filename}>
          {item.filename}
        </span>
        <span className="small num">
          {item.device_name} · {formatBytes(item.size)}
        </span>
      </span>
    );
    if (!viewable || backupShareId === null) {
      return (
        <div className="lib-tile">
          <span className="lib-face">{face}</span>
          {caption}
        </div>
      );
    }
    return (
      <button type="button" className="lib-tile pressable" aria-label={`Open ${item.filename}`} onClick={() => setOpen(item)}>
        <span className="lib-face">{face}</span>
        {caption}
      </button>
    );
  }

  return (
    <AppShell
      shares={shares}
      onSelectShare={(id) => navigate(`/files?share=${id}`)}
      currentPath="/library"
      onLogout={() => void handleLogout()}
    >
      <header className="page-header reveal">
        <span className="eyebrow">Gallery</span>
        <h1>Photos</h1>
        <p className="muted">Backed-up photos and videos from your devices.</p>
      </header>

      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
      {loading ? (
        <div className="lib-grid" aria-busy="true">
          {Array.from({ length: 12 }, (_, n) => (
            <Skeleton key={n} width="100%" height="100%" radius="14px" className="lib-skel" />
          ))}
        </div>
      ) : items.length === 0 && !error ? (
        <div className="empty-state">
          <EmptyPhotos />
          <p>No backed-up photos yet. Configure backup in Settings and upload from your phone app.</p>
        </div>
      ) : (
        dayGroups.map((day) => (
          <section key={day.key} className="lib-day">
            <h2>{day.heading}</h2>
            <div className="lib-grid">
              {day.items.map((item) => (
                <div key={`${item.device_id}-${item.asset_id}`} className="lib-cell">
                  {tile(item)}
                </div>
              ))}
            </div>
          </section>
        ))
      )}

      {open && backupShareId !== null && (
        <Lightbox
          name={open.filename}
          src={mediaUrl(backupShareId, open.relative_path)}
          downloadHref={downloadUrl(backupShareId, open.relative_path)}
          kind={isVideoFilename(open.filename) ? "video" : "image"}
          onClose={() => setOpen(null)}
        />
      )}
    </AppShell>
  );
}
