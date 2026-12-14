import { FormEvent, useState } from "react";
import { ApiException, getMe, postLogin } from "../api";
import { Icon } from "../components/Icon";
import type { User } from "../types";
import { navigate } from "../utils";

type Props = {
  setupRequired: boolean;
  onLoggedIn: (user: User) => void;
};

export function Login({ setupRequired, onLoggedIn }: Props) {
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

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
        err instanceof ApiException ? err.message : "Could not sign in.",
      );
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="auth-page">
      <div className="brand">
        <Icon name="lock" size={32} />
        <h1 className="wordmark">Hearth</h1>
      </div>
      <form onSubmit={onSubmit}>
        <div className="field">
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
        <div className="field">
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
        {error && <p className="error">{error}</p>}
        <button type="submit" className="primary" disabled={busy}>
          {busy ? "Signing in…" : "Sign in"}
        </button>
      </form>
      {setupRequired && (
        <p style={{ marginTop: "1.5rem" }}>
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
  );
}