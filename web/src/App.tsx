import { useCallback, useEffect, useState } from "react";
import { ApiException, getMe, getSetupStatus, setUnauthorizedHandler } from "./api";
import { Logo } from "./art/Logo";
import { IntroSplash } from "./components/IntroSplash";
import { ShellContext } from "./components/ShellContext";
import { ThemeToggle } from "./components/ThemeToggle";
import { Setup } from "./screens/Setup";
import { Login } from "./screens/Login";
import { Assistant } from "./screens/Assistant";
import { Connect } from "./screens/Connect";
import { Favorites } from "./screens/Favorites";
import { Files } from "./screens/Files";
import { System } from "./screens/System";
import { Home } from "./screens/Home";
import { Library } from "./screens/Library";
import { Settings } from "./screens/Settings";
import { Housekeeping } from "./screens/Housekeeping";
import { SpaceMap } from "./screens/SpaceMap";
import { Search } from "./screens/Search";
import { Trash } from "./screens/Trash";
import { applyTheme, readTheme, type ThemeName } from "./theme";
import type { User } from "./types";
import { replace } from "./utils";
import { readRoute, type Route } from "./routes";

export type { Route };

function currentRoute(): Route {
  return readRoute(window.location.pathname);
}

export function App() {
  const [booting, setBooting] = useState(true);
  const [route, setRoute] = useState<Route>(currentRoute);
  const [user, setUser] = useState<User | null>(null);
  const [setupRequired, setSetupRequired] = useState(false);
  const [theme, setTheme] = useState<ThemeName>(readTheme);

  function toggleTheme() {
    const next: ThemeName = theme === "dark" ? "light" : "dark";
    setTheme(next);
    applyTheme(next);
  }

  const syncRoute = useCallback(() => {
    setRoute(currentRoute());
  }, []);

  useEffect(() => {
    window.addEventListener("popstate", syncRoute);
    return () => window.removeEventListener("popstate", syncRoute);
  }, [syncRoute]);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      try {
        const status = await getSetupStatus();
        if (cancelled) return;
        setSetupRequired(status.setup_required);
        const path = currentRoute();

        if (status.setup_required) {
          if (path !== "/setup") replace("/setup");
          setRoute("/setup");
          setUser(null);
          return;
        }

        try {
          const me = await getMe();
          if (cancelled) return;
          setUser(me);
          if (path === "/login" || path === "/setup" || path === "/home") {
            replace("/home");
            setRoute("/home");
          } else {
            setRoute(path);
          }
        } catch (err) {
          if (cancelled) return;
          setUser(null);
          if (err instanceof ApiException && err.status === 401) {
            const protectedPaths: Route[] = ["/home", "/files", "/library", "/settings", "/trash", "/search", "/housekeeping", "/space", "/favorites", "/connect", "/assistant", "/system"];
            if (protectedPaths.includes(path)) replace("/login");
            setRoute("/login");
          }
        }
      } finally {
        if (!cancelled) setBooting(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  const onAuthenticated = useCallback((me: User) => {
    setUser(me);
    setSetupRequired(false);
    replace("/home");
    setRoute("/home");
  }, []);

  const onLogout = useCallback(() => {
    setUser(null);
    replace("/login");
    setRoute("/login");
  }, []);

  // If the session ends while the app is open (signed out from another device, or expired),
  // go back to the login screen instead of leaving a page full of errors.
  useEffect(() => {
    if (!user) return;
    setUnauthorizedHandler(onLogout);
    return () => setUnauthorizedHandler(null);
  }, [user, onLogout]);

  let screen;
  if (booting) {
    screen = (
      <div className="app-loading" role="status" aria-label="Loading">
        <Logo size={56} animated />
      </div>
    );
  } else if (setupRequired) {
    screen = <Setup onComplete={onAuthenticated} />;
  } else if (!user) {
    screen = <Login setupRequired={setupRequired} onLoggedIn={onAuthenticated} />;
  } else {
    switch (route) {
      case "/library":
        screen = <Library onLogout={onLogout} />;
        break;
      case "/settings":
        screen = <Settings username={user.username} onLogout={onLogout} />;
        break;
      case "/trash":
        screen = <Trash onLogout={onLogout} />;
        break;
      case "/search":
        screen = <Search onLogout={onLogout} />;
        break;
      case "/housekeeping":
        screen = <Housekeeping onLogout={onLogout} />;
        break;
      case "/space":
        screen = <SpaceMap onLogout={onLogout} />;
        break;
      case "/favorites":
        screen = <Favorites onLogout={onLogout} />;
        break;
      case "/connect":
        screen = <Connect onLogout={onLogout} />;
        break;
      case "/assistant":
        screen = <Assistant onLogout={onLogout} />;
        break;
      case "/system":
        screen = <System username={user.username} onLogout={onLogout} />;
        break;
      case "/files":
        screen = <Files onLogout={onLogout} />;
        break;
      case "/home":
      default:
        screen = <Home onLogout={onLogout} />;
    }
  }

  return (
    <>
      <IntroSplash />
      {!user && !booting && <ThemeToggle theme={theme} onToggle={toggleTheme} floating />}
      <ShellContext.Provider value={{ theme, onToggleTheme: toggleTheme, username: user?.username }}>
        {screen}
      </ShellContext.Provider>
    </>
  );
}