import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import type { BackupDevice, SessionInfo } from "../../types";
import { DevicesPanel } from "./DevicesPanel";

vi.mock("../../api", async (orig) => ({
  ...(await orig<typeof import("../../api")>()),
  getSessions: vi.fn(),
  getBackupDevices: vi.fn(),
  revokeSession: vi.fn(),
  revokeOtherSessions: vi.fn(),
}));

const getSessions = vi.mocked(api.getSessions);
const getBackupDevices = vi.mocked(api.getBackupDevices);
const revokeSession = vi.mocked(api.revokeSession);
const revokeOtherSessions = vi.mocked(api.revokeOtherSessions);

const here: SessionInfo = {
  id: "s1", device_name: "Chrome on macOS", ip: "192.168.1.5",
  created_at: "2026-05-01T10:00:00Z", last_seen_at: new Date().toISOString(), current: true,
};
const phone: SessionInfo = {
  id: "s2", device_name: "Pixel 8", ip: "192.168.1.20",
  created_at: "2026-05-01T09:00:00Z", last_seen_at: new Date(Date.now() - 3 * 3_600_000).toISOString(), current: false,
};
const backup: BackupDevice = {
  device_id: "p1", device_name: "Pixel", photos: 2, bytes: 2048, last_backup_at: "2026-05-02T12:00:00Z",
};

describe("DevicesPanel", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    getSessions.mockResolvedValue([here, phone]);
    getBackupDevices.mockResolvedValue([backup]);
  });

  it("lists signed-in devices and marks this one", async () => {
    render(<DevicesPanel />);
    const mine = (await screen.findByText("Chrome on macOS")).closest("li") as HTMLElement;
    expect(within(mine).getByText("This device")).toBeInTheDocument();
    expect(within(mine).queryByRole("button", { name: /sign out/i })).toBeNull();
    const theirs = screen.getByText("Pixel 8").closest("li") as HTMLElement;
    expect(within(theirs).getByText("192.168.1.20", { exact: false })).toBeInTheDocument();
    expect(within(theirs).getByText("3 hours ago", { exact: false })).toBeInTheDocument();
    expect(within(theirs).getByRole("button", { name: "Sign out Pixel 8" })).toBeInTheDocument();
  });

  it("signs out one other device and reloads the list", async () => {
    revokeSession.mockResolvedValue();
    render(<DevicesPanel />);
    await userEvent.click(await screen.findByRole("button", { name: "Sign out Pixel 8" }));
    await waitFor(() => expect(revokeSession).toHaveBeenCalledWith("s2"));
    await waitFor(() => expect(getSessions).toHaveBeenCalledTimes(2));
  });

  it("asks before signing out every other device", async () => {
    revokeOtherSessions.mockResolvedValue(1);
    render(<DevicesPanel />);
    await userEvent.click(await screen.findByRole("button", { name: "Sign out all other devices" }));
    expect(revokeOtherSessions).not.toHaveBeenCalled();
    await userEvent.click(screen.getByRole("button", { name: "Yes, sign them out" }));
    await waitFor(() => expect(revokeOtherSessions).toHaveBeenCalledTimes(1));
    expect(await screen.findByText("Signed out 1 other device.")).toBeInTheDocument();
  });

  it("can back out of signing everything out", async () => {
    render(<DevicesPanel />);
    await userEvent.click(await screen.findByRole("button", { name: "Sign out all other devices" }));
    await userEvent.click(screen.getByRole("button", { name: "Cancel" }));
    expect(revokeOtherSessions).not.toHaveBeenCalled();
    expect(screen.getByRole("button", { name: "Sign out all other devices" })).toBeInTheDocument();
  });

  it("hides sign-out-all when this is the only device", async () => {
    getSessions.mockResolvedValue([here]);
    render(<DevicesPanel />);
    await screen.findByText("Chrome on macOS");
    expect(screen.queryByRole("button", { name: "Sign out all other devices" })).toBeNull();
  });

  it("shows phone backups with counts and size", async () => {
    render(<DevicesPanel />);
    const row = (await screen.findByText("Pixel")).closest("li") as HTMLElement;
    expect(within(row).getByText("2 photos", { exact: false })).toBeInTheDocument();
    expect(within(row).getByText("2.00 KB", { exact: false })).toBeInTheDocument();
    expect(within(row).getByText("Last backup", { exact: false })).toBeInTheDocument();
  });

  it("says when no phone has backed up", async () => {
    getBackupDevices.mockResolvedValue([]);
    render(<DevicesPanel />);
    expect(await screen.findByText("No phones have backed up yet.")).toBeInTheDocument();
  });

  it("shows an alert when the list cannot be loaded", async () => {
    getSessions.mockRejectedValue(new api.ApiException(500, "Server is unwell."));
    render(<DevicesPanel />);
    expect(await screen.findByRole("alert")).toHaveTextContent("Server is unwell.");
  });

  it("shows an alert when signing out fails", async () => {
    revokeSession.mockRejectedValue(new api.ApiException(404, "not found"));
    render(<DevicesPanel />);
    await userEvent.click(await screen.findByRole("button", { name: "Sign out Pixel 8" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("not found");
  });

  it("shows skeletons while loading", () => {
    getSessions.mockReturnValue(new Promise(() => {}));
    getBackupDevices.mockReturnValue(new Promise(() => {}));
    const { container } = render(<DevicesPanel />);
    expect(container.querySelectorAll(".skeleton").length).toBeGreaterThan(0);
  });
});
