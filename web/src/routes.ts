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
  | "/space"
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
  "/space",
  "/favorites",
  "/connect",
  "/assistant",
  "/system",
];

export function readRoute(pathname: string): Route {
  return ROUTES.find((r) => r === pathname) ?? "/home";
}

/** The intro plays only on the app entry routes. Anything else (public share or upload link pages) never gets it. */
export function isIntroRoute(pathname: string): boolean {
  return pathname === "/" || ROUTES.some((r) => r === pathname);
}
