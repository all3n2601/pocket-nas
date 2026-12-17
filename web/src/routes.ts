export type Route = "/setup" | "/login" | "/home" | "/files" | "/library" | "/settings" | "/trash" | "/search" | "/housekeeping";

const ROUTES: readonly Route[] = ["/setup", "/login", "/home", "/files", "/library", "/settings", "/trash", "/search", "/housekeeping"];

export function readRoute(pathname: string): Route {
  return ROUTES.find((r) => r === pathname) ?? "/home";
}
