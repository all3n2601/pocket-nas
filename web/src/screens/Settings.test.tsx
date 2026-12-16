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
  deleteShare: vi.fn(),
  postShare: vi.fn(),
  putBackupSettings: vi.fn(),
  postLogout: vi.fn(),
  getSessions: vi.fn(),
  getBackupDevices: vi.fn(),
}));

const getShares = vi.mocked(api.getShares);
const getBackupSettings = vi.mocked(api.getBackupSettings);
const patchShare = vi.mocked(api.patchShare);
const deleteShare = vi.mocked(api.deleteShare);
const postShare = vi.mocked(api.postShare);
const putBackupSettings = vi.mocked(api.putBackupSettings);
const postLogout = vi.mocked(api.postLogout);

const media: Share = { id: 1, name: "Media", path: "D:/media", writable: true, online: true };

async function renderSettings(onLogout = () => {}) {
  render(<Settings username="ada" onLogout={onLogout} />);
  await screen.findByText("Media");
}

describe("Settings", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    getShares.mockResolvedValue([media]);
    getBackupSettings.mockResolvedValue({ share_id: 1, folder: "Camera" });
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

  it("removes a share only after confirmation", async () => {
    deleteShare.mockResolvedValue();
    await renderSettings();
    await userEvent.click(screen.getByRole("button", { name: "Actions for Media" }));
    await userEvent.click(screen.getByRole("menuitem", { name: /remove/i }));
    expect(deleteShare).not.toHaveBeenCalled();
    await userEvent.click(screen.getByRole("button", { name: "Remove" }));
    await waitFor(() => expect(deleteShare).toHaveBeenCalledTimes(1));
    expect(deleteShare).toHaveBeenCalledWith(1);
  });

  it("renames a share", async () => {
    patchShare.mockResolvedValue(undefined as never);
    await renderSettings();
    await userEvent.click(screen.getByRole("button", { name: "Actions for Media" }));
    await userEvent.click(screen.getByRole("menuitem", { name: /rename/i }));
    const input = screen.getByLabelText("Share name");
    await userEvent.clear(input);
    await userEvent.type(input, "Movies");
    await userEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(patchShare).toHaveBeenCalledWith(1, { name: "Movies" }));
  });

  it("adds a share", async () => {
    postShare.mockResolvedValue(undefined as never);
    await renderSettings();
    await userEvent.click(screen.getByRole("button", { name: /add a folder/i }));
    await userEvent.type(screen.getByLabelText("Name"), " Docs ");
    await userEvent.type(screen.getByLabelText("Folder"), "E:/docs");
    await userEvent.click(screen.getByRole("button", { name: "Add share" }));
    await waitFor(() => expect(postShare).toHaveBeenCalledWith({ name: "Docs", path: "E:/docs", writable: true }));
  });

  it("saves the backup target", async () => {
    putBackupSettings.mockResolvedValue({ share_id: 1, folder: "Phone" });
    await renderSettings();
    await userEvent.click(screen.getByRole("tab", { name: /backup/i }));
    await userEvent.click(screen.getByRole("button", { name: "Media" }));
    const folder = screen.getByLabelText("Folder inside that share");
    await userEvent.clear(folder);
    await userEvent.type(folder, "Phone");
    await userEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(putBackupSettings).toHaveBeenCalledWith({ share_id: 1, folder: "Phone" }));
    expect(await screen.findByText("Backup target saved.")).toBeInTheDocument();
  });

  it("asks for a share before saving backup", async () => {
    getBackupSettings.mockResolvedValue({ share_id: null, folder: null });
    await renderSettings();
    await userEvent.click(screen.getByRole("tab", { name: /backup/i }));
    await userEvent.click(screen.getByRole("button", { name: "Save" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Choose a share for phone backup.");
    expect(putBackupSettings).not.toHaveBeenCalled();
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

  it("signs out from the account tab", async () => {
    postLogout.mockResolvedValue();
    const onLogout = vi.fn();
    await renderSettings(onLogout);
    await userEvent.click(screen.getByRole("tab", { name: /account/i }));
    await userEvent.click(screen.getByRole("button", { name: "Sign out of Hearth" }));
    await waitFor(() => expect(onLogout).toHaveBeenCalledTimes(1));
    expect(postLogout).toHaveBeenCalledTimes(1);
  });
});
