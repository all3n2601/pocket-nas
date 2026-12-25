import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/pocket_nas_art.dart';
import '../widgets/motion.dart';

String greeting(int hour) {
  if (hour >= 18) return 'Good evening';
  if (hour >= 12) return 'Good afternoon';
  return 'Good morning';
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.api,
    required this.username,
    required this.onOpenFiles,
    required this.onOpenBackup,
    this.onOpenSearch,
    this.onOpenTrash,
  });

  final PocketNasApi api;
  final String username;
  final VoidCallback onOpenFiles;
  final VoidCallback onOpenBackup;

  /// Extra quick actions, shown only when there is room for a grid (never on a phone).
  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenTrash;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

/// From this width the quick actions form a grid instead of the phone's two-up row.
const double _gridMinWidth = 600;

int _columnsFor(double width, {required int max}) {
  final fit = (width / 220).floor();
  return fit.clamp(2, max);
}

class _HomeScreenState extends State<HomeScreen> {
  List<PocketNasDisk>? _disks;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final disks = await widget.api.listDisks();
      if (mounted) {
        setState(() => _disks = disks);
      }
    } on PocketNasApiException {
      if (mounted) {
        setState(() {
          _disks = [];
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final disks = _disks;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        StaggerIn(
          index: 0,
          child: Text(greeting(DateTime.now().hour), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontSize: 28)),
        ),
        const SizedBox(height: 4),
        StaggerIn(
          index: 0,
          child: Text(
            'Hi ${widget.username}. Open an app, or check how full each disk is.',
            style: TextStyle(color: palette.muted),
          ),
        ),
        const SizedBox(height: 18),
        StaggerIn(
          index: 1,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final tiles = [
                _AppTile(label: 'Files', hint: 'Browse your shares', icon: Icons.folder_outlined, onTap: widget.onOpenFiles),
                _AppTile(label: 'Backup', hint: 'Camera roll', icon: Icons.photo_outlined, onTap: widget.onOpenBackup),
                if (constraints.maxWidth >= _gridMinWidth && widget.onOpenSearch != null)
                  _AppTile(label: 'Search', hint: 'Find any file', icon: Icons.search_rounded, onTap: widget.onOpenSearch!),
                if (constraints.maxWidth >= _gridMinWidth && widget.onOpenTrash != null)
                  _AppTile(label: 'Trash', hint: 'Restore deleted files', icon: Icons.delete_outline, onTap: widget.onOpenTrash!),
              ];
              if (constraints.maxWidth < _gridMinWidth) {
                return Row(
                  children: [
                    Expanded(child: tiles[0]),
                    const SizedBox(width: 12),
                    Expanded(child: tiles[1]),
                  ],
                );
              }
              final columns = _columnsFor(constraints.maxWidth, max: 4);
              final width = (constraints.maxWidth - 12 * (columns - 1)) / columns;
              return Wrap(spacing: 12, runSpacing: 12, children: [for (final t in tiles) SizedBox(width: width, child: t)]);
            },
          ),
        ),
        const SizedBox(height: 26),
        Text('Storage', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        if (disks == null)
          for (var i = 0; i < 2; i++) const _DiskSkeleton()
        else if (_failed)
          Text('Could not load storage.', style: TextStyle(color: palette.muted))
        else if (disks.isEmpty)
          Text('No disks reported by the server.', style: TextStyle(color: palette.muted))
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth > 720;
              final cards = [for (var i = 0; i < disks.length; i++) StaggerIn(index: i + 2, child: _diskCard(disks[i]))];
              if (!wide) return Column(children: cards);
              final columns = constraints.maxWidth >= 1000 ? 3 : 2;
              final width = (constraints.maxWidth - 12 * (columns - 1)) / columns;
              return Wrap(spacing: 12, runSpacing: 12, children: [for (final c in cards) SizedBox(width: width, child: c)]);
            },
          ),
      ],
    );
  }

  Widget _diskCard(PocketNasDisk disk) {
    final palette = PocketNasScope.of(context);
    final used = math.max(0, disk.totalBytes - disk.freeBytes);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(PocketNasRadius.lg),
        border: Border.all(color: palette.line),
        boxShadow: palette.shadow,
      ),
      child: Row(
        children: [
          StorageRing(used: used, total: disk.totalBytes, label: disk.name, size: 80),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(disk.name, style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: palette.raised, borderRadius: BorderRadius.circular(99)),
                      child: Text(disk.kind, style: TextStyle(color: palette.muted, fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(disk.path, style: TextStyle(color: palette.muted, fontSize: 13), overflow: TextOverflow.ellipsis),
                const SizedBox(height: 6),
                Text(
                  '${formatBytes(disk.freeBytes)} free of ${formatBytes(disk.totalBytes)}',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DiskSkeleton extends StatelessWidget {
  const _DiskSkeleton();

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(PocketNasRadius.lg),
        border: Border.all(color: palette.line),
      ),
      child: const Row(
        children: [
          Skeleton(width: 80, height: 80, radius: 40),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Skeleton(width: 120, height: 16), SizedBox(height: 8), Skeleton(height: 12), SizedBox(height: 8), Skeleton(width: 90, height: 12)],
            ),
          ),
        ],
      ),
    );
  }
}

class _AppTile extends StatelessWidget {
  const _AppTile({required this.label, required this.hint, required this.icon, required this.onTap});

  final String label;
  final String hint;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return Pressable(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(PocketNasRadius.lg),
          border: Border.all(color: palette.line),
          boxShadow: palette.shadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(gradient: palette.accentGradient, borderRadius: BorderRadius.circular(14)),
              child: Icon(icon, color: palette.onAccent, size: 24),
            ),
            const SizedBox(height: 14),
            Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            Text(hint, style: TextStyle(color: palette.muted, fontSize: 12.5)),
          ],
        ),
      ),
    );
  }
}

String formatBytes(int bytes) {
  if (bytes < 1024) {
    return '$bytes B';
  }
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  final shown = value >= 100 ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
  return '$shown ${units[unit]}';
}
