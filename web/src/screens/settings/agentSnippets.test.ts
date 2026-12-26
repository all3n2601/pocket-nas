import { describe, expect, it } from "vitest";
import { claudeCodeCommand, claudeDesktopConfig, defaultEndpoint, isEndpointUrl, shellArg } from "./agentSnippets";

const token = "pnmcp_" + "ab".repeat(32);

describe("agent snippets", () => {
  it("builds the endpoint from the page origin", () => {
    expect(defaultEndpoint("http://192.168.1.20:8787")).toBe("http://192.168.1.20:8787/mcp");
    expect(defaultEndpoint("https://nas.tail1234.ts.net/")).toBe("https://nas.tail1234.ts.net/mcp");
  });

  it("writes the Claude Code command with the bearer header", () => {
    expect(claudeCodeCommand("https://nas.example.ts.net/mcp", token)).toBe(
      `claude mcp add --transport http pocket-nas https://nas.example.ts.net/mcp --header "Authorization: Bearer ${token}"`,
    );
  });

  it("quotes an address that the shell would otherwise split or run", () => {
    expect(shellArg("http://nas:8787/mcp")).toBe("http://nas:8787/mcp");
    expect(shellArg("http://x/mcp?a=1&b=2")).toBe("'http://x/mcp?a=1&b=2'");
    expect(shellArg("http://x/$(rm -rf ~)")).toBe("'http://x/$(rm -rf ~)'");
    expect(shellArg("a'b")).toBe(`'a'\\''b'`);
  });

  it("writes valid Claude Desktop JSON with the token in env, not in the arguments", () => {
    const config = JSON.parse(claudeDesktopConfig("https://nas.example.ts.net/mcp", token));
    const server = config.mcpServers["pocket-nas"];
    expect(server.command).toBe("npx");
    expect(server.args).toEqual(["-y", "mcp-remote", "https://nas.example.ts.net/mcp", "--header", "Authorization:${POCKET_NAS_AUTH}", "--no-oauth"]);
    expect(server.env).toEqual({ POCKET_NAS_AUTH: `Bearer ${token}` });
    expect(JSON.stringify(server.args)).not.toContain(token);
  });

  it("allows plain http only with an explicit flag for the bridge", () => {
    const http = JSON.parse(claudeDesktopConfig("http://192.168.1.20:8787/mcp", token));
    expect(http.mcpServers["pocket-nas"].args).toContain("--allow-http");
    const https = JSON.parse(claudeDesktopConfig("https://nas.example.ts.net/mcp", token));
    expect(https.mcpServers["pocket-nas"].args).not.toContain("--allow-http");
  });

  it("accepts only http and https addresses", () => {
    expect(isEndpointUrl("http://192.168.1.20:8787/mcp")).toBe(true);
    expect(isEndpointUrl("https://nas.example.ts.net/mcp")).toBe(true);
    for (const bad of ["", "nas", "javascript:alert(1)", "ftp://nas/mcp", "http://"]) expect(isEndpointUrl(bad)).toBe(false);
  });
});
