import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { TrashItem } from "../types";
import { Trash } from "./Trash";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getTrash: vi.fn(),
  restoreTrash: vi.fn(),
  deleteTrashItem: vi.fn(),
  emptyTrash: vi.fn(),
  getShares: vi.fn(),
  postLogout: vi.fn(),
}));

const getTrash = vi.mocked(api.getTrash);
const restoreTrash = vi.mocked(api.restoreTrash);
const deleteTrashItem = vi.mocked(api.deleteTrashItem);
const emptyTrash = vi.mocked(api.emptyTrash);

const DAY = 86_400_000;
function item(name: string, extra: Partial<TrashItem> = {}): TrashItem {
  return {
    id: `id-${name}`,
    share_id: 1,
    share_name: "Media",
    name,
    original_path: name,
    is_dir: false,
    size: 2048,
    deleted_at: new Date(Date.now() - 2 * 3_600_000).toISOString(),
    expires_at: new Date(Date.now() + 30 * DAY - 2 * 3_600_000).toISOString(),
    ...extra,
  };
}

function listed(...items: TrashItem[]) {
  getTrash.mockResolvedValue({ retention_days: 30, items });
}

describe("Trash", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    vi.mocked(api.getShares).mockResolvedValue([]);
    window.history.replaceState(null, "", "/trash");
  });

  it("lists items with where they came from, size and days left", async () => {
    listed(item("b.txt", { original_path: "docs/b.txt" }), item("a.txt"));
    render(<Trash onLogout={() => {}} />);
    const names = (await screen.findAllByRole("listitem")).map((li) => li.textContent ?? "");
    expect(names[0]).toContain("b.txt");
    expect(names[1]).toContain("a.txt");
    const first = screen.getByText("b.txt").closest("li") as HTMLElement;
    expect(within(first).getByText("Media / docs", { exact: false })).toBeInTheDocument();
    expect(within(first).getByText("2.00 KB", { exact: false })).toBeInTheDocument();
    expect(within(first).getByText("30 days left", { exact: false })).toBeInTheDocument();
    expect(within(first).getByText("Deleted 2 hours ago", { exact: false })).toBeInTheDocument();
    const second = screen.getByText("a.txt").closest("li") as HTMLElement;
    expect(within(second).getByText("Media", { exact: false })).toBeInTheDocument();
  });

  it("restores an item and says where it went", async () => {
    listed(item("a.txt", { original_path: "docs/a.txt" }));
    restoreTrash.mockResolvedValue({ path: "docs/a (2).txt" });
    render(<Trash onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: "Restore a.txt" }));
    await waitFor(() => expect(restoreTrash).toHaveBeenCalledWith("id-a.txt"));
    expect(await screen.findByText("Restored to docs/a (2).txt")).toBeInTheDocument();
    expect(screen.queryByText("a.txt")).toBeNull();
  });

  it("asks before deleting one item forever", async () => {
    listed(item("a.txt"));
    deleteTrashItem.mockResolvedValue();
    render(<Trash onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: "Delete a.txt forever" }));
    expect(deleteTrashItem).not.toHaveBeenCalled();
    await userEvent.click(screen.getByRole("button", { name: "Yes, delete forever" }));
    await waitFor(() => expect(deleteTrashItem).toHaveBeenCalledWith("id-a.txt"));
    await waitFor(() => expect(screen.queryByText("a.txt")).toBeNull());
  });

  it("lets the user back out of deleting forever", async () => {
    listed(item("a.txt"));
    render(<Trash onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: "Delete a.txt forever" }));
    await userEvent.click(screen.getByRole("button", { name: "Cancel" }));
    expect(deleteTrashItem).not.toHaveBeenCalled();
    expect(screen.getByText("a.txt")).toBeInTheDocument();
  });

  it("empties the whole trash after confirmation", async () => {
    listed(item("a.txt"), item("b.txt"));
    emptyTrash.mockResolvedValue(2);
    render(<Trash onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: "Empty trash" }));
    expect(emptyTrash).not.toHaveBeenCalled();
    listed();
    await userEvent.click(screen.getByRole("button", { name: "Yes, empty trash" }));
    await waitFor(() => expect(emptyTrash).toHaveBeenCalledTimes(1));
    expect(await screen.findByText("Deleted 2 items forever.")).toBeInTheDocument();
    expect(await screen.findByText("Trash is empty.")).toBeInTheDocument();
  });

  it("keeps items the server could not delete when emptying", async () => {
    listed(item("a.txt"), item("b.txt"));
    emptyTrash.mockResolvedValue(1);
    render(<Trash onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: "Empty trash" }));
    getTrash.mockResolvedValue({ retention_days: 30, items: [item("b.txt")] });
    await userEvent.click(screen.getByRole("button", { name: "Yes, empty trash" }));
    expect(await screen.findByText("Deleted 1 item forever.")).toBeInTheDocument();
    expect(screen.getByText("b.txt")).toBeInTheDocument();
    expect(screen.queryByText("a.txt")).toBeNull();
  });

  it("shows an empty state and disables Empty trash", async () => {
    listed();
    const { container } = render(<Trash onLogout={() => {}} />);
    expect(await screen.findByText("Trash is empty.")).toBeInTheDocument();
    expect(container.querySelector("svg.illustration")).not.toBeNull();
    expect(screen.getByRole("button", { name: "Empty trash" })).toBeDisabled();
  });

  it("shows skeletons while loading", () => {
    getTrash.mockReturnValue(new Promise(() => {}));
    const { container } = render(<Trash onLogout={() => {}} />);
    expect(container.querySelectorAll(".skeleton").length).toBeGreaterThan(0);
  });

  it("shows the server's reason when a restore is refused", async () => {
    listed(item("a.txt"));
    restoreTrash.mockRejectedValue(new api.ApiException(403, "share is read-only"));
    render(<Trash onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: "Restore a.txt" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("share is read-only");
    expect(screen.getByText("a.txt")).toBeInTheDocument();
  });

  it("shows an alert when the trash cannot be loaded", async () => {
    getTrash.mockRejectedValue(new api.ApiException(500, "boom"));
    render(<Trash onLogout={() => {}} />);
    expect(await screen.findByRole("alert")).toHaveTextContent("boom");
  });

  it("truncates a very long name and keeps it in a title", async () => {
    const long = "x".repeat(246) + ".txt";
    listed(item(long));
    render(<Trash onLogout={() => {}} />);
    expect(await screen.findByTitle(long)).toHaveClass("trunc");
  });

  it("says the retention period", async () => {
    listed(item("a.txt"));
    render(<Trash onLogout={() => {}} />);
    expect(await screen.findByText("Items are deleted forever after 30 days.")).toBeInTheDocument();
  });
});
