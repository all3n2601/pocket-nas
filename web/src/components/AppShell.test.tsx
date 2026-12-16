import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { Share } from "../types";
import { AppShell } from "./AppShell";
import { ShellContext } from "./ShellContext";

const shares: Share[] = [
  { id: 1, name: "Media", path: "D:/m", writable: true, online: true },
  { id: 2, name: "Backups", path: "E:/b", writable: false, online: false },
];

function setup(currentPath: string, extra: Partial<React.ComponentProps<typeof AppShell>> = {}) {
  const onSelectShare = vi.fn();
  const onLogout = vi.fn();
  const onToggleTheme = vi.fn();
  render(
    <ShellContext.Provider value={{ theme: "dark", onToggleTheme, username: "sam" }}>
      <AppShell shares={shares} onSelectShare={onSelectShare} currentPath={currentPath} onLogout={onLogout} {...extra}>
        <p>content</p>
      </AppShell>
    </ShellContext.Provider>,
  );
  return { onSelectShare, onLogout, onToggleTheme };
}

describe("AppShell", () => {
  beforeEach(() => window.history.replaceState(null, "", "/home"));

  it("marks only the active destination", () => {
    setup("/files");
    const nav = screen.getByRole("navigation", { name: "Primary" });
    expect(within(nav).getByRole("link", { name: /files/i })).toHaveAttribute("aria-current", "page");
    expect(within(nav).getByRole("link", { name: /home/i })).not.toHaveAttribute("aria-current");
    expect(within(nav).getByRole("link", { name: /photos/i })).not.toHaveAttribute("aria-current");
  });

  it("counts the trash page as part of Files", () => {
    setup("/trash");
    const nav = screen.getByRole("navigation", { name: "Primary" });
    expect(within(nav).getByRole("link", { name: /files/i })).toHaveAttribute("aria-current", "page");
  });

  it("navigates without a page load", async () => {
    setup("/home");
    await userEvent.click(screen.getByRole("link", { name: /settings/i }));
    expect(window.location.pathname).toBe("/settings");
  });

  it("lists shares only on /files, with an offline badge", () => {
    setup("/files");
    expect(screen.getByRole("button", { name: /media/i })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /backups/i })).toHaveTextContent(/offline/i);
  });

  it("hides shares elsewhere", () => {
    setup("/home");
    expect(screen.queryByRole("button", { name: /media/i })).toBeNull();
  });

  it("selects a share", async () => {
    const { onSelectShare } = setup("/files");
    await userEvent.click(screen.getByRole("button", { name: /media/i }));
    expect(onSelectShare).toHaveBeenCalledWith(1);
  });

  it("signs out and toggles theme", async () => {
    const { onLogout, onToggleTheme } = setup("/home");
    await userEvent.click(screen.getByRole("button", { name: /sign out/i }));
    expect(onLogout).toHaveBeenCalledTimes(1);
    await userEvent.click(screen.getByRole("button", { name: /switch to light mode/i }));
    expect(onToggleTheme).toHaveBeenCalledTimes(1);
  });

  it("shows the username", () => {
    setup("/home");
    expect(screen.getByText("sam")).toBeInTheDocument();
  });
});
