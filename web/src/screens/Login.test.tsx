import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import { Login } from "./Login";

vi.mock("../api", async (orig) => ({
  ...(await orig<typeof import("../api")>()),
  postLogin: vi.fn(),
  getMe: vi.fn(),
}));

const postLogin = vi.mocked(api.postLogin);
const getMe = vi.mocked(api.getMe);

function fill(user: string, pass: string) {
  return (async () => {
    if (user) await userEvent.type(screen.getByLabelText("Username"), user);
    if (pass) await userEvent.type(screen.getByLabelText("Password"), pass);
  })();
}

describe("Login", () => {
  beforeEach(() => {
    vi.resetAllMocks();
  });

  it("signs in with a trimmed username and reports the user", async () => {
    postLogin.mockResolvedValue();
    getMe.mockResolvedValue({ id: 1, username: "ada" });
    const onLoggedIn = vi.fn();
    render(<Login setupRequired={false} onLoggedIn={onLoggedIn} />);
    await fill("  ada ", "hunter22");
    await userEvent.click(screen.getByRole("button", { name: "Sign in" }));
    await waitFor(() => expect(onLoggedIn).toHaveBeenCalledWith({ id: 1, username: "ada" }));
    expect(postLogin).toHaveBeenCalledWith("ada", "hunter22");
  });

  it("disables the button and shows a spinner while pending", async () => {
    let resolve: () => void = () => {};
    postLogin.mockReturnValue(new Promise<void>((r) => (resolve = r)));
    getMe.mockResolvedValue({ id: 1, username: "a" });
    render(<Login setupRequired={false} onLoggedIn={() => {}} />);
    await fill("a", "b");
    await userEvent.click(screen.getByRole("button", { name: "Sign in" }));
    expect(await screen.findByRole("button", { name: /signing in/i })).toBeDisabled();
    expect(screen.getByRole("progressbar")).toBeInTheDocument();
    resolve();
    await waitFor(() => expect(screen.queryByRole("progressbar")).toBeNull());
  });

  it("shows the server error and re-enables the button", async () => {
    postLogin.mockRejectedValue(new api.ApiException(401, "Wrong username or password."));
    render(<Login setupRequired={false} onLoggedIn={() => {}} />);
    await fill("a", "b");
    await userEvent.click(screen.getByRole("button", { name: "Sign in" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Wrong username or password.");
    expect(screen.getByRole("button", { name: "Sign in" })).toBeEnabled();
  });

  it("falls back to a generic message for unknown errors", async () => {
    postLogin.mockRejectedValue(new Error("boom"));
    render(<Login setupRequired={false} onLoggedIn={() => {}} />);
    await fill("a", "b");
    await userEvent.click(screen.getByRole("button", { name: "Sign in" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Could not sign in.");
  });

  it("explains a lockout with the time to wait", async () => {
    postLogin.mockRejectedValue(new api.ApiException(429, "too many attempts", 600));
    render(<Login setupRequired={false} onLoggedIn={() => {}} />);
    await fill("a", "b");
    await userEvent.click(screen.getByRole("button", { name: "Sign in" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Too many attempts. Try again in 10 minutes.");
  });

  it("assumes the full lockout time when the server does not say", async () => {
    postLogin.mockRejectedValue(new api.ApiException(429, "too many attempts"));
    render(<Login setupRequired={false} onLoggedIn={() => {}} />);
    await fill("a", "b");
    await userEvent.click(screen.getByRole("button", { name: "Sign in" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Too many attempts. Try again in 15 minutes.");
  });

  it("does not call the API when the username is empty", async () => {
    render(<Login setupRequired={false} onLoggedIn={() => {}} />);
    await fill("", "pw");
    await userEvent.click(screen.getByRole("button", { name: "Sign in" }));
    expect(postLogin).not.toHaveBeenCalled();
  });

  it("offers setup only when required", () => {
    const { rerender } = render(<Login setupRequired={false} onLoggedIn={() => {}} />);
    expect(screen.queryByRole("link", { name: /set up/i })).toBeNull();
    rerender(<Login setupRequired onLoggedIn={() => {}} />);
    expect(screen.getByRole("link", { name: /set up/i })).toBeInTheDocument();
  });
});
