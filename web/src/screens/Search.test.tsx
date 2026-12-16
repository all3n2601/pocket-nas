import { act, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { SearchResult } from "../types";
import { Search } from "./Search";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  searchFiles: vi.fn(),
  getIndexStatus: vi.fn(),
  rescanIndex: vi.fn(),
  getShares: vi.fn(),
  postLogout: vi.fn(),
}));

const searchFiles = vi.mocked(api.searchFiles);
const getIndexStatus = vi.mocked(api.getIndexStatus);
const rescanIndex = vi.mocked(api.rescanIndex);

function hit(name: string, extra: Partial<SearchResult> = {}): SearchResult {
  const path = extra.path ?? name;
  return {
    share_id: 1,
    share_name: "Media",
    path,
    name,
    is_dir: false,
    size: 2048,
    modified_at: new Date(Date.now() - 2 * 3_600_000).toISOString(),
    kind: "doc",
    snippet: null,
    ...extra,
  };
}

function answer(results: SearchResult[], has_more = false) {
  searchFiles.mockResolvedValue({ results, has_more });
}

const status = { files: 1234, scanned_at: new Date(Date.now() - 120_000).toISOString(), scanning: false };

describe("Search", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    vi.mocked(api.getShares).mockResolvedValue([]);
    getIndexStatus.mockResolvedValue(status);
    answer([]);
    window.history.replaceState(null, "", "/search");
  });

  it("shows recent files when the query is empty", async () => {
    answer([hit("latest.txt"), hit("older.txt")]);
    render(<Search onLogout={() => {}} />);
    expect(await screen.findByText("latest.txt")).toBeInTheDocument();
    expect(screen.getByText("older.txt")).toBeInTheDocument();
    expect(screen.getByText("Recent files")).toBeInTheDocument();
    expect(searchFiles).toHaveBeenCalledWith(expect.objectContaining({ q: "", type: "all" }));
  });

  it("starts from the query in the address", async () => {
    window.history.replaceState(null, "", "/search?q=budget");
    answer([hit("budget.csv", { kind: "sheet" })]);
    render(<Search onLogout={() => {}} />);
    expect(await screen.findByText("budget.csv")).toBeInTheDocument();
    expect(screen.getByRole("searchbox", { name: "Search files" })).toHaveValue("budget");
    expect(searchFiles).toHaveBeenCalledWith(expect.objectContaining({ q: "budget" }));
  });

  it("searches as you type and keeps the address in step", async () => {
    render(<Search onLogout={() => {}} />);
    await waitFor(() => expect(searchFiles).toHaveBeenCalled());
    answer([hit("budget.csv", { kind: "sheet" })]);
    await userEvent.type(screen.getByRole("searchbox", { name: "Search files" }), "budg");
    expect(await screen.findByText("budget.csv")).toBeInTheDocument();
    expect(searchFiles).toHaveBeenLastCalledWith(expect.objectContaining({ q: "budg", offset: 0 }));
    expect(window.location.search).toBe("?q=budg");
    expect(screen.queryByText("Recent files")).toBeNull();
  });

  it("highlights matched text in the snippet", async () => {
    window.history.replaceState(null, "", "/search?q=quarterly");
    answer([hit("ideas.md", { snippet: "the \u0002quarterly\u0003 budget review" })]);
    render(<Search onLogout={() => {}} />);
    await screen.findByText("ideas.md");
    const mark = document.querySelector("mark");
    expect(mark).toHaveTextContent("quarterly");
    expect(mark?.parentElement).toHaveTextContent("the quarterly budget review");
  });

  it("filters by kind with the chips", async () => {
    render(<Search onLogout={() => {}} />);
    await waitFor(() => expect(searchFiles).toHaveBeenCalled());
    expect(screen.getByRole("button", { name: "All" })).toHaveAttribute("aria-pressed", "true");
    await userEvent.click(screen.getByRole("button", { name: "Images" }));
    await waitFor(() => expect(searchFiles).toHaveBeenLastCalledWith(expect.objectContaining({ type: "image" })));
    expect(screen.getByRole("button", { name: "Images" })).toHaveAttribute("aria-pressed", "true");
  });

  it("filters by date", async () => {
    render(<Search onLogout={() => {}} />);
    await waitFor(() => expect(searchFiles).toHaveBeenCalled());
    await userEvent.selectOptions(screen.getByLabelText("Modified"), "week");
    await waitFor(() => expect(searchFiles).toHaveBeenLastCalledWith(expect.objectContaining({ after: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/) })));
  });

  it("shows more results when there are more", async () => {
    answer([hit("a.txt"), hit("b.txt")], true);
    render(<Search onLogout={() => {}} />);
    await screen.findByText("a.txt");
    answer([hit("c.txt")], false);
    await userEvent.click(screen.getByRole("button", { name: "Show more" }));
    expect(await screen.findByText("c.txt")).toBeInTheDocument();
    expect(screen.getByText("a.txt")).toBeInTheDocument();
    expect(searchFiles).toHaveBeenLastCalledWith(expect.objectContaining({ offset: 2 }));
    expect(screen.queryByRole("button", { name: "Show more" })).toBeNull();
  });

  it("ignores a slow Show more when the query changed meanwhile", async () => {
    answer([hit("a.txt"), hit("b.txt")], true);
    render(<Search onLogout={() => {}} />);
    await screen.findByText("a.txt");
    let release: (page: { results: SearchResult[]; has_more: boolean }) => void = () => {};
    searchFiles.mockImplementationOnce(() => new Promise((resolve) => (release = resolve)));
    await userEvent.click(screen.getByRole("button", { name: "Show more" }));
    answer([hit("fresh.txt")]);
    await userEvent.type(screen.getByRole("searchbox", { name: "Search files" }), "x");
    expect(await screen.findByText("fresh.txt")).toBeInTheDocument();
    await act(async () => {
      release({ results: [hit("stale.txt")], has_more: false });
    });
    expect(screen.queryByText("stale.txt")).toBeNull();
    expect(screen.getByText("fresh.txt")).toBeInTheDocument();
  });

  it("says when nothing matches", async () => {
    window.history.replaceState(null, "", "/search?q=zzz");
    answer([]);
    render(<Search onLogout={() => {}} />);
    expect(await screen.findByText(/No files match/)).toHaveTextContent("zzz");
  });

  it("shows an error from the server", async () => {
    searchFiles.mockRejectedValue(new api.ApiException(500, "boom"));
    render(<Search onLogout={() => {}} />);
    expect(await screen.findByRole("alert")).toHaveTextContent("boom");
  });

  it("opens a folder result in Files", async () => {
    window.history.replaceState(null, "", "/search?q=rep");
    answer([hit("Reports", { is_dir: true, kind: "folder", path: "Reports", share_id: 2 })]);
    render(<Search onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: /Reports/ }));
    expect(window.location.pathname + window.location.search).toBe("/files?share=2&path=Reports");
  });

  it("opens the folder that holds a file result", async () => {
    window.history.replaceState(null, "", "/search?q=budget");
    answer([hit("budget.csv", { path: "Reports/2023/budget.csv", kind: "sheet" })]);
    render(<Search onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: /budget\.csv/ }));
    expect(window.location.pathname + window.location.search).toBe("/files?share=1&path=Reports%2F2023");
  });

  it("opens the share root for a file at the top level", async () => {
    window.history.replaceState(null, "", "/search?q=top");
    answer([hit("top.txt")]);
    render(<Search onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: /top\.txt/ }));
    expect(window.location.pathname + window.location.search).toBe("/files?share=1");
  });

  it("shows the index size and can rescan", async () => {
    render(<Search onLogout={() => {}} />);
    expect(await screen.findByText(/Indexed 1,234 files/)).toBeInTheDocument();
    rescanIndex.mockResolvedValue({ files: 1300, scanned_at: new Date().toISOString(), scanning: false });
    await userEvent.click(screen.getByRole("button", { name: "Rescan now" }));
    expect(await screen.findByText(/Indexed 1,300 files/)).toBeInTheDocument();
    expect(rescanIndex).toHaveBeenCalledTimes(1);
  });

  it("lists each result with where it lives, its size and age", async () => {
    answer([hit("budget.csv", { path: "Reports/budget.csv", size: 2048, kind: "sheet" })]);
    render(<Search onLogout={() => {}} />);
    const row = (await screen.findByRole("button", { name: /budget\.csv/ })).closest("li") as HTMLElement;
    expect(within(row).getByText(/Media \/ Reports/)).toBeInTheDocument();
    expect(within(row).getByText(/2\.00 KB/)).toBeInTheDocument();
    expect(within(row).getByText(/2 hours ago/)).toBeInTheDocument();
  });
});
