import { FormEvent, useCallback, useEffect, useState } from "react";
import { ApiException, createShareLink, deleteShareLink, getConnectInfo, getShareLinks, getShares, postLogout } from "../api";
import { Icon } from "../art/Icon";
import { ConnectArt } from "../art/Illustrations";
import { AppShell } from "../components/AppShell";
import { RemoteAccessGuide } from "../components/RemoteAccessGuide";
import { SharePathPickerModal } from "../components/SharePathPickerModal";
import type { ConnectInfo, Share, ShareLink } from "../types";
import { navigate, timeAgo } from "../utils";
import "./features.css";

type Props = { onLogout: () => void };

function deterministicQrGrid(text: string): boolean[][] {
  // Compact visual finder-pattern matrix encoding the URL deterministically
  const size = 21;
  const grid = Array.from({ length: size }, () => Array(size).fill(false));
  const finder = (ox: number, oy: number) => {
    for (let y = 0; y < 7; y++) {
      for (let x = 0; x < 7; x++) {
        const edge = x === 0 || x === 6 || y === 0 || y === 6;
        const core = x >= 2 && x <= 4 && y >= 2 && y <= 4;
        grid[oy + y][ox + x] = edge || core;
      }
    }
  };
  finder(0, 0);
  finder(size - 7, 0);
  finder(0, size - 7);
  let seed = 2166136261;
  for (let i = 0; i < text.length; i++) {
    seed ^= text.charCodeAt(i);
    seed = Math.imul(seed, 16777619) >>> 0;
  }
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const inFinder = (x < 8 && y < 8) || (x >= size - 8 && y < 8) || (x < 8 && y >= size - 8);
      if (inFinder) continue;
      seed ^= seed << 13;
      seed ^= seed >>> 17;
      seed ^= seed << 5;
      grid[y][x] = (seed >>> 0) % 2 === 0;
    }
  }
  return grid;
}

export function Connect({ onLogout }: Props) {
  const [shares, setShares] = useState<Share[]>([]);
  const [info, setInfo] = useState<ConnectInfo | null>(null);
  const [links, setLinks] = useState<ShareLink[]>([]);
  const [copied, setCopied] = useState("");
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  const [shareId, setShareId] = useState<number>(1);
  const [path, setPath] = useState("");
  const [mode, setMode] = useState<"download" | "upload">("download");
  const [password, setPassword] = useState("");
  const [hours, setHours] = useState("24");
  const [pickingPath, setPickingPath] = useState(false);

  const load = useCallback(async () => {
    try {
      const [s, c, l] = await Promise.all([getShares(), getConnectInfo(), getShareLinks()]);
      setShares(s);
      setInfo(c);
      setLinks(l);
      if (s.length > 0 && !s.some((x) => x.id === shareId)) setShareId(s[0].id);
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not load connection details.");
    }
  }, [shareId]);

  useEffect(() => {
    void load();
  }, [load]);

  async function copyText(text: string, label: string) {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(label);
      window.setTimeout(() => setCopied(""), 2000);
    } catch {
      setError("Could not copy to clipboard.");
    }
  }

  async function onCreateLink(e: FormEvent) {
    e.preventDefault();
    setError("");
    setNotice("");
    try {
      const created = await createShareLink({
        share_id: shareId,
        path: path.trim(),
        mode,
        password: password.trim() || undefined,
        expires_in_hours: Number(hours) > 0 ? Number(hours) : undefined,
      });
      setLinks((cur) => [created, ...cur]);
      setPath("");
      setPassword("");
      setNotice("Share link created.");
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not create link.");
    }
  }

  async function onDeleteLink(token: string) {
    try {
      await deleteShareLink(token);
      setLinks((cur) => cur.filter((l) => l.token !== token));
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not revoke link.");
    }
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  const qr = info ? deterministicQrGrid(info.primary_url) : null;

  return (
    <AppShell shares={shares} onSelectShare={(id) => navigate(`/files?share=${id}`)} currentPath="/connect" onLogout={() => void handleLogout()}>
      <header className="st-hero reveal">
        <div>
          <span className="eyebrow">
            <Icon name="link" size={14} />
            Reach &amp; share
          </span>
          <h1>Connect &amp; share</h1>
          <p className="muted">Connect phones and laptops on your Wi-Fi, Tailscale, or generate expiring share and upload links.</p>
        </div>
        <div className="st-hero-meta">
          <ConnectArt />
        </div>
      </header>

      {error && <p className="st-banner error" role="alert"><Icon name="warning" size={16} />{error}</p>}
      {notice && <p className="st-banner notice" role="status"><Icon name="check" size={16} />{notice}</p>}

      <div className="feat-grid">
        <section className="feat-card card">
          <div className="feat-card-head">
            <div>
              <h2>Device pairing</h2>
              <p className="muted small">Enter any address below inside the Pocket NAS mobile or desktop app.</p>
            </div>
          </div>

          {info && qr && (
            <div className="cn-qr-box">
              <svg className="cn-qr-svg" viewBox="0 0 21 21" role="img" aria-label={`Pairing preview for ${info.primary_url}`}>
                {qr.flatMap((row, y) =>
                  row.map((on, x) =>
                    on ? <rect key={`${x}-${y}`} x={x} y={y} width={1} height={1} fill="#111318" /> : null,
                  ),
                )}
              </svg>
              <div className="feat-row-copy">
                <span className="eyebrow">Primary LAN address</span>
                <strong className="num">{info.primary_url}</strong>
                <span className="small muted">Hostname: {info.mdns} · Visual preview (type URL in app)</span>
                <div>
                  <button type="button" className="cn-copy-btn" onClick={() => void copyText(info.primary_url, "primary")}>
                    <Icon name="copy" size={14} />
                    {copied === "primary" ? "Copied!" : "Copy URL"}
                  </button>
                </div>
              </div>
            </div>
          )}

          <ul className="feat-list">
            {(info?.urls ?? []).map((u) => (
              <li key={u.url} className="feat-row">
                <span className="feat-icon-badge">
                  <Icon name={u.kind === "tailscale" ? "shield" : u.kind === "public" ? "cloud" : u.kind === "local" ? "monitor" : "phone"} size={18} />
                </span>
                <span className="feat-row-copy">
                  <strong>{u.label}</strong>
                  <span className="feat-row-mono trunc">{u.url}</span>
                </span>
                <button type="button" className="cn-copy-btn" onClick={() => void copyText(u.url, u.url)}>
                  <Icon name="copy" size={14} />
                  {copied === u.url ? "Copied" : "Copy"}
                </button>
              </li>
            ))}
          </ul>
        </section>

        <section className="feat-card card">
          <div className="feat-card-head">
            <div>
              <h2>Share &amp; upload links</h2>
              <p className="muted small">Create expiring download links or upload drop links with optional password.</p>
            </div>
          </div>

          <form className="cn-link-form" onSubmit={(e) => void onCreateLink(e)}>
            <div className="cn-link-grid">
              <div className="field">
                <label htmlFor="link-share">Share</label>
                <select id="link-share" value={shareId} onChange={(e) => setShareId(Number(e.target.value))}>
                  {shares.map((s) => (
                    <option key={s.id} value={s.id}>{s.name}</option>
                  ))}
                </select>
              </div>
              <div className="field">
                <label htmlFor="link-mode">Mode</label>
                <select id="link-mode" value={mode} onChange={(e) => setMode(e.target.value as "download" | "upload")}>
                  <option value="download">Download link</option>
                  <option value="upload">Upload drop link</option>
                </select>
              </div>
            </div>
            <div className="field">
              <label htmlFor="link-path">File or folder path inside share</label>
              <div className="path-picker-row">
                <input
                  id="link-path"
                  type="text"
                  value={path}
                  onChange={(e) => setPath(e.target.value)}
                  placeholder={mode === "download" ? "Choose a file…" : "Choose a folder…"}
                  required={mode === "download"}
                />
                <button
                  type="button"
                  className="path-picker-btn"
                  disabled={shares.length === 0}
                  onClick={() => setPickingPath(true)}
                >
                  <Icon name="folder" size={16} />
                  Browse
                </button>
              </div>
            </div>
            <div className="cn-link-grid">
              <div className="field">
                <label htmlFor="link-pw">Password (optional)</label>
                <input id="link-pw" type="password" value={password} onChange={(e) => setPassword(e.target.value)} placeholder="Leave blank for open" />
              </div>
              <div className="field">
                <label htmlFor="link-exp">Expires (hours)</label>
                <input id="link-exp" type="text" value={hours} onChange={(e) => setHours(e.target.value)} placeholder="24" />
              </div>
            </div>
            <button type="submit" className="primary">
              <Icon name="link" size={16} />
              Create link
            </button>
          </form>

          {links.length > 0 && (
            <ul className="feat-list">
              {links.map((l) => {
                const url = `${window.location.origin}/api/v1/public/links/${l.token}/${l.mode === "download" ? "download" : "upload"}`;
                return (
                  <li key={l.token} className="feat-row">
                    <span className="feat-icon-badge">
                      <Icon name={l.mode === "download" ? "download" : "upload"} size={17} />
                    </span>
                    <span className="feat-row-copy">
                      <strong className="trunc">{l.share_name}/{l.path || "(root)"}</strong>
                      <span className="small muted">
                        {l.mode} · {l.has_password ? "password · " : ""}{l.downloads} downloads · {timeAgo(l.created_at)}
                      </span>
                    </span>
                    <button type="button" className="cn-copy-btn" onClick={() => void copyText(url, l.token)}>
                      {copied === l.token ? "Copied" : "Copy"}
                    </button>
                    <button type="button" className="ghost danger" aria-label="Revoke link" onClick={() => void onDeleteLink(l.token)}>
                      <Icon name="trash" size={15} />
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
        </section>
      </div>

      {info && <RemoteAccessGuide info={info} copied={copied} onCopy={(text, label) => void copyText(text, label)} />}

      {pickingPath && shares.length > 0 && (
        <SharePathPickerModal
          shareId={shareId}
          shareName={shares.find((s) => s.id === shareId)?.name ?? "Share"}
          mode={mode === "download" ? "file" : "folder"}
          title={mode === "download" ? "Choose file to share" : "Choose upload destination folder"}
          onSelect={(chosen) => {
            setPath(chosen);
            setPickingPath(false);
          }}
          onClose={() => setPickingPath(false)}
        />
      )}
    </AppShell>
  );
}
