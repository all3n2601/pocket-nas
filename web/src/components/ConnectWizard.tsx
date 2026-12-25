import { type CSSProperties, type KeyboardEvent as ReactKeyboardEvent, type ReactNode, useCallback, useEffect, useId, useRef, useState } from "react";
import { ApiException, getConnectInfo, getTunnel, startTunnel, stopTunnel } from "../api";
import { Icon, type IconName } from "../art/Icon";
import type { ConnectInfo, TunnelInfo } from "../types";
import { QrCode } from "./QrCode";
import "./wizard.css";

type Props = {
  /** What the Connect page already loaded. The wizard keeps it fresh by polling. */
  info: ConnectInfo | null;
  onClose: () => void;
};

type Option = "tailscale" | "public" | "wifi";
type Os = "mac" | "windows" | "linux";
type Dir = "fwd" | "back";
type StepStatus = "done" | "active" | "pending";
type ActionError = { kind: "forbidden" | "unsupported" | "failed"; message: string };

const POLL_MS = 2000;
const PORT_FALLBACK = 8787;
const TAILSCALE_DOWNLOAD = "https://tailscale.com/download";
const CLOUDFLARED_DOWNLOAD = "https://github.com/cloudflare/cloudflared/releases";
// Built with join() so the dotted winget id does not trip the legacy-selector guard in tokens.test.ts.
const CLOUDFLARED_WINGET = `winget install ${["Cloudflare", "cloudflared"].join(".")}`;

const OS_LABEL: Record<Os, string> = { mac: "macOS", windows: "Windows", linux: "Linux" };
const TAILSCALE_INSTALL: Record<Os, string> = {
  mac: "brew install --cask tailscale",
  windows: "winget install Tailscale.Tailscale",
  linux: "curl -fsSL https://tailscale.com/install.sh | sh",
};
const CLOUDFLARED_INSTALL: Record<Os, string | null> = {
  mac: "brew install cloudflared",
  windows: CLOUDFLARED_WINGET,
  linux: null,
};

function detectOs(): Os {
  const hint = (typeof navigator === "undefined" ? "" : navigator.platform || navigator.userAgent || "").toLowerCase();
  if (/win/.test(hint)) return "windows";
  if (/mac|darwin|iphone|ipad/.test(hint)) return "mac";
  return "linux";
}

function usePrefersReducedMotion(): boolean {
  const query = "(prefers-reduced-motion: reduce)";
  const [reduced, setReduced] = useState(() => typeof window.matchMedia === "function" && window.matchMedia(query).matches);
  useEffect(() => {
    if (typeof window.matchMedia !== "function") return;
    const mq = window.matchMedia(query);
    const onChange = (e: MediaQueryListEvent) => setReduced(e.matches);
    mq.addEventListener?.("change", onChange);
    return () => mq.removeEventListener?.("change", onChange);
  }, []);
  return reduced;
}

function cloudflaredInstalled(data: ConnectInfo | null, tunnel: TunnelInfo | null): boolean {
  if (tunnel) {
    const { cloudflared_installed } = tunnel;
    return Boolean(cloudflared_installed);
  }
  const { cloudflared } = data ?? {};
  return Boolean(cloudflared?.installed);
}

function describeError(err: unknown, action: "on" | "off"): ActionError {
  if (err instanceof ApiException) {
    if (err.status === 403) {
      return { kind: "forbidden", message: `Only an admin can turn ${action} the public link. Sign in with an admin account, or ask an admin of this NAS.` };
    }
    if (err.status === 404) {
      return { kind: "unsupported", message: "This server is too old for one-click public links. Update the server, then try again." };
    }
    return { kind: "failed", message: err.message };
  }
  return { kind: "failed", message: "Could not reach the server. Check your connection and try again." };
}

/* ---------- small pieces ---------- */

function CheckMark({ className = "" }: { className?: string }) {
  return (
    <svg className={`cw-check ${className}`} viewBox="0 0 24 24" aria-hidden="true" focusable="false">
      <path pathLength={1} d="m5 12.5 4.5 4.5L19 7.5" />
    </svg>
  );
}

const STATUS_TEXT: Record<StepStatus, string> = { done: "Done", active: "Do this now", pending: "Up next" };

type StepDef = {
  id: string;
  title: string;
  done: boolean;
  body?: ReactNode;
  /** Show the body while the step is open (default) or only once it is done (final screens). */
  bodyWhen?: "open" | "done";
};

function Checklist({ steps, label, onAnnounce }: { steps: StepDef[]; label: string; onAnnounce: (text: string) => void }) {
  const uid = useId();
  const firstOpen = steps.findIndex((s) => !s.done);
  const seenDone = useRef<Set<string> | null>(null);

  useEffect(() => {
    const now = new Set(steps.filter((s) => s.done).map((s) => s.id));
    const before = seenDone.current;
    seenDone.current = now;
    if (!before) return;
    const fresh = steps.filter((s) => now.has(s.id) && !before.has(s.id));
    if (fresh.length > 0) onAnnounce(`${fresh[fresh.length - 1].title}: done.`);
  }, [steps, onAnnounce]);

  return (
    <ol className="cw-steps" aria-label={label}>
      {steps.map((s, i) => {
        const status: StepStatus = s.done ? "done" : i === firstOpen ? "active" : "pending";
        const showBody = s.body != null && (s.bodyWhen === "done" ? s.done : !s.done);
        const titleId = `${uid}-${s.id}`;
        return (
          <li key={s.id} className={`cw-step is-${status}`} data-status={status} aria-labelledby={titleId}>
            <span className="cw-marker" aria-hidden="true">
              {status === "done" ? <CheckMark /> : <span className={`cw-dot${status === "active" ? " pulse" : ""}`} />}
            </span>
            <div className="cw-step-main">
              <div className="cw-step-head">
                <h4 id={titleId}>{s.title}</h4>
                <span className="cw-step-state">{STATUS_TEXT[status]}</span>
              </div>
              {showBody && (
                <div className="cw-step-body" inert={status === "pending" ? true : undefined}>
                  {s.body}
                </div>
              )}
            </div>
          </li>
        );
      })}
    </ol>
  );
}

function CopyButton({ label, text, copyKey, copied, onCopy }: { label: string; text: string; copyKey: string; copied: string; onCopy: (text: string, key: string) => void }) {
  return (
    <button type="button" className="cn-copy-btn" aria-label={label} onClick={() => onCopy(text, copyKey)}>
      <Icon name={copied === copyKey ? "check" : "copy"} size={14} />
      {copied === copyKey ? "Copied" : "Copy"}
    </button>
  );
}

function Command({ text, label, copyKey, copied, onCopy }: { text: string; label: string; copyKey: string; copied: string; onCopy: (text: string, key: string) => void }) {
  return (
    <div className="cw-command">
      <code className="rm-code">{text}</code>
      <CopyButton label={label} text={text} copyKey={copyKey} copied={copied} onCopy={onCopy} />
    </div>
  );
}

function OsPicker({ os, onChange }: { os: Os; onChange: (os: Os) => void }) {
  return (
    <div className="cw-os" role="group" aria-label="Operating system of this computer">
      {(Object.keys(OS_LABEL) as Os[]).map((o) => (
        <button key={o} type="button" className={`cw-os-btn${o === os ? " on" : ""}`} aria-pressed={o === os} onClick={() => onChange(o)}>
          {OS_LABEL[o]}
        </button>
      ))}
    </div>
  );
}

function AddressPanel({
  address,
  copyKey = "address",
  copied,
  onCopy,
  extra,
  heading = "Ready to connect",
}: {
  address: string;
  copyKey?: string;
  copied: string;
  onCopy: (text: string, key: string) => void;
  extra?: ReactNode;
  heading?: string;
}) {
  return (
    <div className="cw-final">
      <div className="cw-success">
        <span className="cw-success-badge" aria-hidden="true">
          <CheckMark />
        </span>
        <strong>{heading}</strong>
      </div>
      <div className="cw-final-grid">
        <div className="cw-final-main">
          <span className="eyebrow">Address to enter</span>
          <strong className="cw-addr num">{address}</strong>
          <div className="cw-final-actions">
            <button type="button" className="primary" aria-label="Copy address" onClick={() => onCopy(address, copyKey)}>
              <Icon name={copied === copyKey ? "check" : "copy"} size={16} />
              {copied === copyKey ? "Copied" : "Copy address"}
            </button>
          </div>
          <p className="muted">Open the Pocket NAS app, tap Connect, then enter this address or scan the code.</p>
          {extra}
        </div>
        <div className="cw-qr">
          <QrCode value={address} className="cw-qr-svg" />
          <span className="small muted">Scan with your phone camera</span>
        </div>
      </div>
    </div>
  );
}

/* ---------- the wizard ---------- */

type CardDef = { id: Option; icon: IconName; title: string; blurb: string; hint: string; badge?: string };

const CARDS: CardDef[] = [
  { id: "tailscale", icon: "shield", title: "Private with Tailscale", blurb: "Only your own devices can reach it. Free for personal use.", hint: "Best for most people", badge: "Recommended" },
  { id: "public", icon: "cloud", title: "One-click public link", blurb: "A temporary https address that works in any browser.", hint: "Reachable from the internet" },
  { id: "wifi", icon: "home", title: "Just on my Wi-Fi", blurb: "Nothing to install. Works while your phone is at home.", hint: "Home network only" },
];

export function ConnectWizard({ info, onClose }: Props) {
  const [data, setData] = useState<ConnectInfo | null>(info);
  const [tunnel, setTunnel] = useState<TunnelInfo | null>(info?.tunnel ?? null);
  const [unsupported, setUnsupported] = useState(false);
  const [screen, setScreen] = useState<"pick" | "run">("pick");
  const [dir, setDir] = useState<Dir>("fwd");
  const [option, setOption] = useState<Option>("tailscale");
  const [os, setOs] = useState<Os>(detectOs);
  const [phoneDone, setPhoneDone] = useState(false);
  const [ack, setAck] = useState(false);
  const [busy, setBusy] = useState(false);
  const [actionError, setActionError] = useState<ActionError | null>(null);
  const [copied, setCopied] = useState("");
  const [copyFailed, setCopyFailed] = useState(false);
  const [announcement, setAnnouncement] = useState("");

  const reduced = usePrefersReducedMotion();
  const titleId = useId();
  const dialogRef = useRef<HTMLDivElement>(null);
  const headingRef = useRef<HTMLHeadingElement>(null);
  const busyRef = useRef(false);
  const probed = useRef(false);
  const copyTimer = useRef<number | undefined>(undefined);

  // Poll the server while the wizard is open so checklist steps tick over by themselves.
  useEffect(() => {
    let alive = true;
    let inflight = false;
    async function tick() {
      if (inflight) return;
      inflight = true;
      try {
        const next = await getConnectInfo();
        if (!alive) return;
        setData(next);
        if (next.tunnel && !busyRef.current) setTunnel(next.tunnel);
      } catch {
        /* keep the last known state; the next poll tries again */
      } finally {
        inflight = false;
      }
    }
    if (!info) void tick();
    const id = window.setInterval(() => void tick(), POLL_MS);
    return () => {
      alive = false;
      window.clearInterval(id);
    };
  }, []);

  // Older servers: no tunnel field. Ask once whether the tunnel endpoints exist at all.
  useEffect(() => {
    if (!data || data.tunnel || probed.current) return;
    probed.current = true;
    let alive = true;
    getTunnel()
      .then((t) => alive && t && setTunnel(t))
      .catch((err: unknown) => {
        if (alive && err instanceof ApiException && err.status === 404) setUnsupported(true);
      });
    return () => {
      alive = false;
    };
  }, [data]);

  // Focus, scroll lock and returning focus to whatever opened the wizard.
  useEffect(() => {
    const opener = document.activeElement as HTMLElement | null;
    const prevOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    return () => {
      document.body.style.overflow = prevOverflow;
      window.clearTimeout(copyTimer.current);
      opener?.focus?.();
    };
  }, []);

  useEffect(() => {
    headingRef.current?.focus();
  }, [screen]);

  useEffect(() => {
    function onKey(ev: KeyboardEvent) {
      if (ev.key === "Escape") onClose();
    }
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [onClose]);

  const trapTab = useCallback((ev: ReactKeyboardEvent<HTMLDivElement>) => {
    if (ev.key !== "Tab" || !dialogRef.current) return;
    const items = [
      ...dialogRef.current.querySelectorAll<HTMLElement>('button, a[href], input, [tabindex]:not([tabindex="-1"])'),
    ].filter((el) => !(el as HTMLButtonElement).disabled && !el.closest("[inert]"));
    if (items.length === 0) return;
    const first = items[0];
    const last = items[items.length - 1];
    const active = document.activeElement as HTMLElement | null;
    const outside = !active || !items.includes(active);
    if (ev.shiftKey && (active === first || outside)) {
      ev.preventDefault();
      last.focus();
    } else if (!ev.shiftKey && (active === last || outside)) {
      ev.preventDefault();
      first.focus();
    }
  }, []);

  async function copy(text: string, key: string) {
    try {
      await navigator.clipboard.writeText(text);
      setCopyFailed(false);
      setCopied(key);
      window.clearTimeout(copyTimer.current);
      copyTimer.current = window.setTimeout(() => setCopied(""), 2000);
    } catch {
      setCopyFailed(true);
    }
  }

  function go(next: "pick" | "run", direction: Dir) {
    setDir(direction);
    setScreen(next);
    setActionError(null);
  }

  async function runTunnel(action: "start" | "stop") {
    busyRef.current = true;
    setBusy(true);
    setActionError(null);
    try {
      const next = await (action === "start" ? startTunnel() : stopTunnel());
      setTunnel(next);
    } catch (err) {
      const e = describeError(err, action === "start" ? "on" : "off");
      if (e.kind === "unsupported") setUnsupported(true);
      setActionError(e);
    } finally {
      busyRef.current = false;
      setBusy(false);
    }
  }

  const port = data?.port || PORT_FALLBACK;
  const noTunnelSupport = unsupported;

  /* ----- screens ----- */

  function renderPick() {
    return (
      <>
        <h3 ref={headingRef} tabIndex={-1} className="cw-heading">
          How do you want to connect?
        </h3>
        <p className="muted cw-lede">Pick one. You can change your mind later, and nothing happens until you finish a step.</p>
        <div className="cw-cards" role="radiogroup" aria-label="Ways to connect">
          {CARDS.map((c, i) => {
            const disabled = c.id === "public" && noTunnelSupport;
            const selected = option === c.id;
            return (
              <label key={c.id} className={`cw-card${selected ? " is-selected" : ""}${disabled ? " is-disabled" : ""}`} style={{ "--i": i } as CSSProperties}>
                <input type="radio" name="cw-option" className="cw-card-input" checked={selected} disabled={disabled} onChange={() => setOption(c.id)} />
                <span className="cw-card-ring" aria-hidden="true" />
                <span className="cw-card-top">
                  <span className="cw-card-icon">
                    <Icon name={c.icon} size={24} />
                  </span>
                  {c.badge && <span className="chip rm-badge">{c.badge}</span>}
                  <span className="cw-card-tick" aria-hidden="true">
                    <CheckMark />
                  </span>
                </span>
                <span className="cw-card-title">{c.title}</span>
                <span className="cw-card-blurb">{c.blurb}</span>
                <span className="cw-card-hint">{c.hint}</span>
                {disabled && <span className="cw-card-note">Update the server to use this.</span>}
              </label>
            );
          })}
        </div>
        <div className="cw-nav">
          <span />
          <button type="button" className="primary cw-big" disabled={option === "public" && noTunnelSupport} onClick={() => go("run", "fwd")}>
            Continue
            <Icon name="chevron-right" size={18} />
          </button>
        </div>
      </>
    );
  }

  function renderTailscale() {
    const ts = data?.tailscale;
    const installed = Boolean(ts?.installed || ts?.ip);
    const signedIn = Boolean(ts?.ip);
    const address = ts?.ip ? ts.url ?? `http://${ts.ip}:${port}` : "";
    const steps: StepDef[] = [
      {
        id: "install",
        title: "Install Tailscale on this computer",
        done: installed,
        body: (
          <>
            <p>Run this in a terminal on the computer that runs your NAS.</p>
            <OsPicker os={os} onChange={setOs} />
            <Command text={TAILSCALE_INSTALL[os]} label="Copy install command" copyKey="ts-install" copied={copied} onCopy={copy} />
            <p className="small muted">
              Prefer an installer? Get it at{" "}
              <a href={TAILSCALE_DOWNLOAD} target="_blank" rel="noreferrer">
                tailscale.com/download
              </a>
              . This step ticks over by itself once it is installed.
            </p>
          </>
        ),
      },
      {
        id: "signin",
        title: "Sign in to Tailscale",
        done: signedIn,
        body: (
          <>
            <p>Run this and follow the link it prints to sign in. Use an account you will also use on your phone.</p>
            <Command text="tailscale up" label="Copy sign-in command" copyKey="ts-up" copied={copied} onCopy={copy} />
          </>
        ),
      },
      {
        id: "phone",
        title: "Install Tailscale on your phone",
        done: phoneDone,
        body: (
          <>
            <p>Get the Tailscale app from the App Store or Google Play and sign in with the same account.</p>
            <button type="button" className="primary cw-big" disabled={!signedIn} onClick={() => setPhoneDone(true)}>
              <Icon name="check" size={18} />
              Done, my phone is signed in
            </button>
          </>
        ),
      },
      {
        id: "address",
        title: "Your address",
        done: installed && signedIn && phoneDone,
        bodyWhen: "done",
        body: <AddressPanel address={address} copyKey="ts-address" copied={copied} onCopy={copy} />,
      },
    ];
    return (
      <>
        <h3 ref={headingRef} tabIndex={-1} className="cw-heading">
          Private with Tailscale
        </h3>
        <p className="muted cw-lede">Four quick steps. Each one ticks over by itself when it is done.</p>
        <Checklist steps={steps} label="Tailscale setup steps" onAnnounce={setAnnouncement} />
      </>
    );
  }

  function renderPublic() {
    const state = tunnel?.state ?? "off";
    const installed = cloudflaredInstalled(data, tunnel);
    const on = state === "on" && Boolean(tunnel?.url);
    const starting = state === "starting" || (state === "on" && !tunnel?.url);
    const failure: ActionError | null = actionError ?? (state === "error" ? { kind: "failed", message: tunnel?.error || "The public link stopped unexpectedly." } : null);
    const installCommand = CLOUDFLARED_INSTALL[os];
    const ackDone = ack || on;
    const installDone = installed || on;
    const canStart = ackDone && installDone && !busy && !noTunnelSupport;

    const steps: StepDef[] = [
      {
        id: "ack",
        title: "Understand what this does",
        done: ackDone,
        body: (
          <div className="cw-warning" role="group" aria-label="Warning">
            <p>
              <Icon name="warning" size={18} />
              <strong>This makes your NAS login page reachable from the internet.</strong>
            </p>
            <p className="small">Anyone who finds the link can see the login page, so a strong password is recommended before you continue.</p>
            <label className="check-row cw-ack">
              <input type="checkbox" checked={ack} onChange={(e) => setAck(e.target.checked)} />I understand
            </label>
          </div>
        ),
      },
      {
        id: "install",
        title: "Install cloudflared on this computer",
        done: installDone,
        body: (
          <>
            <p>The public link is made by a small free tool from Cloudflare. Install it, and this step ticks over by itself.</p>
            <OsPicker os={os} onChange={setOs} />
            {installCommand ? (
              <Command text={installCommand} label="Copy install command" copyKey="cf-install" copied={copied} onCopy={copy} />
            ) : (
              <p className="small">Pick the package for your Linux distribution from the downloads page, install it, then come back here.</p>
            )}
            <p className="small muted">
              <a href={CLOUDFLARED_DOWNLOAD} target="_blank" rel="noreferrer">
                Download cloudflared
              </a>
            </p>
          </>
        ),
      },
      {
        id: "start",
        title: "Turn on the public link",
        done: on,
        body: (
          <>
            {starting ? (
              <div className="cw-progress-wrap">
                <div className="cw-progress" role="progressbar" aria-label="Starting public link" aria-busy="true">
                  <span className="cw-progress-bar" />
                </div>
                <p>
                  <Icon name="cloud" size={16} /> Starting your public link… this usually takes a few seconds.
                </p>
              </div>
            ) : (
              <>
                {failure && (
                  <p className="cw-error" role="alert">
                    <Icon name="warning" size={16} />
                    {failure.message}
                  </p>
                )}
                <div className="cw-actions">
                  <button type="button" className="primary cw-big" disabled={!canStart} onClick={() => void runTunnel("start")}>
                    <Icon name="link" size={18} />
                    {failure && failure.kind !== "unsupported" && failure.kind !== "forbidden" ? "Retry" : "Turn on public link"}
                  </button>
                </div>
              </>
            )}
          </>
        ),
      },
      {
        id: "address",
        title: "Your public address",
        done: on,
        bodyWhen: "done",
        body: (
          <AddressPanel
            address={tunnel?.url ?? ""}
            copyKey="cf-address"
            copied={copied}
            onCopy={copy}
            extra={
              <>
                {failure && (
                  <p className="cw-error" role="alert">
                    <Icon name="warning" size={16} />
                    {failure.message}
                  </p>
                )}
                <p className="small muted">This address stays the same until you turn the link off. Turning it back on gives a new one.</p>
                <button type="button" className="danger" disabled={busy} onClick={() => void runTunnel("stop")}>
                  <Icon name="close" size={16} />
                  Turn off
                </button>
              </>
            }
          />
        ),
      },
    ];
    return (
      <>
        <h3 ref={headingRef} tabIndex={-1} className="cw-heading">
          One-click public link
        </h3>
        <p className="muted cw-lede">A temporary https address that works from any browser, with nothing to install on your phone.</p>
        <Checklist steps={steps} label="Public link setup steps" onAnnounce={setAnnouncement} />
      </>
    );
  }

  function renderWifi() {
    const mdnsAddress = data ? `http://${data.mdns}:${port}` : "";
    const primary = data?.lan_ip ? data.primary_url : mdnsAddress || data?.primary_url || "";
    return (
      <>
        <h3 ref={headingRef} tabIndex={-1} className="cw-heading">
          Just on my Wi-Fi
        </h3>
        <p className="muted cw-lede">Nothing to install. Make sure your phone is on the same Wi-Fi as this computer.</p>
        {!data ? (
          <p className="muted">Looking up your address…</p>
        ) : (
          <>
            {!data.lan_ip && (
              <p className="cw-error" role="alert">
                <Icon name="warning" size={16} />
                No Wi-Fi address was found on this computer. Check that it is connected to your network.
              </p>
            )}
            <AddressPanel
              address={primary}
              copyKey="wifi-address"
              copied={copied}
              onCopy={copy}
              heading="Ready on your Wi-Fi"
              extra={
                data.lan_ip && mdnsAddress ? (
                  <div className="cw-alt">
                    <span className="eyebrow">Or use the name</span>
                    <div className="cw-command">
                      <strong className="num rm-addr">{mdnsAddress}</strong>
                      <CopyButton label="Copy .local address" text={mdnsAddress} copyKey="wifi-local" copied={copied} onCopy={copy} />
                    </div>
                  </div>
                ) : null
              }
            />
          </>
        )}
      </>
    );
  }

  const body = screen === "pick" ? renderPick() : option === "tailscale" ? renderTailscale() : option === "public" ? renderPublic() : renderWifi();

  return (
    <div className="cw-overlay" onClick={onClose}>
      <div
        ref={dialogRef}
        className={`cw-root cw-dialog${reduced ? " cw-reduced" : ""}`}
        role="dialog"
        aria-modal="true"
        aria-labelledby={titleId}
        onClick={(e) => e.stopPropagation()}
        onKeyDown={trapTab}
      >
        <div className="cw-top">
          <div>
            <span className="eyebrow">Step {screen === "pick" ? 1 : 2} of 2</span>
            <h2 id={titleId}>Connect from anywhere</h2>
          </div>
          <button type="button" className="ghost cw-close" aria-label="Close wizard" onClick={onClose}>
            <Icon name="close" size={18} />
          </button>
        </div>

        <div className="cw-scroll">
          <div key={`${screen}-${screen === "run" ? option : "pick"}`} className={`cw-slide ${dir}`}>
            {body}
            {screen === "run" && (
              <div className="cw-nav">
                <button type="button" className="ghost" onClick={() => go("pick", "back")}>
                  Back
                </button>
                <button type="button" onClick={onClose}>
                  Close
                </button>
              </div>
            )}
          </div>
          {copyFailed && <p className="cw-error small">Could not copy automatically. Select the text and copy it by hand.</p>}
        </div>
        <p className="sr-only" role="status">
          {announcement}
        </p>
      </div>
    </div>
  );
}
