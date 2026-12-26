import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { Disk } from "../types";
import { Setup } from "./Setup";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getDisks: vi.fn(),
  postSetup: vi.fn(),
  getMe: vi.fn(),
}));

const getDisks = vi.mocked(api.getDisks);
const postSetup = vi.mocked(api.postSetup);
const getMe = vi.mocked(api.getMe);

const disk: Disk = { name: "Main", path: "D:/", total_bytes: 1000, free_bytes: 400, kind: "internal", online: true };

async function account(user = "ada", pass = "longenough", confirm = pass) {
  if (user) await userEvent.type(screen.getByLabelText("Username"), user);
  if (pass) await userEvent.type(screen.getByLabelText("Password"), pass);
  if (confirm) await userEvent.type(screen.getByLabelText("Confirm password"), confirm);
}
const next = () => userEvent.click(screen.getByRole("button", { name: "Next" }));

describe("Setup", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    getDisks.mockResolvedValue([disk]);
  });

  it("requires a username", async () => {
    render(<Setup onComplete={() => {}} />);
    await account("", "longenough");
    await next();
    expect(await screen.findByRole("alert")).toHaveTextContent("Enter a username.");
  });

  it("requires an 8 character password", async () => {
    render(<Setup onComplete={() => {}} />);
    await account("ada", "short");
    await next();
    expect(await screen.findByRole("alert")).toHaveTextContent("at least 8 characters");
  });

  it("requires matching passwords", async () => {
    render(<Setup onComplete={() => {}} />);
    await account("ada", "longenough", "different1");
    await next();
    expect(await screen.findByRole("alert")).toHaveTextContent("Passwords do not match.");
  });

  it("requires a share before leaving the storage step", async () => {
    render(<Setup onComplete={() => {}} />);
    await account();
    await next();
    expect(await screen.findByRole("heading", { name: "Choose what to share" })).toBeInTheDocument();
    await next();
    expect(await screen.findByRole("alert")).toHaveTextContent("Turn on at least one disk.");
  });

  it("walks all steps and submits the setup body", async () => {
    postSetup.mockResolvedValue();
    getMe.mockResolvedValue({ id: 1, username: "ada" });
    const onComplete = vi.fn();
    render(<Setup onComplete={onComplete} />);
    await account();
    await next();
    await userEvent.click(await screen.findByRole("button", { name: "Enable" }));
    await userEvent.click(screen.getByRole("button", { name: "Add share" }));
    await next();
    await userEvent.click(await screen.findByRole("button", { name: "Finish" }));
    await waitFor(() => expect(onComplete).toHaveBeenCalledWith({ id: 1, username: "ada" }));
    expect(postSetup).toHaveBeenCalledWith({
      username: "ada",
      password: "longenough",
      shares: [{ name: "Main", path: "D:/", writable: true }],
      backup: { share_path: "D:/", folder: "Camera" },
    });
  });

  it("replaces the Next button when reaching the last step so a click cannot submit the form", async () => {
    render(<Setup onComplete={() => {}} />);
    await account();
    await next();
    await userEvent.click(await screen.findByRole("button", { name: "Enable" }));
    await userEvent.click(screen.getByRole("button", { name: "Add share" }));
    const nextButton = screen.getByRole("button", { name: "Next" });
    await userEvent.click(nextButton);
    await screen.findByRole("button", { name: "Finish" });
    expect(nextButton.isConnected).toBe(false);
    expect(postSetup).not.toHaveBeenCalled();
  });

  it("shows API failures and stays on the last step", async () => {
    postSetup.mockRejectedValue(new api.ApiException(500, "Disk is read-only."));
    render(<Setup onComplete={() => {}} />);
    await account();
    await next();
    await userEvent.click(await screen.findByRole("button", { name: "Enable" }));
    await userEvent.click(screen.getByRole("button", { name: "Add share" }));
    await next();
    await userEvent.click(await screen.findByRole("button", { name: "Finish" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Disk is read-only.");
    expect(screen.getByRole("button", { name: "Finish" })).toBeEnabled();
  });

  it("shows a disk listing failure", async () => {
    getDisks.mockRejectedValue(new api.ApiException(500, "Could not list disks."));
    render(<Setup onComplete={() => {}} />);
    await account();
    await next();
    expect(await screen.findByText("Could not list disks.")).toBeInTheDocument();
  });

  describe("sample files", () => {
    it("is unchecked by default and explains what it makes", async () => {
      render(<Setup onComplete={() => {}} />);
      await account();
      await next();
      const box = await screen.findByRole("checkbox", { name: /Add a sample folder/ });
      expect(box).not.toBeChecked();
      expect(screen.getByText(/nothing is created unless you tick this/i)).toBeInTheDocument();
      expect(screen.getByText(/Remove it any time in Settings/)).toBeInTheDocument();
    });

    it("sends sample_files only when ticked, and the sample can be the only share", async () => {
      postSetup.mockResolvedValue();
      getMe.mockResolvedValue({ id: 1, username: "ada" });
      render(<Setup onComplete={() => {}} />);
      await account();
      await next();
      await userEvent.click(await screen.findByRole("checkbox", { name: /Add a sample folder/ }));
      await next();
      expect(screen.getByLabelText("Backup share")).toHaveValue("__sample__");
      await userEvent.click(await screen.findByRole("button", { name: "Finish" }));
      await waitFor(() => expect(postSetup).toHaveBeenCalled());
      expect(postSetup).toHaveBeenCalledWith({
        username: "ada",
        password: "longenough",
        shares: [],
        backup: { share_path: "", folder: "Camera" },
        sample_files: true,
      });
    });

    it("can be added next to a real disk, which stays the backup share", async () => {
      postSetup.mockResolvedValue();
      getMe.mockResolvedValue({ id: 1, username: "ada" });
      render(<Setup onComplete={() => {}} />);
      await account();
      await next();
      await userEvent.click(await screen.findByRole("button", { name: "Enable" }));
      await userEvent.click(screen.getByRole("button", { name: "Add share" }));
      await userEvent.click(screen.getByRole("checkbox", { name: /Add a sample folder/ }));
      await next();
      expect(screen.getByLabelText("Backup share")).toHaveValue("D:/");
      await userEvent.click(await screen.findByRole("button", { name: "Finish" }));
      await waitFor(() => expect(postSetup).toHaveBeenCalled());
      expect(postSetup.mock.calls[0][0]).toMatchObject({
        shares: [{ name: "Main", path: "D:/", writable: true }],
        backup: { share_path: "D:/", folder: "Camera" },
        sample_files: true,
      });
    });

    it("unticking it again goes back to needing a disk and sends nothing extra", async () => {
      render(<Setup onComplete={() => {}} />);
      await account();
      await next();
      const box = await screen.findByRole("checkbox", { name: /Add a sample folder/ });
      await userEvent.click(box);
      await userEvent.click(box);
      await next();
      expect(await screen.findByRole("alert")).toHaveTextContent("Turn on at least one disk");
      expect(postSetup).not.toHaveBeenCalled();
    });
  });
});
