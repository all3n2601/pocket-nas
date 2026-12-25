import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { ConnectInfo, Share } from "../types";
import { Connect } from "./Connect";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getShares: vi.fn(),
  getConnectInfo: vi.fn(),
  getShareLinks: vi.fn(),
  createShareLink: vi.fn(),
  deleteShareLink: vi.fn(),
  postLogout: vi.fn(),
}));

const getShares = vi.mocked(api.getShares);
const getConnectInfo = vi.mocked(api.getConnectInfo);
const getShareLinks = vi.mocked(api.getShareLinks);

const shares: Share[] = [{ id: 1, name: "Media", path: "D:/media", writable: true, online: true }];

function baseInfo(overrides: Partial<ConnectInfo> = {}): ConnectInfo {
  return {
    primary_url: "http://192.168.1.10:8787",
    port: 8787,
    hostname: "nasbox",
    mdns: "nasbox.local",
    lan_ip: "192.168.1.10",
    tailscale: { installed: false, ip: null, url: null },
    webdav: { enabled: true, url: "http://192.168.1.10:8787/webdav" },
    shares: 1,
    urls: [
      { label: "LAN", kind: "lan", url: "http://192.168.1.10:8787" },
      { label: "mDNS", kind: "local", url: "http://nasbox.local:8787" },
    ],
    ...overrides,
  };
}

function renderConnect(info: ConnectInfo = baseInfo()) {
  getShares.mockResolvedValue(shares);
  getConnectInfo.mockResolvedValue(info);
  getShareLinks.mockResolvedValue([]);
  render(<Connect onLogout={() => {}} />);
}

describe("Connect remote access guide", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    // clipboard mock
    Object.assign(navigator, { clipboard: { writeText: vi.fn().mockResolvedValue(undefined) } });
  });

  it("shows LAN option as ready and keeps existing addresses", async () => {
    renderConnect();
    expect(await screen.findByText("Reach it from anywhere")).toBeInTheDocument();
    expect(screen.getByText("Same Wi-Fi")).toBeInTheDocument();
    // LAN status
    const lanCard = screen.getByRole("region", { name: /same wi-fi/i });
    expect(within(lanCard).getByText("Ready")).toBeInTheDocument();
    expect(screen.getAllByText("http://192.168.1.10:8787").length).toBeGreaterThan(0);
  });

  it("shows Tailscale not installed state", async () => {
    renderConnect(baseInfo({ tailscale: { installed: false, ip: null, url: null } }));
    const card = await screen.findByRole("region", { name: /tailscale/i });
    expect(within(card).getByText("Not installed")).toBeInTheDocument();
    expect(within(card).getByRole("link", { name: /install tailscale/i })).toBeInTheDocument();
    // should not show a tailscale address copy for ip
    expect(within(card).queryByRole("button", { name: /copy tailscale address/i })).not.toBeInTheDocument();
  });

  it("shows Tailscale installed but not connected state", async () => {
    renderConnect(baseInfo({ tailscale: { installed: true, ip: null, url: null } }));
    const card = await screen.findByRole("region", { name: /tailscale/i });
    expect(within(card).getByText("Installed, not connected")).toBeInTheDocument();
    expect(within(card).getByText(/sign in to tailscale on this computer and on your phone/i)).toBeInTheDocument();
    expect(within(card).queryByRole("button", { name: /copy tailscale address/i })).not.toBeInTheDocument();
  });

  it("shows Tailscale ready state with copyable address", async () => {
    renderConnect(baseInfo({
      tailscale: { installed: true, ip: "100.64.0.5", url: "http://100.64.0.5:8787" },
      urls: [
        { label: "LAN", kind: "lan", url: "http://192.168.1.10:8787" },
        { label: "Tailscale", kind: "tailscale", url: "http://100.64.0.5:8787" },
      ],
    }));
    const card = await screen.findByRole("region", { name: /tailscale/i });
    expect(within(card).getByText("Ready")).toBeInTheDocument();
    expect(within(card).getByText("100.64.0.5")).toBeInTheDocument();
    const copyBtn = within(card).getByRole("button", { name: /copy tailscale address/i });
    await userEvent.click(copyBtn);
    expect(navigator.clipboard.writeText).toHaveBeenCalledWith("http://100.64.0.5:8787");
  });

  it("shows Cloudflare not installed state", async () => {
    renderConnect(baseInfo({ cloudflared: { installed: false }, trust_proxy: false, public_url: null }));
    const card = await screen.findByRole("region", { name: /cloudflare tunnel/i });
    expect(within(card).getByText("Not installed")).toBeInTheDocument();
    expect(within(card).getByText("cloudflared tunnel --url http://127.0.0.1:8787")).toBeInTheDocument();
    expect(within(card).getByRole("link", { name: /install cloudflared/i })).toBeInTheDocument();
    expect(within(card).getByText(/exposes your login page to the internet/i)).toBeInTheDocument();
    expect(within(card).getByText(/may cap request bodies/i)).toBeInTheDocument();
    expect(within(card).getByText(/may breach cloudflare/i)).toBeInTheDocument();
  });

  it("shows Cloudflare needs proxy flag when installed but not configured", async () => {
    renderConnect(baseInfo({ cloudflared: { installed: true }, trust_proxy: false, public_url: null }));
    const card = await screen.findByRole("region", { name: /cloudflare tunnel/i });
    expect(within(card).getByText("Needs proxy flag")).toBeInTheDocument();
  });

  it("shows Cloudflare ready when installed and configured", async () => {
    renderConnect(baseInfo({ cloudflared: { installed: true }, trust_proxy: true, public_url: "https://nas.example.com" }));
    const card = await screen.findByRole("region", { name: /cloudflare tunnel/i });
    expect(within(card).getByText("Ready")).toBeInTheDocument();
  });

  it("shows reverse proxy card with Caddy snippet and env vars", async () => {
    renderConnect(baseInfo({ trust_proxy: true, public_url: "https://nas.example.com" }));
    const card = await screen.findByRole("region", { name: /own reverse proxy/i });
    expect(within(card).getByText(/reverse_proxy 127.0.0.1:8787/)).toBeInTheDocument();
    expect(within(card).getByText(/POCKET_NAS_TRUST_PROXY=1/)).toBeInTheDocument();
    expect(within(card).getByText("Ready")).toBeInTheDocument();
  });

  it("shows reverse proxy needs proxy flag when not configured", async () => {
    renderConnect(baseInfo({ trust_proxy: false, public_url: null }));
    const card = await screen.findByRole("region", { name: /own reverse proxy/i });
    expect(within(card).getByText("Needs proxy flag")).toBeInTheDocument();
  });

  it("shows other VPNs informational card", async () => {
    renderConnect();
    const card = await screen.findByRole("region", { name: /other private vpns/i });
    expect(within(card).getByText(/WireGuard/i)).toBeInTheDocument();
    expect(within(card).getByText("8787")).toBeInTheDocument();
  });

  it("renders remote_warnings from server", async () => {
    renderConnect(baseInfo({ remote_warnings: ["Cloudflare Tunnel exposes your login page to the internet.", "Free plan limits uploads."] }));
    expect(await screen.findByText("Cloudflare Tunnel exposes your login page to the internet.")).toBeInTheDocument();
    expect(screen.getByText("Free plan limits uploads.")).toBeInTheDocument();
    expect(screen.getByRole("list", { name: /warnings/i })).toBeInTheDocument();
  });

  it("tolerates absence of new fields (older server)", async () => {
    // no public_url, trust_proxy, cloudflared, remote_warnings
    renderConnect(baseInfo());
    expect(await screen.findByText("Reach it from anywhere")).toBeInTheDocument();
    // should still render the cards without crashing
    expect(screen.getByRole("region", { name: /cloudflare tunnel/i })).toBeInTheDocument();
    expect(screen.getByRole("region", { name: /own reverse proxy/i })).toBeInTheDocument();
    expect(screen.queryByRole("list", { name: /warnings/i })).not.toBeInTheDocument();
    expect(within(screen.getByRole("region", { name: /tailscale/i })).getByText("Not installed")).toBeInTheDocument();
  });

  it("copy buttons copy commands/snippets", async () => {
    renderConnect(baseInfo({ cloudflared: { installed: false }, trust_proxy: false, public_url: null }));
    const card = await screen.findByRole("region", { name: /cloudflare tunnel/i });
    await userEvent.click(within(card).getByRole("button", { name: /copy server command/i }));
    expect(navigator.clipboard.writeText).toHaveBeenCalledWith(
      "POCKET_NAS_BIND=127.0.0.1:8787 POCKET_NAS_TRUST_PROXY=1 POCKET_NAS_PUBLIC_URL=https://nas.example.com cargo run",
    );
    await userEvent.click(within(card).getByRole("button", { name: /copy tunnel command/i }));
    expect(navigator.clipboard.writeText).toHaveBeenCalledWith("cloudflared tunnel --url http://127.0.0.1:8787");
    const proxy = screen.getByRole("region", { name: /own reverse proxy/i });
    await userEvent.click(within(proxy).getByRole("button", { name: /copy caddyfile/i }));
    expect(navigator.clipboard.writeText).toHaveBeenCalledWith("nas.example.com {\n  reverse_proxy 127.0.0.1:8787\n}");
  });

  it("shows public url when present in urls list", async () => {
    renderConnect(baseInfo({
      public_url: "https://nas.example.com",
      urls: [
        { label: "LAN", kind: "lan", url: "http://192.168.1.10:8787" },
        { label: "Public", kind: "public", url: "https://nas.example.com" },
      ],
    }));
    await screen.findByText("Reach it from anywhere");
    expect(screen.getAllByText("https://nas.example.com").length).toBeGreaterThan(0);
    const card = screen.getByRole("region", { name: /cloudflare tunnel/i });
    await userEvent.click(within(card).getByRole("button", { name: /copy public address/i }));
    expect(navigator.clipboard.writeText).toHaveBeenCalledWith("https://nas.example.com");
  });
});

describe("Connect wizard entry and advanced guide", () => {
  beforeEach(() => {
    vi.resetAllMocks();
  });

  it("opens the wizard from the hero button and closes it with Escape, returning focus", async () => {
    renderConnect();
    const hero = await screen.findByRole("button", { name: /connect my phone from anywhere/i });
    await userEvent.click(hero);
    expect(screen.getByRole("dialog", { name: /connect from anywhere/i })).toBeInTheDocument();
    await userEvent.keyboard("{Escape}");
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
    expect(hero).toHaveFocus();
  });

  it("keeps the reference guide under a collapsed Advanced disclosure", async () => {
    renderConnect();
    await screen.findByText("Reach it from anywhere");
    const details = screen.getByText("Advanced").closest("details") as HTMLDetailsElement;
    expect(details).not.toBeNull();
    expect(details.open).toBe(false);
    expect(details).toContainElement(screen.getByText("Reach it from anywhere"));
  });

  it("shows a scannable QR code for the primary address", async () => {
    renderConnect();
    expect(await screen.findByRole("img", { name: "QR code for http://192.168.1.10:8787" })).toBeInTheDocument();
  });
});

