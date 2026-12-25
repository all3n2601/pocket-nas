import { act, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import { ApiException } from "../api";
import type { ConnectInfo, TunnelInfo } from "../types";
import { ConnectWizard } from "./ConnectWizard";
import { qrPath } from "./QrCode";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getConnectInfo: vi.fn(),
  getTunnel: vi.fn(),
  startTunnel: vi.fn(),
  stopTunnel: vi.fn(),
}));

const getConnectInfo = vi.mocked(api.getConnectInfo);
const getTunnel = vi.mocked(api.getTunnel);
const startTunnel = vi.mocked(api.startTunnel);
const stopTunnel = vi.mocked(api.stopTunnel);

const TS_URL = "http://100.64.0.5:8787";

function tunnel(over: Partial<TunnelInfo> = {}): TunnelInfo {
  return { state: "off", url: null, error: null, cloudflared_installed: true, ...over };
}

function info(over: Partial<ConnectInfo> = {}): ConnectInfo {
  return {
    primary_url: "http://192.168.1.10:8787",
    port: 8787,
    hostname: "nasbox",
    mdns: "nasbox.local",
    lan_ip: "192.168.1.10",
    tailscale: { installed: false, ip: null, url: null },
    webdav: { enabled: true, url: "http://192.168.1.10:8787/webdav" },
    shares: 1,
    urls: [],
    tunnel: tunnel(),
    ...over,
  };
}

const tsReady = { installed: true, ip: "100.64.0.5", url: TS_URL };

let user: ReturnType<typeof userEvent.setup>;

async function tick(ms = 2000) {
  await act(async () => {
    await vi.advanceTimersByTimeAsync(ms);
  });
}

async function open(initial: ConnectInfo | null = info(), onClose = vi.fn()) {
  render(<ConnectWizard info={initial} onClose={onClose} />);
  await act(async () => {
    await vi.advanceTimersByTimeAsync(0);
  });
  return onClose;
}

async function pick(name: RegExp) {
  await user.click(screen.getByRole("radio", { name }));
  await user.click(screen.getByRole("button", { name: /continue/i }));
}

function step(name: RegExp) {
  return screen.getByRole("listitem", { name });
}

beforeEach(() => {
  // shouldAdvanceTime lets testing-library's own setTimeout(0) drain resolve under fake timers.
  vi.useFakeTimers({ shouldAdvanceTime: true });
  user = userEvent.setup({ delay: null });
  vi.resetAllMocks();
  getConnectInfo.mockResolvedValue(info());
  getTunnel.mockResolvedValue(tunnel());
  // userEvent.setup() installs its own clipboard; spy on it.
  vi.spyOn(navigator.clipboard, "writeText");
});

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

describe("ConnectWizard cards", () => {
  it("shows three cards, recommends Tailscale and preselects it", async () => {
    await open();
    const dialog = screen.getByRole("dialog", { name: /connect from anywhere/i });
    const radios = within(dialog).getAllByRole("radio");
    expect(radios).toHaveLength(3);
    const ts = within(dialog).getByRole("radio", { name: /private with tailscale/i });
    expect(within(dialog).getByText("Recommended")).toBeInTheDocument();
    expect(ts).toBeChecked();
    expect(within(dialog).getByRole("radio", { name: /one-click public link/i })).not.toBeChecked();
    expect(within(dialog).getByRole("radio", { name: /just on my wi-fi/i })).not.toBeChecked();
  });

  it("staggers the cards in and marks the selected one", async () => {
    await open();
    const cards = document.querySelectorAll<HTMLElement>(".cw-card");
    expect([...cards].map((c) => c.style.getPropertyValue("--i"))).toEqual(["0", "1", "2"]);
    expect(cards[0]).toHaveClass("is-selected");
    await user.click(screen.getByRole("radio", { name: /just on my wi-fi/i }));
    expect(cards[2]).toHaveClass("is-selected");
    expect(cards[0]).not.toHaveClass("is-selected");
  });

  it("moves between cards with the arrow keys", async () => {
    await open();
    screen.getByRole("radio", { name: /private with tailscale/i }).focus();
    await user.keyboard("{ArrowDown}");
    expect(screen.getByRole("radio", { name: /one-click public link/i })).toBeChecked();
  });

  it("disables the one-click card with an update note when the server has no tunnel support", async () => {
    getTunnel.mockRejectedValue(new ApiException(404, "Not Found"));
    await open(info({ tunnel: undefined }));
    const card = screen.getByRole("radio", { name: /one-click public link/i });
    expect(card).toBeDisabled();
    expect(screen.getByText(/update the server/i)).toBeInTheDocument();
  });

  it("keeps the one-click card enabled when the tunnel field is present", async () => {
    await open();
    expect(screen.getByRole("radio", { name: /one-click public link/i })).toBeEnabled();
    expect(getTunnel).not.toHaveBeenCalled();
  });
});

describe("ConnectWizard Tailscale checklist", () => {
  beforeEach(() => {
    vi.spyOn(navigator, "platform", "get").mockReturnValue("MacIntel");
  });

  it("shows the OS command, copies it and links to the download page", async () => {
    await open();
    await pick(/private with tailscale/i);
    const first = step(/install tailscale on this computer/i);
    expect(within(first).getByText("brew install --cask tailscale")).toBeInTheDocument();
    expect(within(first).getByRole("link", { name: /tailscale\.com\/download/i })).toHaveAttribute("href", "https://tailscale.com/download");
    await user.click(within(first).getByRole("button", { name: /copy install command/i }));
    expect(navigator.clipboard.writeText).toHaveBeenCalledWith("brew install --cask tailscale");
  });

  it.each([
    ["Win32", "winget install Tailscale.Tailscale"],
    ["Linux x86_64", "curl -fsSL https://tailscale.com/install.sh | sh"],
  ])("picks the command for %s", async (platform, cmd) => {
    vi.spyOn(navigator, "platform", "get").mockReturnValue(platform);
    await open();
    await pick(/private with tailscale/i);
    expect(within(step(/install tailscale on this computer/i)).getByText(cmd)).toBeInTheDocument();
  });

  it("flips each step to done as polled data changes, then shows the address", async () => {
    await open();
    await pick(/private with tailscale/i);
    expect(step(/install tailscale on this computer/i)).toHaveAttribute("data-status", "active");
    expect(step(/sign in to tailscale/i)).toHaveAttribute("data-status", "pending");

    getConnectInfo.mockResolvedValue(info({ tailscale: { installed: true, ip: null, url: null } }));
    await tick();
    expect(step(/install tailscale on this computer/i)).toHaveAttribute("data-status", "done");
    expect(step(/sign in to tailscale/i)).toHaveAttribute("data-status", "active");
    expect(within(step(/sign in to tailscale/i)).getByText("tailscale up")).toBeInTheDocument();

    getConnectInfo.mockResolvedValue(info({ tailscale: tsReady }));
    await tick();
    expect(step(/sign in to tailscale/i)).toHaveAttribute("data-status", "done");
    expect(step(/install tailscale on your phone/i)).toHaveAttribute("data-status", "active");
    // The final address is not shown until the phone step is confirmed.
    expect(screen.queryByRole("img", { name: /qr code/i })).not.toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: /done, my phone is signed in/i }));
    expect(step(/install tailscale on your phone/i)).toHaveAttribute("data-status", "done");
    const final = step(/your address/i);
    expect(final).toHaveAttribute("data-status", "done");
    expect(within(final).getByText(TS_URL)).toBeInTheDocument();
    expect(within(final).getByRole("img", { name: `QR code for ${TS_URL}` })).toBeInTheDocument();
    expect(within(final).getByText(/open the pocket nas app, tap connect/i)).toBeInTheDocument();
    await user.click(within(final).getByRole("button", { name: /copy address/i }));
    expect(navigator.clipboard.writeText).toHaveBeenCalledWith(TS_URL);
  });

  it("announces finished steps in a live region, not by colour alone", async () => {
    await open();
    await pick(/private with tailscale/i);
    getConnectInfo.mockResolvedValue(info({ tailscale: { installed: true, ip: null, url: null } }));
    await tick();
    expect(screen.getByRole("status")).toHaveTextContent(/install tailscale on this computer.*done/i);
    expect(within(step(/install tailscale on this computer/i)).getByText("Done")).toBeInTheDocument();
  });

  it("stops polling when the wizard unmounts", async () => {
    const { unmount } = render(<ConnectWizard info={info()} onClose={() => {}} />);
    await tick();
    const calls = getConnectInfo.mock.calls.length;
    expect(calls).toBeGreaterThan(0);
    unmount();
    await tick(10000);
    expect(getConnectInfo.mock.calls.length).toBe(calls);
  });

  it("polls every 2 seconds, one request at a time", async () => {
    await open();
    await tick(1900);
    expect(getConnectInfo).not.toHaveBeenCalled();
    await tick(100);
    expect(getConnectInfo).toHaveBeenCalledTimes(1);
    await tick(2000);
    expect(getConnectInfo).toHaveBeenCalledTimes(2);
  });

  it("goes back to the cards with the Back button", async () => {
    await open();
    await pick(/private with tailscale/i);
    await user.click(screen.getByRole("button", { name: /^back$/i }));
    expect(screen.getAllByRole("radio")).toHaveLength(3);
  });
});

describe("ConnectWizard public link", () => {
  beforeEach(() => {
    vi.spyOn(navigator, "platform", "get").mockReturnValue("MacIntel");
  });

  it("requires the I-understand checkbox before turning on", async () => {
    await open();
    await pick(/one-click public link/i);
    expect(screen.getByText(/reachable from the internet/i)).toBeInTheDocument();
    expect(screen.getByText(/strong password/i)).toBeInTheDocument();
    const turnOn = screen.getByRole("button", { name: /turn on public link/i });
    expect(turnOn).toBeDisabled();
    await user.click(screen.getByRole("checkbox", { name: /i understand/i }));
    expect(turnOn).toBeEnabled();
  });

  it("waits for cloudflared to be installed, polling until it appears", async () => {
    getConnectInfo.mockResolvedValue(info({ tunnel: tunnel({ cloudflared_installed: false }) }));
    await open(info({ tunnel: tunnel({ cloudflared_installed: false }) }));
    await pick(/one-click public link/i);
    await user.click(screen.getByRole("checkbox", { name: /i understand/i }));
    const install = step(/install cloudflared/i);
    expect(install).toHaveAttribute("data-status", "active");
    expect(within(install).getByText("brew install cloudflared")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /turn on public link/i })).toBeDisabled();

    getConnectInfo.mockResolvedValue(info({ tunnel: tunnel({ cloudflared_installed: true }) }));
    await tick();
    expect(install).toHaveAttribute("data-status", "done");
    expect(screen.getByRole("button", { name: /turn on public link/i })).toBeEnabled();
  });

  it("also reads cloudflared from the cloudflared field when tunnel is missing", async () => {
    await open(info({ tunnel: undefined, cloudflared: { installed: true } }));
    await pick(/one-click public link/i);
    expect(step(/install cloudflared/i)).toHaveAttribute("data-status", "done");
  });

  it("shows the Windows and Linux install options", async () => {
    vi.spyOn(navigator, "platform", "get").mockReturnValue("Win32");
    await open(info({ tunnel: tunnel({ cloudflared_installed: false }) }));
    await pick(/one-click public link/i);
    expect(within(step(/install cloudflared/i)).getByText("winget install Cloudflare.cloudflared")).toBeInTheDocument();
  });

  it("links to the downloads on Linux", async () => {
    vi.spyOn(navigator, "platform", "get").mockReturnValue("Linux x86_64");
    await open(info({ tunnel: tunnel({ cloudflared_installed: false }) }));
    await pick(/one-click public link/i);
    expect(within(step(/install cloudflared/i)).getByRole("link", { name: /download cloudflared/i })).toHaveAttribute(
      "href",
      "https://github.com/cloudflare/cloudflared/releases",
    );
  });

  it("starts the tunnel, shows progress, then the https address, then turns it off", async () => {
    startTunnel.mockResolvedValue(tunnel({ state: "starting" }));
    await open();
    await pick(/one-click public link/i);
    await user.click(screen.getByRole("checkbox", { name: /i understand/i }));
    await user.click(screen.getByRole("button", { name: /turn on public link/i }));
    expect(startTunnel).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("progressbar", { name: /starting/i })).toBeInTheDocument();
    expect(screen.getByText(/starting your public link/i)).toBeInTheDocument();

    getConnectInfo.mockResolvedValue(info({ tunnel: tunnel({ state: "starting" }) }));
    await tick();
    expect(screen.getByRole("progressbar", { name: /starting/i })).toBeInTheDocument();

    const url = "https://quiet-river-1234.example-tunnel.net";
    getConnectInfo.mockResolvedValue(info({ tunnel: tunnel({ state: "on", url }) }));
    await tick();
    expect(screen.queryByRole("progressbar")).not.toBeInTheDocument();
    const final = step(/your public address/i);
    expect(final).toHaveAttribute("data-status", "done");
    expect(within(final).getByText(url)).toBeInTheDocument();
    expect(within(final).getByRole("img", { name: `QR code for ${url}` })).toBeInTheDocument();
    await user.click(within(final).getByRole("button", { name: /copy address/i }));
    expect(navigator.clipboard.writeText).toHaveBeenCalledWith(url);

    stopTunnel.mockResolvedValue(tunnel({ state: "off" }));
    getConnectInfo.mockResolvedValue(info({ tunnel: tunnel({ state: "off" }) }));
    await user.click(screen.getByRole("button", { name: /turn off/i }));
    expect(stopTunnel).toHaveBeenCalledTimes(1);
    expect(screen.queryByRole("img", { name: /qr code/i })).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: /turn on public link/i })).toBeInTheDocument();
  });

  it("is already done when a tunnel is running, without asking again", async () => {
    const url = "https://x.example-tunnel.net";
    await open(info({ tunnel: tunnel({ state: "on", url }) }));
    await pick(/one-click public link/i);
    expect(within(step(/your public address/i)).getByText(url)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /turn off/i })).toBeInTheDocument();
  });

  it("surfaces a tunnel error with Retry", async () => {
    startTunnel.mockResolvedValueOnce(tunnel({ state: "error", error: "cloudflared exited with code 1" }));
    await open();
    await pick(/one-click public link/i);
    await user.click(screen.getByRole("checkbox", { name: /i understand/i }));
    await user.click(screen.getByRole("button", { name: /turn on public link/i }));
    expect(screen.getByRole("alert")).toHaveTextContent("cloudflared exited with code 1");

    startTunnel.mockResolvedValueOnce(tunnel({ state: "starting" }));
    await user.click(screen.getByRole("button", { name: /retry/i }));
    expect(startTunnel).toHaveBeenCalledTimes(2);
    expect(screen.queryByRole("alert")).not.toBeInTheDocument();
    expect(screen.getByRole("progressbar", { name: /starting/i })).toBeInTheDocument();
  });

  it("surfaces a failed request with Retry", async () => {
    startTunnel.mockRejectedValueOnce(new ApiException(500, "boom"));
    await open();
    await pick(/one-click public link/i);
    await user.click(screen.getByRole("checkbox", { name: /i understand/i }));
    await user.click(screen.getByRole("button", { name: /turn on public link/i }));
    expect(screen.getByRole("alert")).toHaveTextContent("boom");
    expect(screen.getByRole("button", { name: /retry/i })).toBeInTheDocument();
  });

  it("explains a 403 to non-admins", async () => {
    startTunnel.mockRejectedValueOnce(new ApiException(403, "forbidden"));
    await open();
    await pick(/one-click public link/i);
    await user.click(screen.getByRole("checkbox", { name: /i understand/i }));
    await user.click(screen.getByRole("button", { name: /turn on public link/i }));
    expect(screen.getByRole("alert")).toHaveTextContent(/only an admin/i);
  });

  it("marks the card unsupported when start answers 404", async () => {
    startTunnel.mockRejectedValueOnce(new ApiException(404, "Not Found"));
    await open();
    await pick(/one-click public link/i);
    await user.click(screen.getByRole("checkbox", { name: /i understand/i }));
    await user.click(screen.getByRole("button", { name: /turn on public link/i }));
    expect(screen.getByRole("alert")).toHaveTextContent(/update the server/i);
    expect(screen.queryByRole("button", { name: /retry/i })).not.toBeInTheDocument();
  });
});

describe("ConnectWizard Wi-Fi", () => {
  it("shows the LAN address, the .local address and a QR code", async () => {
    await open();
    await pick(/just on my wi-fi/i);
    expect(screen.getByText("http://192.168.1.10:8787")).toBeInTheDocument();
    expect(screen.getByText("http://nasbox.local:8787")).toBeInTheDocument();
    expect(screen.getByRole("img", { name: "QR code for http://192.168.1.10:8787" })).toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: /copy \.local address/i }));
    expect(navigator.clipboard.writeText).toHaveBeenCalledWith("http://nasbox.local:8787");
  });
});

describe("ConnectWizard dialog behaviour", () => {
  it("closes on Escape", async () => {
    const onClose = await open();
    await user.keyboard("{Escape}");
    expect(onClose).toHaveBeenCalledTimes(1);
  });

  it("closes with the close button and moves focus into the dialog", async () => {
    const onClose = await open();
    expect(screen.getByRole("dialog")).toContainElement(document.activeElement as HTMLElement);
    await user.click(screen.getByRole("button", { name: /close wizard/i }));
    expect(onClose).toHaveBeenCalled();
  });

  it("keeps Tab inside the dialog", async () => {
    await open();
    const dialog = screen.getByRole("dialog");
    for (let i = 0; i < 12; i++) {
      await user.tab();
      expect(dialog).toContainElement(document.activeElement as HTMLElement);
    }
    for (let i = 0; i < 12; i++) {
      await user.tab({ shift: true });
      expect(dialog).toContainElement(document.activeElement as HTMLElement);
    }
  });

  it("returns focus to the opener on close", async () => {
    const opener = document.createElement("button");
    document.body.appendChild(opener);
    opener.focus();
    const { unmount } = render(<ConnectWizard info={info()} onClose={() => {}} />);
    unmount();
    expect(opener).toHaveFocus();
    opener.remove();
  });

  it("adds the reduced-motion class when the user prefers reduced motion", async () => {
    vi.stubGlobal(
      "matchMedia",
      vi.fn().mockReturnValue({ matches: true, addEventListener: vi.fn(), removeEventListener: vi.fn(), addListener: vi.fn(), removeListener: vi.fn() }),
    );
    await open();
    expect(screen.getByRole("dialog")).toHaveClass("cw-reduced");
    vi.unstubAllGlobals();
  });

  it("has no reduced-motion class by default", async () => {
    await open();
    expect(screen.getByRole("dialog")).not.toHaveClass("cw-reduced");
  });
});

describe("QR code", () => {
  it("encodes different values differently and always has a quiet zone", () => {
    const a = qrPath(TS_URL);
    const b = qrPath("https://example.net");
    expect(a.d).not.toEqual(b.d);
    expect(a.size).toBeGreaterThanOrEqual(21 + 8);
    expect(a.d.startsWith("M4 4")).toBe(true);
  });
});
