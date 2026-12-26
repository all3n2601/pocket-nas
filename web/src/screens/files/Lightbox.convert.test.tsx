import { act, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { ConvertStatus } from "../../types";
import { Lightbox } from "./Lightbox";
import { conversionLabel, formatEta, POLL_MS } from "./useVideoConversion";

const api = vi.hoisted(() => ({
  startConvert: vi.fn(),
  getConvertStatus: vi.fn(),
  cancelConvert: vi.fn(),
}));

vi.mock("../../api", async () => {
  const actual = await vi.importActual<typeof import("../../api")>("../../api");
  return { ...actual, ...api };
});

function status(over: Partial<ConvertStatus>): ConvertStatus {
  return { state: "converting", percent: null, eta_seconds: null, error: null, ...over };
}

const CONVERT = { shareId: 1, path: "Movies/film.mkv" };

function renderMkv(extra: Partial<React.ComponentProps<typeof Lightbox>> = {}) {
  return render(
    <Lightbox
      name="film.mkv"
      src="/api/v1/shares/1/stream?path=film.mkv"
      startsConverting
      convert={CONVERT}
      kind="video"
      downloadHref="/download/film.mkv"
      onClose={() => {}}
      {...extra}
    />,
  );
}

async function tick(ms = POLL_MS) {
  await act(async () => {
    await vi.advanceTimersByTimeAsync(ms);
  });
}

describe("Lightbox server conversion", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    api.startConvert.mockReset();
    api.getConvertStatus.mockReset();
    api.cancelConvert.mockReset().mockResolvedValue(status({ state: "idle" }));
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("shows progress with a time estimate, then plays the file when it is ready", async () => {
    api.startConvert.mockResolvedValue(status({ state: "converting", percent: 3, eta_seconds: 140 }));
    api.getConvertStatus
      .mockResolvedValueOnce(status({ state: "converting", percent: 42, eta_seconds: 70 }))
      .mockResolvedValue(status({ state: "ready", percent: 100, eta_seconds: 0 }));
    renderMkv();
    await tick(0);

    expect(api.startConvert).toHaveBeenCalledWith(1, "Movies/film.mkv");
    expect(screen.getByText("Converting for playback… 3% (about 3 min left)")).toBeInTheDocument();
    // Nothing is loaded from the stream while it converts.
    expect(document.querySelector("video")).toBeNull();

    await tick();
    expect(screen.getByText("Converting for playback… 42% (about 2 min left)")).toBeInTheDocument();
    const bar = screen.getByRole("progressbar", { name: "Conversion progress" });
    expect(bar).toHaveAttribute("aria-valuenow", "42");
    expect(bar).toHaveAttribute("data-indeterminate", "false");
    expect(screen.getByRole("button", { name: "Cancel" })).toBeInTheDocument();

    await tick();
    const video = document.querySelector("video") as HTMLVideoElement;
    expect(video).toHaveAttribute("src", "/api/v1/shares/1/stream?path=film.mkv");
    expect(video.autoplay).toBe(true);
    expect(screen.queryByRole("progressbar")).toBeNull();
    expect(screen.queryByText(/Converting for playback/)).toBeNull();
    // Playing a finished file never cancels anything.
    expect(api.cancelConvert).not.toHaveBeenCalled();
    // And polling stopped.
    const calls = api.getConvertStatus.mock.calls.length;
    await tick(5 * POLL_MS);
    expect(api.getConvertStatus.mock.calls.length).toBe(calls);
  });

  it("plays at once when the file was converted before", async () => {
    api.startConvert.mockResolvedValue(status({ state: "ready", percent: 100, eta_seconds: 0 }));
    renderMkv();
    await tick(0);
    expect(document.querySelector("video")).toHaveAttribute("src", "/api/v1/shares/1/stream?path=film.mkv");
    expect(api.getConvertStatus).not.toHaveBeenCalled();
  });

  it("says when the video is queued and when the length is unknown", async () => {
    api.startConvert.mockResolvedValue(status({ state: "queued", percent: 0 }));
    api.getConvertStatus.mockResolvedValue(status({ state: "converting", percent: null }));
    renderMkv();
    await tick(0);
    expect(screen.getByText("Waiting for another conversion to finish…")).toBeInTheDocument();
    await tick();
    expect(screen.getByText("Converting for playback…")).toBeInTheDocument();
    const bar = screen.getByRole("progressbar");
    expect(bar).toHaveAttribute("data-indeterminate", "true");
    expect(bar).not.toHaveAttribute("aria-valuenow");
  });

  it("cancels on request, and can try again", async () => {
    api.startConvert.mockResolvedValue(status({ state: "converting", percent: 10, eta_seconds: 30 }));
    api.getConvertStatus.mockResolvedValue(status({ state: "converting", percent: 20, eta_seconds: 25 }));
    renderMkv();
    await tick(0);
    fireEvent.click(screen.getByRole("button", { name: "Cancel" }));
    await tick(0);

    expect(api.cancelConvert).toHaveBeenCalledTimes(1);
    expect(api.cancelConvert).toHaveBeenCalledWith(1, "Movies/film.mkv");
    expect(screen.getByRole("alert")).toHaveTextContent("Conversion cancelled.");
    expect(screen.getByRole("link", { name: "Download original instead" })).toHaveAttribute("href", "/download/film.mkv");
    // Polling stopped after the cancel.
    const calls = api.getConvertStatus.mock.calls.length;
    await tick(5 * POLL_MS);
    expect(api.getConvertStatus.mock.calls.length).toBe(calls);

    fireEvent.click(screen.getByRole("button", { name: "Try again" }));
    await tick(0);
    expect(api.startConvert).toHaveBeenCalledTimes(2);
    expect(screen.getByRole("progressbar")).toBeInTheDocument();
  });

  it("cancels the conversion when the player is closed", async () => {
    api.startConvert.mockResolvedValue(status({ state: "converting", percent: 10 }));
    api.getConvertStatus.mockResolvedValue(status({ state: "converting", percent: 20 }));
    const { unmount } = renderMkv();
    await tick(0);
    unmount();
    expect(api.cancelConvert).toHaveBeenCalledWith(1, "Movies/film.mkv", { keepalive: true });
    // No more polling once closed.
    const calls = api.getConvertStatus.mock.calls.length;
    await tick(5 * POLL_MS);
    expect(api.getConvertStatus.mock.calls.length).toBe(calls);
  });

  it("shows why it failed with a download fallback", async () => {
    api.startConvert.mockResolvedValue(status({ state: "converting", percent: 5 }));
    api.getConvertStatus.mockResolvedValue(status({ state: "failed", error: "could not convert video" }));
    renderMkv();
    await tick(0);
    await tick();
    expect(screen.getByRole("alert")).toHaveTextContent("Could not convert this video. could not convert video");
    expect(screen.getByRole("link", { name: "Download original instead" })).toHaveAttribute("href", "/download/film.mkv");
    expect(screen.getByRole("button", { name: "Try again" })).toBeInTheDocument();
    expect(api.cancelConvert).not.toHaveBeenCalled();
  });

  it("does not offer a retry for a video the server cannot convert", async () => {
    api.startConvert.mockResolvedValue(status({ state: "unsupported", error: "video conversion is not available" }));
    renderMkv();
    await tick(0);
    expect(screen.getByRole("alert")).toHaveTextContent("video conversion is not available");
    expect(screen.queryByRole("button", { name: "Try again" })).toBeNull();
    expect(screen.getByRole("link", { name: "Download original instead" })).toBeInTheDocument();
  });

  it("reports someone else cancelling it", async () => {
    api.startConvert.mockResolvedValue(status({ state: "converting", percent: 5 }));
    api.getConvertStatus.mockResolvedValue(status({ state: "idle" }));
    renderMkv();
    await tick(0);
    await tick();
    expect(screen.getByRole("alert")).toHaveTextContent("Conversion cancelled.");
  });

  it("gives up after repeated network errors, but rides out a short blip", async () => {
    api.startConvert.mockResolvedValue(status({ state: "converting", percent: 5 }));
    api.getConvertStatus
      .mockRejectedValueOnce(new Error("offline"))
      .mockResolvedValueOnce(status({ state: "converting", percent: 30 }))
      .mockRejectedValue(new Error("offline"));
    renderMkv();
    await tick(0);
    await tick();
    expect(screen.queryByRole("alert")).toBeNull();
    await tick();
    expect(screen.getByText(/Converting for playback… 30%/)).toBeInTheDocument();
    for (let i = 0; i < 5; i++) await tick();
    expect(screen.getByRole("alert")).toHaveTextContent("Lost contact with the server.");
  });

  it("converts a direct format that the browser could not play", async () => {
    api.startConvert.mockResolvedValue(status({ state: "converting", percent: 1 }));
    api.getConvertStatus.mockResolvedValue(status({ state: "ready", percent: 100, eta_seconds: 0 }));
    render(
      <Lightbox
        name="film.mov"
        src="/direct"
        fallbackSrc="/converted"
        convert={CONVERT}
        kind="video"
        downloadHref="/d"
        onClose={() => {}}
      />,
    );
    expect(api.startConvert).not.toHaveBeenCalled();
    fireEvent.error(document.querySelector("video") as HTMLVideoElement);
    await tick(0);
    expect(api.startConvert).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("progressbar")).toBeInTheDocument();
    await tick();
    expect(document.querySelector("video")).toHaveAttribute("src", "/converted");
    fireEvent.error(document.querySelector("video") as HTMLVideoElement);
    expect(screen.getByRole("alert")).toHaveTextContent("This video can't be played in your browser.");
  });

  it("keeps Tab inside the dialog with the cancel button present", async () => {
    api.startConvert.mockResolvedValue(status({ state: "converting", percent: 1 }));
    api.getConvertStatus.mockResolvedValue(status({ state: "converting", percent: 2 }));
    renderMkv();
    await tick(0);
    const cancel = screen.getByRole("button", { name: "Cancel" });
    cancel.focus();
    fireEvent.keyDown(document, { key: "Tab" });
    expect(screen.getByRole("button", { name: "Close" })).toHaveFocus();
  });
});

describe("conversion wording", () => {
  it("formats the time left", () => {
    expect(formatEta(null)).toBeNull();
    expect(formatEta(-1)).toBeNull();
    expect(formatEta(2)).toBe("a few seconds left");
    expect(formatEta(12)).toBe("about 15 sec left");
    expect(formatEta(59)).toBe("about 60 sec left");
    expect(formatEta(60)).toBe("about 1 min left");
    expect(formatEta(75)).toBe("about 2 min left");
    expect(formatEta(3600)).toBe("about 1 h left");
    expect(formatEta(5400)).toBe("about 1 h 30 min left");
  });

  it("writes the status line", () => {
    expect(conversionLabel(null)).toBe("Converting for playback…");
    expect(conversionLabel(status({ percent: 42, eta_seconds: 60 }))).toBe("Converting for playback… 42% (about 1 min left)");
    expect(conversionLabel(status({ percent: 7, eta_seconds: null }))).toBe("Converting for playback… 7%");
    expect(conversionLabel(status({ state: "queued" }))).toBe("Waiting for another conversion to finish…");
  });
});
