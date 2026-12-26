import { useEffect, type MouseEvent, type ReactNode } from "react";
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

const TOOLS: { href: string; label: string; icon: IconName }[] = [
  { href: "/favorites", label: "Favorites", icon: "star" },
  { href: "/assistant", label: "Assistant", icon: "sparkles" },
  { href: "/connect", label: "Connect", icon: "link" },
  { href: "/housekeeping", label: "Tidy up", icon: "disk" },
  { href: "/space", label: "Space map", icon: "bubbles" },
  { href: "/trash", label: "Trash", icon: "trash" },
  { href: "/system", label: "System", icon: "shield" },
];

export function AppShell({ children, shares, activeShareId, onSelectShare, currentPath, onLogout }: Props) {
  const { theme, onToggleTheme, username } = useShell();
  // Trash and search are reached from Files, so Files stays highlighted there.
  const raw = currentPath.split("?")[0] ?? "/home";
  const path = raw === "/trash" || raw === "/search" || raw === "/housekeeping" || raw === "/space" || raw === "/favorites" ? "/files" : raw;

  useEffect(() => {
    function onKey(event: KeyboardEvent) {
      if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "k") {
        event.preventDefault();
        navigate("/search");
      }
    }
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, []);

  function go(event: MouseEvent<HTMLAnchorElement>, href: string) {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.button !== 0) return;
    event.preventDefault();
    navigate(href);
  }

  return (
    <div className="frame">
      <aside className="rail">
        <div className="rail-head">
          <a className="rail-brand" href="/home" onClick={(e) => go(e, "/home")} aria-label="Pocket NAS home">
            <Logo size={30} wordmark />
          </a>
          <span className="rail-pill">Vault</span>
        </div>

        <button
          type="button"
          className="rail-search"
          onClick={() => navigate("/search")}
          aria-label="Quick search"
        >
          <Icon name="search" size={16} />
          <span>Search files…</span>
          <span className="kbd" aria-hidden="true">⌘K</span>
        </button>

        <p className="rail-label rail-nav-label">Workspace</p>
        <nav className="rail-nav" aria-label="Primary">
          {NAV.map((item) => (
            <a
              key={item.href}
              href={item.href}
              className={path === item.href ? "on" : ""}
              aria-current={path === item.href ? "page" : undefined}
              onClick={(e) => go(e, item.href)}
            >
              <Icon name={item.icon} size={19} />
              <span>{item.label}</span>
            </a>
          ))}
        </nav>

        <div className="rail-secondary" aria-label="Utilities">
          <p className="rail-label">Tools</p>
          {TOOLS.map((tool) => (
            <a
              key={tool.href}
              href={tool.href}
              className={raw === tool.href ? "on" : ""}
              onClick={(e) => go(e, tool.href)}
            >
              <Icon name={tool.icon} size={17} />
              <span>{tool.label}</span>
            </a>
          ))}
        </div>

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
                <span className={`live-dot${share.online ? "" : " off"}`} aria-hidden="true" />
                <span className="rail-share-name">{share.name}</span>
                {!share.online && <span className="badge">offline</span>}
              </button>
            ))}
          </div>
        )}

        <div className="rail-tools">
          <div className="rail-profile">
            {username && (
              <>
                <span className="rail-avatar" aria-hidden="true">
                  {username.slice(0, 1).toUpperCase()}
                </span>
                <span className="rail-user-meta">
                  <span className="rail-user" title={username}>{username}</span>
                  <span className="rail-status">
                    <span className="live-dot" aria-hidden="true" />
                    LAN ready
                  </span>
                </span>
              </>
            )}
            <ThemeToggle theme={theme} onToggle={onToggleTheme} />
          </div>
          {onLogout && (
            <button type="button" className="ghost rail-signout" onClick={onLogout} aria-label="Sign out" title="Sign out">
              <Icon name="logout" size={17} />
              <span>Sign out</span>
            </button>
          )}
        </div>
      </aside>
      <div className="frame-body">
        <main key={path} className="frame-main page-enter">
          {children}
        </main>
      </div>
    </div>
  );
}
