export type Route = "/setup" | "/login" | "/home" | "/files" | "/library" | "/settings";

const ROUTES: readonly Route[] = ["/setup", "/login", "/home", "/files", "/library", "/settings"];

export function readRoute(pathname: string): Route {
  return ROUTES.find((r) => r === pathname) ?? "/home";
}
