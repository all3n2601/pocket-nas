import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { Disk, Share } from "../types";
import { greeting, Home } from "./Home";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getDisks: vi.fn(),
  getShares: vi.fn(),
  postLogout: vi.fn(),
}));

const getDisks = vi.mocked(api.getDisks);
const getShares = vi.mocked(api.getShares);

const main: Disk = { name: "Main", path: "D:/", total_bytes: 1000, free_bytes: 600, kind: "internal", online: true };
const shareA: Share = { id: 1, name: "Media", path: "D:/media", writable: true, online: true };
const shareB: Share = { id: 2, name: "Archive", path: "E:/a", writable: false, online: false };

describe("greeting", () => {
  it.each([
    [0, "Good morning"], [5, "Good morning"], [11, "Good morning"],
    [12, "Good afternoon"], [17, "Good afternoon"],
    [18, "Good evening"], [23, "Good evening"],
  ])("hour %i is %s", (hour, text) => {
    expect(greeting(hour)).toBe(text);
  });
});

describe("Home", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    window.history.replaceState(null, "", "/home");
    getShares.mockResolvedValue([shareA, shareB]);
  });

  it("renders one ring per disk with its label", async () => {
    getDisks.mockResolvedValue([main, { ...main, name: "Spare", path: "F:/", kind: "external", free_bytes: 900 }]);
    render(<Home onLogout={() => {}} />);
    expect(await screen.findByRole("img", { name: "Main: 40% used" })).toBeInTheDocument();
    expect(screen.getByRole("img", { name: "Spare: 10% used" })).toBeInTheDocument();
    expect(screen.getByText(/600 B free of 1000 B/)).toBeInTheDocument();
  });

  it("shows 0% for a disk reporting zero bytes, never NaN", async () => {
    getDisks.mockResolvedValue([{ ...main, total_bytes: 0, free_bytes: 0 }]);
    render(<Home onLogout={() => {}} />);
    expect(await screen.findByRole("img", { name: "Main: 0% used" })).toBeInTheDocument();
    expect(document.body.textContent).not.toContain("NaN");
  });

  it("clamps a disk whose free space exceeds its total", async () => {
    getDisks.mockResolvedValue([{ ...main, total_bytes: 100, free_bytes: 500 }]);
    render(<Home onLogout={() => {}} />);
    expect(await screen.findByRole("img", { name: "Main: 0% used" })).toBeInTheDocument();
  });

  it("shows skeletons while loading", () => {
    getDisks.mockReturnValue(new Promise(() => {}));
    const { container } = render(<Home onLogout={() => {}} />);
    expect(container.querySelectorAll(".skeleton").length).toBeGreaterThan(0);
  });

  it("shows a message when disks cannot be read", async () => {
    getDisks.mockRejectedValue(new Error("nope"));
    render(<Home onLogout={() => {}} />);
    expect(await screen.findByText("Could not load storage.")).toBeInTheDocument();
  });

  it("lists shares with read-only and offline markers", async () => {
    getDisks.mockResolvedValue([main]);
    render(<Home onLogout={() => {}} />);
    const media = await screen.findByText("Media");
    expect(media).toBeInTheDocument();
    const archive = screen.getByText("Archive").closest("li");
    expect(archive).toHaveTextContent(/read-only/i);
    expect(archive).toHaveTextContent(/offline/i);
  });

  it("opens Files from its tile", async () => {
    getDisks.mockResolvedValue([main]);
    render(<Home onLogout={() => {}} />);
    await waitFor(() => expect(getShares).toHaveBeenCalled());
    await userEvent.click(screen.getByRole("button", { name: /^Files/ }));
    expect(window.location.pathname).toBe("/files");
  });
});
