export type Route =
  | "/setup"
  | "/login"
  | "/home"
  | "/files"
  | "/library"
  | "/settings"
  | "/trash"
  | "/search"
  | "/housekeeping"
  | "/favorites"
  | "/connect"
  | "/assistant"
  | "/system";

const ROUTES: readonly Route[] = [
  "/setup",
  "/login",
  "/home",
  "/files",
  "/library",
  "/settings",
  "/trash",
  "/search",
  "/housekeeping",
  "/favorites",
  "/connect",
  "/assistant",
  "/system",
];

export function readRoute(pathname: string): Route {
  return ROUTES.find((r) => r === pathname) ?? "/home";
}
