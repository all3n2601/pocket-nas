import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { Share } from "../types";
import { Settings } from "./Settings";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getShares: vi.fn(),
  getBackupSettings: vi.fn(),
  patchShare: vi.fn(),
  postLogout: vi.fn(),
  getSessions: vi.fn(),
  getBackupDevices: vi.fn(),
  getIndexStatus: vi.fn(),
  getDatabaseBackupStatus: vi.fn(),
  getMcpSettings: vi.fn(),
}));

const getShares = vi.mocked(api.getShares);
const getBackupSettings = vi.mocked(api.getBackupSettings);
const patchShare = vi.mocked(api.patchShare);
const postLogout = vi.mocked(api.postLogout);

const media: Share = { id: 1, name: "Media", path: "D:/media", writable: true, online: true };

async function renderSettings(onLogout = () => {}) {
  render(<Settings username="ada" onLogout={onLogout} />);
  await screen.findByText("Media");
}

describe("Settings", () => {
  beforeEach(() => {
    window.history.replaceState(null, "", "/settings");
    vi.resetAllMocks();
    getShares.mockResolvedValue([media]);
    getBackupSettings.mockResolvedValue({ share_id: 1, folder: "Camera" });
    vi.mocked(api.getMcpSettings).mockRejectedValue(new api.ApiException(403, "admin role required"));
  });

  it("shows the Agent access tab only when the server lets this user manage it", async () => {
    vi.mocked(api.getMcpSettings).mockRejectedValue(new api.ApiException(403, "admin role required"));
    await renderSettings();
    expect(screen.queryByRole("tab", { name: "Agent access" })).toBeNull();
  });

  it("shows the Agent access tab to an admin", async () => {
    vi.mocked(api.getMcpSettings).mockResolvedValue({ enabled: false, path: "/mcp" });
    await renderSettings();
    expect(await screen.findByRole("tab", { name: "Agent access" })).toBeInTheDocument();
  });

  it("toggles writes with a switch and reflects the saved value", async () => {
    patchShare.mockResolvedValue(undefined as never);
    await renderSettings();
    const sw = screen.getByRole("switch", { name: /allow writes for media/i });
    expect(sw).toHaveAttribute("aria-checked", "true");
    getShares.mockResolvedValue([{ ...media, writable: false }]);
    await userEvent.click(sw);
    await waitFor(() => expect(patchShare).toHaveBeenCalledWith(1, { writable: false }));
    await waitFor(() =>
      expect(screen.getByRole("switch", { name: /allow writes for media/i })).toHaveAttribute("aria-checked", "false"),
    );
  });

  it("shows API errors as alerts", async () => {
    patchShare.mockRejectedValue(new api.ApiException(409, "Share is busy."));
    await renderSettings();
    await userEvent.click(screen.getByRole("switch", { name: /allow writes for media/i }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Share is busy.");
  });

  it("has a Devices tab that opens the devices panel", async () => {
    vi.mocked(api.getSessions).mockResolvedValue([
      { id: "s1", device_name: "Chrome on macOS", ip: "1.2.3.4", created_at: "2026-05-01T10:00:00Z", last_seen_at: "2026-05-01T10:00:00Z", current: true },
    ]);
    vi.mocked(api.getBackupDevices).mockResolvedValue([]);
    await renderSettings();
    await userEvent.click(screen.getByRole("tab", { name: /devices/i }));
    expect(await screen.findByText("This device")).toBeInTheDocument();
  });

  it("signs out from the header", async () => {
    postLogout.mockResolvedValue();
    const onLogout = vi.fn();
    await renderSettings(onLogout);
    await userEvent.click(screen.getByRole("button", { name: "Sign out of Pocket NAS" }));
    await waitFor(() => expect(onLogout).toHaveBeenCalledTimes(1));
    expect(postLogout).toHaveBeenCalledTimes(1);
  });

  it("shows who is signed in and the server address in the header", async () => {
    await renderSettings();
    expect(screen.getByText("ada")).toBeInTheDocument();
    expect(screen.getByText(`Signed in at ${window.location.origin}`)).toBeInTheDocument();
  });

  it("opens the section named in the URL", async () => {
    window.history.replaceState(null, "", "/settings?section=devices");
    vi.mocked(api.getSessions).mockResolvedValue([
      { id: "s1", device_name: "Chrome on macOS", ip: "1.2.3.4", created_at: "2026-05-01T10:00:00Z", last_seen_at: "2026-05-01T10:00:00Z", current: true },
    ]);
    vi.mocked(api.getBackupDevices).mockResolvedValue([]);
    render(<Settings username="ada" onLogout={() => {}} />);
    expect(await screen.findByText("This device")).toBeInTheDocument();
    expect(screen.getByRole("tab", { name: "Devices" })).toHaveAttribute("aria-selected", "true");
  });

  it("falls back to Folders for an unknown section", async () => {
    window.history.replaceState(null, "", "/settings?section=nonsense");
    await renderSettings();
    expect(screen.getByRole("tab", { name: "Folders" })).toHaveAttribute("aria-selected", "true");
  });

  it("changing section updates the URL without adding history", async () => {
    await renderSettings();
    const before = window.history.length;
    await userEvent.click(screen.getByRole("tab", { name: "Phone backup" }));
    expect(window.location.search).toBe("?section=backup");
    expect(window.history.length).toBe(before);
    expect(screen.getByRole("tabpanel")).toHaveAttribute("id", "st-panel-backup");
  });

  it("opens the Appearance and Server sections from the list", async () => {
    vi.mocked(api.getIndexStatus).mockResolvedValue({ files: 5, scanned_at: null, scanning: false });
    vi.mocked(api.getDatabaseBackupStatus).mockRejectedValue(new api.ApiException(403, "admin role required"));
    await renderSettings();
    await userEvent.click(screen.getByRole("tab", { name: "Appearance" }));
    expect(screen.getByRole("radiogroup", { name: "Theme" })).toBeInTheDocument();
    await userEvent.click(screen.getByRole("tab", { name: "Server" }));
    expect(await screen.findByText("Indexed 5 files")).toBeInTheDocument();
  });

  it("keeps a failed folder load visible and does not claim there are no folders", async () => {
    getShares.mockRejectedValue(new api.ApiException(500, "boom"));
    vi.mocked(api.getSessions).mockResolvedValue([]);
    vi.mocked(api.getBackupDevices).mockResolvedValue([]);
    render(<Settings username="ada" onLogout={() => {}} />);
    expect(await screen.findByRole("alert")).toHaveTextContent("boom");
    expect(screen.queryByText(/No folders yet/)).not.toBeInTheDocument();
    await userEvent.click(screen.getByRole("tab", { name: "Devices" }));
    await userEvent.click(screen.getByRole("tab", { name: "Folders" }));
    expect(screen.getByRole("alert")).toHaveTextContent("boom");
    expect(screen.queryByText(/No folders yet/)).not.toBeInTheDocument();
    await userEvent.click(screen.getByRole("tab", { name: "Phone backup" }));
    expect(screen.queryByText("Add a folder first, then choose where photos go.")).not.toBeInTheDocument();
  });

  it("does not say there are no folders before the list has loaded", async () => {
    let finish: (v: Share[]) => void = () => {};
    getShares.mockReturnValue(new Promise<Share[]>((resolve) => (finish = resolve)));
    render(<Settings username="ada" onLogout={() => {}} />);
    expect(screen.queryByText(/No folders yet/)).not.toBeInTheDocument();
    finish([]);
    expect(await screen.findByText(/No folders yet/)).toBeInTheDocument();
  });
});
