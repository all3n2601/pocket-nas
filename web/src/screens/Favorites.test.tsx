import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { FavoriteItem, Tag } from "../types";
import { Favorites } from "./Favorites";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getShares: vi.fn(),
  getFavorites: vi.fn(),
  removeFavorite: vi.fn(),
  getTags: vi.fn(),
  createTag: vi.fn(),
  deleteTag: vi.fn(),
  getTagItems: vi.fn(),
  untagItem: vi.fn(),
  postLogout: vi.fn(),
}));

const getShares = vi.mocked(api.getShares);
const getFavorites = vi.mocked(api.getFavorites);
const removeFavorite = vi.mocked(api.removeFavorite);
const getTags = vi.mocked(api.getTags);
const createTag = vi.mocked(api.createTag);
const deleteTag = vi.mocked(api.deleteTag);
const getTagItems = vi.mocked(api.getTagItems);

const fav: FavoriteItem = {
  share_id: 1,
  share_name: "Media",
  path: "docs/plan.pdf",
  name: "plan.pdf",
  is_dir: false,
  size: 2048,
  modified_at: "2026-12-01T10:00:00Z",
  created_at: "2026-12-02T10:00:00Z",
};

const tag: Tag = { id: 10, name: "Work", color: "cobalt", count: 1 };

describe("Favorites", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    getShares.mockResolvedValue([{ id: 1, name: "Media", path: "D:/media", writable: true, online: true }]);
    getFavorites.mockResolvedValue([fav]);
    getTags.mockResolvedValue([tag]);
  });

  it("renders starred items and unstars one", async () => {
    removeFavorite.mockResolvedValue(undefined);
    render(<Favorites onLogout={() => {}} />);
    expect(await screen.findByText("plan.pdf")).toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Unstar plan.pdf" }));
    await waitFor(() => expect(removeFavorite).toHaveBeenCalledWith(1, "docs/plan.pdf"));
    expect(screen.queryByText("plan.pdf")).toBeNull();
  });

  it("creates a new tag with chosen color", async () => {
    createTag.mockResolvedValue({ id: 11, name: "Taxes", color: "emerald", count: 0 });
    render(<Favorites onLogout={() => {}} />);
    await screen.findByText("Work");
    await userEvent.type(screen.getByLabelText("New tag"), "Taxes");
    await userEvent.click(screen.getByRole("button", { name: "Emerald" }));
    await userEvent.click(screen.getByRole("button", { name: "Create tag" }));
    await waitFor(() => expect(createTag).toHaveBeenCalledWith("Taxes", "emerald"));
    expect(await screen.findByText("Taxes")).toBeInTheDocument();
  });

  it("switches to a tag and shows tagged items", async () => {
    getTagItems.mockResolvedValue({ tag, items: [fav] });
    render(<Favorites onLogout={() => {}} />);
    await userEvent.click(await screen.findByRole("button", { name: /^Work/ }));
    await waitFor(() => expect(getTagItems).toHaveBeenCalledWith(10));
    expect(await screen.findByText("plan.pdf")).toBeInTheDocument();
  });

  it("deletes a tag", async () => {
    deleteTag.mockResolvedValue(undefined);
    render(<Favorites onLogout={() => {}} />);
    await screen.findByText("Work");
    await userEvent.click(screen.getByRole("button", { name: "Delete tag Work" }));
    await waitFor(() => expect(deleteTag).toHaveBeenCalledWith(10));
    expect(screen.queryByText("Work")).toBeNull();
  });
});
