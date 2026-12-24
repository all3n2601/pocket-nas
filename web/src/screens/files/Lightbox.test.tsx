import { fireEvent, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { Lightbox } from "./Lightbox";

describe("Lightbox", () => {
  it("does not steal focus back when the parent re-renders with a new onClose", () => {
    const { rerender } = render(<Lightbox name="v.mp4" src="/v.mp4" kind="video" onClose={() => {}} />);
    const video = document.querySelector("video") as HTMLVideoElement;
    video.setAttribute("tabindex", "0");
    video.focus();
    expect(document.activeElement).toBe(video);
    rerender(<Lightbox name="v.mp4" src="/v.mp4" kind="video" onClose={() => {}} />);
    expect(document.activeElement).toBe(video);
  });

  it("returns focus to the element that opened it", () => {
    const opener = document.createElement("button");
    document.body.appendChild(opener);
    opener.focus();
    const { unmount } = render(<Lightbox name="a.png" src="/a.png" kind="image" onClose={() => {}} />);
    expect(screen.getByRole("button", { name: "Close" })).toHaveFocus();
    unmount();
    expect(opener).toHaveFocus();
    opener.remove();
  });

  it("keeps Tab inside the dialog", async () => {
    const outside = document.createElement("button");
    document.body.appendChild(outside);
    render(<Lightbox name="a.png" src="/a.png" kind="image" onClose={() => {}} />);
    const close = screen.getByRole("button", { name: "Close" });
    expect(close).toHaveFocus();
    await userEvent.tab();
    expect(close).toHaveFocus();
    await userEvent.tab({ shift: true });
    expect(close).toHaveFocus();
    outside.remove();
  });

  it("closes on Escape exactly once per press", async () => {
    const onClose = vi.fn();
    render(<Lightbox name="a.png" src="/a.png" kind="image" onClose={onClose} />);
    await userEvent.keyboard("{Escape}");
    expect(onClose).toHaveBeenCalledTimes(1);
  });
});

describe("Lightbox video errors", () => {
  it("shows an error and a download link when the video fails", () => {
    render(<Lightbox name="v.mkv" src="/v" kind="video" downloadHref="/d" onClose={() => {}} />);
    expect(screen.queryByRole("alert")).toBeNull();
    fireEvent.error(document.querySelector("video") as HTMLVideoElement);
    expect(screen.getByRole("alert")).toHaveTextContent("This video can't be played in your browser.");
    expect(screen.getByRole("link", { name: "Download instead" })).toHaveAttribute("href", "/d");
    expect(document.querySelector("video")).toBeNull();
  });

  it("omits the link when no download address is given", () => {
    render(<Lightbox name="v.mkv" src="/v" kind="video" onClose={() => {}} />);
    fireEvent.error(document.querySelector("video") as HTMLVideoElement);
    expect(screen.getByRole("alert")).toBeInTheDocument();
    expect(screen.queryByRole("link", { name: "Download instead" })).toBeNull();
  });

  it("never shows the video error for an image", () => {
    render(<Lightbox name="a.png" src="/a" kind="image" downloadHref="/d" onClose={() => {}} />);
    fireEvent.error(screen.getByRole("img", { name: "a.png" }));
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("retries with the converted stream before showing an error", () => {
    render(<Lightbox name="v.mov" src="/direct" fallbackSrc="/stream" kind="video" downloadHref="/d" onClose={() => {}} />);
    const direct = document.querySelector("video") as HTMLVideoElement;
    expect(direct).toHaveAttribute("src", "/direct");
    expect(screen.queryByRole("status")).toBeNull();
    fireEvent.error(direct);
    expect(screen.queryByRole("alert")).toBeNull();
    const converted = document.querySelector("video") as HTMLVideoElement;
    expect(converted).toHaveAttribute("src", "/stream");
    expect(screen.getByRole("status")).toHaveTextContent("Converting video…");
    fireEvent(converted, new Event("canplay"));
    expect(screen.queryByRole("status")).toBeNull();
    fireEvent.error(converted);
    expect(screen.getByRole("alert")).toHaveTextContent("This video can't be played in your browser.");
    expect(screen.getByRole("link", { name: "Download instead" })).toHaveAttribute("href", "/d");
  });

  it("shows the converting status while a converted-only source loads", () => {
    render(<Lightbox name="v.mkv" src="/stream" startsConverting kind="video" onClose={() => {}} />);
    expect(screen.getByRole("status")).toHaveTextContent("Converting video…");
    fireEvent(document.querySelector("video") as HTMLVideoElement, new Event("canplay"));
    expect(screen.queryByRole("status")).toBeNull();
  });
});
