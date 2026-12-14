import { useEffect, useState } from "react";
import { getDisks, getShares, postLogout } from "../api";
import { AppShell } from "../components/AppShell";
import { Icon } from "../components/Icon";
import { StorageGlyph } from "../components/StorageGlyph";
import type { Disk, Share } from "../types";
import { formatBytes, navigate } from "../utils";

type Props = {
  onLogout: () => void;
};

export function Home({ onLogout }: Props) {
  const [shares, setShares] = useState<Share[]>([]);
  const [disks, setDisks] = useState<Disk[]>([]);

  useEffect(() => {
    getShares().then(setShares).catch(() => setShares([]));
    getDisks().then(setDisks).catch(() => setDisks([]));
  }, []);

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  return (
    <AppShell
      shares={shares}
      onSelectShare={(id) => navigate(`/files?share=${id}`)}
      currentPath="/home"
    >
      <header className="page-header">
        <h1>Home</h1>
        <p className="muted">Open an app, or check how full each disk is.</p>
      </header>

      <div className="app-grid">
        <button type="button" className="app-tile files" onClick={() => navigate("/files")}>
          <Icon name="folder" size={28} />
          <span>Files</span>
        </button>
        <button type="button" className="app-tile photos" onClick={() => navigate("/library")}>
          <Icon name="photo" size={28} />
          <span>Photos</span>
        </button>
        <button type="button" className="app-tile settings" onClick={() => navigate("/settings")}>
          <Icon name="settings" size={28} />
          <span>Settings</span>
        </button>
      </div>

      <section className="section">
        <h2>Storage</h2>
        <div className="storage-grid">
          {disks.map((disk, index) => {
            const used = Math.max(0, disk.total_bytes - disk.free_bytes);
            const pct = disk.total_bytes ? Math.min(100, (used / disk.total_bytes) * 100) : 0;
            return (
              <article key={disk.path} className="storage-card" style={{ animationDelay: `${index * 70}ms` }}>
                <StorageGlyph kind={disk.kind} usedPercent={pct} />
                <div className="storage-copy">
                  <div className="disk-head">
                    <strong>{disk.name}</strong>
                    <span className="kind-tag">{disk.kind}</span>
                  </div>
                  <p className="muted">{disk.path}</p>
                  <div
                    className="meter"
                    role="meter"
                    aria-label={`${disk.name} used space`}
                    aria-valuemin={0}
                    aria-valuemax={disk.total_bytes}
                    aria-valuenow={used}
                  >
                    <span style={{ width: `${pct}%` }} />
                  </div>
                  <p className="muted free-line">{formatBytes(disk.free_bytes)} free of {formatBytes(disk.total_bytes)}</p>
                </div>
              </article>
            );
          })}
        </div>
      </section>

      <div className="footer-actions">
        <button type="button" className="ghost" onClick={() => void handleLogout()}>
          Sign out
        </button>
      </div>
    </AppShell>
  );
}
