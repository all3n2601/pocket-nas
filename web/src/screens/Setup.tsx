import { FormEvent, useEffect, useState } from "react";
import { ApiException, getDisks, getMe, postSetup } from "../api";
import { Icon } from "../components/Icon";
import { Logo } from "../art/Logo";
import { StorageGlyph } from "../components/StorageGlyph";
import type { Disk, SetupShareInput, User } from "../types";
import { formatBytes } from "../utils";

type DraftShare = SetupShareInput & { key: string };

type Props = {
  onComplete: (user: User) => void;
};

export function Setup({ onComplete }: Props) {
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [shares, setShares] = useState<DraftShare[]>([]);
  const [backupSharePath, setBackupSharePath] = useState("");
  const [backupFolder, setBackupFolder] = useState("Camera");
  const [disks, setDisks] = useState<Disk[]>([]);
  const [diskError, setDiskError] = useState("");
  const [enablingDisk, setEnablingDisk] = useState<string | null>(null);
  const [diskShareName, setDiskShareName] = useState("");
  const [diskReadOnly, setDiskReadOnly] = useState(false);
  const [folderPath, setFolderPath] = useState("");
  const [folderName, setFolderName] = useState("");
  const [folderReadOnly, setFolderReadOnly] = useState(false);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [step, setStep] = useState(0);

  useEffect(() => {
    getDisks()
      .then(setDisks)
      .catch((err) => {
        setDiskError(
          err instanceof ApiException ? err.message : "Could not list disks.",
        );
      });
  }, []);

  function addShare(s: SetupShareInput) {
    const path = s.path.trim();
    const name = s.name.trim();
    if (!path || !name) return;
    if (shares.some((x) => x.path === path)) return;
    setShares((prev) => [
      ...prev,
      { ...s, name, path, key: `${path}-${Date.now()}` },
    ]);
    if (!backupSharePath) setBackupSharePath(path);
  }

  function confirmEnableDisk(disk: Disk) {
    addShare({
      name: diskShareName.trim() || disk.name,
      path: disk.path,
      writable: !diskReadOnly,
    });
    setEnablingDisk(null);
    setDiskShareName("");
    setDiskReadOnly(false);
  }

  function addFolderShare() {
    addShare({
      name: folderName.trim(),
      path: folderPath.trim(),
      writable: !folderReadOnly,
    });
    setFolderPath("");
    setFolderName("");
    setFolderReadOnly(false);
  }

  function removeShare(key: string) {
    setShares((prev) => {
      const next = prev.filter((s) => s.key !== key);
      if (backupSharePath && !next.some((s) => s.path === backupSharePath)) {
        setBackupSharePath(next[0]?.path ?? "");
      }
      return next;
    });
  }

  function goNext() {
    setError("");
    if (step === 0) {
      if (username.trim().length === 0) {
        setError("Enter a username.");
        return;
      }
      if (password.length < 8) {
        setError("Password must be at least 8 characters.");
        return;
      }
      if (password !== confirm) {
        setError("Passwords do not match.");
        return;
      }
    }
    if (step === 1 && shares.length === 0) {
      setError("Turn on at least one disk.");
      return;
    }
    setStep((current) => Math.min(2, current + 1));
  }

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    if (step < 2) {
      goNext();
      return;
    }
    setError("");
    if (password.length < 8) {
      setError("Password must be at least 8 characters.");
      return;
    }
    if (password !== confirm) {
      setError("Passwords do not match.");
      return;
    }
    if (shares.length === 0) {
      setError("Enable at least one share.");
      return;
    }
    if (!backupSharePath) {
      setError("Choose a backup share.");
      return;
    }
    const folder = backupFolder.trim();
    if (!folder) {
      setError("Backup folder name is required.");
      return;
    }

    setBusy(true);
    try {
      await postSetup({
        username: username.trim(),
        password,
        shares: shares.map(({ name, path, writable }) => ({
          name,
          path,
          writable,
        })),
        backup: { share_path: backupSharePath, folder },
      });
      const me = await getMe();
      onComplete(me);
    } catch (err) {
      setError(
        err instanceof ApiException ? err.message : "Setup failed.",
      );
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="setup-page">
      <div className="brand">
        <Logo size={36} animated />
        <h1 className="wordmark">Hearth</h1>
      </div>
      <p className="muted">Three short steps. You can change disks later.</p>
      <ol className="wizard-steps">
        {["Account", "Storage", "Backup"].map((label, index) => (
          <li key={label} className={index === step ? "on" : index < step ? "done" : ""}>
            <span>{index + 1}</span>
            {label}
          </li>
        ))}
      </ol>

      <form onSubmit={onSubmit}>
        <div key={step} className="wizard-panel">
        {step === 0 && (
        <div className="section" style={{ borderTop: "none", paddingTop: 0 }}>
          <h2>Create the owner account</h2>
          <div className="field">
            <label htmlFor="setup-user">Username</label>
            <input
              id="setup-user"
              type="text"
              autoComplete="username"
              value={username}
              onChange={(ev) => setUsername(ev.target.value)}
              required
            />
          </div>
          <div className="field">
            <label htmlFor="setup-pass">Password</label>
            <input
              id="setup-pass"
              type="password"
              autoComplete="new-password"
              value={password}
              onChange={(ev) => setPassword(ev.target.value)}
              minLength={8}
              required
            />
          </div>
          <div className="field">
            <label htmlFor="setup-confirm">Confirm password</label>
            <input
              id="setup-confirm"
              type="password"
              autoComplete="new-password"
              value={confirm}
              onChange={(ev) => setConfirm(ev.target.value)}
              required
            />
          </div>
        </div>

        )}
        {step === 1 && (
        <>
        <div className="section">
          <h2>Choose what to share</h2>
          <p className="muted">Tap Enable on a disk. Nothing is shared until you finish.</p>
          {diskError && <p className="error">{diskError}</p>}
          <div className="disk-list">
            {disks.map((disk) => {
              const enabled = shares.some((s) => s.path === disk.path);
              const isEnabling = enablingDisk === disk.path;
              const usedPct = disk.total_bytes
                ? Math.min(100, ((disk.total_bytes - disk.free_bytes) / disk.total_bytes) * 100)
                : 0;
              return (
                <div key={disk.path} className={`disk-row${enabled ? " is-on" : ""}`}>
                  <StorageGlyph kind={disk.kind} usedPercent={usedPct} />
                  <div className="disk-meta">
                    <div className="disk-head">
                      <strong>{disk.name}</strong>
                      <span className="kind-tag">{disk.kind}</span>
                    </div>
                    <div className="muted" style={{ fontSize: "0.88rem" }}>
                      {disk.path}
                    </div>
                    <div className="muted" style={{ fontSize: "0.88rem" }}>
                      {formatBytes(disk.free_bytes)} free of{" "}
                      {formatBytes(disk.total_bytes)}
                    </div>
                    <div
                      className="meter"
                      role="meter"
                      aria-valuemin={0}
                      aria-valuemax={disk.total_bytes}
                      aria-valuenow={Math.max(0, disk.total_bytes - disk.free_bytes)}
                      aria-label={`${disk.name} used space`}
                    >
                      <span
                        style={{
                          width: `${disk.total_bytes ? Math.min(100, ((disk.total_bytes - disk.free_bytes) / disk.total_bytes) * 100) : 0}%`,
                        }}
                      />
                    </div>
                  </div>
                  {enabled ? (
                    <span className="status-pill">
                      <Icon name="check" size={16} />
                      Enabled
                    </span>
                  ) : isEnabling ? (
                    <div className="disk-enable">
                      <div className="field">
                        <label>Share name</label>
                        <input
                          type="text"
                          value={diskShareName}
                          onChange={(ev) => setDiskShareName(ev.target.value)}
                          placeholder={disk.name}
                        />
                      </div>
                      <label className="toggle-row">
                        <input
                          type="checkbox"
                          checked={diskReadOnly}
                          onChange={(ev) => setDiskReadOnly(ev.target.checked)}
                        />
                        Read-only
                      </label>
                      <div className="row-actions">
                        <button
                          type="button"
                          className="primary"
                          onClick={() => confirmEnableDisk(disk)}
                        >
                          Add share
                        </button>
                        <button
                          type="button"
                          className="ghost"
                          onClick={() => setEnablingDisk(null)}
                        >
                          Cancel
                        </button>
                      </div>
                    </div>
                  ) : (
                    <button
                      type="button"
                      onClick={() => {
                        setEnablingDisk(disk.path);
                        setDiskShareName(disk.name);
                        setDiskReadOnly(false);
                      }}
                    >
                      Enable
                    </button>
                  )}
                </div>
              );
            })}
          </div>
          {disks.length === 0 && !diskError && (
            <p className="muted">No disks reported by the system.</p>
          )}
        </div>

        <div className="section">
          <h2>Add folder</h2>
          <div className="inline-form">
            <div className="field">
              <label htmlFor="folder-path">Folder path</label>
              <input
                id="folder-path"
                type="text"
                placeholder="Folder path"
                value={folderPath}
                onChange={(ev) => setFolderPath(ev.target.value)}
              />
            </div>
            <div className="field">
              <label htmlFor="folder-name">Share name</label>
              <input
                id="folder-name"
                type="text"
                value={folderName}
                onChange={(ev) => setFolderName(ev.target.value)}
              />
            </div>
            <label className="toggle-row field">
              <input
                type="checkbox"
                checked={folderReadOnly}
                onChange={(ev) => setFolderReadOnly(ev.target.checked)}
              />
              Read-only
            </label>
            <button type="button" onClick={addFolderShare}>
              Add
            </button>
          </div>
        </div>

        {shares.length > 0 && (
          <div className="section">
            <h2>Shares to create</h2>
            <div className="share-draft-list">
              {shares.map((s) => (
                <div key={s.key} className="share-draft-row">
                  <div className="disk-meta">
                    <strong>{s.name}</strong>
                    <div className="muted" style={{ fontSize: "0.88rem" }}>
                      {s.path}
                      {s.writable ? "" : " · read-only"}
                    </div>
                  </div>
                  <button type="button" className="danger" onClick={() => removeShare(s.key)}>
                    Remove
                  </button>
                </div>
              ))}
            </div>
          </div>
        )}
        </>
        )}
        {step === 2 && (
        <div className="section">
          <h2>Where phones save photos</h2>
          <div className="field">
            <label htmlFor="backup-share">Backup share</label>
            <select
              id="backup-share"
              value={backupSharePath}
              onChange={(ev) => setBackupSharePath(ev.target.value)}
              disabled={shares.length === 0}
            >
              {shares.length === 0 && <option value="">—</option>}
              {shares.map((s) => (
                <option key={s.key} value={s.path}>
                  {s.name}
                </option>
              ))}
            </select>
          </div>
          <div className="field">
            <label htmlFor="backup-folder">Folder name</label>
            <input
              id="backup-folder"
              type="text"
              value={backupFolder}
              onChange={(ev) => setBackupFolder(ev.target.value)}
            />
          </div>
        </div>

        )}
        </div>

        {error && <p className="error">{error}</p>}

        <div className="wizard-nav">
          {step > 0 && (
            <button type="button" className="ghost" onClick={() => setStep((current) => current - 1)}>
              Back
            </button>
          )}
          {step < 2 ? (
            <button type="button" className="primary" onClick={goNext}>
              Next
            </button>
          ) : (
            <button type="submit" className="primary" disabled={busy}>
              {busy ? "Setting up…" : "Finish"}
            </button>
          )}
        </div>
      </form>
    </div>
  );
}