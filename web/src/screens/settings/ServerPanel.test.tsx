import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import type { IndexStatus } from "../../types";
import { ServerPanel } from "./ServerPanel";

vi.mock("../../api", async (orig) => ({
  ...(await orig<typeof import("../../api")>()),
  getIndexStatus: vi.fn(),
  rescanIndex: vi.fn(),
}));

const getIndexStatus = vi.mocked(api.getIndexStatus);
const rescanIndex = vi.mocked(api.rescanIndex);

const status: IndexStatus = { files: 1204, scanned_at: new Date().toISOString(), scanning: false };

describe("ServerPanel", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    getIndexStatus.mockResolvedValue(status);
  });

  it("shows the address and how many files are indexed", async () => {
    render(<ServerPanel />);
    expect(screen.getByText(window.location.origin)).toBeInTheDocument();
    expect(await screen.findByText("Indexed 1,204 files")).toBeInTheDocument();
    expect(screen.getByText(/Updated/)).toBeInTheDocument();
  });

  it("says when nothing has been scanned yet", async () => {
    getIndexStatus.mockResolvedValue({ files: 0, scanned_at: null, scanning: false });
    render(<ServerPanel />);
    expect(await screen.findByText("Not scanned yet")).toBeInTheDocument();
  });

  it("rescan now updates the numbers", async () => {
    rescanIndex.mockResolvedValue({ ...status, files: 1300 });
    render(<ServerPanel />);
    await screen.findByText("Indexed 1,204 files");
    await userEvent.click(screen.getByRole("button", { name: "Rescan now" }));
    expect(await screen.findByText("Indexed 1,300 files")).toBeInTheDocument();
  });

  it("disables the button while a rescan is running and ignores a second click", async () => {
    let finish: (s: IndexStatus) => void = () => {};
    rescanIndex.mockReturnValue(new Promise<IndexStatus>((resolve) => (finish = resolve)));
    render(<ServerPanel />);
    await screen.findByText("Indexed 1,204 files");
    const button = screen.getByRole("button", { name: "Rescan now" });
    await userEvent.click(button);
    expect(button).toBeDisabled();
    await userEvent.click(button);
    expect(rescanIndex).toHaveBeenCalledTimes(1);
    finish(status);
    await waitFor(() => expect(button).toBeEnabled());
  });

  it("a server that is scanning disables the button", async () => {
    getIndexStatus.mockResolvedValue({ ...status, scanning: true });
    render(<ServerPanel />);
    expect(await screen.findByText("Scanning…")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Rescan now" })).toBeDisabled();
  });

  it("keeps the address and shows an inline message when the status cannot load", async () => {
    getIndexStatus.mockRejectedValue(new api.ApiException(500, "boom"));
    render(<ServerPanel />);
    expect(await screen.findByText("Could not load the index status.")).toBeInTheDocument();
    expect(screen.getByText(window.location.origin)).toBeInTheDocument();
  });
});
