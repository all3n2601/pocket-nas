import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { DuplicateReport, JunkGroup, SearchResult, StorageSummary } from "../types";
import { formatBytes } from "../utils";
import { Housekeeping } from "./Housekeeping";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getStorageSummary: vi.fn(),
  getJunk: vi.fn(),
  getDuplicates: vi.fn(),
  startDuplicateScan: vi.fn(),
  cleanItems: vi.fn(),
  searchFiles: vi.fn(),
  rescanIndex: vi.fn(),
  getShares: vi.fn(),
  postLogout: vi.fn(),
}));

const summary = vi.mocked(api.getStorageSummary);
const junk = vi.mocked(api.getJunk);
const duplicates = vi.mocked(api.getDuplicates);
const startScan = vi.mocked(api.startDuplicateScan);
const cleanItems = vi.mocked(api.cleanItems);
const searchFiles = vi.mocked(api.searchFiles);

const SUMMARY: StorageSummary = {
  files: 8,
  bytes: 5441,
  by_kind: [
    { kind: "video", files: 1, bytes: 5000 },
    { kind: "image", files: 2, bytes: 400 },
  ],
  shares: [{ share_id: 1, share_name: "Media", files: 8, bytes: 5441, folders: [{ name: "Photos", files: 1, bytes: 300 }] }],
};

function file(share_id: number, path: string, modified = "2026-03-01T00:00:00Z") {
  return { share_id, share_name: "Media", path, name: path.split("/").pop() as string, modified_at: modified };
}

function report(extra: Partial<DuplicateReport> = {}): DuplicateReport {
  return {
    scanning: false,
    done: 0,
    total: 0,
    scanned_at: "2026-12-16T10:00:00Z",
    wasted_bytes: 4096,
    groups: [
      { size: 2048, wasted: 2048, files: [file(1, "keep/new.bin", "2026-05-01T00:00:00Z"), file(1, "old/old.bin")] },
      { size: 1024, wasted: 2048, files: [file(1, "x/a.bin"), file(1, "y/b.bin"), file(2, "z/c.bin")] },
    ],
    ...extra,
  };
}

function hit(name: string, extra: Partial<SearchResult> = {}): SearchResult {
  return { share_id: 1, share_name: "Media", path: name, name, is_dir: false, size: 2_000_000, modified_at: "2020-01-01T00:00:00Z", kind: "video", snippet: null, ...extra };
}

const JUNK: JunkGroup[] = [
  {
    id: "os-junk",
    label: "System clutter",
    description: "Hidden files macOS and Windows leave behind.",
    items: [
      { share_id: 1, share_name: "Media", path: ".DS_Store", name: ".DS_Store", is_dir: false, size: 7 },
      { share_id: 1, share_name: "Media", path: "Docs/Thumbs.db", name: "Thumbs.db", is_dir: false, size: 3 },
    ],
    total_bytes: 10,
    truncated: false,
  },
  {
    id: "empty-folders",
    label: "Empty folders",
    description: "Folders with nothing inside.",
    items: [{ share_id: 1, share_name: "Media", path: "EmptyDir", name: "EmptyDir", is_dir: true, size: 0 }],
    total_bytes: 0,
    truncated: true,
  },
];

async function renderPage() {
  const utils = render(<Housekeeping onLogout={() => {}} pollMs={5} />);
  await screen.findByRole("tab", { name: "Overview" });
  return utils;
}

const tab = (name: string) => screen.getByRole("tab", { name });

describe("Housekeeping", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    vi.mocked(api.getShares).mockResolvedValue([]);
    summary.mockResolvedValue(SUMMARY);
    junk.mockResolvedValue({ groups: JUNK });
    duplicates.mockResolvedValue(report({ scanned_at: null, groups: [], wasted_bytes: 0 }));
    searchFiles.mockResolvedValue({ results: [], has_more: false });
    window.history.replaceState(null, "", "/housekeeping");
  });

  it("shows where the space goes on the overview", async () => {
    await renderPage();
    const total = await screen.findByTestId("hk-total");
    expect(total).toHaveTextContent(formatBytes(SUMMARY.bytes));
    expect(total).toHaveTextContent("8 files");
    const video = screen.getByText("Videos").closest("li") as HTMLElement;
    expect(within(video).getByText(formatBytes(5000))).toBeInTheDocument();
    expect(screen.getByText("Photos", { selector: ".hk-kind" })).toBeInTheDocument();
  });

  it("offers to scan when nothing is indexed yet", async () => {
    summary.mockResolvedValueOnce({ files: 0, bytes: 0, by_kind: [], shares: [] });
    vi.mocked(api.rescanIndex).mockResolvedValue({ files: 8, scanned_at: "2026-12-16T10:00:00Z", scanning: false });
    await renderPage();
    expect(await screen.findByText(/Nothing indexed yet/)).toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Scan now" }));
    expect(api.rescanIndex).toHaveBeenCalledTimes(1);
    expect(await screen.findByTestId("hk-total")).toHaveTextContent(formatBytes(SUMMARY.bytes));
    expect(summary).toHaveBeenCalledTimes(2);
  });

  it("finds duplicates, showing progress, then the groups", async () => {
    startScan.mockResolvedValue(undefined);
    let finishScan!: (value: DuplicateReport) => void;
    const finalReport = new Promise<DuplicateReport>((resolve) => {
      finishScan = resolve;
    });
    duplicates
      .mockResolvedValueOnce(report({ scanned_at: null, groups: [], wasted_bytes: 0 })) // opening the tab
      .mockResolvedValueOnce(report({ scanning: true, done: 3, total: 10, scanned_at: null, groups: [], wasted_bytes: 0 }))
      .mockImplementationOnce(() => finalReport);
    await renderPage();
    await userEvent.click(tab("Duplicates"));
    await userEvent.click(await screen.findByRole("button", { name: "Find duplicates" }));
    expect(startScan).toHaveBeenCalledTimes(1);
    expect(await screen.findByText(/3 of 10/)).toBeInTheDocument();
    finishScan(report());
    expect(await screen.findByText("new.bin")).toBeInTheDocument();
    expect(screen.getByText("old.bin")).toBeInTheDocument();
    expect(screen.getByText(new RegExp(`${formatBytes(4096)} wasted`))).toBeInTheDocument();
  });

  async function openDuplicates() {
    duplicates.mockResolvedValue(report());
    await renderPage();
    await userEvent.click(tab("Duplicates"));
    await screen.findByText("new.bin");
  }

  it("selects every copy but the newest in each group", async () => {
    await openDuplicates();
    await userEvent.click(screen.getByRole("button", { name: "Select all but the newest" }));
    expect(screen.getByRole("checkbox", { name: /new\.bin/ })).not.toBeChecked();
    expect(screen.getByRole("checkbox", { name: /old\.bin/ })).toBeChecked();
    expect(screen.getByRole("checkbox", { name: /a\.bin/ })).not.toBeChecked();
    expect(screen.getByRole("checkbox", { name: /b\.bin/ })).toBeChecked();
    expect(screen.getByRole("checkbox", { name: /c\.bin/ })).toBeChecked();
    expect(screen.getByRole("button", { name: /Move 3 items/ })).toBeEnabled();
  });

  it("refuses to trash every copy of a file", async () => {
    await openDuplicates();
    await userEvent.click(screen.getByRole("checkbox", { name: /new\.bin/ }));
    await userEvent.click(screen.getByRole("checkbox", { name: /old\.bin/ }));
    expect(screen.getByRole("alert")).toHaveTextContent(/every copy/i);
    expect(screen.getByRole("button", { name: /Move 2 items/ })).toBeDisabled();
    await userEvent.click(screen.getByRole("checkbox", { name: /old\.bin/ }));
    expect(screen.queryByRole("alert")).toBeNull();
    expect(screen.getByRole("button", { name: /Move 1 item/ })).toBeEnabled();
  });

  it("lists the largest files", async () => {
    searchFiles.mockResolvedValue({ results: [hit("movie.mkv"), hit("clip.mp4", { size: 3_000_000 })], has_more: false });
    await renderPage();
    await userEvent.click(tab("Large files"));
    expect(await screen.findByText("movie.mkv")).toBeInTheDocument();
    expect(searchFiles).toHaveBeenCalledWith(expect.objectContaining({ sort: "size", minSize: 104_857_600 }));
    await userEvent.selectOptions(screen.getByLabelText("At least"), "10485760");
    await waitFor(() => expect(searchFiles).toHaveBeenLastCalledWith(expect.objectContaining({ sort: "size", minSize: 10_485_760 })));
  });

  it("lists the oldest files", async () => {
    searchFiles.mockResolvedValue({ results: [hit("ancient.doc", { kind: "doc" })], has_more: false });
    await renderPage();
    await userEvent.click(tab("Old files"));
    expect(await screen.findByText("ancient.doc")).toBeInTheDocument();
    expect(searchFiles).toHaveBeenCalledWith(expect.objectContaining({ sort: "oldest", before: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/) }));
  });

  it("shows junk groups and can select a whole group", async () => {
    await renderPage();
    await userEvent.click(tab("Junk"));
    expect(await screen.findByText("System clutter")).toBeInTheDocument();
    expect(screen.getByText(".DS_Store")).toBeInTheDocument();
    expect(screen.getByText(/Showing the first/)).toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Select all in System clutter" }));
    expect(screen.getByRole("checkbox", { name: /\.DS_Store/ })).toBeChecked();
    expect(screen.getByRole("checkbox", { name: /Thumbs\.db/ })).toBeChecked();
    expect(screen.getByRole("checkbox", { name: /EmptyDir/ })).not.toBeChecked();
  });

  it("moves the selection to the trash after confirming", async () => {
    cleanItems.mockResolvedValue({ trashed: 2, failed: [] });
    await renderPage();
    await userEvent.click(tab("Junk"));
    await userEvent.click(await screen.findByRole("button", { name: "Select all in System clutter" }));
    expect(screen.getByText(formatBytes(10), { exact: false, selector: ".hk-bar-total" })).toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: /Move 2 items/ }));
    expect(cleanItems).not.toHaveBeenCalled();
    expect(within(screen.getByRole("group", { name: "Confirm moving to the trash" })).getByText(/30 days/)).toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Yes, move to trash" }));
    await waitFor(() => expect(cleanItems).toHaveBeenCalledTimes(1));
    expect(cleanItems).toHaveBeenCalledWith([
      { share_id: 1, path: ".DS_Store" },
      { share_id: 1, path: "Docs/Thumbs.db" },
    ]);
    expect(await screen.findByText(/Moved 2 items to the trash/)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Open trash" })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /Move \d+ item/ })).toBeNull();
    // The index lags behind, so the page drops what it moved instead of asking again.
    expect(screen.queryByText(".DS_Store")).toBeNull();
    expect(screen.queryByText("System clutter")).toBeNull();
    expect(screen.getByText("EmptyDir")).toBeInTheDocument();
  });

  it("can back out of the confirmation", async () => {
    await renderPage();
    await userEvent.click(tab("Junk"));
    await userEvent.click(await screen.findByRole("button", { name: "Select all in System clutter" }));
    await userEvent.click(screen.getByRole("button", { name: /Move 2 items/ }));
    await userEvent.click(screen.getByRole("button", { name: "Cancel" }));
    expect(cleanItems).not.toHaveBeenCalled();
    expect(screen.getByRole("button", { name: /Move 2 items/ })).toBeInTheDocument();
  });

  it("lists items that could not be moved", async () => {
    cleanItems.mockResolvedValue({ trashed: 1, failed: [{ share_id: 1, path: "Docs/Thumbs.db", error: "not found" }] });
    await renderPage();
    await userEvent.click(tab("Junk"));
    await userEvent.click(await screen.findByRole("button", { name: "Select all in System clutter" }));
    await userEvent.click(screen.getByRole("button", { name: /Move 2 items/ }));
    await userEvent.click(screen.getByRole("button", { name: "Yes, move to trash" }));
    expect(await screen.findByText(/Moved 1 item to the trash/)).toBeInTheDocument();
    expect(screen.getByText(/Could not move 1 item/)).toBeInTheDocument();
    expect(screen.getByText(/Docs\/Thumbs\.db: not found/)).toBeInTheDocument();
  });

  it("shows an error when a section cannot load", async () => {
    junk.mockRejectedValue(new api.ApiException(500, "boom"));
    await renderPage();
    await userEvent.click(tab("Junk"));
    expect(await screen.findByRole("alert")).toHaveTextContent("boom");
  });

  it("hides the action bar when nothing is selected and clears it on a tab change", async () => {
    await renderPage();
    await userEvent.click(tab("Junk"));
    expect(screen.queryByRole("button", { name: /Move \d+ item/ })).toBeNull();
    await userEvent.click(await screen.findByRole("button", { name: "Select all in System clutter" }));
    expect(screen.getByRole("button", { name: /Move 2 items/ })).toBeInTheDocument();
    await userEvent.click(tab("Overview"));
    expect(screen.queryByRole("button", { name: /Move \d+ item/ })).toBeNull();
    await userEvent.click(tab("Junk"));
    expect(screen.getByRole("checkbox", { name: /\.DS_Store/ })).not.toBeChecked();
  });

  it("clears the selection when a filter changes the list", async () => {
    searchFiles.mockResolvedValue({ results: [hit("movie.mkv"), hit("clip.mp4")], has_more: false });
    await renderPage();
    await userEvent.click(tab("Large files"));
    await userEvent.click(await screen.findByRole("checkbox", { name: /movie\.mkv/ }));
    expect(screen.getByRole("button", { name: /Move 1 item/ })).toBeInTheDocument();
    await userEvent.selectOptions(screen.getByLabelText("At least"), "1073741824");
    await waitFor(() => expect(searchFiles).toHaveBeenLastCalledWith(expect.objectContaining({ minSize: 1_073_741_824 })));
    expect(screen.queryByRole("button", { name: /Move \d+ item/ })).toBeNull();
  });

  it("clears the selection and hides the old groups while duplicates are scanned again", async () => {
    startScan.mockResolvedValue(undefined);
    let finishScan!: (value: DuplicateReport) => void;
    const finalReport = new Promise<DuplicateReport>((resolve) => {
      finishScan = resolve;
    });
    duplicates
      .mockResolvedValueOnce(report()) // opening the tab
      .mockResolvedValueOnce(report({ scanning: true, done: 1, total: 4 })) // still lists the old groups
      .mockImplementationOnce(() => finalReport);
    await renderPage();
    await userEvent.click(tab("Duplicates"));
    await screen.findByText("new.bin");
    await userEvent.click(screen.getByRole("button", { name: "Select all but the newest" }));
    expect(screen.getByRole("button", { name: /Move 3 items/ })).toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Scan again" }));
    expect(await screen.findByText(/1 of 4/)).toBeInTheDocument();
    expect(screen.queryByText("new.bin")).toBeNull();
    expect(screen.queryByRole("button", { name: /Move \d+ item/ })).toBeNull();
    finishScan(report());
    expect(await screen.findByText("new.bin")).toBeInTheDocument();
    expect(screen.getByRole("checkbox", { name: /old\.bin/ })).not.toBeChecked();
  });

  it("says it is preparing while the index refreshes before hashing", async () => {
    startScan.mockResolvedValue(undefined);
    duplicates
      .mockResolvedValueOnce(report({ scanned_at: null, groups: [] }))
      .mockResolvedValue(report({ scanning: true, done: 0, total: 0, scanned_at: null, groups: [] }));
    await renderPage();
    await userEvent.click(tab("Duplicates"));
    await userEvent.click(await screen.findByRole("button", { name: "Find duplicates" }));
    expect(await screen.findByText(/Preparing/)).toBeInTheDocument();
  });

  it("still shows groups after a server restart, when there is no scan time yet", async () => {
    duplicates.mockResolvedValue(report({ scanned_at: null }));
    await renderPage();
    await userEvent.click(tab("Duplicates"));
    expect(await screen.findByText("new.bin")).toBeInTheDocument();
    expect(screen.getByText(/2 groups of identical files/)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Scan again" })).toBeInTheDocument();
  });

  it("labels duplicate checkboxes with where each copy lives", async () => {
    duplicates.mockResolvedValue(report());
    await renderPage();
    await userEvent.click(tab("Duplicates"));
    await screen.findByText("new.bin");
    expect(screen.getByRole("checkbox", { name: "Select new.bin, Media / keep" })).toBeInTheDocument();
    expect(screen.getByRole("checkbox", { name: "Select old.bin, Media / old" })).toBeInTheDocument();
  });

  it("cleans a __MACOSX folder as a whole, allowing its contents, and does not list its children twice", async () => {
    junk.mockResolvedValue({
      groups: [
        {
          id: "os-junk",
          label: "System clutter",
          description: "Hidden files.",
          items: [
            { share_id: 1, share_name: "Media", path: "__MACOSX", name: "__MACOSX", is_dir: true, size: 0 },
            { share_id: 1, share_name: "Media", path: "__MACOSX/._a", name: "._a", is_dir: false, size: 4 },
            { share_id: 1, share_name: "Media", path: ".DS_Store", name: ".DS_Store", is_dir: false, size: 7 },
          ],
          total_bytes: 11,
          truncated: false,
        },
      ],
    });
    cleanItems.mockResolvedValue({ trashed: 2, failed: [] });
    await renderPage();
    await userEvent.click(tab("Junk"));
    await userEvent.click(await screen.findByRole("button", { name: "Select all in System clutter" }));
    // Three rows are ticked, but the child goes with its folder, so two requests are sent.
    await userEvent.click(screen.getByRole("button", { name: /Move 3 items/ }));
    await userEvent.click(screen.getByRole("button", { name: "Yes, move to trash" }));
    await waitFor(() => expect(cleanItems).toHaveBeenCalledTimes(1));
    const sent = cleanItems.mock.calls[0][0];
    expect(sent).toHaveLength(2);
    expect(sent).toContainEqual({ share_id: 1, path: "__MACOSX", allow_non_empty: true });
    expect(sent).toContainEqual({ share_id: 1, path: ".DS_Store" });
    expect(await screen.findByText(/Moved 2 items to the trash/)).toBeInTheDocument();
    expect(screen.queryByText("._a")).toBeNull();
  });

  it("never allows a non-empty folder for the empty-folders group", async () => {
    cleanItems.mockResolvedValue({ trashed: 1, failed: [] });
    await renderPage();
    await userEvent.click(tab("Junk"));
    await userEvent.click(await screen.findByRole("checkbox", { name: /EmptyDir/ }));
    await userEvent.click(screen.getByRole("button", { name: /Move 1 item/ }));
    await userEvent.click(screen.getByRole("button", { name: "Yes, move to trash" }));
    await waitFor(() => expect(cleanItems).toHaveBeenCalledTimes(1));
    expect(cleanItems).toHaveBeenCalledWith([{ share_id: 1, path: "EmptyDir" }]);
  });
});
