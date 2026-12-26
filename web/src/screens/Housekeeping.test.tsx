import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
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
  await screen.findByRole("heading", { name: "Tidy up" });
  return utils;
}

const SCANNED = () => report();
const review = (name: string) => screen.getByRole("button", { name: `Review ${name}` });

/** Opens a category the way a person does: scan results are already in, then click its card. */
async function openCategory(name: string, title: string) {
  await renderPage();
  await waitFor(() => expect(review(name)).toBeInTheDocument());
  await userEvent.click(review(name));
  return within(await screen.findByRole("dialog", { name: title }));
}

describe("Housekeeping", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    vi.mocked(api.getShares).mockResolvedValue([]);
    summary.mockResolvedValue(SUMMARY);
    junk.mockResolvedValue({ groups: JUNK });
    duplicates.mockResolvedValue(SCANNED());
    searchFiles.mockResolvedValue({ results: [hit("movie.mkv"), hit("clip.mp4", { size: 3_000_000 })], has_more: false });
    window.history.replaceState(null, "", "/housekeeping");
  });

  describe("summary", () => {
    it("shows a placeholder while the first numbers load", async () => {
      summary.mockReturnValue(new Promise(() => {}));
      await renderPage();
      expect(screen.getByLabelText("Summary")).toHaveAttribute("aria-busy", "true");
    });

    it("shows what can be reclaimed from the real results", async () => {
      await renderPage();
      // 4096 bytes of duplicates plus 10 bytes of junk.
      expect(await screen.findByTestId("hk-reclaimable")).toHaveTextContent(formatBytes(4096 + 10));
      expect(screen.getByText("Ready to tidy up")).toBeInTheDocument();
      expect(screen.getByText("3 extra copies")).toBeInTheDocument();
      expect(screen.getByText("3 junk items")).toBeInTheDocument();
      expect(screen.getByRole("button", { name: "Review and clean" })).toBeInTheDocument();
    });

    it("opens the biggest safe category from Review and clean", async () => {
      await renderPage();
      await userEvent.click(await screen.findByRole("button", { name: "Review and clean" }));
      expect(await screen.findByRole("dialog", { name: "Duplicates" })).toBeInTheDocument();
    });

    it("offers a first scan when nothing has been scanned yet", async () => {
      duplicates.mockResolvedValue(report({ scanned_at: null, groups: [], wasted_bytes: 0 }));
      await renderPage();
      expect(await screen.findByRole("button", { name: "Scan my files" })).toBeInTheDocument();
      expect(screen.getByText("Not scanned yet")).toBeInTheDocument();
      // The other categories come straight from the index.
      expect(screen.getByText("over 100 MB", { exact: false })).toBeInTheDocument();
      expect(screen.queryByRole("button", { name: "Review duplicates" })).toBeNull();
    });

    it("says the library is tidy when there is nothing to clear", async () => {
      duplicates.mockResolvedValue(report({ groups: [], wasted_bytes: 0 }));
      junk.mockResolvedValue({ groups: [] });
      await renderPage();
      expect(await screen.findByText("Everything is tidy")).toBeInTheDocument();
      expect(screen.getAllByText("Nothing to clear").length).toBeGreaterThanOrEqual(2);
      expect(screen.queryByRole("button", { name: "Review and clean" })).toBeNull();
    });

    it("offers to scan when nothing is indexed yet", async () => {
      summary.mockResolvedValueOnce({ files: 0, bytes: 0, by_kind: [], shares: [] });
      vi.mocked(api.rescanIndex).mockResolvedValue({ files: 8, scanned_at: "2026-12-16T10:00:00Z", scanning: false });
      await renderPage();
      expect(await screen.findByText(/Nothing indexed yet/)).toBeInTheDocument();
      expect(screen.queryByRole("list", { name: "Categories" })).toBeNull();
      await userEvent.click(screen.getByRole("button", { name: "Scan now" }));
      expect(api.rescanIndex).toHaveBeenCalledTimes(1);
      expect(await screen.findByTestId("hk-total")).toHaveTextContent(formatBytes(SUMMARY.bytes));
      expect(summary).toHaveBeenCalledTimes(2);
    });

    it("shows an error with a way to try again when the overview cannot load", async () => {
      summary.mockRejectedValueOnce(new api.ApiException(500, "boom"));
      await renderPage();
      expect(await screen.findByRole("alert")).toHaveTextContent("boom");
      expect(screen.getByText("Could not check your files")).toBeInTheDocument();
      await userEvent.click(screen.getByRole("button", { name: "Try again" }));
      expect(await screen.findByTestId("hk-reclaimable")).toBeInTheDocument();
      expect(summary).toHaveBeenCalledTimes(2);
    });

    it("shows an error when one section cannot load, and keeps the rest", async () => {
      junk.mockRejectedValue(new api.ApiException(500, "junk broke"));
      await renderPage();
      expect(await screen.findByRole("alert")).toHaveTextContent("junk broke");
      expect(review("large files")).toBeInTheDocument();
    });

    it("shows where the space goes", async () => {
      await renderPage();
      const total = await screen.findByTestId("hk-total");
      expect(total).toHaveTextContent(formatBytes(SUMMARY.bytes));
      expect(total).toHaveTextContent("8 files");
      const video = screen.getByText("Videos").closest("li") as HTMLElement;
      expect(within(video).getByText(formatBytes(5000))).toBeInTheDocument();
      expect(screen.getByText("Photos", { selector: ".hk-kind" })).toBeInTheDocument();
    });
  });

  describe("scanning", () => {
    it("shows progress while hashing, then the results", async () => {
      startScan.mockResolvedValue(undefined);
      let finishScan!: (value: DuplicateReport) => void;
      const finalReport = new Promise<DuplicateReport>((resolve) => {
        finishScan = resolve;
      });
      duplicates
        .mockResolvedValueOnce(report({ scanned_at: null, groups: [], wasted_bytes: 0 })) // opening the page
        .mockResolvedValueOnce(report({ scanning: true, done: 3, total: 10, scanned_at: null, groups: [], wasted_bytes: 0 }))
        .mockImplementationOnce(() => finalReport);
      await renderPage();
      await userEvent.click(await screen.findByRole("button", { name: "Scan my files" }));
      expect(startScan).toHaveBeenCalledTimes(1);
      expect(await screen.findByText(/3 of 10/)).toBeInTheDocument();
      expect(screen.getByRole("img", { name: "Scanning: 30% done" })).toBeInTheDocument();
      expect(screen.getByText("Scanning…")).toBeInTheDocument();
      finishScan(report());
      expect(await screen.findByTestId("hk-reclaimable")).toHaveTextContent(formatBytes(4106));
      // The scan refreshed the index, so the page asks for fresh numbers.
      await waitFor(() => expect(summary).toHaveBeenCalledTimes(2));
      expect(junk).toHaveBeenCalledTimes(2);
    });

    it("says it is preparing while the index refreshes before hashing", async () => {
      startScan.mockResolvedValue(undefined);
      duplicates
        .mockResolvedValueOnce(report({ scanned_at: null, groups: [] }))
        .mockResolvedValue(report({ scanning: true, done: 0, total: 0, scanned_at: null, groups: [] }));
      await renderPage();
      await userEvent.click(await screen.findByRole("button", { name: "Scan my files" }));
      expect(await screen.findByText(/Preparing/)).toBeInTheDocument();
    });

    it("hides the old groups and clears the selection while scanning again", async () => {
      startScan.mockResolvedValue(undefined);
      let finishScan!: (value: DuplicateReport) => void;
      const finalReport = new Promise<DuplicateReport>((resolve) => {
        finishScan = resolve;
      });
      duplicates
        .mockResolvedValueOnce(report())
        .mockResolvedValueOnce(report({ scanning: true, done: 1, total: 4 }))
        .mockImplementationOnce(() => finalReport);
      await renderPage();
      await userEvent.click(await screen.findByRole("button", { name: "Scan again" }));
      expect(await screen.findByText(/1 of 4/)).toBeInTheDocument();
      expect(screen.queryByRole("button", { name: "Review duplicates" })).toBeNull();
      finishScan(report());
      expect(await screen.findByRole("button", { name: "Review duplicates" })).toBeInTheDocument();
    });

    it("tells the owner when the scan could not start", async () => {
      duplicates.mockResolvedValue(report({ scanned_at: null, groups: [], wasted_bytes: 0 }));
      startScan.mockRejectedValue(new api.ApiException(500, "no disk"));
      await renderPage();
      await userEvent.click(await screen.findByRole("button", { name: "Scan my files" }));
      expect(await screen.findByRole("alert")).toHaveTextContent("no disk");
    });

    it("still shows groups after a server restart, when there is no scan time yet", async () => {
      duplicates.mockResolvedValue(report({ scanned_at: null }));
      await renderPage();
      expect(await screen.findByRole("button", { name: "Review duplicates" })).toBeInTheDocument();
      expect(screen.getByText("Ready to tidy up")).toBeInTheDocument();
    });
  });

  describe("category cards", () => {
    it("shows the count and size of each category", async () => {
      await renderPage();
      const list = await screen.findByRole("list", { name: "Categories" });
      const card = (title: string) => within(within(list).getByRole("heading", { name: title }).closest("li") as HTMLElement);
      expect(card("Duplicates").getByText("3 extra copies · 2 groups")).toBeInTheDocument();
      expect(card("Duplicates").getByText(formatBytes(4096))).toBeInTheDocument();
      expect(card("Large files").getByText("2 files · over 100 MB")).toBeInTheDocument();
      expect(card("Large files").getByText(formatBytes(5_000_000))).toBeInTheDocument();
      expect(card("Old files").getByText("2 files · older than 1 year")).toBeInTheDocument();
      expect(card("Junk").getByText("3 items")).toBeInTheDocument();
    });

    it("marks a listing that was cut short", async () => {
      searchFiles.mockResolvedValue({ results: [hit("movie.mkv")], has_more: true });
      await renderPage();
      expect(await screen.findByText("First 1 file · over 100 MB")).toBeInTheDocument();
    });

    it("asks the index for large and old files", async () => {
      await renderPage();
      await screen.findByRole("button", { name: "Review large files" });
      expect(searchFiles).toHaveBeenCalledWith(expect.objectContaining({ sort: "size", minSize: 104_857_600 }));
      expect(searchFiles).toHaveBeenCalledWith(expect.objectContaining({ sort: "oldest", before: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/) }));
    });
  });

  describe("review panel", () => {
    it("moves focus into the panel, traps Tab, and gives focus back on Escape", async () => {
      await renderPage();
      const opener = await screen.findByRole("button", { name: "Review duplicates" });
      opener.focus();
      await userEvent.click(opener);
      const panel = await screen.findByRole("dialog", { name: "Duplicates" });
      expect(panel).toHaveAttribute("aria-modal", "true");
      expect(panel.contains(document.activeElement)).toBe(true);
      // Shift+Tab from the first control wraps to the last one, never out of the panel.
      await userEvent.tab({ shift: true });
      expect(panel.contains(document.activeElement)).toBe(true);
      await userEvent.keyboard("{Escape}");
      expect(screen.queryByRole("dialog")).toBeNull();
      expect(opener).toHaveFocus();
    });

    it("closes with the close button", async () => {
      const panel = await openCategory("junk", "Junk");
      await userEvent.click(panel.getByRole("button", { name: "Close review" }));
      expect(screen.queryByRole("dialog")).toBeNull();
    });

    it("lists duplicate groups with where each copy lives", async () => {
      const panel = await openCategory("duplicates", "Duplicates");
      expect(panel.getByText("3 groups of identical files".replace("3", "2"), { exact: false })).toBeInTheDocument();
      expect(panel.getByRole("checkbox", { name: "Select new.bin, Media / keep" })).toBeInTheDocument();
      expect(panel.getByRole("checkbox", { name: "Select old.bin, Media / old" })).toBeInTheDocument();
      expect(panel.getAllByText("Newest")).toHaveLength(2);
      expect(panel.getByText(new RegExp(`${formatBytes(4096)} wasted`))).toBeInTheDocument();
    });

    it("starts with nothing selected and the action disabled", async () => {
      const panel = await openCategory("duplicates", "Duplicates");
      expect(panel.getByText("Nothing selected")).toBeInTheDocument();
      expect(panel.getByRole("button", { name: "Move to trash" })).toBeDisabled();
    });

    it("selects every copy but the newest in each group", async () => {
      const panel = await openCategory("duplicates", "Duplicates");
      await userEvent.click(panel.getByRole("button", { name: "Select all but the newest" }));
      expect(panel.getByRole("checkbox", { name: /new\.bin/ })).not.toBeChecked();
      expect(panel.getByRole("checkbox", { name: /old\.bin/ })).toBeChecked();
      expect(panel.getByRole("checkbox", { name: /a\.bin/ })).not.toBeChecked();
      expect(panel.getByRole("checkbox", { name: /b\.bin/ })).toBeChecked();
      expect(panel.getByRole("checkbox", { name: /c\.bin/ })).toBeChecked();
      expect(panel.getByText("3 items")).toBeInTheDocument();
      expect(panel.getByRole("button", { name: "Move to trash" })).toBeEnabled();
      expect(panel.getAllByText("Keeping")).toHaveLength(2);
      await userEvent.click(panel.getByRole("button", { name: "Select none" }));
      expect(panel.getByText("Nothing selected")).toBeInTheDocument();
    });

    it("lets the owner pick which copy to keep", async () => {
      const panel = await openCategory("duplicates", "Duplicates");
      await userEvent.click(panel.getByRole("button", { name: "Keep only c.bin, Media / z" }));
      expect(panel.getByRole("checkbox", { name: /c\.bin/ })).not.toBeChecked();
      expect(panel.getByRole("checkbox", { name: /a\.bin/ })).toBeChecked();
      expect(panel.getByRole("checkbox", { name: /b\.bin/ })).toBeChecked();
      expect(panel.getByText("2 items")).toBeInTheDocument();
    });

    it("refuses to trash every copy of a file", async () => {
      const panel = await openCategory("duplicates", "Duplicates");
      await userEvent.click(panel.getByRole("checkbox", { name: /new\.bin/ }));
      await userEvent.click(panel.getByRole("checkbox", { name: /old\.bin/ }));
      expect(panel.getByRole("alert")).toHaveTextContent(/every copy/i);
      expect(panel.getByRole("button", { name: "Move to trash" })).toBeDisabled();
      await userEvent.click(panel.getByRole("checkbox", { name: /old\.bin/ }));
      expect(panel.queryByRole("alert")).toBeNull();
      expect(panel.getByRole("button", { name: "Move to trash" })).toBeEnabled();
    });

    it("lists the largest files and reloads when the size changes", async () => {
      const panel = await openCategory("large files", "Large files");
      expect(await panel.findByText("movie.mkv")).toBeInTheDocument();
      await userEvent.click(panel.getByRole("checkbox", { name: /movie\.mkv/ }));
      expect(panel.getByText("1 item")).toBeInTheDocument();
      await userEvent.selectOptions(panel.getByLabelText("At least"), "1073741824");
      await waitFor(() => expect(searchFiles).toHaveBeenLastCalledWith(expect.objectContaining({ sort: "size", minSize: 1_073_741_824 })));
      // A different list means the old ticks no longer mean anything.
      await waitFor(() => expect(panel.getByText("Nothing selected")).toBeInTheDocument());
    });

    it("lists the oldest files", async () => {
      searchFiles.mockResolvedValue({ results: [hit("ancient.doc", { kind: "doc" })], has_more: false });
      const panel = await openCategory("old files", "Old files");
      expect(await panel.findByText("ancient.doc")).toBeInTheDocument();
      await userEvent.selectOptions(panel.getByLabelText("Older than"), "5");
      await waitFor(() => expect(searchFiles).toHaveBeenLastCalledWith(expect.objectContaining({ sort: "oldest" })));
    });

    it("says so when a category has nothing in it", async () => {
      searchFiles.mockResolvedValue({ results: [], has_more: false });
      await renderPage();
      expect((await screen.findAllByText("Nothing to clear")).length).toBeGreaterThanOrEqual(2);
      expect(screen.queryByRole("button", { name: "Review large files" })).toBeNull();
    });

    it("selects all, and none", async () => {
      const panel = await openCategory("large files", "Large files");
      await panel.findByText("movie.mkv");
      await userEvent.click(panel.getByRole("button", { name: "Select all" }));
      expect(panel.getByText("2 items")).toBeInTheDocument();
      expect(panel.getByText(new RegExp(formatBytes(5_000_000)), { selector: ".hk-selection span" })).toBeInTheDocument();
      await userEvent.click(panel.getByRole("button", { name: "Select none" }));
      expect(panel.getByText("Nothing selected")).toBeInTheDocument();
    });

    it("shows junk groups and can select a whole group", async () => {
      const panel = await openCategory("junk", "Junk");
      expect(panel.getByText("System clutter")).toBeInTheDocument();
      expect(panel.getByText(".DS_Store")).toBeInTheDocument();
      expect(panel.getByText(/Showing the first/)).toBeInTheDocument();
      await userEvent.click(panel.getByRole("button", { name: "Select all in System clutter" }));
      expect(panel.getByRole("checkbox", { name: /\.DS_Store/ })).toBeChecked();
      expect(panel.getByRole("checkbox", { name: /Thumbs\.db/ })).toBeChecked();
      expect(panel.getByRole("checkbox", { name: /EmptyDir/ })).not.toBeChecked();
      await userEvent.click(panel.getByRole("button", { name: "Deselect all in System clutter" }));
      expect(panel.getByRole("checkbox", { name: /\.DS_Store/ })).not.toBeChecked();
    });

    it("explains an empty junk list", async () => {
      junk.mockResolvedValue({ groups: [] });
      duplicates.mockResolvedValue(report({ groups: [], wasted_bytes: 0 }));
      await renderPage();
      expect(await screen.findByText("Everything is tidy")).toBeInTheDocument();
    });
  });

  describe("moving to the trash", () => {
    async function selectSystemClutter() {
      const panel = await openCategory("junk", "Junk");
      await userEvent.click(panel.getByRole("button", { name: "Select all in System clutter" }));
      return panel;
    }

    it("asks first, saying exactly what happens and that it can be undone", async () => {
      const panel = await selectSystemClutter();
      expect(panel.getByText(new RegExp(formatBytes(10)), { selector: ".hk-selection span" })).toBeInTheDocument();
      await userEvent.click(panel.getByRole("button", { name: "Move to trash" }));
      expect(cleanItems).not.toHaveBeenCalled();
      const confirm = within(await screen.findByRole("alertdialog", { name: "Move 2 items to the trash?" }));
      expect(confirm.getByText(/Nothing is deleted permanently/)).toBeInTheDocument();
      expect(confirm.getByText(/30 days/)).toBeInTheDocument();
      expect(confirm.getByText(/\.DS_Store, Thumbs\.db/)).toBeInTheDocument();
      expect(confirm.getByRole("button", { name: "Cancel" })).toHaveFocus();
    });

    it("can back out of the confirmation", async () => {
      const panel = await selectSystemClutter();
      await userEvent.click(panel.getByRole("button", { name: "Move to trash" }));
      await userEvent.click(screen.getByRole("button", { name: "Cancel" }));
      expect(cleanItems).not.toHaveBeenCalled();
      expect(screen.queryByRole("alertdialog")).toBeNull();
      expect(panel.getByText("2 items")).toBeInTheDocument();
    });

    it("Escape closes the confirmation but not the panel", async () => {
      const panel = await selectSystemClutter();
      await userEvent.click(panel.getByRole("button", { name: "Move to trash" }));
      await userEvent.keyboard("{Escape}");
      expect(screen.queryByRole("alertdialog")).toBeNull();
      expect(screen.getByRole("dialog", { name: "Junk" })).toBeInTheDocument();
    });

    it("moves the items, shows what was freed, and updates the numbers", async () => {
      cleanItems.mockResolvedValue({ trashed: 2, failed: [] });
      const panel = await selectSystemClutter();
      await userEvent.click(panel.getByRole("button", { name: "Move to trash" }));
      await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "Move to trash" }));
      await waitFor(() => expect(cleanItems).toHaveBeenCalledTimes(1));
      expect(cleanItems).toHaveBeenCalledWith([
        { share_id: 1, path: ".DS_Store" },
        { share_id: 1, path: "Docs/Thumbs.db" },
      ]);
      expect(await screen.findByText(`Freed ${formatBytes(10)}`)).toBeInTheDocument();
      expect(screen.getByText(/Moved 2 items to the trash/)).toBeInTheDocument();
      expect(screen.getByRole("button", { name: "Open trash" })).toBeInTheDocument();
      expect(screen.getByRole("button", { name: "Done" })).toHaveFocus();

      await userEvent.click(screen.getByRole("button", { name: "Keep reviewing" }));
      // The index lags behind, so the page drops what it moved instead of asking again.
      expect(screen.queryByText(".DS_Store")).toBeNull();
      expect(screen.queryByText("System clutter")).toBeNull();
      expect(screen.getByText("EmptyDir")).toBeInTheDocument();
      expect(summary).toHaveBeenCalledTimes(1);
    });

    it("keeps a note of what was freed after the panel closes", async () => {
      cleanItems.mockResolvedValue({ trashed: 2, failed: [] });
      const panel = await selectSystemClutter();
      await userEvent.click(panel.getByRole("button", { name: "Move to trash" }));
      await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "Move to trash" }));
      await userEvent.click(await screen.findByRole("button", { name: "Done" }));
      expect(screen.queryByRole("dialog")).toBeNull();
      expect(screen.getByRole("status")).toHaveTextContent(/Freed .* Moved 2 items to the trash/);
      // The summary follows: junk went from 3 items to 1.
      expect(screen.getByText("1 junk item")).toBeInTheDocument();
      await userEvent.click(screen.getByRole("button", { name: "Open trash" }));
      expect(window.location.pathname).toBe("/trash");
    });

    it("lists items that could not be moved", async () => {
      cleanItems.mockResolvedValue({ trashed: 1, failed: [{ share_id: 1, path: "Docs/Thumbs.db", error: "not found" }] });
      const panel = await selectSystemClutter();
      await userEvent.click(panel.getByRole("button", { name: "Move to trash" }));
      await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "Move to trash" }));
      expect(await screen.findByText(/Moved 1 item to the trash/)).toBeInTheDocument();
      expect(screen.getByText(/Could not move 1 item/)).toBeInTheDocument();
      expect(screen.getByText(/Docs\/Thumbs\.db: not found/)).toBeInTheDocument();
    });

    it("shows an error when the request fails, and keeps the selection", async () => {
      cleanItems.mockRejectedValue(new api.ApiException(500, "disk is full"));
      const panel = await selectSystemClutter();
      await userEvent.click(panel.getByRole("button", { name: "Move to trash" }));
      await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "Move to trash" }));
      expect(await panel.findByRole("alert")).toHaveTextContent("disk is full");
      expect(panel.getByText("2 items")).toBeInTheDocument();
    });

    it("moves duplicate copies and shrinks the group", async () => {
      cleanItems.mockResolvedValue({ trashed: 1, failed: [] });
      const panel = await openCategory("duplicates", "Duplicates");
      await userEvent.click(panel.getByRole("button", { name: "Keep only new.bin, Media / keep" }));
      await userEvent.click(panel.getByRole("button", { name: "Move to trash" }));
      await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "Move to trash" }));
      await waitFor(() => expect(cleanItems).toHaveBeenCalledWith([{ share_id: 1, path: "old/old.bin" }]));
      expect(await screen.findByText(`Freed ${formatBytes(2048)}`)).toBeInTheDocument();
      await userEvent.click(screen.getByRole("button", { name: "Keep reviewing" }));
      expect(screen.queryByRole("checkbox", { name: /old\.bin/ })).toBeNull();
      expect(screen.getByRole("checkbox", { name: /a\.bin/ })).toBeInTheDocument();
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
      const panel = await openCategory("junk", "Junk");
      await userEvent.click(panel.getByRole("button", { name: "Select all in System clutter" }));
      // Three rows are ticked, but the child goes with its folder, so two requests are sent.
      await userEvent.click(panel.getByRole("button", { name: "Move to trash" }));
      const confirm = within(screen.getByRole("alertdialog", { name: "Move 3 items to the trash?" }));
      expect(confirm.getByText(/will move with everything inside/)).toBeInTheDocument();
      await userEvent.click(confirm.getByRole("button", { name: "Move to trash" }));
      await waitFor(() => expect(cleanItems).toHaveBeenCalledTimes(1));
      const sent = cleanItems.mock.calls[0][0];
      expect(sent).toHaveLength(2);
      expect(sent).toContainEqual({ share_id: 1, path: "__MACOSX", allow_non_empty: true });
      expect(sent).toContainEqual({ share_id: 1, path: ".DS_Store" });
      expect(await screen.findByText(/Moved 2 items to the trash/)).toBeInTheDocument();
      // The folder took its child along, which counts as freed too.
      expect(screen.getByText(`Freed ${formatBytes(11)}`)).toBeInTheDocument();
    });

    it("never allows a non-empty folder for the empty-folders group", async () => {
      cleanItems.mockResolvedValue({ trashed: 1, failed: [] });
      const panel = await openCategory("junk", "Junk");
      await userEvent.click(panel.getByRole("checkbox", { name: /EmptyDir/ }));
      await userEvent.click(panel.getByRole("button", { name: "Move to trash" }));
      await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "Move to trash" }));
      await waitFor(() => expect(cleanItems).toHaveBeenCalledTimes(1));
      expect(cleanItems).toHaveBeenCalledWith([{ share_id: 1, path: "EmptyDir" }]);
    });

    it("reports when nothing could be moved", async () => {
      cleanItems.mockResolvedValue({ trashed: 0, failed: [{ share_id: 1, path: "EmptyDir", error: "folder is not empty" }] });
      const panel = await openCategory("junk", "Junk");
      await userEvent.click(panel.getByRole("checkbox", { name: /EmptyDir/ }));
      await userEvent.click(panel.getByRole("button", { name: "Move to trash" }));
      await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "Move to trash" }));
      expect(await screen.findByText("Nothing was moved")).toBeInTheDocument();
      expect(screen.getByText(/folder is not empty/)).toBeInTheDocument();
    });
  });

  it("does not allow trashing from a stale selection after the list changes", async () => {
    const panel = await openCategory("large files", "Large files");
    await userEvent.click(await panel.findByRole("checkbox", { name: /movie\.mkv/ }));
    fireEvent.keyDown(screen.getByRole("dialog"), { key: "Escape" });
    expect(screen.queryByRole("dialog")).toBeNull();
    // Reopening starts clean.
    await userEvent.click(review("large files"));
    expect(within(await screen.findByRole("dialog", { name: "Large files" })).getByText("Nothing selected")).toBeInTheDocument();
  });
});
