import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import { SampleFilesControl } from "./SampleFilesControl";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getSampleStatus: vi.fn(),
  postSample: vi.fn(),
  deleteSample: vi.fn(),
}));

const getSampleStatus = vi.mocked(api.getSampleStatus);
const deleteSample = vi.mocked(api.deleteSample);
const postSample = vi.mocked(api.postSample);

function setup(offerAdd = false) {
  const onChanged = vi.fn().mockResolvedValue(undefined);
  const onNotice = vi.fn();
  const onError = vi.fn();
  render(<SampleFilesControl offerAdd={offerAdd} onChanged={onChanged} onNotice={onNotice} onError={onError} />);
  return { onChanged, onNotice, onError };
}

describe("SampleFilesControl", () => {
  beforeEach(() => vi.resetAllMocks());

  it("shows nothing to someone who cannot manage the sample files", async () => {
    getSampleStatus.mockResolvedValue({ installed: true, share_id: 3, can_manage: false });
    const { container } = render(
      <SampleFilesControl onChanged={vi.fn()} onNotice={vi.fn()} onError={vi.fn()} />,
    );
    await waitFor(() => expect(getSampleStatus).toHaveBeenCalled());
    expect(container).toBeEmptyDOMElement();
  });

  it("shows nothing when the sample files are not installed and adding is not offered", async () => {
    getSampleStatus.mockResolvedValue({ installed: false, share_id: null, can_manage: true });
    const { container } = render(
      <SampleFilesControl onChanged={vi.fn()} onNotice={vi.fn()} onError={vi.fn()} />,
    );
    await waitFor(() => expect(getSampleStatus).toHaveBeenCalled());
    expect(container).toBeEmptyDOMElement();
  });

  it("asks before removing, and reports what was kept", async () => {
    getSampleStatus.mockResolvedValue({ installed: true, share_id: 3, can_manage: true });
    deleteSample.mockResolvedValue({ share_removed: true, removed_files: 38, kept_files: ["Documents/Meeting notes.md"], folder_removed: false });
    const { onChanged, onNotice } = setup();
    await userEvent.click(await screen.findByRole("button", { name: "Remove sample files" }));
    expect(deleteSample).not.toHaveBeenCalled();
    await userEvent.click(screen.getByRole("button", { name: "Keep them" }));
    expect(deleteSample).not.toHaveBeenCalled();
    await userEvent.click(screen.getByRole("button", { name: "Remove sample files" }));
    await userEvent.click(screen.getByRole("button", { name: "Yes, remove them" }));
    await waitFor(() => expect(deleteSample).toHaveBeenCalledTimes(1));
    await waitFor(() => expect(onChanged).toHaveBeenCalled());
    expect(onNotice).toHaveBeenCalledWith(expect.stringContaining("1 you changed was left in the folder"));
    expect(screen.queryByRole("button", { name: "Remove sample files" })).not.toBeInTheDocument();
  });

  it("says so when the folder is fully removed", async () => {
    getSampleStatus.mockResolvedValue({ installed: true, share_id: 3, can_manage: true });
    deleteSample.mockResolvedValue({ share_removed: true, removed_files: 40, kept_files: [], folder_removed: true });
    const { onNotice } = setup();
    await userEvent.click(await screen.findByRole("button", { name: "Remove sample files" }));
    await userEvent.click(screen.getByRole("button", { name: "Yes, remove them" }));
    await waitFor(() => expect(onNotice).toHaveBeenCalledWith("Sample files removed."));
  });

  it("reports a refusal from the server", async () => {
    getSampleStatus.mockResolvedValue({ installed: true, share_id: 3, can_manage: true });
    deleteSample.mockRejectedValue(new api.ApiException(409, "sample folder is not a plain folder created by Pocket NAS"));
    const { onError } = setup();
    await userEvent.click(await screen.findByRole("button", { name: "Remove sample files" }));
    await userEvent.click(screen.getByRole("button", { name: "Yes, remove them" }));
    await waitFor(() => expect(onError).toHaveBeenCalledWith("sample folder is not a plain folder created by Pocket NAS"));
    expect(screen.getByRole("button", { name: "Yes, remove them" })).toBeEnabled();
  });

  it("offers to add them when there are no folders, and only then calls the server", async () => {
    getSampleStatus.mockResolvedValue({ installed: false, share_id: null, can_manage: true });
    postSample.mockResolvedValue({
      share: { id: 4, name: "Sample files", path: "/d/sample-files", writable: true, online: true },
      created_files: 40,
      already_installed: false,
    });
    const { onChanged, onNotice } = setup(true);
    const add = await screen.findByRole("button", { name: "Add sample files" });
    expect(postSample).not.toHaveBeenCalled();
    await userEvent.click(add);
    await waitFor(() => expect(onNotice).toHaveBeenCalledWith("Sample files added."));
    expect(onChanged).toHaveBeenCalled();
    expect(await screen.findByRole("button", { name: "Remove sample files" })).toBeInTheDocument();
  });
});
