import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/group_card.dart';
import '../widgets/motion.dart';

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

  IconData _iconFor(String kind) {
    switch (kind) {
      case 'local':
        return Icons.computer_outlined;
      case 'tailscale':
        return Icons.shield_outlined;
      case 'mdns':
        return Icons.dns_outlined;
      default:
        return Icons.smartphone_outlined;
    }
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
      body: info == null
          ? ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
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
                if (info.tailscale.url != null &&
                    info.tailscale.url!.isNotEmpty &&
                    !info.urls.any((u) => u.url == info.tailscale.url)) ...[
                  const SizedBox(height: 16),
                  Text('Tailscale',
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 10),
                  GroupCard(
                    children: [
                      GroupRow(
                        icon: Icons.shield_outlined,
                        title: 'Tailscale (Anywhere)',
                        subtitle: info.tailscale.url!,
                        subtitleMaxLines: null,
                        trailing: TextButton(
                          onPressed: () => _copy(info.tailscale.url!),
                          child: const Text('Copy'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }
}
