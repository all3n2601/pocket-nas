import { FormEvent, useEffect, useState } from "react";
import { ApiException, getAiSettings, getMe, getShares, postLogout, putAiSettings, sendAiChat } from "../api";
import { Icon } from "../art/Icon";
import { AssistantArt } from "../art/Illustrations";
import { AppShell } from "../components/AppShell";
import type { AiChatResponse, AiSettings, Share } from "../types";
import { navigate } from "../utils";
import "./features.css";

type Props = { onLogout: () => void };
type ChatMsg = { role: "user" | "assistant"; text: string; matches?: AiChatResponse["matches"]; provider?: string };

export function Assistant({ onLogout }: Props) {
  const [shares, setShares] = useState<Share[]>([]);
  const [settings, setSettings] = useState<AiSettings | null>(null);
  const [provider, setProvider] = useState("openai");
  const [model, setModel] = useState("gpt-4o-mini");
  const [baseUrl, setBaseUrl] = useState("");
  const [apiKey, setApiKey] = useState("");
  const [allowed, setAllowed] = useState<number[]>([]);
  const [notice, setNotice] = useState("");
  const [error, setError] = useState("");
  const [saving, setSaving] = useState(false);
  // Only an owner or admin may change the provider, base URL or key; everyone else just chats.
  const [isAdmin, setIsAdmin] = useState(false);

  const [prompt, setPrompt] = useState("");
  const [sending, setSending] = useState(false);
  const [messages, setMessages] = useState<ChatMsg[]>([
    {
      role: "assistant",
      text: "Ask me to find files, summarize what's in your enabled shares, or suggest how to organize folders. Every share starts disabled until you opt it in on the right.",
      provider: "pocket-nas",
    },
  ]);

  useEffect(() => {
    Promise.all([getShares(), getAiSettings(), getMe()])
      .then(([s, ai, me]) => {
        setIsAdmin(me.role === "owner" || me.role === "admin");
        setShares(s);
        setSettings(ai);
        setProvider(ai.provider);
        setModel(ai.model);
        setBaseUrl(ai.base_url);
        setAllowed(ai.allowed_share_ids);
      })
      .catch((err) => setError(err instanceof ApiException ? err.message : "Could not load AI settings."));
  }, []);

  async function saveSettings(e: FormEvent) {
    e.preventDefault();
    setError("");
    setNotice("");
    // The saved key is tied to the provider and base URL it was saved for.
    const targetChanged = settings !== null && (provider !== settings.provider || (provider === "compatible" ? baseUrl.trim() : "") !== settings.base_url);
    if (settings?.has_api_key && targetChanged && !apiKey.trim()) {
      setError("You changed the provider or base URL. Enter a new API key, or remove the saved key, so the old one is never sent to a new place.");
      return;
    }
    setSaving(true);
    try {
      await putAiSettings({
        provider,
        model,
        base_url: baseUrl,
        api_key: apiKey.trim() || undefined,
        allowed_share_ids: allowed,
      });
      setApiKey("");
      setSettings(await getAiSettings());
      setNotice("AI settings saved. Keys are stored encrypted on this server and never sent back.");
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not save AI settings.");
    } finally {
      setSaving(false);
    }
  }

  async function onSend(e: FormEvent) {
    e.preventDefault();
    const q = prompt.trim();
    if (!q || sending) return;
    setPrompt("");
    setMessages((cur) => [...cur, { role: "user", text: q }]);
    setSending(true);
    try {
      const res = await sendAiChat(q);
      setMessages((cur) => [...cur, { role: "assistant", text: res.reply, matches: res.matches, provider: res.provider }]);
    } catch (err) {
      setMessages((cur) => [
        ...cur,
        { role: "assistant", text: err instanceof ApiException ? err.message : "Could not reach the assistant." },
      ]);
    } finally {
      setSending(false);
    }
  }

  function toggleShare(id: number) {
    setAllowed((cur) => (cur.includes(id) ? cur.filter((x) => x !== id) : [...cur, id]));
  }

  function onProviderChange(next: string) {
    setProvider(next);
    const defaults = settings?.providers.find((p) => p.id === next);
    if (defaults) setModel(defaults.default_model);
  }

  async function clearApiKey() {
    setError("");
    setNotice("");
    setSaving(true);
    try {
      await putAiSettings({ provider, model, base_url: baseUrl, allowed_share_ids: allowed, clear_key: true });
      setApiKey("");
      setSettings(await getAiSettings());
      setNotice("Saved API key removed.");
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not clear API key.");
    } finally {
      setSaving(false);
    }
  }

  function openMatch(shareId: number, path: string, isDir: boolean) {
    const slash = path.lastIndexOf("/");
    const dir = isDir ? path : slash < 0 ? "" : path.slice(0, slash);
    const q = new URLSearchParams({ share: String(shareId) });
    if (dir) q.set("path", dir);
    navigate(`/files?${q}`);
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  return (
    <AppShell shares={shares} onSelectShare={(id) => navigate(`/files?share=${id}`)} currentPath="/assistant" onLogout={() => void handleLogout()}>
      <header className="st-hero reveal">
        <div>
          <span className="eyebrow">
            <Icon name="sparkles" size={14} />
            AI assistant
          </span>
          <h1>Ask your vault</h1>
          <p className="muted">Bring your own API key (OpenAI, Anthropic, Gemini, or local Ollama). Searches your content index first.</p>
        </div>
        <div className="st-hero-meta">
          <AssistantArt />
        </div>
      </header>

      {error && <p className="st-banner error" role="alert"><Icon name="warning" size={16} />{error}</p>}
      {notice && <p className="st-banner notice" role="status"><Icon name="check" size={16} />{notice}</p>}

      <div className="ai-layout">
        <section className="ai-chat-card card">
          <div className="ai-messages" aria-live="polite">
            {messages.map((m, i) => (
              <div key={i} className={`ai-msg ${m.role}`}>
                <span>{m.text}</span>
                {m.matches && m.matches.length > 0 && (
                  <div className="ai-matches">
                    {m.matches.slice(0, 6).map((hit) => (
                      <button
                        key={`${hit.share_id}:${hit.path}`}
                        type="button"
                        className="ai-match-pill"
                        onClick={() => openMatch(hit.share_id, hit.path, hit.is_dir)}
                      >
                        {hit.share_name}/{hit.name}
                      </button>
                    ))}
                  </div>
                )}
              </div>
            ))}
          </div>
          <form className="ai-composer" onSubmit={(e) => void onSend(e)}>
            <input
              type="text"
              placeholder="Find my 2026 tax PDFs or summarize recent docs…"
              value={prompt}
              onChange={(e) => setPrompt(e.target.value)}
            />
            <button type="submit" className="primary" disabled={sending || !prompt.trim()}>
              <Icon name="sparkles" size={16} />
              {sending ? "Thinking…" : "Ask"}
            </button>
          </form>
        </section>

        {!isAdmin && (
          <section className="feat-card card">
            <div className="feat-card-head">
              <div>
                <h2>Provider &amp; privacy</h2>
                <p className="muted small">
                  Provider: {settings?.provider ?? "…"}. Only an owner or admin can change the provider, API key or which shares the assistant may read.
                </p>
              </div>
            </div>
          </section>
        )}
        {isAdmin && (
        <form className="feat-card card" onSubmit={(e) => void saveSettings(e)}>
          <div className="feat-card-head">
            <div>
              <h2>Provider &amp; privacy</h2>
              <p className="muted small">Keys are encrypted locally on disk and never logged or echoed.</p>
            </div>
          </div>

          <div className="field">
            <label htmlFor="ai-provider">Provider</label>
            <select id="ai-provider" value={provider} onChange={(e) => onProviderChange(e.target.value)}>
              <option value="openai">OpenAI</option>
              <option value="anthropic">Anthropic</option>
              <option value="gemini">Google Gemini</option>
              <option value="compatible">OpenAI-compatible (Ollama / LM Studio)</option>
            </select>
          </div>
          <div className="field">
            <label htmlFor="ai-model">Model</label>
            <input id="ai-model" type="text" value={model} onChange={(e) => setModel(e.target.value)} placeholder="gpt-4o-mini" />
          </div>
          {provider === "compatible" && (
            <div className="field">
              <label htmlFor="ai-url">Base URL</label>
              <input id="ai-url" type="text" value={baseUrl} onChange={(e) => setBaseUrl(e.target.value)} placeholder="http://127.0.0.1:11434/v1" />
            </div>
          )}
          <div className="field">
            <label htmlFor="ai-key">{settings?.has_api_key ? "Replace API key (leave blank to keep)" : "API key"}</label>
            <input id="ai-key" type="password" value={apiKey} onChange={(e) => setApiKey(e.target.value)} placeholder={settings?.has_api_key ? "••••••••••••" : "sk-…"} />
          </div>

          <div className="field">
            <label>Allowed shares (all off by default)</label>
            <div className="ai-share-checks">
              {shares.map((s) => (
                <label key={s.id} className="ai-share-item">
                  <span>{s.name}</span>
                  <input type="checkbox" checked={allowed.includes(s.id)} onChange={() => toggleShare(s.id)} />
                </label>
              ))}
              {shares.length === 0 && <p className="muted small">Add a share in Settings first.</p>}
            </div>
          </div>

          <button type="submit" className="primary" disabled={saving}>
            <Icon name="check" size={16} />
            {saving ? "Saving…" : "Save AI settings"}
          </button>
          {settings?.has_api_key && (
            <button type="button" className="ghost danger" disabled={saving} onClick={() => void clearApiKey()}>
              Remove saved API key
            </button>
          )}
        </form>
        )}
      </div>
    </AppShell>
  );
}
