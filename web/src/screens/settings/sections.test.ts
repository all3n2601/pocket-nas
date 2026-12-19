import { describe, expect, it } from "vitest";
import { parseSection, SECTIONS } from "./sections";

describe("sections", () => {
  it("lists the five sections in order with their labels", () => {
    expect(SECTIONS.map((s) => s.id)).toEqual(["folders", "backup", "devices", "appearance", "server"]);
    expect(SECTIONS.map((s) => s.label)).toEqual(["Folders", "Phone backup", "Devices", "Appearance", "Server"]);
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
