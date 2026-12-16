import { useCallback, useEffect, useState } from "react";
import { ApiException, getBackupDevices, getSessions, revokeOtherSessions, revokeSession } from "../../api";
import { Icon } from "../../art/Icon";
import { Skeleton } from "../../ui/Skeleton";
import type { BackupDevice, SessionInfo } from "../../types";
import { formatBytes, timeAgo } from "../../utils";

const PHONE = /iphone|ipad|android|pixel|phone|tablet/i;

function message(err: unknown, fallback: string): string {
  return err instanceof ApiException ? err.message : fallback;
}

export function DevicesPanel() {
  const [sessions, setSessions] = useState<SessionInfo[] | null>(null);
  const [backups, setBackups] = useState<BackupDevice[] | null>(null);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [busy, setBusy] = useState(false);
  const [confirmAll, setConfirmAll] = useState(false);

  const load = useCallback(async () => {
    try {
      const [s, b] = await Promise.all([getSessions(), getBackupDevices()]);
      setSessions(s);
      setBackups(b);
    } catch (err) {
      setSessions((cur) => cur ?? []);
      setBackups((cur) => cur ?? []);
      setError(message(err, "Could not load devices."));
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function signOut(session: SessionInfo) {
    setError("");
    setNotice("");
    setBusy(true);
    try {
      await revokeSession(session.id);
      await load();
    } catch (err) {
      setError(message(err, "Could not sign that device out."));
    } finally {
      setBusy(false);
    }
  }

  async function signOutOthers() {
    setError("");
    setNotice("");
    setBusy(true);
    try {
      const count = await revokeOtherSessions();
      setConfirmAll(false);
      setNotice(`Signed out ${count} other ${count === 1 ? "device" : "devices"}.`);
      await load();
    } catch (err) {
      setError(message(err, "Could not sign the other devices out."));
    } finally {
      setBusy(false);
    }
  }

  const others = (sessions ?? []).filter((s) => !s.current).length;

  return (
    <div className="dv-panel">
      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
      {notice && (
        <p className="notice" role="status">
          <Icon name="check" size={16} /> {notice}
        </p>
      )}

      <section className="dv-section">
        <h2>Signed in</h2>
        {sessions === null ? (
          <div className="dv-list card">
            {[0, 1].map((n) => (
              <div key={n} className="dv-row">
                <Skeleton width="40px" height="40px" radius="12px" />
                <Skeleton width="40%" height="1rem" />
              </div>
            ))}
          </div>
        ) : (
          <ul className="dv-list card">
            {sessions.map((s) => (
              <li key={s.id} className="dv-row">
                <span className="dv-icon">
                  <Icon name={PHONE.test(s.device_name) ? "phone" : "monitor"} size={22} />
                </span>
                <span className="dv-copy">
                  <strong className="trunc" title={s.device_name}>
                    {s.device_name}
                  </strong>
                  <span className="small muted">
                    {s.ip ? `${s.ip} · ` : ""}
                    {s.current ? "Active now" : `Last seen ${timeAgo(s.last_seen_at)}`}
                  </span>
                </span>
                {s.current ? (
                  <span className="chip ok">This device</span>
                ) : (
                  <button type="button" className="danger" disabled={busy} aria-label={`Sign out ${s.device_name}`} onClick={() => void signOut(s)}>
                    Sign out
                  </button>
                )}
              </li>
            ))}
          </ul>
        )}
        {others > 0 &&
          (confirmAll ? (
            <div className="dv-confirm" role="group" aria-label="Confirm sign out of other devices">
              <p>Sign out {others === 1 ? "the other device" : `all ${others} other devices`}? They will need to sign in again.</p>
              <div className="row">
                <button type="button" className="danger" disabled={busy} onClick={() => void signOutOthers()}>
                  Yes, sign them out
                </button>
                <button type="button" className="ghost" onClick={() => setConfirmAll(false)}>
                  Cancel
                </button>
              </div>
            </div>
          ) : (
            <button type="button" className="dv-all" onClick={() => setConfirmAll(true)}>
              Sign out all other devices
            </button>
          ))}
      </section>

      <section className="dv-section">
        <h2>Phone backups</h2>
        {backups === null ? (
          <div className="dv-list card">
            <div className="dv-row">
              <Skeleton width="40px" height="40px" radius="12px" />
              <Skeleton width="50%" height="1rem" />
            </div>
          </div>
        ) : backups.length === 0 ? (
          <p className="muted">No phones have backed up yet.</p>
        ) : (
          <ul className="dv-list card">
            {backups.map((d) => (
              <li key={d.device_id} className="dv-row">
                <span className="dv-icon">
                  <Icon name="phone" size={22} />
                </span>
                <span className="dv-copy">
                  <strong className="trunc" title={d.device_name}>
                    {d.device_name}
                  </strong>
                  <span className="small muted num">
                    {d.photos} {d.photos === 1 ? "photo" : "photos"} · {formatBytes(d.bytes)} · Last backup {timeAgo(d.last_backup_at)}
                  </span>
                </span>
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
