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
  getSampleStatus: vi.fn(),
  postSample: vi.fn(),
  postLogout: vi.fn(),
}));

const getDisks = vi.mocked(api.getDisks);
const getShares = vi.mocked(api.getShares);
const getSampleStatus = vi.mocked(api.getSampleStatus);
const postSample = vi.mocked(api.postSample);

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

  describe("with no shares yet", () => {
    beforeEach(() => {
      getShares.mockResolvedValue([]);
      getDisks.mockResolvedValue([main]);
    });

    it("offers a folder and the opt-in sample files to an admin, and makes nothing until clicked", async () => {
      getSampleStatus.mockResolvedValue({ installed: false, share_id: null, can_manage: true });
      render(<Home onLogout={() => {}} />);
      expect(await screen.findByRole("heading", { name: "No folders shared yet" })).toBeInTheDocument();
      await screen.findByRole("button", { name: "Try it with sample files" });
      expect(screen.getByRole("button", { name: "Add a folder" })).toBeInTheDocument();
      expect(postSample).not.toHaveBeenCalled();
    });

    it("adds the sample files on click and opens them", async () => {
      getSampleStatus.mockResolvedValue({ installed: false, share_id: null, can_manage: true });
      postSample.mockResolvedValue({
        share: { id: 7, name: "Sample files", path: "/data/sample-files", writable: true, online: true },
        created_files: 40,
        already_installed: false,
      });
      render(<Home onLogout={() => {}} />);
      await userEvent.click(await screen.findByRole("button", { name: "Try it with sample files" }));
      await waitFor(() => expect(window.location.pathname + window.location.search).toBe("/files?share=7"));
    });

    it("shows the server's refusal instead of failing silently", async () => {
      getSampleStatus.mockResolvedValue({ installed: false, share_id: null, can_manage: true });
      postSample.mockRejectedValue(new api.ApiException(409, "sample folder is not a plain folder created by Pocket NAS"));
      render(<Home onLogout={() => {}} />);
      await userEvent.click(await screen.findByRole("button", { name: "Try it with sample files" }));
      expect(await screen.findByRole("alert")).toHaveTextContent("not a plain folder");
      expect(screen.getByRole("button", { name: "Try it with sample files" })).toBeEnabled();
    });

    it("hides the sample button from someone who cannot manage it", async () => {
      getSampleStatus.mockResolvedValue({ installed: false, share_id: null, can_manage: false });
      render(<Home onLogout={() => {}} />);
      await screen.findByRole("heading", { name: "No folders shared yet" });
      await waitFor(() => expect(getSampleStatus).toHaveBeenCalled());
      expect(screen.queryByRole("button", { name: "Try it with sample files" })).not.toBeInTheDocument();
    });

    it("sends Add a folder to the folder settings", async () => {
      getSampleStatus.mockResolvedValue({ installed: false, share_id: null, can_manage: false });
      render(<Home onLogout={() => {}} />);
      await userEvent.click(await screen.findByRole("button", { name: "Add a folder" }));
      expect(window.location.pathname + window.location.search).toBe("/settings?section=folders");
    });

    it("is not shown once there is a share", async () => {
      getShares.mockResolvedValue([shareA]);
      render(<Home onLogout={() => {}} />);
      await screen.findByText("Media");
      expect(screen.queryByRole("heading", { name: "No folders shared yet" })).not.toBeInTheDocument();
    });
  });
});
