import type { MouseEvent, ReactNode } from "react";
import { Icon, type IconName } from "../art/Icon";
import { Logo } from "../art/Logo";
import type { Share } from "../types";
import { navigate } from "../utils";
import { useShell } from "./ShellContext";
import { ThemeToggle } from "./ThemeToggle";
import "./shell.css";

type Props = {
  children: ReactNode;
  shares: Share[];
  activeShareId?: number;
  onSelectShare: (id: number) => void;
  currentPath: string;
  onLogout?: () => void;
};

const NAV: { href: string; label: string; icon: IconName }[] = [
  { href: "/home", label: "Home", icon: "home" },
  { href: "/files", label: "Files", icon: "folder" },
  { href: "/library", label: "Photos", icon: "photo" },
  { href: "/settings", label: "Settings", icon: "settings" },
];

export function AppShell({ children, shares, activeShareId, onSelectShare, currentPath, onLogout }: Props) {
  const { theme, onToggleTheme, username } = useShell();
  // Trash and search are reached from Files, so Files stays highlighted there.
  const raw = currentPath.split("?")[0] ?? "/home";
  const path = raw === "/trash" || raw === "/search" || raw === "/housekeeping" ? "/files" : raw;

  function go(event: MouseEvent<HTMLAnchorElement>, href: string) {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.button !== 0) return;
    event.preventDefault();
    navigate(href);
  }

  return (
    <div className="frame">
      <aside className="rail">
        <a className="rail-brand" href="/home" onClick={(e) => go(e, "/home")} aria-label="Hearth home">
          <Logo size={30} wordmark />
        </a>
        <nav className="rail-nav" aria-label="Primary">
          {NAV.map((item) => (
            <a
              key={item.href}
              href={item.href}
              className={path === item.href ? "on" : ""}
              aria-current={path === item.href ? "page" : undefined}
              onClick={(e) => go(e, item.href)}
            >
              <Icon name={item.icon} size={20} />
              <span>{item.label}</span>
            </a>
          ))}
        </nav>
        {path === "/files" && shares.length > 0 && (
          <div className="rail-shares" aria-label="Shares">
            <p className="rail-label">Shares</p>
            {shares.map((share) => (
              <button
                key={share.id}
                type="button"
                className={`${activeShareId === share.id ? "on" : ""} ${share.online ? "" : "offline"}`}
                onClick={() => onSelectShare(share.id)}
              >
                <Icon name="folder" size={16} />
                <span className="rail-share-name">{share.name}</span>
                {!share.online && <span className="badge">offline</span>}
              </button>
            ))}
          </div>
        )}
        <div className="rail-tools">
          {username && <span className="rail-user" title={username}>{username}</span>}
          <ThemeToggle theme={theme} onToggle={onToggleTheme} />
          {onLogout && (
            <button type="button" className="ghost rail-signout" onClick={onLogout} aria-label="Sign out" title="Sign out">
              <Icon name="logout" size={18} />
              <span>Sign out</span>
            </button>
          )}
        </div>
      </aside>
      <main key={path} className="frame-main page-enter">
        {children}
      </main>
    </div>
  );
}
