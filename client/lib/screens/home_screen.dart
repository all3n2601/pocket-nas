import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/hearth_api.dart';
import '../services/hearth_api_error.dart';
import '../theme/hearth_theme.dart';
import '../widgets/hearth_art.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.api,
    required this.username,
    required this.onOpenFiles,
    required this.onOpenBackup,
  });

  final HearthApi api;
  final String username;
  final VoidCallback onOpenFiles;
  final VoidCallback onOpenBackup;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<HearthDisk> _disks = [];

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
    } on HearthApiException {
      if (mounted) {
        setState(() => _disks = []);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = HearthScope.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        Text('Home', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 4),
        Text(
          'Hi ${widget.username}. Open an app, or check how full each disk is.',
          style: TextStyle(color: palette.muted),
        ),
        const SizedBox(height: 18),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Row(
              children: [
                Expanded(
                  child: _AppTile(
                    label: 'Files',
                    color: const Color(0xFF2F6FED),
                    icon: Icons.folder_outlined,
                    motion: _TileMotion.tilt,
                    onTap: widget.onOpenFiles,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _AppTile(
                    label: 'Backup',
                    color: const Color(0xFFF0A202),
                    icon: Icons.photo_outlined,
                    motion: _TileMotion.float,
                    onTap: widget.onOpenBackup,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 22),
        Text('Storage', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth > 720;
            final cards = _disks.map(_diskCard).toList();
            if (!wide) {
              return Column(children: cards);
            }
            final width = (constraints.maxWidth - 12) / 2;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final card in cards) SizedBox(width: width, child: card),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _diskCard(HearthDisk disk) {
    final used = math.max(0, disk.totalBytes - disk.freeBytes);
    final pct = disk.totalBytes == 0 ? 0.0 : (used / disk.totalBytes).clamp(0, 1).toDouble();
    final palette = HearthScope.of(context);
    final accent = disk.kind == 'external' ? const Color(0xFFF0A202) : palette.accent;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        children: [
          StorageRing(used: used, total: disk.totalBytes, label: disk.name, size: 72),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        disk.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2F6),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        disk.kind,
                        style: TextStyle(color: palette.muted, fontSize: 12),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(disk.path, style: TextStyle(color: palette.muted, fontSize: 13)),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: pct,
                    minHeight: 8,
                    backgroundColor: const Color(0xFFE6EDF5),
                    color: accent,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${formatBytes(disk.freeBytes)} free of ${formatBytes(disk.totalBytes)}',
                  style: TextStyle(color: palette.muted, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum _TileMotion { tilt, float }

class _AppTile extends StatefulWidget {
  const _AppTile({
    required this.label,
    required this.color,
    required this.icon,
    required this.motion,
    required this.onTap,
  });

  final String label;
  final Color color;
  final IconData icon;
  final _TileMotion motion;
  final VoidCallback onTap;

  @override
  State<_AppTile> createState() => _AppTileState();
}

class _AppTileState extends State<_AppTile> with SingleTickerProviderStateMixin {
  late final AnimationController _motion;

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.stop();
    } else if (!_motion.isAnimating) {
      _motion.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: widget.color,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: widget.onTap,
        child: SizedBox(
          height: 120,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedBuilder(
                  animation: _motion,
                  builder: (context, child) {
                    final t = _motion.value;
                    final transform = widget.motion == _TileMotion.tilt
                        ? Matrix4.rotationZ((t - 0.5) * 0.3)
                        : Matrix4.translationValues(0, math.sin(t * math.pi) * -4, 0);
                    return Transform(alignment: Alignment.center, transform: transform, child: child);
                  },
                  child: Icon(widget.icon, color: Colors.white, size: 28),
                ),
                const Spacer(),
                Text(
                  widget.label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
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
