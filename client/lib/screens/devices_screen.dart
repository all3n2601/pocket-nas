import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/format.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/group_card.dart';
import '../widgets/motion.dart';
import 'home_screen.dart' show formatBytes;

final _phoneName = RegExp('iphone|ipad|android|pixel|phone|tablet', caseSensitive: false);

class DevicesSection extends StatefulWidget {
  const DevicesSection({super.key, required this.api, required this.active});

  final PocketNasApi api;

  /// True while this tab is showing; the lists reload each time it becomes true.
  final bool active;

  @override
  State<DevicesSection> createState() => DevicesSectionState();
}

class DevicesSectionState extends State<DevicesSection> {
  List<SessionInfo>? _sessions;
  List<BackupDevice>? _backups;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(DevicesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) {
      _load();
    }
  }

  /// Reloads sessions and phone backups (used by the Settings pull-to-refresh).
  Future<void> reload() => _load();

  Future<void> _load() async {
    try {
      final sessions = await widget.api.listSessions();
      final backups = await widget.api.listBackupDevices();
      if (!mounted) return;
      setState(() {
        _sessions = sessions;
        _backups = backups;
        _error = null;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sessions ??= [];
        _backups ??= [];
        _error = e.message;
      });
    }
  }

  void _say(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _signOut(SessionInfo session) async {
    final ok = await confirmAction(
      context,
      title: 'Sign out device',
      message: 'Sign out “${session.deviceName}”? It will need to sign in again.',
      confirmLabel: 'Sign out',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.revokeSession(session.id);
      await _load();
    } on PocketNasApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOutOthers() async {
    final ok = await confirmAction(
      context,
      title: 'Sign out all other devices?',
      message: 'Every other device will need to sign in again. This device stays signed in.',
      confirmLabel: 'Sign out all',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final count = await widget.api.revokeOtherSessions();
      if (mounted) _say('Signed out $count other ${count == 1 ? 'device' : 'devices'}.');
      await _load();
    } on PocketNasApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final sessions = _sessions;
    final others = sessions?.where((s) => !s.current).length ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, style: TextStyle(color: palette.danger)),
            ),
          Text('Signed in', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          if (sessions == null)
            const _SkeletonCard()
          else
            GroupCard(
              children: [
                for (final s in sessions)
                  GroupRow(
                    icon: _phoneName.hasMatch(s.deviceName) ? Icons.smartphone : Icons.computer_outlined,
                    title: s.deviceName,
                    subtitle: '${s.ip.isEmpty ? '' : '${s.ip} · '}${s.current ? 'Active now' : 'Last seen ${timeAgo(s.lastSeenAt)}'}',
                    trailing: s.current
                        ? StatusChip(label: 'This device', color: palette.success)
                        : Tooltip(
                            message: 'Sign out ${s.deviceName}',
                            child: TextButton(
                              onPressed: _busy ? null : () => _signOut(s),
                              style: TextButton.styleFrom(foregroundColor: palette.danger),
                              child: const Text('Sign out'),
                            ),
                          ),
                  ),
              ],
            ),
          if (others > 0)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: OutlinedButton(
                onPressed: _busy ? null : _signOutOthers,
                child: const Text('Sign out all other devices'),
              ),
            ),
          const SizedBox(height: 26),
          Text('Phone backups', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          if (_backups == null)
            const _SkeletonCard()
          else if (_backups!.isEmpty)
            Text('No phones have backed up yet.', style: TextStyle(color: palette.muted))
          else
            GroupCard(
              children: [
                for (final d in _backups!)
                  GroupRow(
                    icon: Icons.smartphone,
                    title: d.deviceName,
                    subtitle: '${d.photos} ${d.photos == 1 ? 'photo' : 'photos'} · ${formatBytes(d.bytes)} · Last backup ${timeAgo(d.lastBackupAt)}',
                  ),
              ],
            ),
      ],
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(PocketNasRadius.lg),
        border: Border.all(color: palette.line),
      ),
      child: const Row(
        children: [
          Skeleton(width: 42, height: 42, radius: 12),
          SizedBox(width: 12),
          Expanded(child: Skeleton(height: 16)),
        ],
      ),
    );
  }
}
