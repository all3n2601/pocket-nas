# Security Policy

Pocket NAS holds people's personal files, so we take security reports seriously. Thank you for helping keep users safe.

## Supported versions

Pocket NAS is early-stage and has no tagged releases yet. Security fixes land on `main`. Please test against the latest `main` before you report.

| Version | Supported |
|---|---|
| `main` (latest) | ✅ |
| Anything older | ❌ |

## Reporting a vulnerability

**Please do not open a public issue, pull request or discussion for a security problem.**

Report it privately through GitHub:

1. Go to the [Security tab](https://github.com/all3n2601/pocket-nas/security) of the repository.
2. Choose **Report a vulnerability**.
3. Describe the problem using the checklist below.

If that option is not available for you, open a public issue that says only "I need a private way to report a security problem", with no details, and a maintainer will arrange one.

### What to include

- What the problem is and what an attacker could do with it.
- Which part is affected: server, web UI, phone or Mac app.
- The exact steps to reproduce it, or a proof of concept.
- The commit or version you tested, and your operating system.
- Whether you need the fix kept private until a date you name.

Do not include real personal files, passwords or tokens in your report.

### What happens next

| When | What you can expect |
|---|---|
| Within 7 days | We confirm that we received your report |
| Within 14 days | We tell you whether we accept it as a vulnerability and what we plan to do |
| After that | We work on a fix and keep you updated. We aim to fix serious problems within 90 days |
| On release | We publish a GitHub security advisory and credit you, unless you prefer to stay anonymous |

This is a volunteer project, so these times are goals, not promises. We will always reply.

## Scope

Examples of problems we want to hear about:

- Reading, writing or deleting files outside a share (path traversal, symlink or junction escapes, bypassing the path jail).
- Getting past sign-in, the login lockout, share-link passwords or upload-link limits.
- Reading another user's session, tokens or files, or raising your own permissions.
- Leaking assistant API keys, session tokens or other secrets to clients, logs or errors.
- Agent access (`/mcp`): reaching it while it is off, using an agent token outside the shares or access level it was given, using an agent token on the normal API (or the reverse), getting past the `Origin` check, escaping the path jail through a tool, or any way to delete files permanently through it. A file that contains instructions aimed at an AI agent is expected and is not a vulnerability in itself. See [docs/mcp.md](docs/mcp.md).
- Cross-site scripting, request forgery or injection in the web UI or the API.
- Running commands or reading arbitrary local files through video conversion (`ffmpeg`) or any other feature.
- Unsafe storage of tokens or credentials in the phone or Mac app.

Out of scope:

- Problems that need an attacker to already control the computer that runs the server, or a signed-in administrator's account.
- Exposing the server to the internet by forwarding a router port. The docs advise against this. See [docs/remote-access.md](docs/remote-access.md).
- Missing rate limits or hardening on features that are documented as local-network only, without a concrete attack.
- Denial of service by sending huge amounts of traffic.
- Reports from automated scanners with no demonstrated impact.
- Vulnerabilities in third-party services you connect, such as an assistant provider, Tailscale or Cloudflare. Report those to the vendor.

## Safe harbour

If you act in good faith, test only on your own installation, avoid privacy harm to others, and give us reasonable time to fix the problem before you share it, we will not take legal action against you and we will work with you to resolve it.

## Keeping your own install safe

- Keep the server on your home network, or reach it with a private network such as Tailscale. See [docs/remote-access.md](docs/remote-access.md).
- Do not forward a port on your router.
- Use a strong password for every account, and sign out devices you no longer use (Settings → Devices).
- Update to the latest `main` regularly.
- Never share your assistant API key, and remove it from the Assistant page if you stop using it.
