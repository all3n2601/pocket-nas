import { FormEvent, useEffect, useRef, useState } from "react";
import { ApiException, getMe, postLogin } from "../api";
import { Logo } from "../art/Logo";
import { ProgressRing } from "../art/ProgressRing";
import type { User } from "../types";
import { lockoutMessage, navigate } from "../utils";
import "./auth.css";

type Props = {
  setupRequired: boolean;
  onLoggedIn: (user: User) => void;
};

export function Login({ setupRequired, onLoggedIn }: Props) {
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [shaking, setShaking] = useState(false);
  const timer = useRef<number>(0);

  useEffect(() => () => window.clearTimeout(timer.current), []);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setError("");
    setBusy(true);
    try {
      await postLogin(username.trim(), password);
      const me = await getMe();
      onLoggedIn(me);
    } catch (err) {
      setError(
        err instanceof ApiException
          ? err.status === 429
            ? lockoutMessage(err.retryAfter ?? 900)
            : err.message
          : "Could not sign in.",
      );
      setShaking(true);
      window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => setShaking(false), 450);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="auth-shell">
      <div className="auth-glow" aria-hidden="true" />
      <div className={`auth-card card${shaking ? " shake" : ""}`}>
        <div className="auth-brand reveal" style={{ "--i": 0 } as React.CSSProperties}>
          <Logo size={64} animated />
          <h1>Welcome back</h1>
          <p className="muted">Sign in to your Pocket NAS.</p>
        </div>
        <form onSubmit={onSubmit}>
          <div className="field reveal" style={{ "--i": 1 } as React.CSSProperties}>
            <label htmlFor="login-user">Username</label>
            <input
              id="login-user"
              type="text"
              autoComplete="username"
              value={username}
              onChange={(ev) => setUsername(ev.target.value)}
              required
            />
          </div>
          <div className="field reveal" style={{ "--i": 2 } as React.CSSProperties}>
            <label htmlFor="login-pass">Password</label>
            <input
              id="login-pass"
              type="password"
              autoComplete="current-password"
              value={password}
              onChange={(ev) => setPassword(ev.target.value)}
              required
            />
          </div>
          <div className="auth-error" role="alert">
            {error}
          </div>
          <button type="submit" className="primary auth-submit reveal" style={{ "--i": 3 } as React.CSSProperties} disabled={busy}>
            {busy && <ProgressRing value={null} size={18} label="Signing in" />}
            {busy ? "Signing in…" : "Sign in"}
          </button>
        </form>
        {setupRequired && (
          <p className="auth-foot">
            <a
              href="/setup"
              onClick={(e) => {
                e.preventDefault();
                navigate("/setup");
              }}
            >
              Set up this device
            </a>
          </p>
        )}
      </div>
    </div>
  );
}
