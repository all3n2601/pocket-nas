import { FormEvent, useEffect, useState } from "react";
import { ApiException, getDisks, getMe, postSetup } from "../api";
import { FolderPickerModal } from "../components/FolderPickerModal";
import { Icon } from "../art/Icon";
import { Logo } from "../art/Logo";
import { StorageRing } from "../art/StorageRing";
import { ProgressRing } from "../art/ProgressRing";
import type { Disk, SetupShareInput, User } from "../types";
import { formatBytes } from "../utils";
import "./auth.css";

type DraftShare = SetupShareInput & { key: string };

/** The backup-share choice that means "the sample folder". The server fills in its real path. */
const SAMPLE_KEY = "__sample__";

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
  const [pickingFolder, setPickingFolder] = useState(false);
  const [folderReadOnly, setFolderReadOnly] = useState(false);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [step, setStep] = useState(0);
  // Off unless the person ticks it: nothing is created without that.
  const [sample, setSample] = useState(false);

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
    if (step === 1 && shares.length === 0 && !sample) {
      setError("Turn on at least one disk. Or tick the sample files option.");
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
    if (shares.length === 0 && !sample) {
      setError("Enable at least one share.");
      return;
    }
    if (!backupChoice) {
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
        backup: { share_path: backupChoice === SAMPLE_KEY ? "" : backupChoice, folder },
        ...(sample ? { sample_files: true } : {}),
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

  const steps = ["Account", "Storage", "Backup"];
  // With only the sample folder ticked there is nothing else to pick, so it is the backup share.
  const backupChoice = backupSharePath || (sample ? SAMPLE_KEY : "");

  function toggleSample(on: boolean) {
    setSample(on);
    if (!on && backupSharePath === SAMPLE_KEY) setBackupSharePath(shares[0]?.path ?? "");
  }

  return (
    <div className="auth-shell setup">
      <div className="auth-glow" aria-hidden="true" />
      <div className="auth-card card wide">
        <div className="auth-brand reveal">
          <Logo size={56} animated />
          <h1>Set up Pocket NAS</h1>
          <p className="muted">Three short steps. You can change disks later.</p>
        </div>

        <ol className="wz-steps" aria-label="Progress">
          {steps.map((label, index) => (
            <li
              key={label}
              className={index === step ? "on" : index < step ? "done" : ""}
              aria-current={index === step ? "step" : undefined}
            >
              <span className="wz-dot">{index < step ? <Icon name="check" size={14} /> : index + 1}</span>
              <span className="wz-label">{label}</span>
            </li>
          ))}
          <span className="wz-track" aria-hidden="true">
            <span className="wz-fill" style={{ width: `${(step / (steps.length - 1)) * 100}%` }} />
          </span>
        </ol>

        <form onSubmit={onSubmit}>
          <div key={step} className="wz-panel">
            {step === 0 && (
              <section>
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
              </section>
            )}

            {step === 1 && (
              <>
                <section>
                  <h2>Choose what to share</h2>
                  <p className="muted">Tap Enable on a disk. Nothing is shared until you finish.</p>
                  {diskError && <p className="error">{diskError}</p>}
                  <div className="su-disks">
                    {disks.map((disk) => {
                      const enabled = shares.some((s) => s.path === disk.path);
                      const isEnabling = enablingDisk === disk.path;
                      const used = Math.max(0, disk.total_bytes - disk.free_bytes);
                      return (
                        <div key={disk.path} className={`su-disk${enabled ? " is-on" : ""}`}>
                          <div className="su-disk-main">
                            <div style={{ "--ring-size": "64px" } as React.CSSProperties}>
                              <StorageRing used={used} total={disk.total_bytes} kind={disk.kind} label={disk.name} />
                            </div>
                            <div className="su-disk-meta">
                              <div className="su-disk-head">
                                <strong>{disk.name}</strong>
                                <span className="chip">{disk.kind}</span>
                              </div>
                              <div className="muted small">{disk.path}</div>
                              <div className="muted small num">
                                {formatBytes(disk.free_bytes)} free of {formatBytes(disk.total_bytes)}
                              </div>
                            </div>
                            {enabled ? (
                              <span className="chip ok">
                                <Icon name="check" size={14} />
                                Enabled
                              </span>
                            ) : (
                              !isEnabling && (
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
                              )
                            )}
                          </div>
                          {isEnabling && !enabled && (
                            <div className="su-enable">
                              <div className="field">
                                <label htmlFor={`share-name-${disk.path}`}>Share name</label>
                                <input
                                  id={`share-name-${disk.path}`}
                                  type="text"
                                  value={diskShareName}
                                  onChange={(ev) => setDiskShareName(ev.target.value)}
                                  placeholder={disk.name}
                                />
                              </div>
                              <label className="check-row">
                                <input
                                  type="checkbox"
                                  checked={diskReadOnly}
                                  onChange={(ev) => setDiskReadOnly(ev.target.checked)}
                                />
                                Read-only
                              </label>
                              <div className="row">
                                <button type="button" className="primary" onClick={() => confirmEnableDisk(disk)}>
                                  Add share
                                </button>
                                <button type="button" className="ghost" onClick={() => setEnablingDisk(null)}>
                                  Cancel
                                </button>
                              </div>
                            </div>
                          )}
                        </div>
                      );
                    })}
                  </div>
                  {disks.length === 0 && !diskError && <p className="muted">No disks reported by the system.</p>}
                </section>

                <section>
                  <h2>Add folder</h2>
                  <div className="su-folder">
                    <div className="field">
                      <label htmlFor="folder-path">Folder path</label>
                      <div className="path-picker-row">
                        <input
                          id="folder-path"
                          type="text"
                          placeholder="Choose a folder…"
                          value={folderPath}
                          onChange={(ev) => setFolderPath(ev.target.value)}
                        />
                        <button type="button" className="path-picker-btn" onClick={() => setPickingFolder(true)}>
                          <Icon name="folder" size={16} />
                          Browse
                        </button>
                      </div>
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
                    <label className="check-row">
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
                </section>

                <section className="su-sample">
                  <h2>Optional: try it with sample files</h2>
                  <label className="check-row">
                    <input type="checkbox" checked={sample} onChange={(ev) => toggleSample(ev.target.checked)} />
                    Add a sample folder so you can try Pocket NAS
                  </label>
                  <p className="muted small">
                    Makes a &ldquo;Sample files&rdquo; folder inside Pocket NAS&rsquo;s own data folder, with made-up photos, notes and
                    spreadsheets (plus a few duplicates and junk files for Tidy up to find). Nothing else on this computer is
                    touched, and nothing is created unless you tick this and finish setup. Remove it any time in Settings.
                  </p>
                </section>

                {shares.length > 0 && (
                  <section>
                    <h2>Shares to create</h2>
                    <div className="su-drafts">
                      {shares.map((s) => (
                        <div key={s.key} className="su-draft">
                          <div className="su-disk-meta">
                            <strong>{s.name}</strong>
                            <div className="muted small">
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
                  </section>
                )}
              </>
            )}

            {step === 2 && (
              <section>
                <h2>Where phones save photos</h2>
                <div className="field">
                  <label htmlFor="backup-share">Backup share</label>
                  <select
                    id="backup-share"
                    value={backupChoice}
                    onChange={(ev) => setBackupSharePath(ev.target.value)}
                    disabled={shares.length === 0 && !sample}
                  >
                    {shares.length === 0 && !sample && <option value="">—</option>}
                    {shares.map((s) => (
                      <option key={s.key} value={s.path}>
                        {s.name}
                      </option>
                    ))}
                    {sample && <option value={SAMPLE_KEY}>Sample files</option>}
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
              </section>
            )}
          </div>

          <div className="auth-error" role="alert">
            {error}
          </div>

          <div className="wz-nav">
            {step > 0 && (
              <button type="button" className="ghost" onClick={() => setStep((current) => current - 1)}>
                Back
              </button>
            )}
            {step < 2 ? (
              <button key="next" type="button" className="primary" onClick={goNext}>
                Next
              </button>
            ) : (
              <button key="finish" type="submit" className="primary auth-submit" disabled={busy}>
                {busy && <ProgressRing value={null} size={18} label="Setting up" />}
                {busy ? "Setting up…" : "Finish"}
              </button>
            )}
          </div>
        </form>
      </div>
      {pickingFolder && (
        <FolderPickerModal
          title="Choose folder to share"
          initialPath={folderPath}
          onSelect={(chosen, label) => {
            setFolderPath(chosen);
            if (!folderName.trim()) setFolderName(label);
            setPickingFolder(false);
          }}
          onClose={() => setPickingFolder(false)}
        />
      )}
    </div>
  );
}
