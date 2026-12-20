import { FormEvent, useEffect, useState } from "react";
import {
  ApiException,
  deleteShare,
  getBackupSettings,
  getShares,
  patchShare,
  postLogout,
  postShare,
  putBackupSettings,
} from "../api";
import { AppShell } from "../components/AppShell";
import { FolderPickerModal } from "../components/FolderPickerModal";
import { SharePathPickerModal } from "../components/SharePathPickerModal";
import { Icon } from "../art/Icon";
import { Switch } from "../ui/Switch";
import { DevicesPanel } from "./settings/DevicesPanel";
import type { Share } from "../types";
import { navigate } from "../utils";
import "./settings.css";

type Props = {
  username: string;
  onLogout: () => void;
};

export function Settings({ username, onLogout }: Props) {
  const [shares, setShares] = useState<Share[]>([]);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [busy, setBusy] = useState(false);
  const [name, setName] = useState("");
  const [path, setPath] = useState("");
  const [writable, setWritable] = useState(true);
  const [backupShareId, setBackupShareId] = useState<number | "">("");
  const [backupFolder, setBackupFolder] = useState("Camera");
  const [renameId, setRenameId] = useState<number | null>(null);
  const [renameValue, setRenameValue] = useState("");
  const [menuId, setMenuId] = useState<number | null>(null);
  const [menuConfirm, setMenuConfirm] = useState(false);
  const [section, setSection] = useState<"shares" | "backup" | "devices" | "account">("shares");
  const [adding, setAdding] = useState(false);
  const [pickingHostFolder, setPickingHostFolder] = useState(false);
  const [pickingBackupFolder, setPickingBackupFolder] = useState(false);

  async function refresh() {
    const [shareList, backup] = await Promise.all([getShares(), getBackupSettings()]);
    setShares(shareList);
    setBackupShareId(backup.share_id ?? "");
    setBackupFolder(backup.folder ?? "Camera");
  }

  useEffect(() => {
    refresh().catch((err) => {
      setError(err instanceof ApiException ? err.message : "Could not load settings.");
    });
  }, []);

  useEffect(() => {
    if (menuId == null) return;
    function close(event: MouseEvent) {
      const target = event.target;
      if (target instanceof Element && target.closest(".more")) return;
      setMenuId(null);
      setMenuConfirm(false);
    }
    function onKey(event: KeyboardEvent) {
      if (event.key === "Escape") {
        setMenuId(null);
        setMenuConfirm(false);
      }
    }
    document.addEventListener("mousedown", close);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", close);
      document.removeEventListener("keydown", onKey);
    };
  }, [menuId]);

  function onSelectShare(id: number) {
    navigate(`/files?share=${id}`);
  }

  function openMenu(id: number) {
    setMenuConfirm(false);
    setMenuId((current) => (current === id ? null : id));
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  async function addShare(event: FormEvent) {
    event.preventDefault();
    setError("");
    setNotice("");
    setBusy(true);
    try {
      await postShare({ name: name.trim(), path: path.trim(), writable });
      setName("");
      setPath("");
      setWritable(true);
      setAdding(false);
      await refresh();
      setNotice("Share added.");
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not add share.");
    } finally {
      setBusy(false);
    }
  }

  async function saveRename(share: Share) {
    setError("");
    setBusy(true);
    try {
      await patchShare(share.id, { name: renameValue.trim() });
      setRenameId(null);
      await refresh();
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not rename share.");
    } finally {
      setBusy(false);
    }
  }

  async function toggleWritable(share: Share) {
    setError("");
    setMenuId(null);
    setBusy(true);
    try {
      await patchShare(share.id, { writable: !share.writable });
      await refresh();
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not update share.");
    } finally {
      setBusy(false);
    }
  }

  async function removeShare(share: Share) {
    setError("");
    setBusy(true);
    try {
      await deleteShare(share.id);
      setMenuId(null);
      setMenuConfirm(false);
      await refresh();
      setNotice("Share removed. Files on the disk were left in place.");
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not remove share.");
    } finally {
      setBusy(false);
    }
  }

  async function saveBackup(event: FormEvent) {
    event.preventDefault();
    if (backupShareId === "") {
      setError("Choose a share for phone backup.");
      return;
    }
    setError("");
    setNotice("");
    setBusy(true);
    try {
      await putBackupSettings({
        share_id: backupShareId,
        folder: backupFolder.trim(),
      });
      setNotice("Backup target saved.");
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not save backup.");
    } finally {
      setBusy(false);
    }
  }

  const backupShare = shares.find((share) => share.id === backupShareId);
  const onlineShares = shares.filter((s) => s.online).length;

  const tabs = [
    { id: "shares" as const, icon: "folder" as const, title: "Shares", sub: shares.length === 0 ? "None yet" : `${shares.length} published` },
    { id: "backup" as const, icon: "photo" as const, title: "Backup", sub: backupShare ? `${backupShare.name} / ${backupFolder || "Camera"}` : "Not configured" },
    { id: "devices" as const, icon: "monitor" as const, title: "Devices", sub: "Sessions & phones" },
    { id: "account" as const, icon: "lock" as const, title: "Account", sub: username },
  ];

  return (
    <AppShell shares={shares} onSelectShare={onSelectShare} currentPath="/settings" onLogout={() => void handleLogout()}>
      <header className="st-hero reveal">
        <div>
          <span className="eyebrow">Control center</span>
          <h1>Settings</h1>
          <p className="muted">Manage published folders, phone backup destinations, active devices, and your account.</p>
        </div>
        <div className="st-hero-meta">
          <span className="chip ok">
            <span className="live-dot" aria-hidden="true" />
            {onlineShares} online
          </span>
          <span className="chip">{backupShare ? "Backup ready" : "Backup unset"}</span>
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

      <div className="st-layout">
        <div className="st-tabs" role="tablist" aria-label="Settings sections">
          {tabs.map((tab) => (
            <button
              key={tab.id}
              type="button"
              role="tab"
              aria-selected={section === tab.id}
              className={`st-tab${section === tab.id ? " on" : ""}`}
              onClick={() => setSection(tab.id)}
            >
              <span className="st-tab-icon">
                <Icon name={tab.icon} size={19} />
              </span>
              <span className="st-tab-copy">
                <strong>{tab.title}</strong>
                <span className="small trunc">{tab.sub}</span>
              </span>
              <span className="st-tab-chevron" aria-hidden="true">
                <Icon name="chevron-right" size={15} />
              </span>
            </button>
          ))}
        </div>

        <div className="st-panel" key={section}>
          {section === "shares" && (
            <section className="st-section">
              <div className="st-section-head">
                <div>
                  <h2>Published shares</h2>
                  <p className="muted small">Only folders listed here are accessible on your local network.</p>
                </div>
                <button type="button" className="primary" onClick={() => setAdding(true)}>
                  <Icon name="plus" size={16} />
                  Add a folder
                </button>
              </div>

              {adding && (
                <form className="st-sheet card" onSubmit={(event) => void addShare(event)}>
                  <div className="st-sheet-head">
                    <div>
                      <h3>New shared folder</h3>
                      <p className="muted small">Pick a folder that already exists on this computer.</p>
                    </div>
                    <button type="button" className="ghost" onClick={() => setAdding(false)} aria-label="Close form">
                      <Icon name="close" size={18} />
                    </button>
                  </div>
                  <div className="st-split">
                    <div className="field">
                      <label htmlFor="share-name">Name</label>
                      <input id="share-name" type="text" value={name} onChange={(event) => setName(event.target.value)} placeholder="Photos" required />
                    </div>
                    <div className="field">
                      <label htmlFor="share-path">Folder</label>
                      <div className="path-picker-row">
                        <input id="share-path" type="text" value={path} onChange={(event) => setPath(event.target.value)} placeholder="Choose a folder…" required />
                        <button type="button" className="path-picker-btn" onClick={() => setPickingHostFolder(true)}>
                          <Icon name="folder" size={16} />
                          Browse
                        </button>
                      </div>
                    </div>
                  </div>
                  <div className="st-foot">
                    <span className="st-switch-row">
                      <span>Read only</span>
                      <Switch checked={!writable} label="Read only" onChange={(next) => setWritable(!next)} />
                    </span>
                    <div className="row">
                      <button type="button" className="ghost" onClick={() => setAdding(false)}>
                        Cancel
                      </button>
                      <button type="submit" className="primary" disabled={busy}>
                        Add share
                      </button>
                    </div>
                  </div>
                </form>
              )}

              {shares.length === 0 ? (
                <div className="st-empty card">
                  <span className="st-face add">
                    <Icon name="folder" size={26} />
                  </span>
                  <h3>No folders shared yet</h3>
                  <p className="muted small">Publish a folder from this computer to start browsing and backing up files.</p>
                </div>
              ) : (
                <div className="st-shares">
                  {shares.map((share, i) => (
                    <article key={share.id} className="st-share card reveal" style={{ "--i": i } as React.CSSProperties}>
                      <div className="st-share-top">
                        {renameId === share.id ? (
                          <div className="rename-inline">
                            <input type="text" value={renameValue} onChange={(event) => setRenameValue(event.target.value)} aria-label="Share name" autoFocus />
                            <button type="button" className="primary" disabled={busy} onClick={() => void saveRename(share)}>
                              Save
                            </button>
                            <button type="button" className="ghost" onClick={() => setRenameId(null)}>
                              Cancel
                            </button>
                          </div>
                        ) : (
                          <button type="button" className="st-open" onClick={() => onSelectShare(share.id)}>
                            <span className="st-face">
                              <Icon name="folder" size={22} />
                            </span>
                            <span className="st-copy">
                              <strong className="trunc" title={share.name}>
                                {share.name}
                              </strong>
                              <span className="st-path trunc" title={share.path}>
                                {share.path}
                              </span>
                            </span>
                          </button>
                        )}
                        <div className="more">
                          <button
                            type="button"
                            className="more-btn"
                            aria-label={`Actions for ${share.name}`}
                            aria-haspopup="menu"
                            aria-expanded={menuId === share.id}
                            onClick={() => openMenu(share.id)}
                          >
                            <Icon name="more" size={18} />
                          </button>
                          {menuId === share.id && (
                            <div className="more-menu" role="menu">
                              {menuConfirm ? (
                                <>
                                  <p className="more-note">Remove {share.name}? Files stay on the disk.</p>
                                  <button type="button" className="danger" disabled={busy} onClick={() => void removeShare(share)}>
                                    <Icon name="trash" size={16} />
                                    Remove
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
                                      setMenuId(null);
                                      setRenameId(share.id);
                                      setRenameValue(share.name);
                                    }}
                                  >
                                    <Icon name="rename" size={16} />
                                    Rename
                                  </button>
                                  <button type="button" className="danger" role="menuitem" onClick={() => setMenuConfirm(true)}>
                                    <Icon name="trash" size={16} />
                                    Remove
                                  </button>
                                </>
                              )}
                            </div>
                          )}
                        </div>
                      </div>
                      <div className="st-share-foot">
                        <span className={`chip ${share.online ? "ok" : "bad"}`}>
                          <span className={`live-dot${share.online ? "" : " off"}`} aria-hidden="true" />
                          {share.online ? "Online" : "Offline"}
                        </span>
                        <span className="st-switch-row">
                          <span className="small muted">Allow writes</span>
                          <Switch
                            checked={share.writable}
                            disabled={busy}
                            label={`Allow writes for ${share.name}`}
                            onChange={() => void toggleWritable(share)}
                          />
                        </span>
                      </div>
                    </article>
                  ))}
                </div>
              )}
            </section>
          )}

          {section === "backup" && (
            <form className="st-sheet st-sheet-main card" onSubmit={(event) => void saveBackup(event)}>
              <div className="st-section-head">
                <div>
                  <h2>Phone backup</h2>
                  <p className="muted small">
                    {backupShare
                      ? `New photos land in ${backupShare.name} / ${backupFolder || "Camera"}.`
                      : "Choose where new photos should go."}
                  </p>
                </div>
              </div>

              <div className="st-route-card" aria-hidden="true">
                <div className="st-route-node">
                  <span className="st-route-icon">
                    <Icon name="phone" size={20} />
                  </span>
                  <span>
                    <strong>Phone app</strong>
                    <span className="small muted">Camera roll</span>
                  </span>
                </div>
                <span className="st-route-line">
                  <svg viewBox="0 0 80 16" fill="none" width="80" height="16">
                    <path d="M2 8h72M68 3l6 5-6 5" stroke="var(--accent)" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round" strokeDasharray="3 4" />
                  </svg>
                </span>
                <div className="st-route-node target">
                  <span className="st-route-icon">
                    <Icon name="folder" size={20} />
                  </span>
                  <span>
                    <strong>{backupShare ? backupShare.name : "Select share"}</strong>
                    <span className="small muted st-path-inline">/{backupFolder || "Camera"}</span>
                  </span>
                </div>
              </div>

              <div className="field">
                <label>Destination share</label>
                <div className="st-choices" role="group" aria-label="Backup share">
                  {shares.map((share) => (
                    <button
                      key={share.id}
                      type="button"
                      className={backupShareId === share.id ? "on" : ""}
                      aria-pressed={backupShareId === share.id}
                      onClick={() => setBackupShareId(share.id)}
                    >
                      <Icon name="folder" size={16} />
                      {share.name}
                    </button>
                  ))}
                </div>
              </div>
              <div className="field">
                <label htmlFor="backup-folder">Folder inside that share</label>
                <div className="path-picker-row">
                  <input id="backup-folder" type="text" value={backupFolder} onChange={(event) => setBackupFolder(event.target.value)} required />
                  <button
                    type="button"
                    className="path-picker-btn"
                    disabled={backupShareId === ""}
                    onClick={() => setPickingBackupFolder(true)}
                  >
                    <Icon name="folder" size={16} />
                    Browse
                  </button>
                </div>
              </div>
              <div className="st-foot-end">
                <button type="submit" className="primary" disabled={busy}>
                  <Icon name="check" size={16} />
                  Save
                </button>
              </div>
            </form>
          )}

          {section === "devices" && <DevicesPanel />}

          {section === "account" && (
            <section className="st-sheet st-sheet-main card">
              <div className="st-account-banner">
                <div className="st-avatar-wrap">
                  <span className="st-avatar">{username.slice(0, 1).toUpperCase()}</span>
                </div>
                <div className="st-account-copy">
                  <span className="eyebrow">Owner account</span>
                  <h2>{username}</h2>
                  <p className="muted small">Signed in on this browser · Full access to local shares</p>
                </div>
              </div>
              <div className="st-account-actions">
                <div>
                  <strong>Session</strong>
                  <p className="muted small">Sign out of this browser tab. Other paired devices stay connected.</p>
                </div>
                <button type="button" className="danger" onClick={() => void handleLogout()}>
                  <Icon name="logout" size={16} /> Sign out of Hearth
                </button>
              </div>
            </section>
          )}
        </div>
      </div>

      {pickingHostFolder && (
        <FolderPickerModal
          title="Choose folder to share"
          initialPath={path}
          onSelect={(chosen, folderLabel) => {
            setPath(chosen);
            if (!name.trim()) setName(folderLabel);
            setPickingHostFolder(false);
          }}
          onClose={() => setPickingHostFolder(false)}
        />
      )}

      {pickingBackupFolder && backupShareId !== "" && (
        <SharePathPickerModal
          shareId={backupShareId}
          shareName={backupShare?.name ?? "Share"}
          mode="folder"
          title="Choose backup folder"
          onSelect={(chosen) => {
            setBackupFolder(chosen || "Camera");
            setPickingBackupFolder(false);
          }}
          onClose={() => setPickingBackupFolder(false)}
        />
      )}
    </AppShell>
  );
}
