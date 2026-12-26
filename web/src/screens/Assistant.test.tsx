import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import type { AiSettings } from "../types";
import { Assistant } from "./Assistant";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  getShares: vi.fn(),
  getAiSettings: vi.fn(),
  putAiSettings: vi.fn(),
  getMe: vi.fn(),
  postLogout: vi.fn(),
}));

function settings(extra: Partial<AiSettings> = {}): AiSettings {
  return {
    provider: "openai",
    model: "gpt-4o-mini",
    base_url: "",
    has_api_key: true,
    allowed_share_ids: [],
    providers: [],
    ...extra,
  } as AiSettings;
}

function signedInAs(role: string) {
  vi.mocked(api.getMe).mockResolvedValue({ id: 1, username: "u", role });
}

describe("Assistant settings", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    vi.mocked(api.getShares).mockResolvedValue([]);
    vi.mocked(api.getAiSettings).mockResolvedValue(settings());
    window.history.replaceState(null, "", "/assistant");
  });

  it("hides the provider editor from members", async () => {
    signedInAs("member");
    render(<Assistant onLogout={() => {}} />);
    expect(await screen.findByText(/Only an owner or admin can change the provider/i)).toBeInTheDocument();
    expect(screen.queryByLabelText("Provider")).toBeNull();
    expect(screen.queryByRole("button", { name: /Save AI settings/i })).toBeNull();
  });

  it("shows the editor to admins", async () => {
    signedInAs("admin");
    render(<Assistant onLogout={() => {}} />);
    expect(await screen.findByLabelText("Provider")).toBeInTheDocument();
  });

  it("asks for a new key before the saved one can move to another provider", async () => {
    signedInAs("owner");
    vi.mocked(api.putAiSettings).mockResolvedValue(undefined as never);
    render(<Assistant onLogout={() => {}} />);
    await userEvent.selectOptions(await screen.findByLabelText("Provider"), "anthropic");
    await userEvent.click(screen.getByRole("button", { name: /Save AI settings/i }));
    expect(await screen.findByRole("alert")).toHaveTextContent(/new API key/i);
    expect(api.putAiSettings).not.toHaveBeenCalled();

    await userEvent.type(screen.getByLabelText(/API key/i), "sk-new");
    await userEvent.click(screen.getByRole("button", { name: /Save AI settings/i }));
    await waitFor(() => expect(api.putAiSettings).toHaveBeenCalled());
    expect(vi.mocked(api.putAiSettings).mock.calls[0][0]).toMatchObject({ provider: "anthropic", api_key: "sk-new" });
  });
});
