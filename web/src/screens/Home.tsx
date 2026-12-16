import { useEffect, useState } from "react";
import { getDisks, getShares, postLogout } from "../api";
import { Icon, type IconName } from "../art/Icon";
import { StorageRing } from "../art/StorageRing";
import { AppShell } from "../components/AppShell";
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
  { href: "/files", label: "Files", hint: "Browse your shares", icon: "folder" },
  { href: "/library", label: "Photos", hint: "Backed-up camera roll", icon: "photo" },
  { href: "/settings", label: "Settings", hint: "Shares and backup", icon: "settings" },
];

export function Home({ onLogout }: Props) {
  const [shares, setShares] = useState<Share[]>([]);
  const [disks, setDisks] = useState<Disk[] | null>(null);
  const [diskError, setDiskError] = useState(false);

  useEffect(() => {
    getShares().then(setShares).catch(() => setShares([]));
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

  return (
    <AppShell
      shares={shares}
      onSelectShare={(id) => navigate(`/files?share=${id}`)}
      currentPath="/home"
      onLogout={() => void handleLogout()}
    >
      <header className="page-header reveal">
        <h1>{greeting(new Date().getHours())}</h1>
        <p className="muted">Open an app, or check how full each disk is.</p>
      </header>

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
              <Icon name={tile.icon} size={26} />
            </span>
            <span className="home-tile-copy">
              <strong>{tile.label}</strong>
              <span className="muted small">{tile.hint}</span>
            </span>
          </button>
        ))}
      </div>

      <section className="home-section">
        <h2>Storage</h2>
        {disks === null ? (
          <div className="home-disks">
            {[0, 1].map((n) => (
              <div key={n} className="disk-card card">
                <Skeleton width="96px" height="96px" radius="50%" />
                <div className="disk-copy">
                  <Skeleton width="60%" height="1.1rem" />
                  <Skeleton width="40%" height="0.9rem" />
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
              return (
                <article
                  key={disk.path}
                  className="disk-card card reveal"
                  style={{ "--i": index + 4 } as React.CSSProperties}
                >
                  <StorageRing used={used} total={disk.total_bytes} kind={disk.kind} label={disk.name} />
                  <div className="disk-copy">
                    <div className="row">
                      <strong>{disk.name}</strong>
                      <span className="chip">{disk.kind}</span>
                      {!disk.online && <span className="chip bad">offline</span>}
                    </div>
                    <p className="muted small disk-path">{disk.path}</p>
                    <p className="num small">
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
          <h2>Shares</h2>
          <ul className="home-shares card">
            {shares.map((share) => (
              <li key={share.id}>
                <button type="button" className="ghost" onClick={() => navigate(`/files?share=${share.id}`)}>
                  <Icon name="folder" size={18} />
                  <span className="share-name">{share.name}</span>
                  {!share.writable && <span className="chip">read-only</span>}
                  {!share.online && <span className="chip bad">offline</span>}
                  <Icon name="chevron-right" size={16} />
                </button>
              </li>
            ))}
          </ul>
        </section>
      )}
    </AppShell>
  );
}
