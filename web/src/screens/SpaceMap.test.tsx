import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { Share, SpaceFolder, SpaceItem } from "../types";
import { SpaceMap } from "./SpaceMap";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getShares: vi.fn(),
  getSpace: vi.fn(),
  cleanItems: vi.fn(),
  rescanIndex: vi.fn(),
  postLogout: vi.fn(),
}));

const getShares = vi.mocked(api.getShares);
const getSpace = vi.mocked(api.getSpace);
const cleanItems = vi.mocked(api.cleanItems);
const rescanIndex = vi.mocked(api.rescanIndex);

const SHARE: Share = { id: 1, name: "Media", path: "/media", writable: true, online: true };

function item(path: string, size: number, files: number, is_dir: boolean, modified = "2026-03-01T00:00:00Z", category: SpaceItem["category"] = "other"): SpaceItem {
  return { name: path.split("/").pop() as string, path, is_dir, size, files, category, modified_at: modified };
}

function folder(path: string, items: SpaceItem[], extra: Partial<SpaceFolder> = {}): SpaceFolder {
  const parts = path ? path.split("/") : [];
  return {
    share_id: 1,
    share_name: "Media",
    path,
    parent: path ? parts.slice(0, -1).join("/") : null,
    total_bytes: items.reduce((n, i) => n + i.size, 0),
    total_files: items.reduce((n, i) => n + i.files, 0),
    items,
    truncated: false,
    other: { items: 0, bytes: 0, files: 0 },
    read_only: false,
    online: true,
    indexed: true,
    scanned_at: "2026-12-16T10:00:00Z",
    ...extra,
  };
}

const GB = 1024 ** 3;
const ROOT = folder("", [
  item("Photos", 4 * GB, 400, true, "2026-01-01T00:00:00Z", "image"),
  item("Videos", 3 * GB, 12, true, "2025-01-01T00:00:00Z", "video"),
  item("backup.zip", 2 * GB, 1, false, "2024-01-01T00:00:00Z", "archive"),
  item("notes.txt", 0, 1, false, "2023-01-01T00:00:00Z", "doc"),
]);
const PHOTOS = folder("Photos", [item("Photos/2019", 3 * GB, 300, true, "2019-06-01T00:00:00Z", "image"), item("Photos/trip.jpg", 1 * GB, 1, false, "2026-02-01T00:00:00Z", "image")]);
const EMPTY = folder("Empty", [], { total_bytes: 0, total_files: 0 });

function serve(map: Record<string, SpaceFolder>) {
  getSpace.mockImplementation(async (_id, path = "") => {
    const found = map[path];
    if (!found) throw new api.ApiException(404, "not found");
    return structuredClone(found);
  });
}

async function ready() {
  await screen.findByTestId("sp-total");
}

const list = () => screen.getByRole("list", { name: /^Items in / });
const row = (name: RegExp | string) => within(list()).getByRole("button", { name: typeof name === "string" ? new RegExp(`^(Open folder )?${name},`) : name });
const tray = () => screen.queryByRole("region", { name: "Selected items" });

beforeEach(() => {
  vi.clearAllMocks();
  getShares.mockResolvedValue([SHARE]);
  serve({ "": ROOT, Photos: PHOTOS, "Photos/2019": folder("Photos/2019", [item("Photos/2019/a.jpg", 3 * GB, 300, false, "2019-06-01T00:00:00Z", "image")]), Empty: EMPTY });
  cleanItems.mockResolvedValue({ trashed: 0, failed: [] });
  rescanIndex.mockResolvedValue({ files: 0, scanned_at: null, scanning: false });
});

describe("Space map", () => {
  it("shows the folder total, its files and a bubble for each thing with size", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    expect(screen.getByRole("heading", { name: "Space map" })).toBeInTheDocument();
    expect(screen.getByTestId("sp-total")).toHaveTextContent("9.00 GB");
    expect(screen.getByText(/414 files/)).toBeInTheDocument();
    expect(screen.getByTestId("bubble-Photos")).toBeInTheDocument();
    expect(screen.getByTestId("bubble-backup.zip")).toBeInTheDocument();
    // An empty file has no bubble but is still in the list.
    expect(screen.queryByTestId("bubble-notes.txt")).not.toBeInTheDocument();
    expect(within(list()).getByText("notes.txt")).toBeInTheDocument();
    expect(screen.getByRole("img", { name: /Bubble map of 4 items in Your files/ })).toBeInTheDocument();
  });

  it("lists biggest first and can sort by name, newest and oldest", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    const names = () => within(list()).getAllByRole("listitem").map((li) => within(li).queryByRole("button")?.getAttribute("data-path"));
    expect(names()).toEqual(["Photos", "Videos", "backup.zip", "notes.txt"]);
    await userEvent.selectOptions(screen.getByLabelText("Sort by"), "Name");
    expect(names()).toEqual(["backup.zip", "notes.txt", "Photos", "Videos"]);
    await userEvent.selectOptions(screen.getByLabelText("Sort by"), "Newest first");
    expect(names()).toEqual(["Photos", "Videos", "backup.zip", "notes.txt"]);
    await userEvent.selectOptions(screen.getByLabelText("Sort by"), "Oldest first");
    expect(names()).toEqual(["notes.txt", "backup.zip", "Videos", "Photos"]);
  });

  it("opens a folder from its row, shows the way back, and goes back up", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    await userEvent.click(row("Photos"));
    await waitFor(() => expect(getSpace).toHaveBeenLastCalledWith(1, "Photos"));
    await screen.findByRole("heading", { level: 2, name: "Photos" });
    const crumbs = screen.getByRole("navigation", { name: "Where you are" });
    expect(within(crumbs).getByText("Photos")).toHaveAttribute("aria-current", "page");
    expect(screen.getByText(/% of your files/)).toBeInTheDocument();
    expect(screen.getByRole("heading", { level: 2, name: "Photos" })).toHaveFocus();

    await userEvent.click(screen.getByRole("button", { name: "Back to the folder above" }));
    await screen.findByRole("heading", { level: 2, name: "What is taking up space" });
    expect(screen.getByRole("button", { name: /^Back \(you are at the top\)/ })).toBeDisabled();
  });

  it("opens folders from the bubbles and from the breadcrumb", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    fireEvent.click(screen.getByTestId("bubble-Photos"));
    await screen.findByRole("heading", { level: 2, name: "Photos" });
    fireEvent.click(screen.getByTestId("bubble-2019"));
    await screen.findByRole("heading", { level: 2, name: "2019" });
    await userEvent.click(within(screen.getByRole("navigation", { name: "Where you are" })).getByRole("button", { name: "Your files" }));
    await screen.findByRole("heading", { level: 2, name: "What is taking up space" });
  });

  it("ticks a file when its bubble is clicked, and opens a folder instead of ticking it", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    fireEvent.click(screen.getByTestId("bubble-backup.zip"));
    expect(tray()).toHaveTextContent("1 item");
    expect(tray()).toHaveTextContent("2.00 GB will be freed");
    expect(within(list()).getByRole("checkbox", { name: "Select backup.zip" })).toBeChecked();
  });

  it("says what to do, then how much is ready to free once something is ticked", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    expect(screen.getByText(/Click a folder to open it, tick the circle to select it/)).toBeInTheDocument();
    fireEvent.click(screen.getByTestId("bubble-backup.zip"));
    expect(screen.getByText(/Ready to free/)).toHaveTextContent(/2\.00 GB\. Tick more, or move it to the trash\./);
    expect(screen.queryByText(/tick the circle to select it/)).not.toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Clear" }));
    expect(screen.getByText(/tick the circle to select it/)).toBeInTheDocument();
  });

  it("keeps what is ticked while moving between folders, and shows it in the tray", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select backup.zip" }));
    await userEvent.click(row("Photos"));
    await screen.findByRole("heading", { level: 2, name: "Photos" });
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select trip.jpg" }));
    expect(tray()).toHaveTextContent("2 items");
    expect(tray()).toHaveTextContent("3.00 GB will be freed");
    expect(within(tray()!).getByText("backup.zip")).toBeInTheDocument();
    expect(within(tray()!).getByText("trip.jpg")).toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Back to the folder above" }));
    await screen.findByRole("heading", { level: 2, name: "What is taking up space" });
    expect(tray()).toHaveTextContent("2 items");
  });

  it("lets a folder win over a file inside it", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    await userEvent.click(row("Photos"));
    await screen.findByRole("heading", { level: 2, name: "Photos" });
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select trip.jpg" }));
    await userEvent.click(screen.getByRole("button", { name: "Back to the folder above" }));
    await screen.findByRole("heading", { level: 2, name: "What is taking up space" });
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select Photos" }));
    // trip.jpg was merged into Photos.
    expect(tray()).toHaveTextContent("1 item");
    expect(tray()).toHaveTextContent("4.00 GB will be freed");
    expect(within(tray()!).queryByText("trip.jpg")).not.toBeInTheDocument();
    // Inside the ticked folder everything is already included and cannot be ticked again.
    await userEvent.click(row("Photos"));
    await screen.findByRole("heading", { level: 2, name: "Photos" });
    const included = within(list()).getByRole("checkbox", { name: /trip.jpg \(included with Photos\)/ });
    expect(included).toBeChecked();
    expect(included).toBeDisabled();
    expect(within(list()).getAllByText("Included with Photos")).toHaveLength(2);
  });

  it("removes an item from the tray with its chip, and clears everything", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select backup.zip" }));
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select Videos" }));
    expect(tray()).toHaveTextContent("2 items");
    await userEvent.click(screen.getByRole("button", { name: "Remove backup.zip from the selection" }));
    expect(tray()).toHaveTextContent("1 item");
    expect(within(list()).getByRole("checkbox", { name: "Select backup.zip" })).not.toBeChecked();
    await userEvent.click(screen.getByRole("button", { name: "Clear" }));
    expect(tray()).toBeNull();
  });

  it("works from the keyboard: arrows move, space ticks, enter opens", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    const first = row("Photos");
    first.focus();
    await userEvent.keyboard("{ArrowDown}");
    expect(row("Videos")).toHaveFocus();
    await userEvent.keyboard(" ");
    expect(tray()).toHaveTextContent("1 item");
    expect(within(list()).getByRole("checkbox", { name: "Select Videos" })).toBeChecked();
    await userEvent.keyboard("{ArrowDown}{ArrowDown}{ArrowDown}{ArrowDown}");
    expect(row("notes.txt")).toHaveFocus();
    await userEvent.keyboard("{Home}");
    expect(row("Photos")).toHaveFocus();
    await userEvent.keyboard("{Enter}");
    await screen.findByRole("heading", { level: 2, name: "Photos" });
    expect(getSpace).toHaveBeenLastCalledWith(1, "Photos");
    // Only one row at a time is a tab stop.
    expect(within(list()).getAllByRole("button").filter((b) => b.getAttribute("tabindex") === "0")).toHaveLength(1);
  });

  it("highlights the bubble when its row is hovered, and the row when the bubble is", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    const user = userEvent.setup();
    await user.hover(row("Videos"));
    expect(screen.getByTestId("bubble-Videos")).toHaveClass("is-hot");
    expect(screen.getByTestId("bubble-Photos")).not.toHaveClass("is-hot");
    await user.unhover(row("Videos"));
    expect(screen.getByTestId("bubble-Videos")).not.toHaveClass("is-hot");
    await user.hover(screen.getByTestId("bubble-backup.zip"));
    expect(within(list()).getByText("backup.zip").closest("li")).toHaveClass("is-hot");
    expect(screen.getByTestId("hover-card")).toHaveTextContent("backup.zip");
    expect(screen.getByTestId("hover-card")).toHaveTextContent("2.00 GB");
    expect(screen.getByTestId("hover-card")).toHaveTextContent("22% of this folder");
  });

  it("asks first, says exactly what happens, then moves folders with their contents", async () => {
    cleanItems.mockResolvedValue({ trashed: 2, failed: [] });
    let indexCaughtUp: () => void = () => {};
    rescanIndex.mockReturnValue(new Promise((resolve) => (indexCaughtUp = () => resolve({ files: 0, scanned_at: null, scanning: false }))));
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select Photos" }));
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select backup.zip" }));
    await userEvent.click(within(tray()!).getByRole("button", { name: "Move to trash" }));
    expect(cleanItems).not.toHaveBeenCalled();
    const dialog = screen.getByRole("alertdialog");
    expect(dialog).toHaveTextContent("Move 2 items to the trash?");
    expect(dialog).toHaveTextContent("6.00 GB will leave your library");
    expect(dialog).toHaveTextContent("The folder Photos will move with everything inside.");
    expect(dialog).toHaveTextContent("Nothing is deleted permanently");
    expect(dialog).toHaveTextContent("30 days");

    await userEvent.click(within(dialog).getByRole("button", { name: "Move to trash" }));
    await waitFor(() => expect(cleanItems).toHaveBeenCalledTimes(1));
    expect(cleanItems).toHaveBeenCalledWith([
      { share_id: 1, path: "Photos", allow_non_empty: true },
      { share_id: 1, path: "backup.zip" },
    ]);
    const done = await screen.findByRole("dialog", { name: /Freed/ });
    // The number counts up to the total.
    await waitFor(() => expect(done).toHaveTextContent("Freed 6.00 GB"), { timeout: 4000 });
    expect(done).toHaveTextContent("Moved 2 items to the trash");
    expect(done).toHaveTextContent("30 days");

    // The map has already caught up behind the card: moved things are gone, the total went down.
    expect(screen.getByTestId("sp-total")).toHaveTextContent("3.00 GB");
    expect(screen.queryByTestId("bubble-Photos")).not.toBeInTheDocument();
    expect(tray()).toBeNull();
    await userEvent.click(within(done).getByRole("button", { name: "Keep tidying" }));
    expect(screen.queryByRole("dialog", { name: /Freed/ })).not.toBeInTheDocument();
    // …and the index is asked to catch up, then the folder is read again.
    await waitFor(() => expect(rescanIndex).toHaveBeenCalled());
    expect(getSpace).toHaveBeenCalledTimes(1);
    serve({ "": folder("", [item("Videos", 3 * GB, 12, true), item("notes.txt", 0, 1, false)]) });
    await act(async () => indexCaughtUp());
    await waitFor(() => expect(getSpace).toHaveBeenCalledTimes(2));
    await waitFor(() => expect(screen.getByTestId("sp-total")).toHaveTextContent("3.00 GB"));
  });

  it("cancelling the question moves nothing and keeps the selection", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select backup.zip" }));
    await userEvent.click(within(tray()!).getByRole("button", { name: "Move to trash" }));
    await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "Cancel" }));
    expect(screen.queryByRole("alertdialog")).not.toBeInTheDocument();
    expect(cleanItems).not.toHaveBeenCalled();
    expect(tray()).toHaveTextContent("1 item");
  });

  it("says plainly what could not be moved and keeps those items ticked", async () => {
    cleanItems.mockResolvedValue({ trashed: 1, failed: [{ share_id: 1, path: "Videos", error: "not found" }] });
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select backup.zip" }));
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select Videos" }));
    await userEvent.click(within(tray()!).getByRole("button", { name: "Move to trash" }));
    await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "Move to trash" }));
    const done = await screen.findByRole("dialog", { name: /Freed/ });
    expect(done).toHaveTextContent("1 item could not be moved");
    expect(done).toHaveTextContent("Videos, it is already gone");
    await userEvent.click(within(done).getByRole("button", { name: "Keep tidying" }));
    expect(tray()).toHaveTextContent("1 item");
  });

  it("reports an error when the move itself fails and keeps the selection", async () => {
    cleanItems.mockRejectedValue(new api.ApiException(500, "internal error"));
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    await userEvent.click(within(list()).getByRole("checkbox", { name: "Select backup.zip" }));
    await userEvent.click(within(tray()!).getByRole("button", { name: "Move to trash" }));
    await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "Move to trash" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("internal error");
    expect(tray()).toHaveTextContent("1 item");
  });

  it("explains an empty folder", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    getSpace.mockResolvedValueOnce(structuredClone(folder("Photos", [], { total_bytes: 0 })));
    await userEvent.click(row("Photos"));
    expect(await screen.findByText("Nothing here")).toBeInTheDocument();
    expect(screen.getByText("This folder is empty.")).toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Go back" }));
    await screen.findByTestId("sp-total");
  });

  it("says it is still looking when nothing has been indexed yet, and fills in when it is", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    try {
      getSpace.mockResolvedValueOnce(folder("", [], { indexed: false, scanned_at: null }));
      render(<SpaceMap onLogout={() => {}} pollMs={500} />);
      expect(await screen.findByText("Still looking through your files…")).toBeInTheDocument();
      expect(screen.queryByText("Nothing here")).not.toBeInTheDocument();
      await act(async () => {
        await vi.advanceTimersByTimeAsync(600);
      });
      await ready();
      expect(screen.getByTestId("sp-total")).toHaveTextContent("9.00 GB");
    } finally {
      vi.useRealTimers();
    }
  });

  it("scans again on request, then reads the folder again", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    getSpace.mockClear();
    await userEvent.click(screen.getByRole("button", { name: "Scan again" }));
    await waitFor(() => expect(rescanIndex).toHaveBeenCalledTimes(1));
    await waitFor(() => expect(getSpace).toHaveBeenCalledTimes(1));
  });

  it("shows a friendly error with a way to try again", async () => {
    getSpace.mockRejectedValueOnce(new api.ApiException(500, "internal error"));
    render(<SpaceMap onLogout={() => {}} />);
    expect(await screen.findByText("Could not read this folder")).toBeInTheDocument();
    expect(screen.getByText("internal error")).toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Try again" }));
    await ready();
  });

  it("shows a loading state while the folder is on its way", async () => {
    let release: (f: SpaceFolder) => void = () => {};
    getSpace.mockReturnValueOnce(new Promise((resolve) => (release = resolve)));
    render(<SpaceMap onLogout={() => {}} />);
    expect(await screen.findByRole("status", { name: "Looking through your files" })).toBeInTheDocument();
    await act(async () => release(structuredClone(ROOT)));
    await ready();
    expect(screen.queryByRole("status", { name: "Looking through your files" })).not.toBeInTheDocument();
  });

  it("is read-only on a read-only drive: nothing can be ticked", async () => {
    serve({ "": { ...ROOT, read_only: true } });
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    expect(screen.getByText(/This drive is read-only/)).toBeInTheDocument();
    expect(within(list()).getByRole("checkbox", { name: "Select backup.zip" })).toBeDisabled();
    fireEvent.click(screen.getByTestId("bubble-backup.zip"));
    expect(tray()).toBeNull();
  });

  it("says when a drive is offline", async () => {
    serve({ "": { ...ROOT, online: false } });
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    expect(screen.getByText(/This drive is offline/)).toBeInTheDocument();
    expect(within(list()).getByRole("checkbox", { name: "Select backup.zip" })).toBeDisabled();
  });

  it("lets you switch drives when there are several", async () => {
    getShares.mockResolvedValue([SHARE, { id: 2, name: "Backup disk", path: "/b", writable: true, online: true }]);
    getSpace.mockImplementation(async (id, path = "") => structuredClone(id === 2 ? folder(path, [item("Archive", GB, 5, true)], { share_id: 2, share_name: "Backup disk" }) : ROOT));
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    const group = screen.getByRole("group", { name: "Choose a drive" });
    expect(within(group).getByRole("button", { name: /Media/ })).toHaveAttribute("aria-pressed", "true");
    await userEvent.click(within(group).getByRole("button", { name: /Backup disk/ }));
    await waitFor(() => expect(getSpace).toHaveBeenLastCalledWith(2, ""));
    expect(await screen.findByTestId("bubble-Archive")).toBeInTheDocument();
    expect(within(screen.getByRole("navigation", { name: "Where you are" })).getByText("Backup disk")).toBeInTheDocument();
  });

  it("opens the 'smaller items' bubble as a list of everything folded into it", async () => {
    const tiny = Array.from({ length: 6 }, (_, i) => item(`tiny${i}.txt`, 20 + i, 1, false));
    serve({ "": folder("", [item("huge.iso", 50 * GB, 1, false), ...tiny]) });
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    await userEvent.click(screen.getByTestId("bubble-smaller"));
    const panel = screen.getByRole("dialog", { name: "6 smaller items" });
    expect(within(panel).getAllByRole("checkbox")).toHaveLength(6);
    await userEvent.click(within(panel).getByRole("checkbox", { name: "Select tiny3.txt" }));
    expect(tray()).toHaveTextContent("1 item");
    await userEvent.click(within(panel).getByRole("button", { name: "Close this list" }));
    expect(screen.queryByRole("dialog", { name: "6 smaller items" })).not.toBeInTheDocument();
  });

  it("is a link away from the sidebar and starts with its name as the page title", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    expect(screen.getAllByRole("link", { name: "Space map" }).length).toBeGreaterThan(0);
    expect(screen.getByRole("heading", { level: 1, name: "Space map" })).toBeInTheDocument();
  });

  it("tells screen readers where they are after moving", async () => {
    render(<SpaceMap onLogout={() => {}} />);
    await ready();
    await userEvent.click(row("Photos"));
    await screen.findByRole("heading", { level: 2, name: "Photos" });
    await waitFor(() => expect(screen.getAllByRole("status").some((s) => /Showing Photos: 4.00 GB in 2 items/.test(s.textContent ?? ""))).toBe(true));
  });

  it("offers a way in when there are no drives at all", async () => {
    getShares.mockResolvedValue([]);
    render(<SpaceMap onLogout={() => {}} />);
    expect(await screen.findByText("No drives to look at yet")).toBeInTheDocument();
  });
});
