import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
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
});
