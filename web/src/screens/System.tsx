import { FormEvent, useCallback, useEffect, useState } from "react";
import { ApiException, createUser, deleteUser, getActivity, getHealthReport, getShares, getUsers, postLogout } from "../api";
import { Icon } from "../art/Icon";
import { ShieldArt } from "../art/Illustrations";
import { AppShell } from "../components/AppShell";
import type { ActivityEvent, HealthReport, Share, UserAccount } from "../types";
import { formatBytes, navigate, timeAgo } from "../utils";
import "./features.css";

type Props = { username: string; onLogout: () => void };

export function System({ username, onLogout }: Props) {
  const [tab, setTab] = useState<"health" | "activity" | "users">("health");
  const [shares, setShares] = useState<Share[]>([]);
  const [health, setHealth] = useState<HealthReport | null>(null);
  const [events, setEvents] = useState<ActivityEvent[]>([]);
  const [users, setUsers] = useState<UserAccount[]>([]);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  const [newUser, setNewUser] = useState("");
  const [newPass, setNewPass] = useState("");
  const [newRole, setNewRole] = useState("member");

  const load = useCallback(async () => {
    const [s, h, a, u] = await Promise.allSettled([getShares(), getHealthReport(), getActivity(), getUsers()]);
    const errs: string[] = [];
    if (s.status === "fulfilled") setShares(s.value);
    else errs.push("shares");
    if (h.status === "fulfilled") setHealth(h.value);
    else errs.push("health");
    if (a.status === "fulfilled") setEvents(a.value);
    else errs.push("activity");
    if (u.status === "fulfilled") setUsers(u.value);
    else errs.push("users");
    if (errs.length > 0) setError(`Could not load: ${errs.join(", ")}.`);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function onAddUser(e: FormEvent) {
    e.preventDefault();
    setError("");
    setNotice("");
    try {
      const created = await createUser(newUser.trim(), newPass, newRole);
      setUsers((cur) => [...cur, created]);
      setNewUser("");
      setNewPass("");
      setNotice(`Added account "${created.username}".`);
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not create user.");
    }
  }

  async function onDeleteUser(u: UserAccount) {
    setError("");
    try {
      await deleteUser(u.id);
      setUsers((cur) => cur.filter((x) => x.id !== u.id));
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not remove user.");
    }
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  return (
    <AppShell shares={shares} onSelectShare={(id) => navigate(`/files?share=${id}`)} currentPath="/system" onLogout={() => void handleLogout()}>
      <header className="st-hero reveal">
        <div>
          <span className="eyebrow">
            <Icon name="shield" size={14} />
            Protect &amp; audit
          </span>
          <h1>System &amp; safety</h1>
          <p className="muted">Monitor disk health alerts, inspect activity logs, and manage user accounts.</p>
        </div>
        <div className="st-hero-meta">
          <ShieldArt />
        </div>
      </header>

      {error && <p className="st-banner error" role="alert"><Icon name="warning" size={16} />{error}</p>}
      {notice && <p className="st-banner notice" role="status"><Icon name="check" size={16} />{notice}</p>}

      {health && (
        <div className="sy-stats">
          <div className="sy-stat card">
            <span className="home-stat-label">Disks online</span>
            <strong className="num">{health.summary.disks_online}/{health.summary.disks_total}</strong>
          </div>
          <div className="sy-stat card">
            <span className="home-stat-label">Shares online</span>
            <strong className="num">{health.summary.shares_online}/{health.summary.shares_total}</strong>
          </div>
          <div className="sy-stat card">
            <span className="home-stat-label">Trash size</span>
            <strong className="num">{formatBytes(health.summary.trash_bytes)}</strong>
          </div>
          <div className="sy-stat card">
            <span className="home-stat-label">Snapshots</span>
            <strong className="num">{health.summary.version_snapshots}</strong>
          </div>
        </div>
      )}

      <div className="sy-tabs" role="tablist">
        <button type="button" role="tab" aria-selected={tab === "health"} className={tab === "health" ? "on" : ""} onClick={() => setTab("health")}>Health &amp; alerts</button>
        <button type="button" role="tab" aria-selected={tab === "activity"} className={tab === "activity" ? "on" : ""} onClick={() => setTab("activity")}>Activity log ({events.length})</button>
        <button type="button" role="tab" aria-selected={tab === "users"} className={tab === "users" ? "on" : ""} onClick={() => setTab("users")}>People ({users.length})</button>
      </div>

      {tab === "health" && (
        <section className="feat-card card">
          <h2>Alerts</h2>
          {!health || health.alerts.length === 0 ? (
            <div className="feat-row">
              <span className="feat-icon-badge ok"><Icon name="check" size={18} /></span>
              <span className="feat-row-copy">
                <strong>All systems healthy</strong>
                <span className="small muted">No disk space warnings or offline shares detected.</span>
              </span>
            </div>
          ) : (
            <ul className="feat-list">
              {health.alerts.map((a, idx) => (
                <li key={idx} className="feat-row">
                  <span className={`feat-icon-badge ${a.level === "critical" ? "bad" : a.level === "warning" ? "warn" : ""}`}>
                    <Icon name="warning" size={18} />
                  </span>
                  <span className="feat-row-copy">
                    <strong>{a.title}</strong>
                    <span className="small muted">{a.detail}</span>
                  </span>
                  <span className={`chip ${a.level === "critical" ? "bad" : ""}`}>{a.level}</span>
                </li>
              ))}
            </ul>
          )}
        </section>
      )}

      {tab === "activity" && (
        <section className="feat-card card">
          <h2>Recent activity</h2>
          {events.length === 0 ? (
            <p className="muted small">No events logged yet. File moves, snapshots, share links, and user actions appear here.</p>
          ) : (
            <ul className="feat-list">
              {events.map((ev) => (
                <li key={ev.id} className="feat-row">
                  <span className="feat-icon-badge"><Icon name="file-text" size={16} /></span>
                  <span className="feat-row-copy">
                    <strong>{ev.actor} · {ev.action}</strong>
                    <span className="feat-row-mono trunc">{ev.target}{ev.detail ? ` — ${ev.detail}` : ""}</span>
                  </span>
                  <span className="small muted num">{timeAgo(ev.created_at)}</span>
                </li>
              ))}
            </ul>
          )}
        </section>
      )}

      {tab === "users" && (
        <div className="feat-grid">
          <section className="feat-card card">
            <h2>Accounts</h2>
            <ul className="feat-list">
              {users.map((u) => (
                <li key={u.id} className="feat-row">
                  <span className="feat-icon-badge"><Icon name="lock" size={16} /></span>
                  <span className="feat-row-copy">
                    <strong>{u.username}</strong>
                    <span className="small muted">Role: {u.role}</span>
                  </span>
                  {u.username === username ? (
                    <span className="chip ok">You</span>
                  ) : (
                    <button type="button" className="ghost danger" aria-label={`Delete ${u.username}`} onClick={() => void onDeleteUser(u)}>
                      <Icon name="trash" size={15} />
                    </button>
                  )}
                </li>
              ))}
            </ul>
          </section>

          <form className="feat-card card" onSubmit={(e) => void onAddUser(e)}>
            <h2>Add account</h2>
            <div className="sy-user-form">
              <div className="field">
                <label htmlFor="u-name">Username</label>
                <input id="u-name" type="text" value={newUser} onChange={(e) => setNewUser(e.target.value)} required />
              </div>
              <div className="field">
                <label htmlFor="u-pass">Password</label>
                <input id="u-pass" type="password" value={newPass} onChange={(e) => setNewPass(e.target.value)} required minLength={8} />
              </div>
              <div className="field">
                <label htmlFor="u-role">Role</label>
                <select id="u-role" value={newRole} onChange={(e) => setNewRole(e.target.value)}>
                  <option value="member">Member</option>
                  <option value="admin">Admin</option>
                </select>
              </div>
            </div>
            <button type="submit" className="primary">
              <Icon name="plus" size={16} />
              Add user
            </button>
          </form>
        </div>
      )}
    </AppShell>
  );
}
