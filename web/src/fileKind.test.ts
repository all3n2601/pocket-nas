import { describe, expect, it } from "vitest";
import { fileKind } from "./fileKind";

describe("fileKind", () => {
  it("classifies by extension, case-insensitively", () => {
    expect(fileKind("a.PNG", false)).toBe("image");
    expect(fileKind("x.mp4", false)).toBe("video");
    expect(fileKind("x.mp3", false)).toBe("audio");
    expect(fileKind("x.pdf", false)).toBe("doc");
    expect(fileKind("x.xlsx", false)).toBe("sheet");
    expect(fileKind("x.zip", false)).toBe("archive");
    expect(fileKind("x.rs", false)).toBe("code");
  });

  it("treats no extension and dotfiles as other", () => {
    expect(fileKind("README", false)).toBe("other");
    expect(fileKind(".gitignore", false)).toBe("other");
  });

  it("directories are folders regardless of name", () => {
    expect(fileKind("anything.png", true)).toBe("folder");
  });
});
