import { useCallback, useEffect, useState, type FormEvent } from "react";
import { ApiException, createMcpToken, getMcpSettings, getMcpTokens, putMcpSettings, revokeMcpToken } from "../../api";
import { Icon } from "../../art/Icon";
import { Skeleton } from "../../ui/Skeleton";
import { Switch } from "../../ui/Switch";
import type { McpToken, McpTokenCreated, Share } from "../../types";
import { formatDate, timeAgo } from "../../utils";
import { claudeCodeCommand, claudeDesktopConfig, defaultEndpoint, isEndpointUrl } from "./agentSnippets";

type Props = { shares: Share[] };

const EXPIRY_CHOICES: { label: string; days: number | undefined }[] = [
  { label: "7 days", days: 7 },
  { label: "30 days", days: 30 },
  { label: "90 days", days: 90 },
  { label: "1 year", days: 365 },
  { label: "Never", days: undefined },
];

function message(err: unknown, fallback: string): string {
  if (err instanceof ApiException) return err.status === 403 ? "Only the owner or an admin can manage agent access." : err.message;
  return fallback;
}

function Copyable({ label, text, copied, onCopy, id }: { label: string; text: string; copied: string; onCopy: (text: string, id: string) => void; id: string }) {
  return (
    <div className="ag-copy">
      <div className="ag-copy-head">
        <span className="st-label">{label}</span>
        <button type="button" className="cn-copy-btn" onClick={() => onCopy(text, id)} aria-label={`Copy ${label}`}>
          <Icon name={copied === id ? "check" : "copy"} size={14} />
          {copied === id ? "Copied" : "Copy"}
        </button>
      </div>
      <pre className="ag-code" tabIndex={0}>
        {text}
      </pre>
    </div>
  );
}

export function AgentsPanel({ shares }: Props) {
  const [enabled, setEnabled] = useState<boolean | null>(null);
  const [tokens, setTokens] = useState<McpToken[] | null>(null);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [busy, setBusy] = useState(false);

  const [name, setName] = useState("");
  const [access, setAccess] = useState<"read" | "read-write">("read");
  const [picked, setPicked] = useState<number[]>([]);
  const [expiry, setExpiry] = useState<number | undefined>(90);
  const [created, setCreated] = useState<McpTokenCreated | null>(null);
  const [endpoint, setEndpoint] = useState(() => defaultEndpoint(window.location.origin));
  const [copied, setCopied] = useState("");
  const [confirmRevoke, setConfirmRevoke] = useState("");

  const load = useCallback(async () => {
    try {
      const [settings, list] = await Promise.all([getMcpSettings(), getMcpTokens()]);
      setEnabled(settings.enabled);
      setTokens(list);
    } catch (err) {
      setEnabled((cur) => cur ?? false);
      setTokens((cur) => cur ?? []);
      setError(message(err, "Could not load agent access."));
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function toggle(next: boolean) {
    setError("");
    setNotice("");
    setBusy(true);
    try {
      const saved = await putMcpSettings(next);
      setEnabled(saved.enabled);
      setNotice(saved.enabled ? "Agent access is on." : "Agent access is off. Agents can no longer connect.");
    } catch (err) {
      setError(message(err, "Could not change agent access."));
    } finally {
      setBusy(false);
    }
  }

  function togglePicked(id: number) {
    setPicked((cur) => (cur.includes(id) ? cur.filter((x) => x !== id) : [...cur, id]));
  }

  async function create(event: FormEvent) {
    event.preventDefault();
    if (busy || !name.trim() || picked.length === 0) return;
    setError("");
    setNotice("");
    setBusy(true);
    try {
      const made = await createMcpToken({ name: name.trim(), share_ids: picked, access, expires_in_days: expiry });
      setCreated(made);
      setName("");
      setPicked([]);
      setAccess("read");
      await load();
    } catch (err) {
      setError(message(err, "Could not create the token."));
    } finally {
      setBusy(false);
    }
  }

  async function revoke(token: McpToken) {
    setError("");
    setNotice("");
    setBusy(true);
    try {
      await revokeMcpToken(token.id);
      setConfirmRevoke("");
      setNotice(`Revoked ${token.name}. It stops working right away.`);
      await load();
    } catch (err) {
      setError(message(err, "Could not revoke the token."));
    } finally {
      setBusy(false);
    }
  }

  async function copy(text: string, id: string) {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(id);
      window.setTimeout(() => setCopied((cur) => (cur === id ? "" : cur)), 2000);
    } catch {
      setError("Could not copy. Select the text and copy it by hand.");
    }
  }

  const endpointOk = isEndpointUrl(endpoint);

  return (
    <section className="st-section ag-panel">
      <header className="st-section-head">
        <div>
          <h2>Agent access</h2>
          <p className="muted">Let an AI agent such as Claude Code, Claude Desktop or Cursor search and read the folders you pick.</p>
        </div>
      </header>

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

      <div className="st-group card ag-switch-card">
        <div className="ag-switch-copy">
          <strong>Allow AI agents to connect</strong>
          <span className="small muted">
            Off by default. While it is off, the address {defaultEndpoint(window.location.origin)} does not exist. Agents use their own tokens, never your sign-in.
          </span>
        </div>
        {enabled === null ? (
          <Skeleton width="44px" height="26px" radius="999px" />
        ) : (
          <Switch checked={enabled} disabled={busy} onChange={(next) => void toggle(next)} label="Allow AI agents to connect" />
        )}
      </div>

      <p className="ag-warning small" role="note">
        <Icon name="shield" size={16} />
        <span>
          Files can contain text written to trick an AI agent into doing something else. Give agents read-only access to as few folders as you can, and never your whole library.
        </span>
      </p>

      {created && (
        <div className="st-group card ag-created" role="region" aria-label="New agent token">
          <h3>Token created: {created.name}</h3>
          <p className="ag-once">
            <Icon name="warning" size={16} /> Copy it now. This is the only time it is shown.
          </p>
          <Copyable label="Token" text={created.token} copied={copied} onCopy={(t, id) => void copy(t, id)} id="token" />
          <div className="field">
            <label htmlFor="ag-endpoint">Address agents will use</label>
            <input id="ag-endpoint" value={endpoint} onChange={(event) => setEndpoint(event.target.value)} spellCheck={false} aria-invalid={!endpointOk} />
            <p className="small muted">
              Use an address the agent can reach, such as your Tailscale name. Do not forward a router port. See the remote access guide.
            </p>
          </div>
          {endpointOk ? (
            <>
              <Copyable label="Claude Code" text={claudeCodeCommand(endpoint, created.token)} copied={copied} onCopy={(t, id) => void copy(t, id)} id="code" />
              <Copyable label="Claude Desktop (claude_desktop_config.json)" text={claudeDesktopConfig(endpoint, created.token)} copied={copied} onCopy={(t, id) => void copy(t, id)} id="desktop" />
            </>
          ) : (
            <p className="error">Enter a full address that starts with http:// or https://.</p>
          )}
          <div>
            <button type="button" className="primary" onClick={() => setCreated(null)}>
              I have saved it
            </button>
          </div>
        </div>
      )}

      <form className="st-group card st-form" onSubmit={(event) => void create(event)} aria-label="Create an agent token">
        <h3>New token</h3>
        <div className="field">
          <label htmlFor="ag-name">Name</label>
          <input id="ag-name" value={name} maxLength={64} placeholder="Claude Code on my laptop" onChange={(event) => setName(event.target.value)} required />
        </div>
        <div className="field">
          <span className="st-label" id="ag-folders-label">
            Folders it may use
          </span>
          {shares.length === 0 ? (
            <p className="muted small">Add a folder first.</p>
          ) : (
            <div className="st-choices" role="group" aria-labelledby="ag-folders-label">
              {shares.map((share) => (
                <button key={share.id} type="button" className={picked.includes(share.id) ? "on" : ""} aria-pressed={picked.includes(share.id)} onClick={() => togglePicked(share.id)}>
                  <Icon name="folder" size={16} />
                  {share.name}
                </button>
              ))}
            </div>
          )}
          <p className="small muted">None is chosen to start with. The agent sees nothing else.</p>
        </div>
        <div className="field">
          <span className="st-label" id="ag-access-label">
            What it may do
          </span>
          <div className="st-choices" role="group" aria-labelledby="ag-access-label">
            <button type="button" className={access === "read" ? "on" : ""} aria-pressed={access === "read"} onClick={() => setAccess("read")}>
              Read only
            </button>
            <button type="button" className={access === "read-write" ? "on" : ""} aria-pressed={access === "read-write"} onClick={() => setAccess("read-write")}>
              Read and organise
            </button>
          </div>
          <p className="small muted">
            {access === "read"
              ? "Search, list and read text files."
              : "Also create folders, write text files, move files and move them to the trash. Nothing is ever deleted for good."}
          </p>
        </div>
        <div className="field">
          <label htmlFor="ag-expiry">Expires</label>
          <select id="ag-expiry" value={expiry ?? "never"} onChange={(event) => setExpiry(event.target.value === "never" ? undefined : Number(event.target.value))}>
            {EXPIRY_CHOICES.map((choice) => (
              <option key={choice.label} value={choice.days ?? "never"}>
                {choice.label}
              </option>
            ))}
          </select>
        </div>
        <div>
          <button type="submit" className="primary" disabled={busy || !name.trim() || picked.length === 0}>
            Create token
          </button>
        </div>
      </form>

      <section className="ag-tokens" aria-labelledby="ag-tokens-title">
        <h3 id="ag-tokens-title">Tokens</h3>
        {tokens === null ? (
          <div className="st-group card dv-list">
            <div className="dv-row">
              <Skeleton width="40%" height="1rem" />
            </div>
          </div>
        ) : tokens.length === 0 ? (
          <p className="muted">No tokens yet.</p>
        ) : (
          <ul className="st-group card ag-list">
            {tokens.map((token) => (
              <li key={token.id} className="ag-row">
                <span className="dv-icon">
                  <Icon name="sparkles" size={22} />
                </span>
                <span className="dv-copy">
                  <strong className="trunc" title={token.name}>
                    {token.name}
                  </strong>
                  <span className="small muted">
                    {token.shares.length > 0 ? token.shares.map((s) => s.name).join(", ") : "No folders"}
                  </span>
                  <span className="small muted">
                    {token.last_used_at ? `Last used ${timeAgo(token.last_used_at)}${token.last_used_ip ? ` from ${token.last_used_ip}` : ""}` : "Never used"}
                    {" · "}
                    {token.expires_at ? (token.expired ? `Expired ${formatDate(token.expires_at)}` : `Expires ${formatDate(token.expires_at)}`) : "Does not expire"}
                  </span>
                </span>
                <span className="ag-chips">
                  <span className={`chip${token.access === "read-write" ? " bad" : " ok"}`}>{token.access === "read-write" ? "Read and organise" : "Read only"}</span>
                  {token.expired && <span className="chip bad">Expired</span>}
                </span>
                {confirmRevoke === token.id ? (
                  <span className="ag-confirm" role="group" aria-label={`Confirm revoking ${token.name}`}>
                    <button type="button" className="danger" disabled={busy} onClick={() => void revoke(token)}>
                      Yes, revoke
                    </button>
                    <button type="button" className="ghost" onClick={() => setConfirmRevoke("")}>
                      Cancel
                    </button>
                  </span>
                ) : (
                  <button type="button" className="danger" disabled={busy} aria-label={`Revoke ${token.name}`} onClick={() => setConfirmRevoke(token.id)}>
                    Revoke
                  </button>
                )}
              </li>
            ))}
          </ul>
        )}
      </section>
    </section>
  );
}
