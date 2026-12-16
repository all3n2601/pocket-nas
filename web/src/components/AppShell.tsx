import type { ReactNode } from "react";
import type { Share } from "../types";
import { navigate } from "../utils";
import { Icon } from "./Icon";
import { Logo } from "../art/Logo";

type Props = {
  children: ReactNode;
  shares: Share[];
  activeShareId?: number;
  onSelectShare: (id: number) => void;
  currentPath: string;
};

export function AppShell({
  children,
  shares,
  activeShareId,
  onSelectShare,
  currentPath,
}: Props) {
  const path = currentPath.split("?")[0] ?? "/home";

  function open(href: string) {
    navigate(href);
  }

  return (
    <div className="shell">
      <header className="topbar">
        <button type="button" className="brand-btn" onClick={() => open("/home")}>
          <Logo size={26} />
          <span className="wordmark">Hearth</span>
        </button>
        <nav className="applauncher" aria-label="Apps">
          <button type="button" className={path === "/files" ? "on" : ""} onClick={() => open("/files")}>
            <Icon name="folder" size={18} />
            Files
          </button>
          <button type="button" className={path === "/library" ? "on" : ""} onClick={() => open("/library")}>
            <Icon name="photo" size={18} />
            Photos
          </button>
          <button type="button" className={path === "/settings" ? "on" : ""} onClick={() => open("/settings")}>
            <Icon name="settings" size={18} />
            Settings
          </button>
        </nav>
      </header>
      {path === "/files" && shares.length > 0 && (
        <div className="share-strip" aria-label="Shares">
          {shares.map((share) => (
            <button
              key={share.id}
              type="button"
              className={`${activeShareId === share.id ? "on" : ""} ${share.online ? "" : "offline"}`}
              onClick={() => onSelectShare(share.id)}
            >
              <Icon name="folder" size={16} />
              {share.name}
              {!share.online && <span className="badge">offline</span>}
            </button>
          ))}
        </div>
      )}
      <main className="shell-main stage">{children}</main>
    </div>
  );
}
