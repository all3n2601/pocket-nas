import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import type { Share } from "../../types";
import { FoldersPanel } from "./FoldersPanel";

vi.mock("../../api", async (orig) => ({
  ...(await orig<typeof import("../../api")>()),
  patchShare: vi.fn(),
  deleteShare: vi.fn(),
  postShare: vi.fn(),
}));

const patchShare = vi.mocked(api.patchShare);
const deleteShare = vi.mocked(api.deleteShare);
const postShare = vi.mocked(api.postShare);

const media: Share = { id: 1, name: "Media", path: "D:/a/very/long/path", writable: true, online: true };
const offline: Share = { id: 2, name: "Archive", path: "E:/archive", writable: false, online: false };

function setup(shares: Share[] = [media]) {
  const onChanged = vi.fn().mockResolvedValue(undefined);
  const onNotice = vi.fn();
  const onError = vi.fn();
  render(<FoldersPanel shares={shares} onChanged={onChanged} onNotice={onNotice} onError={onError} />);
  return { onChanged, onNotice, onError };
}

describe("FoldersPanel", () => {
  beforeEach(() => vi.resetAllMocks());

  it("shows each folder's name and its full path", () => {
    setup();
    expect(screen.getByText("Media")).toBeInTheDocument();
    const path = screen.getByText("D:/a/very/long/path");
    expect(path).toHaveClass("st-folder-path");
  });

  it("never shortens a very long unbroken path", () => {
    const long = `D:/${"deep-folder-name/".repeat(10)}end`;
    expect(long.length).toBeGreaterThan(160);
    setup([{ ...media, path: long }]);
    expect(screen.getByText(long)).toHaveClass("st-folder-path");
  });

  it("marks folders online or offline", () => {
    setup([media, offline]);
    expect(screen.getByText("Online")).toBeInTheDocument();
    expect(screen.getByText("Offline")).toBeInTheDocument();
  });

  it("toggles writes and reloads", async () => {
    patchShare.mockResolvedValue(undefined as never);
    const { onChanged } = setup();
    await userEvent.click(screen.getByRole("switch", { name: "Allow writes for Media" }));
    await waitFor(() => expect(patchShare).toHaveBeenCalledWith(1, { writable: false }));
    await waitFor(() => expect(onChanged).toHaveBeenCalled());
  });

  it("an offline folder still has a working switch", async () => {
    patchShare.mockResolvedValue(undefined as never);
    setup([offline]);
    await userEvent.click(screen.getByRole("switch", { name: "Allow writes for Archive" }));
    await waitFor(() => expect(patchShare).toHaveBeenCalledWith(2, { writable: true }));
  });

  it("removes a folder only after confirmation", async () => {
    deleteShare.mockResolvedValue();
    const { onNotice } = setup();
    await userEvent.click(screen.getByRole("button", { name: "Actions for Media" }));
    await userEvent.click(screen.getByRole("menuitem", { name: /remove/i }));
    expect(screen.getByText("Remove Media? Files stay on the disk.")).toBeInTheDocument();
    expect(deleteShare).not.toHaveBeenCalled();
    await userEvent.click(screen.getByRole("button", { name: "Remove" }));
    await waitFor(() => expect(deleteShare).toHaveBeenCalledWith(1));
    await waitFor(() => expect(onNotice).toHaveBeenCalledWith("Share removed. Files on the disk were left in place."));
  });

  it("renames a folder", async () => {
    patchShare.mockResolvedValue(undefined as never);
    setup();
    await userEvent.click(screen.getByRole("button", { name: "Actions for Media" }));
    await userEvent.click(screen.getByRole("menuitem", { name: /rename/i }));
    const input = screen.getByLabelText("Share name");
    await userEvent.clear(input);
    await userEvent.type(input, "Movies");
    await userEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(patchShare).toHaveBeenCalledWith(1, { name: "Movies" }));
  });

  it("adds a folder from the header button", async () => {
    postShare.mockResolvedValue(undefined as never);
    const { onNotice, onChanged } = setup();
    expect(screen.queryByLabelText("Name")).not.toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Add a folder" }));
    await userEvent.type(screen.getByLabelText("Name"), " Docs ");
    await userEvent.type(screen.getByLabelText("Folder"), "E:/docs");
    await userEvent.click(screen.getByRole("button", { name: "Add share" }));
    await waitFor(() => expect(postShare).toHaveBeenCalledWith({ name: "Docs", path: "E:/docs", writable: true }));
    await waitFor(() => expect(onNotice).toHaveBeenCalledWith("Share added."));
    expect(onChanged).toHaveBeenCalled();
    expect(screen.queryByLabelText("Name")).not.toBeInTheDocument();
  });

  it("explains an empty list and still offers Add a folder", () => {
    setup([]);
    expect(screen.getByText("No folders yet. Add one to start sharing files.")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Add a folder" })).toBeInTheDocument();
  });

  it("reports a server message when a change fails", async () => {
    patchShare.mockRejectedValue(new api.ApiException(400, "read only disk"));
    const { onError } = setup();
    await userEvent.click(screen.getByRole("switch", { name: "Allow writes for Media" }));
    await waitFor(() => expect(onError).toHaveBeenLastCalledWith("read only disk"));
  });

  it("keeps each folder in its own row", () => {
    setup([media, offline]);
    const rows = screen.getAllByRole("listitem");
    expect(rows).toHaveLength(2);
    expect(within(rows[0]!).getByText("Media")).toBeInTheDocument();
    expect(within(rows[1]!).getByText("Archive")).toBeInTheDocument();
  });
});
