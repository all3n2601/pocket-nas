import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/format.dart';
import '../services/hearth_api.dart';
import '../services/hearth_api_error.dart';
import '../theme/hearth_theme.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/motion.dart';
import 'home_screen.dart' show formatBytes;

final _phoneName = RegExp('iphone|ipad|android|pixel|phone|tablet', caseSensitive: false);

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, required this.api, required this.active});

  final HearthApi api;

  /// True while this tab is showing; the lists reload each time it becomes true.
  final bool active;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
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
  void didUpdateWidget(DevicesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) {
      _load();
    }
  }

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
    } on HearthApiException catch (e) {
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
    } on HearthApiException catch (e) {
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
    } on HearthApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = HearthScope.of(context);
    final sessions = _sessions;
    final others = sessions?.where((s) => !s.current).length ?? 0;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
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
            _Card(
              children: [
                for (final s in sessions)
                  _row(
                    palette,
                    icon: _phoneName.hasMatch(s.deviceName) ? Icons.smartphone : Icons.computer_outlined,
                    title: s.deviceName,
                    subtitle: '${s.ip.isEmpty ? '' : '${s.ip} · '}${s.current ? 'Active now' : 'Last seen ${timeAgo(s.lastSeenAt)}'}',
                    trailing: s.current
                        ? _Chip(label: 'This device', color: palette.success)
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
            _Card(
              children: [
                for (final d in _backups!)
                  _row(
                    palette,
                    icon: Icons.smartphone,
                    title: d.deviceName,
                    subtitle: '${d.photos} ${d.photos == 1 ? 'photo' : 'photos'} · ${formatBytes(d.bytes)} · Last backup ${timeAgo(d.lastBackupAt)}',
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _row(HearthPalette palette, {required IconData icon, required String title, required String subtitle, Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: palette.accentSoft, borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: palette.accent, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: palette.muted, fontSize: 13)),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing],
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = HearthScope.of(context);
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(HearthRadius.lg),
        border: Border.all(color: palette.line),
        boxShadow: palette.shadow,
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, color: palette.line),
            StaggerIn(index: i, child: children[i]),
          ],
        ],
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    final palette = HearthScope.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(HearthRadius.lg),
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

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(99)),
      child: Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
    );
  }
}
