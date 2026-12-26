import { useEffect, useState } from "react";
import { ApiException, downloadDatabaseBackup, getDatabaseBackupStatus } from "../../api";
import { Icon } from "../../art/Icon";
import type { DatabaseBackupStatus } from "../../types";
import { timeAgo } from "../../utils";

/** Administrators only: download a copy of the server's own database and see the automatic backups. */
export function DatabaseBackupPanel() {
  const [status, setStatus] = useState<DatabaseBackupStatus | null>(null);
  const [hidden, setHidden] = useState(false);
  const [statusFailed, setStatusFailed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    let live = true;
    getDatabaseBackupStatus()
      .then((next) => live && setStatus(next))
      .catch((err) => {
        if (!live) return;
        // Not an administrator: this panel is simply not for them.
        if (err instanceof ApiException && (err.status === 403 || err.status === 401)) setHidden(true);
        else setStatusFailed(true);
      });
    return () => {
      live = false;
    };
  }, []);

  async function download() {
    if (busy) return;
    setBusy(true);
    setError("");
    setDone(false);
    try {
      const { blob, filename } = await downloadDatabaseBackup();
      const url = URL.createObjectURL(blob);
      const link = document.createElement("a");
      link.href = url;
      link.download = filename;
      document.body.appendChild(link);
      link.click();
      link.remove();
      window.setTimeout(() => URL.revokeObjectURL(url), 10_000);
      setDone(true);
    } catch (err) {
      if (err instanceof ApiException && err.status === 429) {
        const wait = err.retryAfter ?? 30;
        setError(`A backup was just made. Try again in ${wait} second${wait === 1 ? "" : "s"}.`);
      } else if (err instanceof ApiException && err.status === 403) {
        setHidden(true);
      } else {
        setError("Could not create the backup. Try again.");
      }
    } finally {
      setBusy(false);
    }
  }

  if (hidden) return null;

  return (
    <section className="st-section" aria-labelledby="dbbackup-title">
      <header className="st-section-head">
        <div>
          <h2 id="dbbackup-title">Database backup</h2>
          <p className="muted">
            A copy of Pocket NAS&rsquo;s own settings: accounts, folders, tags, share links and activity. Your files are not in it.
          </p>
        </div>
      </header>

      <div className="st-callout" role="note">
        <Icon name="shield" size={18} />
        <p>
          <strong>Keep this file private.</strong> It holds everyone&rsquo;s password hashes and your share links. Store it somewhere only you can open, and
          never send it to anyone.
        </p>
      </div>

      <dl className="st-group card st-facts">
        <div className="st-fact">
          <dt>Download</dt>
          <dd>
            <span>Save a copy to this device now.</span>
            {done && (
              <span className="small st-ok" role="status">
                Backup downloaded.
              </span>
            )}
            {error && (
              <span className="small error" role="alert">
                {error}
              </span>
            )}
          </dd>
          <button type="button" className="primary" onClick={() => void download()} disabled={busy}>
            {busy ? "Preparing…" : "Download backup"}
          </button>
        </div>
        <div className="st-fact">
          <dt>Automatic</dt>
          <dd>
            {statusFailed ? (
              <span className="muted">Could not load the automatic backup status.</span>
            ) : status === null ? (
              <span className="muted">Loading…</span>
            ) : !status.automatic_enabled ? (
              <span>Off</span>
            ) : (
              <>
                <span>
                  {status.last_automatic_at ? `Last backup ${timeAgo(status.last_automatic_at)}` : "No automatic backup yet"}
                </span>
                <span className="small muted">
                  Once a day, keeping the newest {status.keep}. Saved on the server in <code>{status.directory}</code>.
                </span>
              </>
            )}
          </dd>
        </div>
      </dl>

      <details className="st-restore card">
        <summary>How to restore a backup</summary>
        <ol>
          <li>Stop Pocket NAS on the computer that runs it.</li>
          <li>
            In a terminal, run <code>pocket-nas-server --restore-db path/to/backup.db</code>. Your current database is kept next to it, named{" "}
            <code>hearth.db.before-restore-…</code>.
          </li>
          <li>Start Pocket NAS again. Everyone signs in again, and the assistant API key (if you use one) has to be entered again.</li>
        </ol>
        <p className="small muted">The files on your shared folders are not part of this backup. Back those up separately.</p>
      </details>
    </section>
  );
}
