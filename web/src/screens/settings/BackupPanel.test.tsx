import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import type { Share } from "../../types";
import { BackupPanel } from "./BackupPanel";

vi.mock("../../api", async (orig) => ({
  ...(await orig<typeof import("../../api")>()),
  getBackupSettings: vi.fn(),
  putBackupSettings: vi.fn(),
}));

const getBackupSettings = vi.mocked(api.getBackupSettings);
const putBackupSettings = vi.mocked(api.putBackupSettings);

const media: Share = { id: 1, name: "Media", path: "D:/media", writable: true, online: true };
const docs: Share = { id: 2, name: "Docs", path: "D:/docs", writable: true, online: true };

function setup(shares: Share[] = [media, docs]) {
  const onNotice = vi.fn();
  const onError = vi.fn();
  render(<BackupPanel shares={shares} onNotice={onNotice} onError={onError} />);
  return { onNotice, onError };
}

describe("BackupPanel", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    getBackupSettings.mockResolvedValue({ share_id: 1, folder: "Camera" });
  });

  it("saves the chosen share and folder", async () => {
    putBackupSettings.mockResolvedValue({ share_id: 2, folder: "Phone" });
    const { onNotice } = setup();
    await screen.findByText("New photos land in Media / Camera.");
    await userEvent.click(screen.getByRole("button", { name: "Docs" }));
    const folder = screen.getByLabelText("Folder inside that share");
    await userEvent.clear(folder);
    await userEvent.type(folder, "Phone");
    await userEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(putBackupSettings).toHaveBeenCalledWith({ share_id: 2, folder: "Phone" }));
    expect(onNotice).toHaveBeenCalledWith("Backup target saved.");
  });

  it("asks for a share before saving", async () => {
    getBackupSettings.mockResolvedValue({ share_id: null, folder: null });
    const { onError } = setup();
    await screen.findByText("Choose where new photos should go.");
    await userEvent.click(screen.getByRole("button", { name: "Save" }));
    expect(onError).toHaveBeenCalledWith("Choose a share for phone backup.");
    expect(putBackupSettings).not.toHaveBeenCalled();
  });

  it("with no folders says to add one first and disables Save", () => {
    setup([]);
    expect(screen.getByText("Add a folder first, then choose where photos go.")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Save" })).toBeDisabled();
  });

  it("the summary follows the chosen share and folder", async () => {
    setup();
    await screen.findByText("New photos land in Media / Camera.");
    await userEvent.click(screen.getByRole("button", { name: "Docs" }));
    expect(screen.getByText("New photos land in Docs / Camera.")).toBeInTheDocument();
    const folder = screen.getByLabelText("Folder inside that share");
    await userEvent.clear(folder);
    await userEvent.type(folder, "Pics");
    expect(screen.getByText("New photos land in Docs / Pics.")).toBeInTheDocument();
  });

  it("reports a load failure", async () => {
    getBackupSettings.mockRejectedValue(new api.ApiException(500, "boom"));
    const { onError } = setup();
    await waitFor(() => expect(onError).toHaveBeenCalledWith("boom"));
  });
});
