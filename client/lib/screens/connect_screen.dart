import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/group_card.dart';
import '../widgets/motion.dart';
import 'connect_wizard_screen.dart';

/// Shows the addresses other devices can use to reach this server, with copy buttons.
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.api, this.copyText});

  final PocketNasApi api;

  /// Replaces the system clipboard in tests.
  final Future<void> Function(String text)? copyText;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  ConnectInfo? _info;
  SystemInfo? _system;
  String? _error;
  final Set<String> _copied = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _error = null;
        _info = null;
      });
    }
    // Connection details are the point of this page; version info is a best-effort extra.
    widget.api.systemInfo().then((s) {
      if (mounted) setState(() => _system = s);
    }, onError: (Object _) {});
    try {
      final info = await widget.api.connectInfo();
      if (!mounted) return;
      setState(() => _info = info);
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _info = null;
        _error = e.message;
      });
    }
  }

  Future<void> _copy(String text) async {
    try {
      final copy =
          widget.copyText ?? (t) => Clipboard.setData(ClipboardData(text: t));
      await copy(text);
      if (!mounted) return;
      setState(() => _copied.add(text));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Copied address.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not copy to clipboard.')),
      );
    }
  }

  Future<void> _openWizard() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) =>
          ConnectWizardScreen(api: widget.api, copyText: widget.copyText),
    ));
    if (mounted) _load();
  }

  /// The big entry point to the guided "Connect from anywhere" flow.
  Widget _wizardButton(PocketNasPalette palette) {
    return Pressable(
      onTap: _openWizard,
      borderRadius: PocketNasRadius.lg,
      child: Semantics(
        button: true,
        label: 'Connect from anywhere',
        child: ExcludeSemantics(
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: palette.accentGradient,
              borderRadius: BorderRadius.circular(PocketNasRadius.lg),
              boxShadow: palette.shadow,
            ),
            child: Row(
              children: [
                Icon(Icons.travel_explore_rounded,
                    color: palette.onAccent, size: 30),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Connect from anywhere',
                          style: TextStyle(
                              color: palette.onAccent,
                              fontWeight: FontWeight.w800,
                              fontSize: 17)),
                      const SizedBox(height: 2),
                      Text('A few simple steps. We will guide you.',
                          style: TextStyle(
                              color: palette.onAccent, fontSize: 13)),
                    ],
                  ),
                ),
                Icon(Icons.arrow_forward_rounded, color: palette.onAccent),
              ],
            ),
          ),
        ),
      ),
    );
  }

  IconData _iconFor(String kind) {
    switch (kind) {
      case 'local':
        return Icons.computer_outlined;
      case 'tailscale':
        return Icons.shield_outlined;
      case 'mdns':
        return Icons.dns_outlined;
      case 'public':
        return Icons.public_rounded;
      default:
        return Icons.smartphone_outlined;
    }
  }

  /// A pill with an icon as well as text, so status never relies on colour.
  Widget _statusChip(
      PocketNasPalette palette, String label, Color color, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          // Flexible so a long label wraps instead of overflowing the tile.
          Flexible(
            child: Text(label,
                style: TextStyle(
                    color: color, fontSize: 12, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  /// A value on a raised strip with a copy button (tooltip names what copies).
  Widget _copyableRow(PocketNasPalette palette, String value, String tooltip) {
    final copied = _copied.contains(value);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
      decoration: BoxDecoration(
        color: palette.raised,
        borderRadius: BorderRadius.circular(PocketNasRadius.sm),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(value, style: const TextStyle(fontSize: 13)),
          ),
          IconButton(
            tooltip: tooltip,
            visualDensity: VisualDensity.compact,
            onPressed: () => _copy(value),
            icon: Icon(copied ? Icons.check_rounded : Icons.copy_rounded,
                size: 18),
          ),
        ],
      ),
    );
  }

  Widget _leadingTile(PocketNasPalette palette, IconData icon) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
          color: palette.accentSoft, borderRadius: BorderRadius.circular(12)),
      child: Icon(icon, color: palette.accent, size: 22),
    );
  }

  Widget _detail(PocketNasPalette palette, List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _noteText(PocketNasPalette palette, String text) =>
      Text(text, style: TextStyle(color: palette.muted, fontSize: 13));

  Widget _tailscaleTile(PocketNasPalette palette, ConnectInfo info) {
    final ts = info.tailscale;
    final address = (ts.url != null && ts.url!.isNotEmpty)
        ? ts.url
        : (ts.ip != null && ts.ip!.isNotEmpty)
            ? 'http://${ts.ip}:${info.port}'
            : null;
    final (label, color, icon) = address != null
        ? ('Ready', palette.success, Icons.check_circle_outline)
        : ts.installed
            ? ('Installed, not connected', palette.accent, Icons.info_outline)
            : ('Not installed', palette.muted, Icons.remove_circle_outline);
    return ExpansionTile(
      leading: _leadingTile(palette, Icons.shield_outlined),
      title: const Text('Tailscale',
          style: TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          _statusChip(palette, label, color, icon),
          _statusChip(
              palette, 'Recommended', palette.accent, Icons.star_outline),
        ],
      ),
      children: [
        _detail(palette, [
          if (address != null)
            _copyableRow(palette, address, 'Copy Tailscale address')
          else
            _noteText(
                palette,
                ts.installed
                    ? 'Tailscale is installed on this computer but not signed in yet, so it has no address yet.'
                    : 'Tailscale is not installed on this computer yet.'),
          const SizedBox(height: 10),
          _noteText(palette,
              '1. Install Tailscale on this computer and on your phone.'),
          _noteText(palette, '2. Sign in to the same account on both devices.'),
          _noteText(palette,
              '3. Enter the address in this app on your phone (the Tailscale address above).'),
        ]),
      ],
    );
  }

  Widget _cloudflareTile(PocketNasPalette palette, ConnectInfo info) {
    final publicUrl = (info.publicUrl != null && info.publicUrl!.isNotEmpty)
        ? info.publicUrl
        : null;
    final (label, color, icon) = publicUrl != null
        ? ('Public URL set', palette.success, Icons.check_circle_outline)
        : info.cloudflared.installed
            ? ('Installed', palette.accent, Icons.info_outline)
            : ('Not installed', palette.muted, Icons.remove_circle_outline);
    final command = 'cloudflared tunnel --url http://127.0.0.1:${info.port}';
    return ExpansionTile(
      leading: _leadingTile(palette, Icons.public_rounded),
      title: const Text('Cloudflare Tunnel',
          style: TextStyle(fontWeight: FontWeight.w700)),
      subtitle: _statusChip(palette, label, color, icon),
      children: [
        _detail(palette, [
          _noteText(palette,
              'Reach Pocket NAS over a public HTTPS address with a Cloudflare Tunnel.'),
          if (publicUrl != null) ...[
            const SizedBox(height: 8),
            _copyableRow(palette, publicUrl, 'Copy public URL'),
          ],
          const SizedBox(height: 10),
          _noteText(palette, 'Run this on the computer hosting Pocket NAS:'),
          const SizedBox(height: 6),
          _copyableRow(palette, command, 'Copy cloudflared command'),
          const SizedBox(height: 8),
          _noteText(palette,
              'This exposes the login page to the internet, so anyone can try to sign in. Behind a tunnel or proxy, Pocket NAS needs POCKET_NAS_TRUST_PROXY=1 set (it is currently ${info.trustProxy ? 'on' : 'off'}).'),
        ]),
      ],
    );
  }

  Widget _reverseProxyTile(PocketNasPalette palette, ConnectInfo info) {
    final example = 'nas.example.com { reverse_proxy 127.0.0.1:${info.port} }';
    return ExpansionTile(
      leading: _leadingTile(palette, Icons.lock_outlined),
      title: const Text('Own reverse proxy / HTTPS',
          style: TextStyle(fontWeight: FontWeight.w700)),
      subtitle: _statusChip(
          palette, 'Manual setup', palette.muted, Icons.settings_outlined),
      children: [
        _detail(palette, [
          _noteText(palette,
              'Put your own HTTPS reverse proxy in front of Pocket NAS. With Caddy, a one-liner like this is enough:'),
          const SizedBox(height: 6),
          _copyableRow(palette, example, 'Copy Caddy example'),
          const SizedBox(height: 8),
          _noteText(palette,
              'Replace nas.example.com with your domain, and set POCKET_NAS_TRUST_PROXY=1 on the server when a proxy sits in front of it.'),
        ]),
      ],
    );
  }

  Widget _otherVpnTile(PocketNasPalette palette, ConnectInfo info) {
    return ExpansionTile(
      leading: _leadingTile(palette, Icons.vpn_key_outlined),
      title: const Text('Other VPNs',
          style: TextStyle(fontWeight: FontWeight.w700)),
      subtitle: _statusChip(
          palette, 'Manual setup', palette.muted, Icons.settings_outlined),
      children: [
        _detail(palette, [
          _noteText(palette,
              'With WireGuard or ZeroTier, turn on the VPN on your phone, then use the VPN IP of this computer and port ${info.port} in this app.'),
        ]),
      ],
    );
  }

  Widget _remoteSection(PocketNasPalette palette, ConnectInfo info) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text('Reach it from anywhere',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        _noteText(
            palette, 'Ways to reach Pocket NAS when you are away from home.'),
        const SizedBox(height: 10),
        if (info.remoteWarnings.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: palette.dangerSoft,
              borderRadius: BorderRadius.circular(PocketNasRadius.lg),
              border: Border.all(color: palette.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, color: palette.danger),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Remote access warnings',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final warning in info.remoteWarnings)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(warning,
                        style: TextStyle(color: palette.text, fontSize: 13)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        GroupCard(
          children: [
            _tailscaleTile(palette, info),
            _cloudflareTile(palette, info),
            _reverseProxyTile(palette, info),
            _otherVpnTile(palette, info),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final info = _info;
    final system = _system;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Connect'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ContentFrame(selectable: true, child: info == null
          ? ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                _wizardButton(palette),
                const SizedBox(height: 16),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(_error!,
                              style: TextStyle(color: palette.danger)),
                        ),
                        TextButton(
                            onPressed: _load, child: const Text('Retry')),
                      ],
                    ),
                  )
                else
                  for (var i = 0; i < 3; i++)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: Skeleton(height: 64, radius: PocketNasRadius.md),
                    ),
                Text(
                  'Enter any address below inside the Pocket NAS app on another device.',
                  style: TextStyle(color: palette.muted),
                ),
              ],
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                _wizardButton(palette),
                const SizedBox(height: 16),
                Text(
                  'Enter any address below inside the Pocket NAS app on another device.',
                  style: TextStyle(color: palette.muted),
                ),
                const SizedBox(height: 16),
                Text('Device pairing',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 10),
                GroupCard(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Primary address',
                              style: TextStyle(
                                  color: palette.muted, fontSize: 13)),
                          const SizedBox(height: 4),
                          SelectableText(
                            info.primaryUrl,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 17),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            [
                              if (info.hostname.isNotEmpty)
                                'Hostname: ${info.hostname}',
                              if (info.mdns.isNotEmpty) info.mdns,
                              'Port ${info.port}',
                              if (system?.version.isNotEmpty ?? false)
                                'Server ${system!.version}',
                            ].join(' · '),
                            style:
                                TextStyle(color: palette.muted, fontSize: 13),
                          ),
                          const SizedBox(height: 10),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              onPressed: () => _copy(info.primaryUrl),
                              icon: const Icon(Icons.copy_rounded, size: 16),
                              label: Text(_copied.contains(info.primaryUrl)
                                  ? 'Copied!'
                                  : 'Copy URL'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (info.urls.isNotEmpty)
                  GroupCard(
                    children: [
                      for (final u in info.urls)
                        GroupRow(
                          icon: _iconFor(u.kind),
                          title: u.label,
                          subtitle: u.url,
                          subtitleMaxLines: null,
                          trailing: TextButton(
                            onPressed: () => _copy(u.url),
                            child: Text(
                                _copied.contains(u.url) ? 'Copied' : 'Copy'),
                          ),
                        ),
                    ],
                  ),
                if (info.webdav.enabled && info.webdav.url.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('WebDAV', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 10),
                  GroupCard(
                    children: [
                      GroupRow(
                        icon: Icons.folder_open_outlined,
                        title: 'WebDAV address',
                        subtitle: info.webdav.url,
                        subtitleMaxLines: null,
                        trailing: TextButton(
                          onPressed: () => _copy(info.webdav.url),
                          child: Text(_copied.contains(info.webdav.url)
                              ? 'Copied'
                              : 'Copy'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Point another app’s WebDAV client at this address to browse shares.',
                    style: TextStyle(color: palette.muted, fontSize: 13),
                  ),
                ],
                const SizedBox(height: 16),
                GroupCard(
                  children: [
                    ExpansionTile(
                      leading: _leadingTile(palette, Icons.tune_rounded),
                      title: const Text('Advanced',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: _noteText(palette,
                          'Manual ways to reach it from anywhere'),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                          child: _remoteSection(palette, info),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            )),
    );
  }
}
