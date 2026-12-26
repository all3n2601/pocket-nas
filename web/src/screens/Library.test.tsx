import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { BackupAsset } from "../types";
import { formatCalendarDate } from "../utils";
import { Library } from "./Library";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getShares: vi.fn(),
  getBackupLibrary: vi.fn(),
  getBackupSettings: vi.fn(),
  getCapabilities: vi.fn(),
  startConvert: vi.fn(),
  getConvertStatus: vi.fn(),
  cancelConvert: vi.fn(),
  postLogout: vi.fn(),
}));

const getShares = vi.mocked(api.getShares);
const getBackupLibrary = vi.mocked(api.getBackupLibrary);
const getBackupSettings = vi.mocked(api.getBackupSettings);
const getCapabilities = vi.mocked(api.getCapabilities);
const startConvert = vi.mocked(api.startConvert);

function asset(filename: string, taken_at: string, extra: Partial<BackupAsset> = {}): BackupAsset {
  return {
    asset_id: filename,
    device_id: "d1",
    device_name: "Pixel",
    filename,
    size: 2048,
    taken_at,
    relative_path: `Camera/Pixel/${filename}`,
    ...extra,
  };
}

describe("Library", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    getShares.mockResolvedValue([]);
    getBackupSettings.mockResolvedValue({ share_id: 7, folder: "Camera" });
    getCapabilities.mockResolvedValue({ video_transcoding: false });
  });

  it("groups same-day items under one heading", async () => {
    getBackupLibrary.mockResolvedValue({
      items: [asset("a.jpg", "2026-03-05T12:00:00Z"), asset("b.jpg", "2026-03-05T13:00:00Z")],
    });
    render(<Library onLogout={() => {}} />);
    await screen.findByText("a.jpg");
    expect(screen.getAllByRole("heading", { level: 2 })).toHaveLength(1);
  });

  it("orders days newest first", async () => {
    const iso = ["2026-03-01T12:00:00Z", "2026-03-05T12:00:00Z", "2026-03-03T12:00:00Z"];
    getBackupLibrary.mockResolvedValue({ items: iso.map((d, i) => asset(`p${i}.jpg`, d)) });
    render(<Library onLogout={() => {}} />);
    await screen.findByText("p0.jpg");
    const headings = screen.getAllByRole("heading", { level: 2 }).map((h) => h.textContent);
    expect(headings).toEqual([iso[1], iso[2], iso[0]].map(formatCalendarDate));
  });

  it("shows an empty state", async () => {
    getBackupLibrary.mockResolvedValue({ items: [] });
    const { container } = render(<Library onLogout={() => {}} />);
    expect(await screen.findByText(/no backed-up photos yet/i)).toBeInTheDocument();
    expect(container.querySelector("svg.illustration")).not.toBeNull();
  });

  it("loads thumbnails from the backup share", async () => {
    getBackupLibrary.mockResolvedValue({ items: [asset("a.jpg", "2026-03-05T12:00:00Z")] });
    const { container } = render(<Library onLogout={() => {}} />);
    const img = await waitFor(() => {
      const el = container.querySelector("img.thumb");
      expect(el).not.toBeNull();
      return el as HTMLImageElement;
    });
    expect(img.getAttribute("src")).toContain("/shares/7/download");
    expect(decodeURIComponent(img.getAttribute("src")!)).toContain("Camera/Pixel/a.jpg");
  });

  it("falls back to an icon when a thumbnail fails", async () => {
    getBackupLibrary.mockResolvedValue({ items: [asset("a.jpg", "2026-03-05T12:00:00Z")] });
    const { container } = render(<Library onLogout={() => {}} />);
    const img = await waitFor(() => {
      const el = container.querySelector("img.thumb");
      expect(el).not.toBeNull();
      return el as HTMLImageElement;
    });
    fireEvent.error(img);
    await waitFor(() => expect(container.querySelector("img.thumb")).toBeNull());
    expect(container.querySelector('svg.file-icon[data-kind="image"]')).not.toBeNull();
  });

  it("uses icons only when backup is not configured", async () => {
    getBackupSettings.mockResolvedValue({ share_id: null, folder: null });
    getBackupLibrary.mockResolvedValue({ items: [asset("a.jpg", "2026-03-05T12:00:00Z")] });
    const { container } = render(<Library onLogout={() => {}} />);
    await screen.findByText("a.jpg");
    expect(container.querySelector("img.thumb")).toBeNull();
  });

  it("shows skeletons while loading", () => {
    getBackupLibrary.mockReturnValue(new Promise(() => {}));
    const { container } = render(<Library onLogout={() => {}} />);
    expect(container.querySelectorAll(".skeleton").length).toBeGreaterThan(0);
  });

  it("shows an error", async () => {
    getBackupLibrary.mockRejectedValue(new api.ApiException(500, "Library unavailable."));
    render(<Library onLogout={() => {}} />);
    expect(await screen.findByRole("alert")).toHaveTextContent("Library unavailable.");
  });

  it("opens a photo in the lightbox", async () => {
    getBackupLibrary.mockResolvedValue({ items: [asset("a.jpg", "2026-03-05T12:00:00Z")] });
    render(<Library onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: "Open a.jpg" }));
    expect(await screen.findByRole("dialog", { name: "a.jpg" })).toBeInTheDocument();
    await userEvent.keyboard("{Escape}");
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
  });

  it("keeps an MKV as a plain tile without transcoding", async () => {
    getBackupLibrary.mockResolvedValue({ items: [asset("clip.mkv", "2026-03-05T12:00:00Z")] });
    render(<Library onLogout={() => {}} />);
    await screen.findByText("clip.mkv");
    expect(screen.queryByRole("button", { name: "Open clip.mkv" })).toBeNull();
  });

  it("opens an MKV from the converted stream when transcoding is available", async () => {
    startConvert.mockResolvedValue({ state: "ready", percent: 100, eta_seconds: 0, error: null });
    getCapabilities.mockResolvedValue({ video_transcoding: true });
    getBackupLibrary.mockResolvedValue({ items: [asset("clip.mkv", "2026-03-05T12:00:00Z")] });
    render(<Library onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: "Open clip.mkv" }));
    const dialog = await screen.findByRole("dialog", { name: "clip.mkv" });
    await waitFor(() => expect(startConvert).toHaveBeenCalledWith(7, "Camera/Pixel/clip.mkv"));
    await waitFor(() => expect(dialog.querySelector("video")).not.toBeNull());
    expect(dialog.querySelector("video")!.getAttribute("src")).toBe(api.convertedStreamUrl(7, "Camera/Pixel/clip.mkv"));
  });

  it("retries a backup video with the converted stream after a direct failure", async () => {
    startConvert.mockResolvedValue({ state: "ready", percent: 100, eta_seconds: 0, error: null });
    getCapabilities.mockResolvedValue({ video_transcoding: true });
    getBackupLibrary.mockResolvedValue({ items: [asset("clip.mp4", "2026-03-05T12:00:00Z")] });
    render(<Library onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: "Open clip.mp4" }));
    const dialog = await screen.findByRole("dialog", { name: "clip.mp4" });
    const direct = dialog.querySelector("video") as HTMLVideoElement;
    expect(direct.getAttribute("src")).toContain("/download?");
    fireEvent.error(direct);
    await waitFor(() => expect(startConvert).toHaveBeenCalledWith(7, "Camera/Pixel/clip.mp4"));
    await waitFor(() => {
      const converted = dialog.querySelector("video") as HTMLVideoElement;
      expect(converted.getAttribute("src")).toBe(api.convertedStreamUrl(7, "Camera/Pixel/clip.mp4"));
    });
  });
});
