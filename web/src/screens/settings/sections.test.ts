import { describe, expect, it } from "vitest";
import { AGENTS_SECTION, parseSection, SECTIONS } from "./sections";

describe("sections", () => {
  it("lists the five sections in order with their labels", () => {
    expect(SECTIONS.map((s) => s.id)).toEqual(["folders", "backup", "devices", "appearance", "server"]);
    expect(SECTIONS.map((s) => s.label)).toEqual(["Folders", "Phone backup", "Devices", "Appearance", "Server"]);
  });

  it("keeps Agent access apart from the five, for owners and admins only", () => {
    expect(SECTIONS.some((s) => s.id === "agents")).toBe(false);
    expect(AGENTS_SECTION).toMatchObject({ id: "agents", label: "Agent access" });
    expect(parseSection("?section=agents")).toBe("agents");
  });

  it("reads the section from the query string", () => {
    expect(parseSection("?section=devices")).toBe("devices");
    expect(parseSection("?x=1&section=server")).toBe("server");
  });

  it("falls back to folders for missing, empty or unknown values", () => {
    expect(parseSection("")).toBe("folders");
    expect(parseSection("?section=")).toBe("folders");
    expect(parseSection("?section=nope")).toBe("folders");
    expect(parseSection("?section=__proto__")).toBe("folders");
  });
});
