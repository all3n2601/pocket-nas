export type Route = "/setup" | "/login" | "/home" | "/files" | "/library" | "/settings" | "/trash";

const ROUTES: readonly Route[] = ["/setup", "/login", "/home", "/files", "/library", "/settings", "/trash"];

export function readRoute(pathname: string): Route {
  return ROUTES.find((r) => r === pathname) ?? "/home";
}
