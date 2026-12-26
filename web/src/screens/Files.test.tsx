import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { FileEntry, FileList, Share } from "../types";
import { Files } from "./Files";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getShares: vi.fn(),
  getShareFiles: vi.fn(),
  getCapabilities: vi.fn(),
  startConvert: vi.fn(),
  getConvertStatus: vi.fn(),
  cancelConvert: vi.fn(),
  deleteFile: vi.fn(),
  renameFile: vi.fn(),
  mkdir: vi.fn(),
  uploadFile: vi.fn(),
  postLogout: vi.fn(),
}));

const getShares = vi.mocked(api.getShares);
const getShareFiles = vi.mocked(api.getShareFiles);
const getCapabilities = vi.mocked(api.getCapabilities);
const startConvert = vi.mocked(api.startConvert);
const getConvertStatus = vi.mocked(api.getConvertStatus);
const cancelConvert = vi.mocked(api.cancelConvert);
const deleteFile = vi.mocked(api.deleteFile);
const renameFile = vi.mocked(api.renameFile);
const mkdir = vi.mocked(api.mkdir);
const uploadFile = vi.mocked(api.uploadFile);

const share: Share = { id: 1, name: "Media", path: "D:/media", writable: true, online: true };

function entry(name: string, extra: Partial<FileEntry> = {}): FileEntry {
  return { name, path: name, is_dir: false, size: 2048, modified_at: "2026-03-05T10:00:00Z", ...extra };
}

function list(entries: FileEntry[], path = "") {
  getShareFiles.mockResolvedValue({ path, entries });
}

async function renderFiles() {
  const utils = render(<Files onLogout={() => {}} />);
  await waitFor(() => expect(getShareFiles).toHaveBeenCalled());
  return utils;
}

async function openMenu(name: string) {
  await userEvent.click(await screen.findByRole("button", { name: `Actions for ${name}` }));
}

describe("Files", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    localStorage.clear();
    window.history.replaceState(null, "", "/files");
    getShares.mockResolvedValue([share]);
    getCapabilities.mockResolvedValue({ video_transcoding: false });
  });

  it("shows skeleton rows while loading, then the entries", async () => {
    let resolve: (v: FileList) => void = () => {};
    getShareFiles.mockReturnValue(new Promise((r) => (resolve = r)));
    const { container } = render(<Files onLogout={() => {}} />);
    await waitFor(() => expect(container.querySelectorAll(".skeleton").length).toBeGreaterThan(0));
    resolve({ path: "", entries: [entry("notes.txt")] });
    expect(await screen.findByText("notes.txt")).toBeInTheDocument();
    expect(container.querySelectorAll(".skeleton").length).toBe(0);
  });

  it("shows an illustrated empty state", async () => {
    list([]);
    const { container } = await renderFiles();
    expect(await screen.findByText("This folder is empty.")).toBeInTheDocument();
    expect(container.querySelector("svg.illustration")).not.toBeNull();
  });

  it("truncates a 250 character name and keeps the full name in a title", async () => {
    const long = "x".repeat(246) + ".txt";
    list([entry(long)]);
    await renderFiles();
    const el = await screen.findByTitle(long);
    expect(el).toHaveClass("trunc");
  });

  it("builds the download link from the exact unicode path", async () => {
    const name = "résumé final ✓.pdf";
    list([entry(name)]);
    await renderFiles();
    await openMenu(name);
    expect(screen.getByRole("menuitem", { name: /download/i })).toHaveAttribute("href", api.downloadUrl(1, name));
  });

  it("falls back to a file icon when a thumbnail fails to load", async () => {
    list([entry("pic.png")]);
    const { container } = await renderFiles();
    const img = await waitFor(() => {
      const el = container.querySelector("img.thumb");
      expect(el).not.toBeNull();
      return el as HTMLImageElement;
    });
    fireEvent.error(img);
    await waitFor(() => expect(container.querySelector("img.thumb")).toBeNull());
    expect(container.querySelector('svg.file-icon[data-kind="image"]')).not.toBeNull();
  });

  it("hides mutating controls on a read-only share", async () => {
    getShares.mockResolvedValue([{ ...share, writable: false }]);
    list([entry("a.txt")]);
    await renderFiles();
    await screen.findByText("a.txt");
    expect(screen.queryByRole("button", { name: /upload/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /new folder/i })).toBeNull();
    await openMenu("a.txt");
    expect(screen.queryByRole("menuitem", { name: /rename/i })).toBeNull();
    expect(screen.queryByRole("menuitem", { name: /delete/i })).toBeNull();
  });

  it("shows the offline banner without leaking the list error", async () => {
    getShares.mockResolvedValue([{ ...share, online: false }]);
    getShareFiles.mockRejectedValue(new api.ApiException(503, "disk gone"));
    const { container } = await renderFiles();
    expect(await screen.findByText(/this share is offline/i)).toBeInTheDocument();
    expect(screen.queryByText("disk gone")).toBeNull();
    expect(container.querySelector("svg.illustration")).not.toBeNull();
  });

  it("deletes only after confirmation", async () => {
    list([entry("a.txt")]);
    deleteFile.mockResolvedValue();
    await renderFiles();
    await openMenu("a.txt");
    await userEvent.click(screen.getByRole("menuitem", { name: /delete/i }));
    expect(deleteFile).not.toHaveBeenCalled();
    expect(screen.getByText("Delete a.txt?")).toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Delete" }));
    await waitFor(() => expect(deleteFile).toHaveBeenCalledTimes(1));
    expect(deleteFile).toHaveBeenCalledWith(1, "a.txt");
  });

  it("renames on Enter and cancels on Escape", async () => {
    list([entry("a.txt")]);
    renameFile.mockResolvedValue({ path: "b.txt" } as never);
    await renderFiles();
    await openMenu("a.txt");
    await userEvent.click(screen.getByRole("menuitem", { name: /rename/i }));
    const input = screen.getByDisplayValue("a.txt");
    await userEvent.clear(input);
    await userEvent.type(input, "b.txt{Enter}");
    await waitFor(() => expect(renameFile).toHaveBeenCalledWith(1, "a.txt", "b.txt"));

    renameFile.mockClear();
    await openMenu("a.txt");
    await userEvent.click(screen.getByRole("menuitem", { name: /rename/i }));
    await userEvent.type(screen.getByDisplayValue("a.txt"), "zzz{Escape}");
    expect(screen.queryByDisplayValue("a.txtzzz")).toBeNull();
    expect(renameFile).not.toHaveBeenCalled();
  });

  it("shows an error message instead of a blank screen on 401", async () => {
    getShareFiles.mockRejectedValue(new api.ApiException(401, "Not signed in."));
    await renderFiles();
    expect(await screen.findByText("Not signed in.")).toBeInTheDocument();
  });

  it("switches to the list view and remembers it", async () => {
    list([entry("a.txt")]);
    const first = await renderFiles();
    await screen.findByText("a.txt");
    await userEvent.click(screen.getByRole("button", { name: "List" }));
    expect(screen.getByRole("table")).toBeInTheDocument();
    expect(localStorage.getItem("pocket-nas-files-view")).toBe("list");
    first.unmount();
    getShareFiles.mockClear();
    list([entry("a.txt")]);
    await renderFiles();
    expect(await screen.findByRole("table")).toBeInTheDocument();
  });

  it("survives blocked storage", async () => {
    vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => {
      throw new Error("blocked");
    });
    vi.spyOn(Storage.prototype, "setItem").mockImplementation(() => {
      throw new Error("blocked");
    });
    list([entry("a.txt")]);
    await renderFiles();
    await screen.findByText("a.txt");
    await userEvent.click(screen.getByRole("button", { name: "List" }));
    expect(screen.getByRole("table")).toBeInTheDocument();
    vi.restoreAllMocks();
  });

  it("opens an image in a lightbox that Escape closes", async () => {
    list([entry("pic.png")]);
    await renderFiles();
    await userEvent.click(await screen.findByRole("button", { name: "pic.png" }));
    const dialog = await screen.findByRole("dialog", { name: "pic.png" });
    expect(within(dialog).getByRole("img", { name: "pic.png" })).toBeInTheDocument();
    await userEvent.keyboard("{Escape}");
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
  });

  it("keeps MKV download-only when transcoding is unavailable", async () => {
    list([entry("movie.mkv")]);
    await renderFiles();
    await waitFor(() => expect(getCapabilities).toHaveBeenCalled());
    const assign = vi.fn();
    const original = window.location;
    Object.defineProperty(window, "location", { configurable: true, value: { ...original, assign } });
    try {
      await userEvent.click(await screen.findByRole("button", { name: "movie.mkv" }));
      await waitFor(() => expect(assign).toHaveBeenCalledWith(api.downloadUrl(1, "movie.mkv")));
    } finally {
      Object.defineProperty(window, "location", { configurable: true, value: original });
    }
    expect(screen.queryByRole("dialog")).toBeNull();
  });

  it("converts an MKV with progress, then plays the converted stream", async () => {
    getCapabilities.mockResolvedValue({ video_transcoding: true });
    startConvert.mockResolvedValue({ state: "converting", percent: 42, eta_seconds: 60, error: null });
    getConvertStatus.mockResolvedValue({ state: "ready", percent: 100, eta_seconds: 0, error: null });
    list([entry("movie.mkv")]);
    await renderFiles();
    await waitFor(() => expect(getCapabilities).toHaveBeenCalled());
    await userEvent.click(await screen.findByRole("button", { name: "movie.mkv" }));
    const dialog = await screen.findByRole("dialog", { name: "movie.mkv" });
    expect(startConvert).toHaveBeenCalledWith(1, "movie.mkv");
    expect(await within(dialog).findByText("Converting for playback… 42% (about 1 min left)")).toBeInTheDocument();
    expect(dialog.querySelector("video")).toBeNull();
    await waitFor(() => expect(dialog.querySelector("video")).not.toBeNull(), { timeout: 3000 });
    expect(dialog.querySelector("video")!.getAttribute("src")).toBe(api.convertedStreamUrl(1, "movie.mkv"));
    expect(cancelConvert).not.toHaveBeenCalled();
  });

  it("falls back from direct playback to a progress-tracked conversion, then shows a download link", async () => {
    getCapabilities.mockResolvedValue({ video_transcoding: true });
    startConvert.mockResolvedValue({ state: "ready", percent: 100, eta_seconds: 0, error: null });
    list([entry("clip.mp4")]);
    await renderFiles();
    await waitFor(() => expect(getCapabilities).toHaveBeenCalled());
    await userEvent.click(await screen.findByRole("button", { name: "clip.mp4" }));
    const dialog = await screen.findByRole("dialog", { name: "clip.mp4" });
    const direct = dialog.querySelector("video") as HTMLVideoElement;
    expect(direct.getAttribute("src")).toBe(api.downloadUrl(1, "clip.mp4") + "&inline=true");
    expect(startConvert).not.toHaveBeenCalled();
    fireEvent.error(direct);
    await waitFor(() => expect(startConvert).toHaveBeenCalledWith(1, "clip.mp4"));
    const converted = await waitFor(() => {
      const el = dialog.querySelector("video") as HTMLVideoElement;
      expect(el.getAttribute("src")).toBe(api.convertedStreamUrl(1, "clip.mp4"));
      return el;
    });
    fireEvent.error(converted);
    expect(within(dialog).getByRole("alert")).toHaveTextContent("This video can't be played in your browser.");
    expect(within(dialog).getByRole("link", { name: "Download instead" })).toHaveAttribute(
      "href",
      api.downloadUrl(1, "clip.mp4"),
    );
  });

  it("closing the player while an MKV converts cancels the conversion", async () => {
    getCapabilities.mockResolvedValue({ video_transcoding: true });
    startConvert.mockResolvedValue({ state: "converting", percent: 5, eta_seconds: null, error: null });
    getConvertStatus.mockResolvedValue({ state: "converting", percent: 6, eta_seconds: null, error: null });
    cancelConvert.mockResolvedValue({ state: "idle", percent: null, eta_seconds: null, error: null });
    list([entry("movie.mkv")]);
    await renderFiles();
    await waitFor(() => expect(getCapabilities).toHaveBeenCalled());
    await userEvent.click(await screen.findByRole("button", { name: "movie.mkv" }));
    await screen.findByRole("progressbar");
    await userEvent.keyboard("{Escape}");
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    expect(cancelConvert).toHaveBeenCalledWith(1, "movie.mkv", { keepalive: true });
  });

  it("still browses when capabilities cannot be loaded", async () => {
    getCapabilities.mockRejectedValue(new api.ApiException(500, "nope"));
    list([entry("a.txt")]);
    await renderFiles();
    expect(await screen.findByText("a.txt")).toBeInTheDocument();
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("opens folders and reloads the listing", async () => {
    getShareFiles.mockImplementation(async (_id, path) =>
      path === "Docs" ? { path: "Docs", entries: [entry("Docs/in.txt")] } : { path: "", entries: [entry("Docs", { is_dir: true, path: "Docs" })] },
    );
    await renderFiles();
    await userEvent.click(await screen.findByRole("button", { name: "Docs" }));
    await waitFor(() => expect(getShareFiles).toHaveBeenCalledWith(1, "Docs"));
  });

  it("creates a folder in the current directory", async () => {
    list([]);
    mkdir.mockResolvedValue({ path: "New" });
    await renderFiles();
    await userEvent.click(await screen.findByRole("button", { name: /new folder/i }));
    await userEvent.type(screen.getByLabelText("Folder name"), "New");
    await userEvent.click(screen.getByRole("button", { name: "Create" }));
    await waitFor(() => expect(mkdir).toHaveBeenCalledWith(1, "New"));
  });

  it("finishes the tray when one of several uploads fails", async () => {
    list([]);
    uploadFile.mockResolvedValueOnce().mockRejectedValueOnce(new api.ApiException(413, "Too large.")).mockResolvedValue();
    await renderFiles();
    await screen.findByText("This folder is empty.");
    const files = ["a.txt", "b.txt", "c.txt"].map((n) => new File(["x"], n));
    await userEvent.upload(screen.getByLabelText("Upload files"), files);
    const tray = await screen.findByRole("status", { name: "Uploads" });
    await waitFor(() => expect(within(tray).getByText(/uploads finished/i)).toBeInTheDocument());
    expect(within(tray).queryByRole("progressbar")).toBeNull();
    expect(uploadFile).toHaveBeenCalledTimes(2);
    expect(await screen.findByText("Too large.")).toBeInTheDocument();
  });

  it("has a Trash button that opens the trash page", async () => {
    list([entry("a.txt")]);
    await renderFiles();
    await screen.findByText("a.txt");
    await userEvent.click(screen.getByRole("button", { name: "Trash" }));
    expect(window.location.pathname).toBe("/trash");
  });

  it("has a Search button that opens the search page", async () => {
    list([entry("a.txt")]);
    await renderFiles();
    await screen.findByText("a.txt");
    await userEvent.click(screen.getByRole("button", { name: "Search" }));
    expect(window.location.pathname).toBe("/search");
  });

  it("has a Tidy up button that opens the housekeeping page", async () => {
    list([entry("a.txt")]);
    await renderFiles();
    await screen.findByText("a.txt");
    await userEvent.click(screen.getByRole("button", { name: "Tidy up" }));
    expect(window.location.pathname).toBe("/housekeeping");
  });

  it("opens the folder named in the address", async () => {
    window.history.replaceState(null, "", "/files?share=1&path=Reports%2F2023");
    getShareFiles.mockResolvedValue({ path: "Reports/2023", entries: [entry("budget.csv", { path: "Reports/2023/budget.csv" })] });
    render(<Files onLogout={() => {}} />);
    expect(await screen.findByText("budget.csv")).toBeInTheDocument();
    expect(getShareFiles).toHaveBeenCalledWith(1, "Reports/2023");
    expect(screen.getByRole("navigation", { name: "Folder" })).toHaveTextContent("2023");
  });

  it("falls back to the share root when the folder in the address is gone", async () => {
    window.history.replaceState(null, "", "/files?share=1&path=Gone");
    getShareFiles.mockImplementation(async (_id, path) => {
      if (path === "Gone") throw new api.ApiException(404, "not found");
      return { path: "", entries: [entry("root.txt")] };
    });
    render(<Files onLogout={() => {}} />);
    expect(await screen.findByText("root.txt")).toBeInTheDocument();
    expect(screen.queryByRole("alert")).toBeNull();
    expect(getShareFiles).toHaveBeenNthCalledWith(1, 1, "Gone");
    expect(getShareFiles).toHaveBeenNthCalledWith(2, 1, "");
  });

  it("shows the Trash button on read-only shares too", async () => {
    getShares.mockResolvedValue([{ ...share, writable: false }]);
    list([entry("a.txt")]);
    await renderFiles();
    await screen.findByText("a.txt");
    expect(screen.getByRole("button", { name: "Trash" })).toBeInTheDocument();
  });

  it("closes an open row menu with Escape", async () => {
    list([entry("a.txt")]);
    await renderFiles();
    await openMenu("a.txt");
    expect(screen.getByRole("menu")).toBeInTheDocument();
    await userEvent.keyboard("{Escape}");
    expect(screen.queryByRole("menu")).toBeNull();
  });

  it("tracks uploads in the tray and finishes them", async () => {
    list([]);
    let finish: () => void = () => {};
    uploadFile.mockReturnValue(new Promise<void>((r) => (finish = r)));
    await renderFiles();
    await screen.findByText("This folder is empty.");
    const file = new File(["hi"], "hello.txt", { type: "text/plain" });
    await userEvent.upload(screen.getByLabelText("Upload files"), file);
    const tray = await screen.findByRole("status", { name: "Uploads" });
    expect(within(tray).getByText("hello.txt")).toBeInTheDocument();
    expect(within(tray).getByRole("progressbar")).toBeInTheDocument();
    expect(uploadFile).toHaveBeenCalledWith(1, "", file);
    finish();
    await waitFor(() => expect(within(tray).queryByRole("progressbar")).toBeNull());
    expect(within(tray).getByText(/done/i)).toBeInTheDocument();
  });
});
