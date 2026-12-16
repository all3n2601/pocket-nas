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
import { Icon } from "../components/Icon";
import type { Share } from "../types";
import { navigate } from "../utils";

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
  const [section, setSection] = useState<"shares" | "backup" | "account">("shares");
  const [adding, setAdding] = useState(false);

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
    document.addEventListener("mousedown", close);
    return () => document.removeEventListener("mousedown", close);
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

  return (
    <AppShell shares={shares} onSelectShare={onSelectShare} currentPath="/settings" onLogout={() => void handleLogout()}>
      <header className="page-header">
        <h1>Settings</h1>
        <p className="muted">Shares, phone backup, and this sign-in.</p>
      </header>

      {error && <p className="error">{error}</p>}
      {notice && <p className="ok">{notice}</p>}

      <div className="set-nav" role="tablist">
        <button
          type="button"
          role="tab"
          aria-selected={section === "shares"}
          className={section === "shares" ? "on shares" : ""}
          onClick={() => setSection("shares")}
        >
          <span className="set-ico">
            <Icon name="folder" size={22} />
          </span>
          <span>
            <strong>Shares</strong>
            <em>{shares.length === 0 ? "None yet" : `${shares.length} shared`}</em>
          </span>
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={section === "backup"}
          className={section === "backup" ? "on backup" : ""}
          onClick={() => setSection("backup")}
        >
          <span className="set-ico">
            <Icon name="photo" size={22} />
          </span>
          <span>
            <strong>Backup</strong>
            <em>{backupShare ? `${backupShare.name} / ${backupFolder}` : "Not set"}</em>
          </span>
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={section === "account"}
          className={section === "account" ? "on account" : ""}
          onClick={() => setSection("account")}
        >
          <span className="set-ico">
            <Icon name="lock" size={22} />
          </span>
          <span>
            <strong>Account</strong>
            <em>{username}</em>
          </span>
        </button>
      </div>

      <div className="set-panel" key={section}>
        {section === "shares" && (
          <>
            <div className="set-shares">
              {shares.map((share) => (
                <article key={share.id} className="storage-card set-share">
                  <div className="more">
                    <button
                      type="button"
                      className="more-btn"
                      aria-label={`Actions for ${share.name}`}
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
                            <p className="more-note">{share.path}</p>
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
                            <button type="button" role="menuitem" disabled={busy} onClick={() => void toggleWritable(share)}>
                              <Icon name="lock" size={16} />
                              {share.writable ? "Make read only" : "Allow writes"}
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
                  {renameId === share.id ? (
                    <div className="rename-inline">
                      <input
                        value={renameValue}
                        onChange={(event) => setRenameValue(event.target.value)}
                        aria-label="Share name"
                      />
                      <button type="button" className="primary" disabled={busy} onClick={() => void saveRename(share)}>
                        Save
                      </button>
                      <button type="button" className="ghost" onClick={() => setRenameId(null)}>
                        Cancel
                      </button>
                    </div>
                  ) : (
                    <button type="button" className="set-open" onClick={() => onSelectShare(share.id)}>
                      <span className="set-face">
                        <Icon name="folder" size={26} />
                      </span>
                      <span className="set-copy">
                        <strong>{share.name}</strong>
                        <span>
                          {share.online ? "Online" : "Offline"} · {share.writable ? "Can write" : "Read only"}
                        </span>
                      </span>
                    </button>
                  )}
                </article>
              ))}
              <button type="button" className="set-add" onClick={() => setAdding(true)}>
                <span className="set-face add">
                  <Icon name="plus" size={26} />
                </span>
                <strong>Add a folder</strong>
              </button>
            </div>
            {adding && (
              <form className="set-sheet" onSubmit={(event) => void addShare(event)}>
                <h2>Add a folder</h2>
                <p className="muted">Pick a folder that already exists on this computer.</p>
                <div className="settings-split">
                  <div className="field">
                    <label htmlFor="share-name">Name</label>
                    <input id="share-name" value={name} onChange={(event) => setName(event.target.value)} required />
                  </div>
                  <div className="field">
                    <label htmlFor="share-path">Folder</label>
                    <input
                      id="share-path"
                      value={path}
                      onChange={(event) => setPath(event.target.value)}
                      placeholder="C:\\Photos"
                      required
                    />
                  </div>
                </div>
                <div className="settings-form-foot">
                  <label className="toggle-row">
                    <input type="checkbox" checked={!writable} onChange={(event) => setWritable(!event.target.checked)} />
                    Read only
                  </label>
                  <div className="row-actions">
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
          </>
        )}

        {section === "backup" && (
          <form className="set-sheet" onSubmit={(event) => void saveBackup(event)}>
            <h2>Phone backup</h2>
            <p className="muted">
              {backupShare
                ? `New photos land in ${backupShare.name} / ${backupFolder || "Camera"}.`
                : "Choose where new photos should go."}
            </p>
            <div className="set-choices" role="radiogroup" aria-label="Backup share">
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
            <div className="field">
              <label htmlFor="backup-folder">Folder inside that share</label>
              <input id="backup-folder" value={backupFolder} onChange={(event) => setBackupFolder(event.target.value)} required />
            </div>
            <button type="submit" className="primary" disabled={busy}>
              Save
            </button>
          </form>
        )}

        {section === "account" && (
          <section className="set-sheet set-account">
            <div className="set-account-top">
              <span className="set-avatar">{username.slice(0, 1).toUpperCase()}</span>
              <div>
                <h2>{username}</h2>
                <p className="muted">Signed in on this browser</p>
              </div>
            </div>
            <button type="button" onClick={() => void handleLogout()}>
              Sign out
            </button>
          </section>
        )}
      </div>
    </AppShell>
  );
}
