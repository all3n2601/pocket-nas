import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it, vi } from "vitest";
import { INTRO_PREF_KEY } from "../../intro";
import { ShellContext } from "../../components/ShellContext";
import type { ThemeName } from "../../theme";
import { AppearancePanel } from "./AppearancePanel";

function setup(theme: ThemeName) {
  const onToggleTheme = vi.fn();
  render(
    <ShellContext.Provider value={{ theme, onToggleTheme, username: "ada" }}>
      <AppearancePanel />
    </ShellContext.Provider>,
  );
  return { onToggleTheme };
}

afterEach(() => localStorage.clear());

describe("AppearancePanel", () => {
  it("reflects the current theme", () => {
    setup("dark");
    expect(screen.getByRole("radiogroup", { name: "Theme" })).toBeInTheDocument();
    expect(screen.getByRole("radio", { name: "Dark" })).toHaveAttribute("aria-checked", "true");
    expect(screen.getByRole("radio", { name: "Light" })).toHaveAttribute("aria-checked", "false");
  });

  it("choosing the other theme toggles once", async () => {
    const { onToggleTheme } = setup("dark");
    await userEvent.click(screen.getByRole("radio", { name: "Light" }));
    expect(onToggleTheme).toHaveBeenCalledTimes(1);
  });

  it("choosing the current theme does nothing", async () => {
    const { onToggleTheme } = setup("dark");
    await userEvent.click(screen.getByRole("radio", { name: "Dark" }));
    expect(onToggleTheme).not.toHaveBeenCalled();
  });

  it("shows the intro animation switch on by default", () => {
    setup("dark");
    expect(screen.getByRole("switch", { name: "Show intro animation" })).toHaveAttribute("aria-checked", "true");
  });

  it("persists turning the intro animation off and on", async () => {
    setup("dark");
    const toggle = screen.getByRole("switch", { name: "Show intro animation" });
    await userEvent.click(toggle);
    expect(toggle).toHaveAttribute("aria-checked", "false");
    expect(localStorage.getItem(INTRO_PREF_KEY)).toBe("off");
    await userEvent.click(toggle);
    expect(toggle).toHaveAttribute("aria-checked", "true");
    expect(localStorage.getItem(INTRO_PREF_KEY)).toBe("on");
  });

  it("reads a saved off preference", () => {
    localStorage.setItem(INTRO_PREF_KEY, "off");
    setup("dark");
    expect(screen.getByRole("switch", { name: "Show intro animation" })).toHaveAttribute("aria-checked", "false");
  });
});
