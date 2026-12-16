export type FileKind =
  | "folder"
  | "image"
  | "video"
  | "audio"
  | "doc"
  | "sheet"
  | "archive"
  | "code"
  | "other";

const BY_EXT: Record<string, FileKind> = {
  jpg: "image", jpeg: "image", png: "image", gif: "image", webp: "image", heic: "image", svg: "image", bmp: "image",
  mp4: "video", mov: "video", mkv: "video", avi: "video", webm: "video", m4v: "video",
  mp3: "audio", wav: "audio", flac: "audio", m4a: "audio", ogg: "audio", aac: "audio",
  pdf: "doc", doc: "doc", docx: "doc", txt: "doc", md: "doc", rtf: "doc", odt: "doc", ppt: "doc", pptx: "doc",
  xls: "sheet", xlsx: "sheet", csv: "sheet", ods: "sheet", numbers: "sheet",
  zip: "archive", rar: "archive", "7z": "archive", tar: "archive", gz: "archive", tgz: "archive",
  rs: "code", ts: "code", tsx: "code", js: "code", jsx: "code", py: "code", go: "code", java: "code",
  c: "code", cpp: "code", h: "code", json: "code", html: "code", css: "code", sh: "code", yml: "code", yaml: "code", toml: "code",
};

export function fileKind(name: string, isDir: boolean): FileKind {
  if (isDir) return "folder";
  const dot = name.lastIndexOf(".");
  if (dot <= 0) return "other";
  return BY_EXT[name.slice(dot + 1).toLowerCase()] ?? "other";
}
