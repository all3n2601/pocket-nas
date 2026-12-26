import type { IconName } from "../../art/Icon";

export type SectionId = "folders" | "backup" | "devices" | "appearance" | "server" | "agents";

export const SECTIONS: { id: SectionId; label: string; icon: IconName }[] = [
  { id: "folders", label: "Folders", icon: "folder" },
  { id: "backup", label: "Phone backup", icon: "photo" },
  { id: "devices", label: "Devices", icon: "monitor" },
  { id: "appearance", label: "Appearance", icon: "sun" },
  { id: "server", label: "Server", icon: "disk" },
];

/** Only owners and admins see this one (see Settings.tsx). */
export const AGENTS_SECTION: { id: SectionId; label: string; icon: IconName } = { id: "agents", label: "Agent access", icon: "sparkles" };

export function parseSection(search: string): SectionId {
  const value = new URLSearchParams(search).get("section");
  return [...SECTIONS, AGENTS_SECTION].find((section) => section.id === value)?.id ?? "folders";
}
