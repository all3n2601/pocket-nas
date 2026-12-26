import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import type { McpToken, Share } from "../../types";
import { AgentsPanel } from "./AgentsPanel";

vi.mock("../../api", async (orig) => ({
  ...(await orig<typeof import("../../api")>()),
  getMcpSettings: vi.fn(),
  putMcpSettings: vi.fn(),
  getMcpTokens: vi.fn(),
  createMcpToken: vi.fn(),
  revokeMcpToken: vi.fn(),
}));

const getMcpSettings = vi.mocked(api.getMcpSettings);
const putMcpSettings = vi.mocked(api.putMcpSettings);
const getMcpTokens = vi.mocked(api.getMcpTokens);
const createMcpToken = vi.mocked(api.createMcpToken);
const revokeMcpToken = vi.mocked(api.revokeMcpToken);

const media: Share = { id: 1, name: "Media", path: "D:/media", writable: true, online: true };
const docs: Share = { id: 2, name: "Docs", path: "D:/docs", writable: true, online: true };

const existing: McpToken = {
  id: "t1",
  name: "Claude Code",
  access: "read",
  shares: [{ id: 1, name: "Media" }],
  created_by: "ada",
  created_at: "2026-12-01T10:00:00Z",
  expires_at: null,
  expired: false,
  last_used_at: null,
  last_used_ip: null,
};

describe("AgentsPanel", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    getMcpSettings.mockResolvedValue({ enabled: false, path: "/mcp" });
    getMcpTokens.mockResolvedValue([existing]);
    Object.defineProperty(navigator, "clipboard", { value: { writeText: vi.fn().mockResolvedValue(undefined) }, configurable: true });
  });

  it("starts switched off and turns on with the switch", async () => {
    putMcpSettings.mockResolvedValue({ enabled: true, path: "/mcp" });
    render(<AgentsPanel shares={[media, docs]} />);
    const sw = await screen.findByRole("switch", { name: /allow ai agents/i });
    await waitFor(() => expect(sw).toHaveAttribute("aria-checked", "false"));
    await userEvent.click(sw);
    await waitFor(() => expect(putMcpSettings).toHaveBeenCalledWith(true));
    await waitFor(() => expect(screen.getByRole("switch", { name: /allow ai agents/i })).toHaveAttribute("aria-checked", "true"));
    expect(screen.getByRole("status")).toHaveTextContent("Agent access is on");
  });

  it("warns about prompt injection", async () => {
    render(<AgentsPanel shares={[media]} />);
    expect(await screen.findByRole("note")).toHaveTextContent(/trick an ai agent/i);
  });

  it("lists tokens with folders, access and last use, and never a token value", async () => {
    getMcpTokens.mockResolvedValue([
      { ...existing, last_used_at: new Date(Date.now() - 3 * 3_600_000).toISOString(), last_used_ip: "192.168.1.9" },
      { ...existing, id: "t2", name: "Old", access: "read-write", expires_at: "2026-01-01T00:00:00Z", expired: true },
    ]);
    render(<AgentsPanel shares={[media]} />);
    const row = (await screen.findByText("Claude Code")).closest("li") as HTMLElement;
    expect(within(row).getByText("Media")).toBeInTheDocument();
    expect(within(row).getByText("Read only")).toBeInTheDocument();
    expect(within(row).getByText(/3 hours ago from 192\.168\.1\.9/)).toBeInTheDocument();
    const old = screen.getByText("Old").closest("li") as HTMLElement;
    expect(within(old).getByText("Read and organise")).toBeInTheDocument();
    expect(within(old).getByText("Expired")).toBeInTheDocument();
    expect(screen.queryByText(/pnmcp_/)).toBeNull();
  });

  it("needs a name and at least one folder, and starts with no folder chosen", async () => {
    render(<AgentsPanel shares={[media, docs]} />);
    const create = await screen.findByRole("button", { name: "Create token" });
    expect(screen.getByRole("button", { name: "Media" })).toHaveAttribute("aria-pressed", "false");
    expect(screen.getByRole("button", { name: "Read only" })).toHaveAttribute("aria-pressed", "true");
    expect(create).toBeDisabled();
    await userEvent.type(screen.getByLabelText("Name"), "Cursor");
    expect(create).toBeDisabled();
    await userEvent.click(screen.getByRole("button", { name: "Docs" }));
    expect(create).toBeEnabled();
  });

  it("creates a read-only token, shows the token and snippets once, then hides them", async () => {
    const token = "pnmcp_" + "cd".repeat(32);
    createMcpToken.mockResolvedValue({ ...existing, id: "t9", name: "Cursor", token });
    render(<AgentsPanel shares={[media, docs]} />);
    await userEvent.type(await screen.findByLabelText("Name"), "Cursor");
    await userEvent.click(screen.getByRole("button", { name: "Docs" }));
    await userEvent.click(screen.getByRole("button", { name: "Create token" }));
    await waitFor(() => expect(createMcpToken).toHaveBeenCalledWith({ name: "Cursor", share_ids: [2], access: "read", expires_in_days: 90 }));

    const card = await screen.findByRole("region", { name: "New agent token" });
    expect(within(card).getByText(/only time it is shown/i)).toBeInTheDocument();
    expect(within(card).getByText(token)).toBeInTheDocument();
    expect(within(card).getByText(/claude mcp add --transport http pocket-nas .*\/mcp --header "Authorization: Bearer pnmcp_/)).toBeInTheDocument();
    expect(within(card).getByText(/"mcpServers"/)).toBeInTheDocument();

    await userEvent.click(within(card).getByRole("button", { name: "Copy Token" }));
    expect(await within(card).findByText("Copied")).toBeInTheDocument();

    await userEvent.click(within(card).getByRole("button", { name: "I have saved it" }));
    expect(screen.queryByRole("region", { name: "New agent token" })).toBeNull();
    expect(screen.queryByText(token)).toBeNull();
    // The form is cleared for the next token.
    expect(screen.getByLabelText("Name")).toHaveValue("");
  });

  it("sends read-write access and no expiry when chosen", async () => {
    createMcpToken.mockResolvedValue({ ...existing, token: "pnmcp_x" });
    render(<AgentsPanel shares={[media]} />);
    await userEvent.type(await screen.findByLabelText("Name"), "Organiser");
    await userEvent.click(screen.getByRole("button", { name: "Media" }));
    await userEvent.click(screen.getByRole("button", { name: "Read and organise" }));
    expect(screen.getByText(/nothing is ever deleted for good/i)).toBeInTheDocument();
    await userEvent.selectOptions(screen.getByLabelText("Expires"), "Never");
    await userEvent.click(screen.getByRole("button", { name: "Create token" }));
    await waitFor(() => expect(createMcpToken).toHaveBeenCalledWith({ name: "Organiser", share_ids: [1], access: "read-write", expires_in_days: undefined }));
  });

  it("asks before revoking, then revokes and reloads", async () => {
    revokeMcpToken.mockResolvedValue();
    render(<AgentsPanel shares={[media]} />);
    await userEvent.click(await screen.findByRole("button", { name: "Revoke Claude Code" }));
    expect(revokeMcpToken).not.toHaveBeenCalled();
    await userEvent.click(screen.getByRole("button", { name: "Yes, revoke" }));
    await waitFor(() => expect(revokeMcpToken).toHaveBeenCalledWith("t1"));
    await waitFor(() => expect(getMcpTokens).toHaveBeenCalledTimes(2));
    expect(screen.getByRole("status")).toHaveTextContent("Revoked Claude Code");
  });

  it("explains a refusal instead of failing silently", async () => {
    getMcpSettings.mockRejectedValue(new api.ApiException(403, "admin role required"));
    getMcpTokens.mockRejectedValue(new api.ApiException(403, "admin role required"));
    render(<AgentsPanel shares={[media]} />);
    expect(await screen.findByRole("alert")).toHaveTextContent("Only the owner or an admin");
  });

  it("shows server errors from creating a token", async () => {
    createMcpToken.mockRejectedValue(new api.ApiException(409, "name already used"));
    render(<AgentsPanel shares={[media]} />);
    await userEvent.type(await screen.findByLabelText("Name"), "Dup");
    await userEvent.click(screen.getByRole("button", { name: "Media" }));
    await userEvent.click(screen.getByRole("button", { name: "Create token" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("name already used");
  });
});
