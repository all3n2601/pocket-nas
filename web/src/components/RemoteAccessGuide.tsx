import type { ReactNode } from "react";
import { Icon } from "../art/Icon";
import type { ConnectInfo } from "../types";

type Tone = "ok" | "warn" | "off";

type Props = {
  info: ConnectInfo;
  copied: string;
  onCopy: (text: string, label: string) => void;
};

const PORT_FALLBACK = 8787;
const SERVER_COMMAND =
  "POCKET_NAS_BIND=127.0.0.1:8787 POCKET_NAS_TRUST_PROXY=1 POCKET_NAS_PUBLIC_URL=https://nas.example.com cargo run";
const TUNNEL_COMMAND = "cloudflared tunnel --url http://127.0.0.1:8787";
const CADDYFILE = "nas.example.com {\n  reverse_proxy 127.0.0.1:8787\n}";

function StatusChip({ tone, children }: { tone: Tone; children: string }) {
  // Icon + text, so status never relies on colour alone.
  const icon = tone === "ok" ? "check" : tone === "warn" ? "warning" : "cloud";
  return (
    <span className={`chip rm-chip ${tone}`}>
      <Icon name={icon} size={13} />
      {children}
    </span>
  );
}

function OptionCard({
  id,
  title,
  tagline,
  badge,
  status,
  children,
}: {
  id: string;
  title: string;
  tagline: string;
  badge?: string;
  status: ReactNode;
  children: ReactNode;
}) {
  return (
    <section className="rm-option card" aria-labelledby={`rm-${id}`}>
      <div className="feat-card-head">
        <div>
          <h3 id={`rm-${id}`}>{title}</h3>
          <p className="muted small">{tagline}</p>
        </div>
        <div className="rm-status">
          {badge && <span className="chip rm-badge">{badge}</span>}
          {status}
        </div>
      </div>
      {children}
    </section>
  );
}

function CommandBlock({
  label,
  text,
  copyKey,
  copyLabel,
  copied,
  onCopy,
}: {
  label: string;
  text: string;
  copyKey: string;
  copyLabel: string;
  copied: string;
  onCopy: Props["onCopy"];
}) {
  return (
    <div className="rm-command">
      <span className="eyebrow">{label}</span>
      <div className="rm-command-row">
        <code className="rm-code">{text}</code>
        <button type="button" className="cn-copy-btn" aria-label={copyLabel} onClick={() => onCopy(text, copyKey)}>
          <Icon name="copy" size={14} />
          {copied === copyKey ? "Copied" : "Copy"}
        </button>
      </div>
    </div>
  );
}

function ProsCons({ pros, cons }: { pros: string[]; cons: string[] }) {
  return (
    <div className="rm-proscons">
      <ul className="rm-points pro" aria-label="Good">
        {pros.map((p) => (
          <li key={p}><Icon name="check" size={14} /><span><span className="sr-only">Good: </span>{p}</span></li>
        ))}
      </ul>
      <ul className="rm-points con" aria-label="Watch out">
        {cons.map((c) => (
          <li key={c}><Icon name="warning" size={14} /><span><span className="sr-only">Watch out: </span>{c}</span></li>
        ))}
      </ul>
    </div>
  );
}

export function RemoteAccessGuide({ info, copied, onCopy }: Props) {
  const port = info.port || PORT_FALLBACK;
  const lanReady = Boolean(info.lan_ip);
  const ts = info.tailscale;
  const tsReady = ts.installed && Boolean(ts.ip);
  const proxyReady = Boolean(info.trust_proxy) && Boolean(info.public_url);
  const { cloudflared } = info;
  const cfInstalled = Boolean(cloudflared?.installed);
  const warnings = info.remote_warnings ?? [];

  const publicAddress = info.public_url ? (
    <div className="rm-command">
      <span className="eyebrow">Public address</span>
      <div className="rm-command-row">
        <strong className="num rm-addr">{info.public_url}</strong>
        <button type="button" className="cn-copy-btn" aria-label="Copy public address" onClick={() => onCopy(info.public_url as string, "public")}>
          <Icon name="copy" size={14} />
          {copied === "public" ? "Copied" : "Copy"}
        </button>
      </div>
    </div>
  ) : null;

  return (
    <section className="rm-guide" aria-labelledby="rm-guide-title">
      <header className="rm-guide-head">
        <h2 id="rm-guide-title">Reach it from anywhere</h2>
        <p className="muted small">
          Pick one way to get to your NAS away from home. Tailscale is the easiest private option; the public options put it on the internet.
        </p>
      </header>

      {warnings.length > 0 && (
        <div className="rm-warnings" role="group" aria-labelledby="rm-warnings-title">
          <h3 id="rm-warnings-title"><Icon name="warning" size={16} />Check before going remote</h3>
          <ul aria-label="Warnings">
            {warnings.map((w) => (
              <li key={w}>{w}</li>
            ))}
          </ul>
        </div>
      )}

      <div className="rm-grid">
        <OptionCard
          id="lan"
          title="Same Wi-Fi"
          tagline="Phones and laptops on your home network."
          status={lanReady ? <StatusChip tone="ok">Ready</StatusChip> : <StatusChip tone="warn">No LAN address found</StatusChip>}
        >
          <p className="small">
            Open <strong className="num">{info.primary_url}</strong> or <strong className="num">http://{info.mdns}:{port}</strong> on any device on the same network.
          </p>
          <ProsCons
            pros={["Nothing to install.", "Fast and private."]}
            cons={["Only works at home, not away."]}
          />
        </OptionCard>

        <OptionCard
          id="tailscale"
          title="Tailscale"
          tagline="Private network across all your devices."
          badge="Recommended"
          status={
            tsReady ? (
              <StatusChip tone="ok">Ready</StatusChip>
            ) : ts.installed ? (
              <StatusChip tone="warn">Installed, not connected</StatusChip>
            ) : (
              <StatusChip tone="off">Not installed</StatusChip>
            )
          }
        >
          {tsReady ? (
            <div className="rm-command">
              <span className="eyebrow">Tailscale address</span>
              <div className="rm-command-row">
                <strong className="num rm-addr">{ts.ip}</strong>
                <button
                  type="button"
                  className="cn-copy-btn"
                  aria-label="Copy Tailscale address"
                  onClick={() => onCopy(ts.url ?? `http://${ts.ip}:${port}`, "tailscale")}
                >
                  <Icon name="copy" size={14} />
                  {copied === "tailscale" ? "Copied" : "Copy"}
                </button>
              </div>
              <span className="small muted">Use this 100.x address with port {port} in the app on your phone.</span>
            </div>
          ) : (
            <ol className="rm-steps small">
              <li>
                <a href="https://tailscale.com/download" target="_blank" rel="noreferrer">Install Tailscale</a> on this computer and your phone.
              </li>
              <li>Sign in to Tailscale on this computer and on your phone, using the same account.</li>
              <li>Reload this page, then use the 100.x address it shows.</li>
            </ol>
          )}
          <ProsCons
            pros={["Private: not reachable from the open internet.", "Free for personal use, no router changes."]}
            cons={["Every device needs the Tailscale app."]}
          />
        </OptionCard>

        <OptionCard
          id="cloudflare"
          title="Cloudflare Tunnel"
          tagline="A public https address, no router changes."
          status={
            !cfInstalled ? (
              <StatusChip tone="off">Not installed</StatusChip>
            ) : proxyReady ? (
              <StatusChip tone="ok">Ready</StatusChip>
            ) : (
              <StatusChip tone="warn">Needs proxy flag</StatusChip>
            )
          }
        >
          <ol className="rm-steps small">
            <li>
              <a href="https://github.com/cloudflare/cloudflared/releases" target="_blank" rel="noreferrer">
                Install cloudflared
              </a>{" "}
              on the computer running the NAS.
            </li>
            <li>Start the server so it trusts the proxy and knows its public address:</li>
          </ol>
          <CommandBlock label="Server command" text={SERVER_COMMAND} copyKey="cf-server" copyLabel="Copy server command" copied={copied} onCopy={onCopy} />
          <p className="small">Then open the tunnel. This quick test gives a temporary random address; for a fixed hostname, create a named tunnel in the Cloudflare dashboard instead.</p>
          <CommandBlock label="Quick tunnel" text={TUNNEL_COMMAND} copyKey="cf-tunnel" copyLabel="Copy tunnel command" copied={copied} onCopy={onCopy} />
          {publicAddress}
          <ProsCons
            pros={["Works from any browser, nothing to install on phones.", "Free https address."]}
            cons={[
              "Exposes your login page to the internet, so use a strong password.",
              "Free plans may cap request bodies (around 100 MB), so large uploads may fail.",
              "Heavy video streaming may breach Cloudflare's terms.",
            ]}
          />
        </OptionCard>

        <OptionCard
          id="proxy"
          title="Own reverse proxy"
          tagline="Caddy or nginx with your own domain and HTTPS."
          status={proxyReady ? <StatusChip tone="ok">Ready</StatusChip> : <StatusChip tone="warn">Needs proxy flag</StatusChip>}
        >
          <p className="small">Point your domain at this machine, then let the proxy handle HTTPS. Caddy example:</p>
          <CommandBlock label="Caddyfile" text={CADDYFILE} copyKey="proxy-caddy" copyLabel="Copy Caddyfile" copied={copied} onCopy={onCopy} />
          <p className="small">Run the server with the same settings, so it trusts the proxy:</p>
          <CommandBlock label="Server command" text={SERVER_COMMAND} copyKey="proxy-server" copyLabel="Copy server command" copied={copied} onCopy={onCopy} />
          {publicAddress}
          <ProsCons
            pros={["No third party in the middle.", "Fixed address on your own domain."]}
            cons={["You manage DNS, port forwarding and certificates.", "Your login page is open to the internet."]}
          />
        </OptionCard>

        <OptionCard
          id="vpn"
          title="Other private VPNs"
          tagline="WireGuard, ZeroTier and similar."
          status={<StatusChip tone="off">Manual setup</StatusChip>}
        >
          <p className="small">
            Join your phone and this computer to the same VPN, then open the VPN address of this computer on port <strong className="num">{port}</strong>, for example{" "}
            <code className="rm-code inline">http://10.0.0.2:{port}</code>.
          </p>
          <ProsCons
            pros={["Private, like Tailscale.", "You control the network."]}
            cons={["More setup, and the NAS cannot detect it for you."]}
          />
        </OptionCard>
      </div>
    </section>
  );
}
