import type { IconName } from "../../art/Icon";

export type SectionId = "folders" | "backup" | "devices" | "appearance" | "server";

export const SECTIONS: { id: SectionId; label: string; icon: IconName }[] = [
  { id: "folders", label: "Folders", icon: "folder" },
  { id: "backup", label: "Phone backup", icon: "photo" },
  { id: "devices", label: "Devices", icon: "monitor" },
  { id: "appearance", label: "Appearance", icon: "sun" },
  { id: "server", label: "Server", icon: "disk" },
];

export function parseSection(search: string): SectionId {
  const value = new URLSearchParams(search).get("section");
  return SECTIONS.find((section) => section.id === value)?.id ?? "folders";
}
