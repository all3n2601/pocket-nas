export type Route = "/setup" | "/login" | "/home" | "/files" | "/library" | "/settings" | "/trash" | "/search";

const ROUTES: readonly Route[] = ["/setup", "/login", "/home", "/files", "/library", "/settings", "/trash", "/search"];

export function readRoute(pathname: string): Route {
  return ROUTES.find((r) => r === pathname) ?? "/home";
}
