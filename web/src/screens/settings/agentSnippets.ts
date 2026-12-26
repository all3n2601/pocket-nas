/** Ready-to-paste settings for connecting an AI agent to this server's `/mcp` endpoint. */

const SAFE_SHELL = /^[A-Za-z0-9_@%+=:,./-]+$/;

/** One shell word. Safe text stays bare, anything else goes inside single quotes. */
export function shellArg(value: string): string {
  return SAFE_SHELL.test(value) ? value : `'${value.replace(/'/g, `'\\''`)}'`;
}

/** The address an agent should use: this server's own address plus `/mcp`. */
export function defaultEndpoint(origin: string): string {
  return `${origin.replace(/\/+$/, "")}/mcp`;
}

export function claudeCodeCommand(url: string, token: string): string {
  return `claude mcp add --transport http pocket-nas ${shellArg(url)} --header "Authorization: Bearer ${token}"`;
}

/**
 * `claude_desktop_config.json` entry. Claude Desktop starts local programs, so the small
 * `mcp-remote` bridge connects it to the HTTP endpoint. The header sits in `env` so the space in
 * "Bearer <token>" cannot be split by an argument parser.
 */
export function claudeDesktopConfig(url: string, token: string): string {
  const args = ["-y", "mcp-remote", url, "--header", "Authorization:${POCKET_NAS_AUTH}", "--no-oauth"];
  if (url.startsWith("http://")) args.push("--allow-http");
  return JSON.stringify(
    { mcpServers: { "pocket-nas": { command: "npx", args, env: { POCKET_NAS_AUTH: `Bearer ${token}` } } } },
    null,
    2,
  );
}

/** True for an address an agent can use at all: http(s) with a host. */
export function isEndpointUrl(value: string): boolean {
  try {
    const url = new URL(value);
    return (url.protocol === "http:" || url.protocol === "https:") && url.hostname !== "";
  } catch {
    return false;
  }
}
