import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { SettingsNav } from "./SettingsNav";

describe("SettingsNav", () => {
  it("renders one tab per section and marks the active one", () => {
    render(<SettingsNav active="backup" onChange={() => {}} />);
    const tabs = screen.getAllByRole("tab");
    expect(tabs.map((t) => t.textContent)).toEqual(["Folders", "Phone backup", "Devices", "Appearance", "Server"]);
    expect(screen.getByRole("tab", { name: "Phone backup" })).toHaveAttribute("aria-selected", "true");
    expect(screen.getByRole("tab", { name: "Folders" })).toHaveAttribute("aria-selected", "false");
    expect(screen.getByRole("tablist")).toHaveAttribute("aria-orientation", "vertical");
  });

  it("ties each tab to its panel", () => {
    render(<SettingsNav active="folders" onChange={() => {}} />);
    const tab = screen.getByRole("tab", { name: "Devices" });
    expect(tab).toHaveAttribute("id", "st-tab-devices");
    expect(tab).toHaveAttribute("aria-controls", "st-panel-devices");
  });

  it("only the active tab is in the tab order", () => {
    render(<SettingsNav active="folders" onChange={() => {}} />);
    expect(screen.getByRole("tab", { name: "Folders" })).toHaveAttribute("tabindex", "0");
    expect(screen.getByRole("tab", { name: "Server" })).toHaveAttribute("tabindex", "-1");
  });

  it("clicking a tab selects it", async () => {
    const onChange = vi.fn();
    render(<SettingsNav active="folders" onChange={onChange} />);
    await userEvent.click(screen.getByRole("tab", { name: "Server" }));
    expect(onChange).toHaveBeenCalledWith("server");
  });

  it("arrow keys move and wrap, Home and End jump", async () => {
    const onChange = vi.fn();
    render(<SettingsNav active="folders" onChange={onChange} />);
    const first = screen.getByRole("tab", { name: "Folders" });
    first.focus();
    await userEvent.keyboard("{ArrowDown}");
    expect(onChange).toHaveBeenLastCalledWith("backup");
    await userEvent.keyboard("{ArrowUp}");
    expect(onChange).toHaveBeenLastCalledWith("server");
    await userEvent.keyboard("{End}");
    expect(onChange).toHaveBeenLastCalledWith("server");
    await userEvent.keyboard("{Home}");
    expect(onChange).toHaveBeenLastCalledWith("folders");
    await userEvent.keyboard("{ArrowRight}");
    expect(onChange).toHaveBeenLastCalledWith("backup");
  });
});
