# Reach Pocket NAS from anywhere

Out of the box, Pocket NAS answers on your home network only. This guide shows how to open your files from another place, such as work, a hotel or mobile data, and how to do it without putting your login page in front of the whole internet.

Short version: **use Tailscale.** It is private, free for personal use, needs no router changes and no domain. Read on if you want a public web address, or already run a proxy or a VPN.

## Contents

1. [How the server is reached](#how-the-server-is-reached)
2. [Option 1: Same Wi-Fi](#option-1-same-wi-fi)
3. [Option 2: Tailscale (recommended)](#option-2-tailscale-recommended)
4. [Option 3: Cloudflare Tunnel](#option-3-cloudflare-tunnel)
5. [Option 4: Your own reverse proxy with HTTPS](#option-4-your-own-reverse-proxy-with-https)
6. [Option 5: Other VPNs (WireGuard, ZeroTier)](#option-5-other-vpns-wireguard-zerotier)
7. [Not recommended: router port forwarding](#not-recommended-router-port-forwarding)
8. [Which one should I pick?](#which-one-should-i-pick)
9. [Security checklist](#security-checklist)

## How the server is reached

These are the settings that matter for remote access. They are all environment variables on the computer that runs the server. See the [Settings table in the README](../README.md#settings) for the full list.

| Variable | What it does | Default |
|---|---|---|
| `POCKET_NAS_BIND` | Address and port the server listens on | `0.0.0.0:8787` (every network interface, port 8787) |
| `POCKET_NAS_TRUST_PROXY` | Set to `1` only when a proxy or tunnel you trust sits in front. The server then uses the real client address (from `X-Forwarded-For`) for the login lockout, instead of the proxy's address. When your proxy also sends `X-Forwarded-Proto: https`, sessions get the `Secure` cookie flag | off |
| `POCKET_NAS_PUBLIC_URL` | The public web address you share, for example `https://nas.example.com`. The Connect page shows it as "Public address" | not set |

The older `HEARTH_*` and `NAS_*` names still work.

The **Connect** page (in the web app and the phone app) lists the addresses the server knows about:

- **Home Wi-Fi (LAN)**, the computer's address on your network, such as `http://192.168.1.20:8787`.
- **Hostname (mDNS)**, a `.local` name such as `http://my-mac.local:8787`.
- **Tailscale (Anywhere)**, shown only when Tailscale is installed and signed in on the computer.
- **Public address**, whatever you put in `POCKET_NAS_PUBLIC_URL`.

How you set an environment variable depends on how you start the server:

```bash
# macOS and Linux, from the server folder
POCKET_NAS_BIND=127.0.0.1:8787 POCKET_NAS_TRUST_PROXY=1 cargo run
```

```powershell
# Windows PowerShell
$env:POCKET_NAS_BIND = "127.0.0.1:8787"
$env:POCKET_NAS_TRUST_PROXY = "1"
cargo run
```

If you run the server as a service (launchd, systemd, Task Scheduler), set the variables in that service's definition instead.

---

## Option 1: Same Wi-Fi

**Choose it when** you only need the NAS at home. It is the default and needs no setup.

**Prerequisites**

- The computer running the server is on, awake, and on the same network as your phone.

**Steps**

1. Start the server as usual.
2. Open **Connect** in the web app and note the "Home Wi-Fi (LAN)" address. Or use your computer's address by hand, such as `http://192.168.1.20:8787`.
3. Enter that address in the phone app, or open it in the phone's browser.

Platform notes:

- **macOS:** if a firewall prompt appears for the server program, choose Allow.
- **Windows:** when Windows asks, allow the program on **private** networks. Without this, phones cannot reach it.
- **Linux:** if you use `ufw`, run `sudo ufw allow 8787/tcp`. Do the same on `firewalld` if that is what you use.

**Test from the phone.** Turn on Wi-Fi, make sure it is the same network as the computer, and open the LAN address in the phone's browser. You should see the sign-in page.

**Troubleshooting**

- *Page does not load.* Check that the phone is not on a "guest" Wi-Fi. Guest networks often block devices from talking to each other. Also check the computer's firewall.
- *The `.local` name does not work.* Some routers and some Android phones do not resolve `.local` names. Use the numeric LAN address instead.
- *The address changed.* Home routers can hand out a new address after a restart. Give the computer a fixed address in your router settings (often called a "DHCP reservation").
- *Server is bound to loopback.* If you set `POCKET_NAS_BIND=127.0.0.1:8787`, only the computer itself can connect. Use `0.0.0.0:8787` for LAN access.

**Security notes.** Anyone on your Wi-Fi can reach the sign-in page, so keep that network password private. Traffic is plain HTTP inside your home network. That is fine for most homes, but do not use this option on a shared or public Wi-Fi.

---

## Option 2: Tailscale (recommended)

**Choose it when** you want to reach your files from anywhere and you are the only person (or your family) who needs access. Your computer and your phone join a private network that only your own devices can see. Nothing is open to the internet and you do not touch your router.

**Prerequisites**

- A free [Tailscale](https://tailscale.com) account.
- Tailscale installed on the computer that runs Pocket NAS and on every phone or laptop that should reach it.
- Pocket NAS listening on a normal interface. The default `0.0.0.0:8787` works. If you set a custom bind, it must not be `127.0.0.1`.

**Steps**

1. **Install Tailscale on the computer.**
   - macOS: install the Tailscale app from the Mac App Store or from tailscale.com, open it and sign in.
   - Windows: install the Windows app from tailscale.com and sign in from the tray icon.
   - Linux: follow the install steps for your distribution on tailscale.com, then run `sudo tailscale up` and open the login link it prints.
2. **Install Tailscale on your phone** (iOS or Android app) and sign in with the **same account**.
3. **Restart the Pocket NAS server** so it notices Tailscale. Open **Connect**. A "Tailscale (Anywhere)" address such as `http://100.101.102.103:8787` now appears. The server finds it by asking the `tailscale` command for this computer's address, so the `tailscale` command must be available to the server process. If Connect does not show it, see Troubleshooting.
4. In the phone app, enter the Tailscale address. In a browser, open the same address.

**Test from the phone.** Turn Wi-Fi **off** so you are on mobile data. Make sure the Tailscale app shows as connected. Open the Tailscale address in the phone's browser. You should see the sign-in page. If it works on mobile data, it works from anywhere.

**Optional: HTTPS with `tailscale serve`.** The Tailscale address is plain `http://`, but the traffic between your devices is already encrypted by Tailscale, so most people stop here. If you want a proper `https://` address with a name (for example `https://my-mac.your-tailnet.ts.net`), Tailscale can provide one with `tailscale serve`. You enable HTTPS certificates once in the Tailscale admin console, then run something like:

```bash
tailscale serve --bg 8787
```

The exact command and the admin-console steps change between Tailscale releases, so follow the current [Tailscale Serve documentation](https://tailscale.com/kb/1242/tailscale-serve) rather than copying this blindly. Things to know if you use it:

- Leave `POCKET_NAS_TRUST_PROXY` **unset** unless you have confirmed that your setup sends the real client address in `X-Forwarded-For`. When unset, the login lockout treats everyone coming through `serve` as one address.
- Put the `https://` name in `POCKET_NAS_PUBLIC_URL` if you want the Connect page to show it.

**Troubleshooting**

- *Connect does not show a Tailscale address.* Tailscale must be installed **and signed in** on the computer. The server runs `tailscale ip -4`, so run that yourself in a terminal. If it prints an address, restart the Pocket NAS server from a terminal where that command works. If the command is not found (common when the server runs as a service, or on macOS where the app does not put `tailscale` on the path), you can still use the address from the Tailscale app by hand: `http://<tailscale-address>:8787`.
- *The phone cannot connect on mobile data.* Open the Tailscale app on the phone and check it is connected, and that it is the same account (or that the computer is shared to it). Both devices should appear in the Tailscale admin console as online.
- *Works on Wi-Fi but not on mobile data.* The phone is probably using the LAN address. Use the Tailscale address instead.
- *Windows only works on the home network.* Allow the program through the firewall for the **Tailscale** network profile too, or on all profiles you use.
- *Computer asleep.* If the computer sleeps, nothing can reach it. Turn off sleep while plugged in, or keep it awake.

**Security notes.**

- Only devices signed in to your Tailscale network can connect. The server is not reachable from the open internet.
- Use Tailscale's access controls if you share the network with other people, so they can only reach what they should.
- Keep Pocket NAS's own accounts and passwords. Tailscale is the front door, not a replacement for sign-in.
- The server still listens on your LAN if it is bound to `0.0.0.0`. That is fine at home. If you want it reachable only through Tailscale, bind it to the Tailscale address instead, for example `POCKET_NAS_BIND=100.101.102.103:8787`. Note that the server then starts only if Tailscale is up when it launches.

---

## Option 3: Cloudflare Tunnel

**Choose it when** you want a public `https://` address, for example to give a link to a friend who does not use Tailscale, and you do not want to open a port on your router. A small program on your computer, `cloudflared`, makes an **outbound** connection to Cloudflare, and Cloudflare forwards visitors to it.

**Prerequisites**

- A free Cloudflare account (for a named tunnel).
- A domain managed by Cloudflare (for a named tunnel). A quick tunnel needs neither an account nor a domain.
- `cloudflared` installed on the computer:
  - macOS: `brew install cloudflared`
  - Windows: `winget install --id Cloudflare.cloudflared`
  - Linux: use the package or binary for your distribution from Cloudflare's download page.

**Before you start, set the server for tunnel use.** The tunnel talks to the server from the same computer, so bind to loopback. Then nobody on your LAN can skip the tunnel, and the login lockout sees the real visitor:

```bash
POCKET_NAS_BIND=127.0.0.1:8787
POCKET_NAS_TRUST_PROXY=1
POCKET_NAS_PUBLIC_URL=https://nas.example.com   # your tunnel's address (once you know it)
```

Restart the server after changing these.

Binding to `127.0.0.1` means phones on your home Wi-Fi can no longer reach the LAN address. They use the tunnel address like everyone else (or add Tailscale as well and use a Tailscale bind).

### Quick tunnel (try it in a minute)

A quick tunnel gives you a random `https://something.trycloudflare.com` address that lasts only while the command runs. It is meant for trying things out, not for daily use.

```bash
cloudflared tunnel --url http://127.0.0.1:8787
```

Look in the output for the `https://….trycloudflare.com` address. The address changes every time you restart the command. Stop the tunnel with Ctrl+C.

### Named tunnel (a stable address on your domain)

1. Sign in and authorise your domain:
   ```bash
   cloudflared tunnel login
   ```
2. Create the tunnel and point a name at it:
   ```bash
   cloudflared tunnel create pocket-nas
   cloudflared tunnel route dns pocket-nas nas.example.com
   ```
3. Create a config file (`~/.cloudflared/config.yml` on macOS and Linux, `%USERPROFILE%\.cloudflared\config.yml` on Windows) using the tunnel ID and credentials path that `create` printed:
   ```yaml
   tunnel: pocket-nas
   credentials-file: /home/you/.cloudflared/<TUNNEL-ID>.json
   ingress:
     - hostname: nas.example.com
       service: http://127.0.0.1:8787
     - service: http_status:404
   ```
4. Run it:
   ```bash
   cloudflared tunnel run pocket-nas
   ```
   To keep it running after a restart, install it as a service with `cloudflared service install` (see Cloudflare's docs for your system).
5. Set `POCKET_NAS_PUBLIC_URL=https://nas.example.com`, set `POCKET_NAS_TRUST_PROXY=1`, and restart Pocket NAS. Cloudflare sends `X-Forwarded-Proto: https`, so sign-in cookies get the `Secure` flag.

Cloudflare may change command names and dashboard steps over time. If something here does not match, trust the current [Cloudflare Tunnel documentation](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/).

**Test from the phone.** Turn Wi-Fi off, open `https://nas.example.com` (or your `trycloudflare.com` address) in the phone's browser. You should see the sign-in page with a padlock. Then enter that address in the phone app.

**Troubleshooting**

- *Error 502 or 1033.* `cloudflared` cannot reach the server. Check that Pocket NAS is running, that the bind port matches the `service:` line (`127.0.0.1:8787`), and that `cloudflared` is running.
- *Everyone gets locked out together.* `POCKET_NAS_TRUST_PROXY=1` is not set, so the server sees every visitor as the tunnel. Set it and restart.
- *Large uploads fail.* See the caveats below.
- *Video does not seek or stutters.* Try Tailscale for video, or see the caveats.

**Caveats**

- **It exposes your login page to the internet.** Anyone who knows the address can try to sign in. The login lockout slows guessing, but use a long, unique password.
- **Upload size limits may apply.** Cloudflare's free plan has a cap on the size of a single request body. Phone backup and large uploads send big requests, so they may be refused or fail. Check Cloudflare's current limits for your plan before relying on it for big files.
- **Video streaming terms may apply.** Cloudflare's terms of service have restrictions on serving large amounts of non-web content, particularly video, through their free proxy. Read their current terms before streaming your video library this way. Tailscale does not have this problem.
- Everything you transfer passes through Cloudflare's network.

**Security notes**

- **Add Cloudflare Access as an extra login layer.** In the Cloudflare Zero Trust dashboard, create an Access application for `nas.example.com` with a rule that only allows your email address (for example with a one-time code sent to it). Visitors then have to pass Cloudflare's check before they ever see the Pocket NAS sign-in page.
- Cloudflare Access works well in a browser. A mobile app may not be able to complete the Access sign-in screen. If the phone app cannot connect while Access is on, use Tailscale on the phone instead, and keep the tunnel for browsers. Cloudflare also offers service tokens for apps, which is more advanced; check their docs.
- Public share and upload links created in Pocket NAS work for anyone who has the link, and they will be reachable from the internet through the tunnel. Only create the ones you mean to.
- Keep `cloudflared` updated.

---

## Option 4: Your own reverse proxy with HTTPS

**Choose it when** you already run a web server such as Caddy or nginx on your own machine or a small server, and you have a domain name.

Be aware that this option normally needs a port open on the machine that runs the proxy (443). If that machine sits behind your home router, you would be forwarding a port. See [Not recommended: router port forwarding](#not-recommended-router-port-forwarding). It is a good fit when the proxy is on a small cloud server and reaches your computer over Tailscale or WireGuard, or when you understand that trade-off.

**Prerequisites**

- A domain name with a DNS record pointing at the proxy machine.
- Caddy or nginx installed on the proxy machine.
- Pocket NAS bound to an address the proxy can reach. Same computer: `POCKET_NAS_BIND=127.0.0.1:8787`. Different computer: use a private address such as its Tailscale address, never a public one.
- `POCKET_NAS_TRUST_PROXY=1`, and `POCKET_NAS_PUBLIC_URL=https://nas.example.com`.

The proxy must pass `X-Forwarded-For` and `X-Forwarded-Proto`. The server reads the **last** `X-Forwarded-For` entry (the one your proxy added) as the client address, so the proxy must be the only thing between the internet and the server.

**Large files and long streams.** Uploads from the app arrive in chunks, but backups and some uploads still send large request bodies. Videos stream for a long time. Remove or raise the proxy's body-size limit, avoid buffering whole bodies, and use long timeouts.

### Caddy

Caddy gets and renews HTTPS certificates for you and has no body size limit by default.

```caddyfile
nas.example.com {
    reverse_proxy 127.0.0.1:8787 {
        # Send bytes straight through instead of buffering them.
        flush_interval -1
    }
}
```

Caddy sets `X-Forwarded-For` and `X-Forwarded-Proto` for you. Reload with `caddy reload --config /etc/caddy/Caddyfile` (or the path you use).

### nginx

Get a certificate first, for example with `certbot`. Then:

```nginx
server {
    listen 443 ssl http2;
    server_name nas.example.com;

    ssl_certificate     /etc/letsencrypt/live/nas.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/nas.example.com/privkey.pem;

    # Uploads: no size cap, and do not hold the whole body in memory or on disk first.
    client_max_body_size 0;
    proxy_request_buffering off;

    # Streams and downloads: send bytes as they arrive.
    proxy_buffering off;

    # Long uploads and long videos.
    proxy_read_timeout 3600s;
    proxy_send_timeout 3600s;
    send_timeout 3600s;

    location / {
        proxy_pass http://127.0.0.1:8787;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}

server {
    listen 80;
    server_name nas.example.com;
    return 301 https://$host$request_uri;
}
```

Test the config with `sudo nginx -t`, then reload with `sudo nginx -s reload`. On macOS with Homebrew, the config usually lives under `/opt/homebrew/etc/nginx/`. On Windows, use the folder where you unpacked nginx.

**Test from the phone.** On mobile data, open `https://nas.example.com`. You should see a padlock and the sign-in page. Then enter that address in the phone app. Wrong-password attempts from your phone should lock out your phone only, not everyone. If everyone is locked out together, `POCKET_NAS_TRUST_PROXY=1` is missing.

**Troubleshooting**

- *502 Bad Gateway.* The proxy cannot reach `POCKET_NAS_BIND`. Check the address and port, and whether the server is running.
- *Uploads stop part-way or fail with 413.* Raise or remove the body size limit (`client_max_body_size 0;` in nginx).
- *Video stops after a minute or so.* Raise the proxy's read timeout, and turn off response buffering.
- *Sign-in works but you are signed out again.* Check that `X-Forwarded-Proto` is set to `https` and that `POCKET_NAS_TRUST_PROXY=1` is on, so the cookie is marked `Secure` and matches your HTTPS address.
- *Certificate errors.* Check the DNS record and that port 80 or 443 is reachable for the certificate challenge.

**Security notes**

- Redirect HTTP to HTTPS and never serve sign-in over plain HTTP on the internet.
- Add rate limiting or an authentication layer at the proxy if you can (for example HTTP basic auth or an identity-aware proxy in front). It is cheap protection for the login page.
- Do not let anything reach the server's port except the proxy. `127.0.0.1` binding, or a firewall rule, does that.
- Keep the proxy and its certificates up to date.

---

## Option 5: Other VPNs (WireGuard, ZeroTier)

**Choose it when** you already run one of these, or you prefer something self-hosted. They work like Tailscale: your phone and computer join a private network and use its addresses. Nothing about Pocket NAS changes.

**Prerequisites and steps**

1. Set up the VPN so the computer and the phone are on it.
   - **WireGuard:** you need a place for the two ends to meet. Commonly the computer runs a WireGuard server and the phone connects to it, which needs a public address or a port forward for that VPN port. See the note below.
   - **ZeroTier:** create a network at zerotier.com, install ZeroTier on the computer and the phone, join both to the network, and approve them in the ZeroTier dashboard. No router changes are usually needed.
2. Find the computer's address **on the VPN** (a WireGuard address like `10.0.0.1`, or the address ZeroTier assigns).
3. Make sure the server listens on it. The default `0.0.0.0:8787` already does. If you set a custom bind, include the VPN address or use `0.0.0.0`.
4. In the phone app, enter `http://<vpn-address>:8787`.

**Test from the phone.** Turn Wi-Fi off, connect the VPN on the phone, and open `http://<vpn-address>:8787` in the browser.

**Troubleshooting**

- *Connected but no page.* Check the computer's firewall allows port 8787 from the VPN network. On Windows, allow the program for the network profile the VPN adapter uses.
- *Cannot connect to the VPN.* Check the VPN's own logs and that the devices show as online in its dashboard.
- *Connect page does not list the VPN address.* Only Tailscale is detected automatically. Use the address by hand.

**Security notes.** WireGuard needs one UDP port reachable from the internet on the machine that acts as the VPN server. That is much safer than exposing the NAS (WireGuard stays silent to anyone without a valid key), but it is still a port on your router. If you do not want that, use Tailscale or ZeroTier, which connect outward.

---

## Not recommended: router port forwarding

Forwarding port 8787 on your home router puts the login page on the open internet over plain HTTP, where scanners find it within hours, and your password and files cross the internet unencrypted. Every option above reaches the same goal without that risk, so please use one of them.

---

## Which one should I pick?

| Option | Private? | Needs a domain? | Good for video? | Effort |
|---|---|---|---|---|
| Same Wi-Fi | Yes, home network only | No | Yes | None |
| Tailscale | Yes, only your devices | No | Yes | Low: two app installs |
| Cloudflare Tunnel | No, public address (add Cloudflare Access to restrict) | Named tunnel: yes. Quick tunnel: no | Maybe: check Cloudflare's terms and limits | Medium |
| Own reverse proxy (Caddy or nginx) | No, public address | Yes | Yes, with the timeouts above | Medium to high |
| WireGuard or ZeroTier | Yes, only your devices | No | Yes | Medium (ZeroTier) to high (WireGuard) |
| Router port forwarding | No, and unencrypted | No | Not worth it | Not recommended |

If you are unsure, pick **Tailscale**. Add a Cloudflare Tunnel later only if you need to share a link with people who are not on your network.

## Security checklist

Before you leave home with the NAS reachable from the internet, tick these off:

- [ ] I picked Tailscale, another VPN, or a tunnel or proxy with HTTPS. I did **not** forward a router port.
- [ ] My Pocket NAS password is long and unique, and every account has one.
- [ ] If a tunnel or proxy is in front: `POCKET_NAS_TRUST_PROXY=1` is set, and the proxy is the **only** thing that can reach the server (`POCKET_NAS_BIND=127.0.0.1:8787`, or a firewall).
- [ ] I did **not** set `POCKET_NAS_TRUST_PROXY=1` without a proxy in front. Otherwise a visitor could fake their address in `X-Forwarded-For`.
- [ ] Public addresses use `https://`, and `POCKET_NAS_PUBLIC_URL` matches it.
- [ ] For public addresses, I added another layer: Cloudflare Access, proxy authentication, or limited by network.
- [ ] I looked at **Settings → Devices** and signed out devices I do not recognise.
- [ ] I reviewed public share and upload links and revoked the ones I no longer need.
- [ ] The computer, the OS, `cloudflared`, Tailscale, and the proxy are up to date.
- [ ] I tested from the phone on mobile data, not only on Wi-Fi.
