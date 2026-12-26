import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import type { DatabaseBackupStatus } from "../../types";
import { DatabaseBackupPanel } from "./DatabaseBackupPanel";

vi.mock("../../api", async (orig) => ({
  ...(await orig<typeof import("../../api")>()),
  getDatabaseBackupStatus: vi.fn(),
  downloadDatabaseBackup: vi.fn(),
}));

const getStatus = vi.mocked(api.getDatabaseBackupStatus);
const download = vi.mocked(api.downloadDatabaseBackup);

const status: DatabaseBackupStatus = {
  automatic_enabled: true,
  keep: 7,
  last_automatic_at: new Date(Date.now() - 3 * 3600_000).toISOString(),
  automatic_count: 3,
  directory: "/srv/nas/data/backups",
};

describe("DatabaseBackupPanel", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    getStatus.mockResolvedValue(status);
    URL.createObjectURL = vi.fn(() => "blob:fake");
    URL.revokeObjectURL = vi.fn();
  });

  it("shows the last automatic backup, the folder and a privacy warning", async () => {
    render(<DatabaseBackupPanel />);
    expect(await screen.findByText("Last backup 3 hours ago")).toBeInTheDocument();
    expect(screen.getByText("/srv/nas/data/backups")).toBeInTheDocument();
    expect(screen.getByText(/Once a day, keeping the newest 7/)).toBeInTheDocument();
    expect(screen.getByRole("note")).toHaveTextContent(/Keep this file private/);
    expect(screen.getByText(/files are not in it/i)).toBeInTheDocument();
  });

  it("explains how to restore", async () => {
    render(<DatabaseBackupPanel />);
    await screen.findByText(/Last backup/);
    expect(screen.getByText("How to restore a backup")).toBeInTheDocument();
    expect(screen.getByText(/--restore-db/)).toBeInTheDocument();
  });

  it("says so when automatic backups are off or have not run yet", async () => {
    getStatus.mockResolvedValue({ ...status, automatic_enabled: false });
    const { unmount } = render(<DatabaseBackupPanel />);
    expect(await screen.findByText("Off")).toBeInTheDocument();
    unmount();
    getStatus.mockResolvedValue({ ...status, last_automatic_at: null, automatic_count: 0 });
    render(<DatabaseBackupPanel />);
    expect(await screen.findByText("No automatic backup yet")).toBeInTheDocument();
  });

  it("renders nothing for someone who is not an administrator", async () => {
    getStatus.mockRejectedValue(new api.ApiException(403, "admin role required"));
    const { container } = render(<DatabaseBackupPanel />);
    await waitFor(() => expect(getStatus).toHaveBeenCalled());
    await waitFor(() => expect(container).toBeEmptyDOMElement());
  });

  it("downloads the backup and says so", async () => {
    download.mockResolvedValue({ blob: new Blob(["x"]), filename: "pocket-nas-backup-1.db" });
    const click = vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => {});
    render(<DatabaseBackupPanel />);
    await screen.findByText(/Last backup/);
    await userEvent.click(screen.getByRole("button", { name: "Download backup" }));
    expect(await screen.findByText("Backup downloaded.")).toBeInTheDocument();
    expect(click).toHaveBeenCalledTimes(1);
    expect(URL.createObjectURL).toHaveBeenCalled();
    click.mockRestore();
  });

  it("asks the person to wait when the server says too soon", async () => {
    download.mockRejectedValue(new api.ApiException(429, "too many attempts", 12));
    render(<DatabaseBackupPanel />);
    await screen.findByText(/Last backup/);
    await userEvent.click(screen.getByRole("button", { name: "Download backup" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Try again in 12 seconds.");
  });

  it("shows a plain error when the backup fails", async () => {
    download.mockRejectedValue(new api.ApiException(500, "internal error"));
    render(<DatabaseBackupPanel />);
    await screen.findByText(/Last backup/);
    await userEvent.click(screen.getByRole("button", { name: "Download backup" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Could not create the backup.");
  });

  it("ignores a second click while the first is running", async () => {
    let finish: (v: { blob: Blob; filename: string }) => void = () => {};
    download.mockReturnValue(new Promise((resolve) => (finish = resolve)));
    vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => {});
    render(<DatabaseBackupPanel />);
    await screen.findByText(/Last backup/);
    const button = screen.getByRole("button", { name: "Download backup" });
    await userEvent.click(button);
    expect(screen.getByRole("button", { name: "Preparing…" })).toBeDisabled();
    expect(download).toHaveBeenCalledTimes(1);
    finish({ blob: new Blob(["x"]), filename: "b.db" });
    expect(await screen.findByText("Backup downloaded.")).toBeInTheDocument();
  });
});
