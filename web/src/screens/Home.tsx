import { useEffect, useState } from "react";
import { getDisks, getShares, postLogout } from "../api";
import { Icon, type IconName } from "../art/Icon";
import { StorageRing } from "../art/StorageRing";
import { AppShell } from "../components/AppShell";
import { NoSharesState } from "../components/NoSharesState";
import { Skeleton } from "../ui/Skeleton";
import type { Disk, Share } from "../types";
import { formatBytes, navigate } from "../utils";
import "./home.css";

type Props = {
  onLogout: () => void;
};

export function greeting(hour: number): string {
  if (hour >= 18) return "Good evening";
  if (hour >= 12) return "Good afternoon";
  return "Good morning";
}

const TILES: { href: string; label: string; hint: string; icon: IconName }[] = [
  { href: "/files", label: "Files", hint: "Browse & upload to shares", icon: "folder" },
  { href: "/library", label: "Photos", hint: "Backed-up camera timeline", icon: "photo" },
  { href: "/settings", label: "Settings", hint: "Shares, backup & devices", icon: "settings" },
];

export function Home({ onLogout }: Props) {
  const [shares, setShares] = useState<Share[]>([]);
  const [disks, setDisks] = useState<Disk[] | null>(null);
  const [diskError, setDiskError] = useState(false);
  const [sharesLoaded, setSharesLoaded] = useState(false);

  useEffect(() => {
    getShares()
      .then((list) => {
        setShares(list);
        setSharesLoaded(true);
      })
      .catch(() => setShares([]));
    getDisks()
      .then(setDisks)
      .catch(() => {
        setDisks([]);
        setDiskError(true);
      });
  }, []);

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  const totalBytes = (disks ?? []).reduce((acc, d) => acc + Math.max(0, d.total_bytes), 0);
  const freeBytes = (disks ?? []).reduce((acc, d) => acc + Math.max(0, d.free_bytes), 0);
  const onlineDisks = (disks ?? []).filter((d) => d.online).length;
  const onlineShares = shares.filter((s) => s.online).length;

  return (
    <AppShell
      shares={shares}
      onSelectShare={(id) => navigate(`/files?share=${id}`)}
      currentPath="/home"
      onLogout={() => void handleLogout()}
    >
      <section className="home-hero card reveal" style={{ "--i": 0 } as React.CSSProperties}>
        <svg className="home-hero-grid" viewBox="0 0 420 180" fill="none" aria-hidden="true">
          <defs>
            <linearGradient id="hero-line" x1="0" y1="0" x2="1" y2="1">
              <stop offset="0" stopColor="var(--accent)" stopOpacity="0.28" />
              <stop offset="1" stopColor="var(--accent-2)" stopOpacity="0" />
            </linearGradient>
          </defs>
          <path d="M20 160 L140 60 L260 110 L400 18" stroke="url(#hero-line)" strokeWidth="1.5" />
          <path d="M60 175 L190 90 L310 135 L415 55" stroke="url(#hero-line)" strokeWidth="1" strokeDasharray="4 5" />
          <circle cx="140" cy="60" r="3.5" fill="var(--accent)" fillOpacity="0.55" />
          <circle cx="260" cy="110" r="4" fill="var(--accent-2)" fillOpacity="0.5" />
          <circle cx="400" cy="18" r="3" fill="var(--accent)" fillOpacity="0.4" />
        </svg>
        <div className="home-hero-copy">
          <span className="eyebrow">
            <span className="live-dot" aria-hidden="true" />
            Home server online
          </span>
          <h1>{greeting(new Date().getHours())}</h1>
          <p className="muted">Your private local storage — fast, quiet, and under your roof.</p>
          <div className="home-hero-actions">
            <button type="button" className="primary" onClick={() => navigate("/files")}>
              <Icon name="folder" size={17} />
              Open files
            </button>
            <button type="button" className="home-search-btn" onClick={() => navigate("/search")}>
              <Icon name="search" size={16} />
              Search vault
              <span className="kbd" aria-hidden="true">⌘K</span>
            </button>
          </div>
        </div>
        <div className="home-stats">
          <div className="home-stat">
            <span className="home-stat-label">Free space</span>
            <strong className="num">{disks === null ? "—" : formatBytes(freeBytes)}</strong>
            <span className="small muted num">{disks === null ? "Scanning…" : `of ${formatBytes(totalBytes)}`}</span>
          </div>
          <div className="home-stat">
            <span className="home-stat-label">Disks</span>
            <strong className="num">{disks === null ? "—" : `${onlineDisks}/${disks.length}`}</strong>
            <span className="small muted">Online</span>
          </div>
          <div className="home-stat">
            <span className="home-stat-label">Shares</span>
            <strong className="num">{shares.length}</strong>
            <span className="small muted">{onlineShares} active</span>
          </div>
        </div>
      </section>

      {sharesLoaded && shares.length === 0 && <NoSharesState />}

      <div className="home-tiles">
        {TILES.map((tile, i) => (
          <button
            key={tile.href}
            type="button"
            className="home-tile pressable reveal"
            style={{ "--i": i + 1 } as React.CSSProperties}
            onClick={() => navigate(tile.href)}
          >
            <span className="home-tile-icon">
              <Icon name={tile.icon} size={24} />
            </span>
            <span className="home-tile-copy">
              <strong>{tile.label}</strong>
              <span className="muted small">{tile.hint}</span>
            </span>
            <span className="home-tile-arrow" aria-hidden="true">
              <Icon name="chevron-right" size={18} />
            </span>
          </button>
        ))}
      </div>

      <section className="home-section">
        <div className="home-section-head">
          <h2>Storage drives</h2>
          <button type="button" className="ghost small" onClick={() => navigate("/housekeeping")}>
            Tidy up space
            <Icon name="chevron-right" size={14} />
          </button>
        </div>
        {disks === null ? (
          <div className="home-disks">
            {[0, 1].map((n) => (
              <div key={n} className="disk-card card">
                <Skeleton width="96px" height="96px" radius="50%" />
                <div className="disk-copy">
                  <Skeleton width="60%" height="1.1rem" />
                  <Skeleton width="40%" height="0.9rem" />
                  <Skeleton width="100%" height="8px" radius="999px" />
                </div>
              </div>
            ))}
          </div>
        ) : diskError ? (
          <p className="muted">Could not load storage.</p>
        ) : disks.length === 0 ? (
          <p className="muted">No disks reported by the system.</p>
        ) : (
          <div className="home-disks">
            {disks.map((disk, index) => {
              const used = Math.max(0, disk.total_bytes - disk.free_bytes);
              const pct = disk.total_bytes > 0 ? Math.min(100, Math.max(0, (used / disk.total_bytes) * 100)) : 0;
              return (
                <article
                  key={disk.path}
                  className="disk-card card reveal"
                  style={{ "--i": index + 4 } as React.CSSProperties}
                >
                  <StorageRing used={used} total={disk.total_bytes} kind={disk.kind} label={disk.name} />
                  <div className="disk-copy">
                    <div className="row disk-head">
                      <span className={`live-dot${disk.online ? "" : " off"}`} aria-hidden="true" />
                      <strong>{disk.name}</strong>
                      <span className="chip">{disk.kind}</span>
                      {!disk.online && <span className="chip bad">offline</span>}
                    </div>
                    <p className="muted small disk-path">{disk.path}</p>
                    <div className="disk-bar" aria-hidden="true">
                      <span className={pct >= 90 ? "crit" : undefined} style={{ width: `${Math.max(pct, 2)}%` }} />
                    </div>
                    <p className="num small disk-meta">
                      {formatBytes(disk.free_bytes)} free of {formatBytes(disk.total_bytes)}
                    </p>
                  </div>
                </article>
              );
            })}
          </div>
        )}
      </section>

      {shares.length > 0 && (
        <section className="home-section">
          <div className="home-section-head">
            <h2>Published shares</h2>
            <button type="button" className="ghost small" onClick={() => navigate("/settings")}>
              Manage shares
              <Icon name="chevron-right" size={14} />
            </button>
          </div>
          <ul className="home-shares">
            {shares.map((share, idx) => (
              <li key={share.id} className="reveal" style={{ "--i": idx + 5 } as React.CSSProperties}>
                <button type="button" className="home-share-card card" onClick={() => navigate(`/files?share=${share.id}`)}>
                  <span className="home-share-icon">
                    <Icon name="folder" size={20} />
                  </span>
                  <span className="home-share-copy">
                    <span className="share-name">{share.name}</span>
                    <span className="small muted trunc disk-path">{share.path}</span>
                  </span>
                  <span className="home-share-badges">
                    {!share.writable && <span className="chip">read-only</span>}
                    {!share.online && <span className="chip bad">offline</span>}
                    {share.online && share.writable && <span className="chip ok">Active</span>}
                  </span>
                  <span className="home-share-arrow" aria-hidden="true">
                    <Icon name="chevron-right" size={17} />
                  </span>
                </button>
              </li>
            ))}
          </ul>
        </section>
      )}
    </AppShell>
  );
}
