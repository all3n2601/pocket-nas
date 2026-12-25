import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/empty_state.dart';
import '../widgets/group_card.dart';
import '../widgets/motion.dart';
import 'home_screen.dart' show formatBytes;

class DiskHealthScreen extends StatefulWidget {
  const DiskHealthScreen({super.key, required this.api});

  final PocketNasApi api;

  @override
  State<DiskHealthScreen> createState() => _DiskHealthScreenState();
}

class _DiskHealthScreenState extends State<DiskHealthScreen> {
  HealthReport? _health;
  List<PocketNasDisk>? _disks;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _health == null && _disks == null;
      _error = null;
    });
    try {
      final results = await Future.wait<Object?>([
        widget.api.systemHealth(),
        widget.api.listDisks(),
      ]);
      if (!mounted) return;
      setState(() {
        _health = results[0] as HealthReport;
        _disks = (results[1] as List<PocketNasDisk>);
        _loading = false;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Color _statusColor(PocketNasPalette palette, String status) {
    switch (status) {
      case 'critical':
        return palette.danger;
      case 'warning':
        return const Color(0xFFD97706);
      default:
        return palette.success;
    }
  }

  IconData _statusIcon(String status) {
    switch (status) {
      case 'critical':
      case 'warning':
        return Icons.warning_amber_rounded;
      default:
        return Icons.check_circle_outline_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final health = _health;
    final disks = _disks;
    return Scaffold(
      appBar: AppBar(title: const Text('Disk health')),
      body: ContentFrame(child: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? ListView(
                padding: const EdgeInsets.all(16),
                children: const [
                  Skeleton(height: 88, radius: PocketNasRadius.lg),
                  SizedBox(height: 12),
                  Skeleton(height: 88, radius: PocketNasRadius.lg),
                  SizedBox(height: 12),
                  Skeleton(height: 140, radius: PocketNasRadius.lg),
                ],
              )
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(_error!,
                          style: TextStyle(color: palette.danger)),
                    ),
                  if (health != null) ...[
                    _summaryCard(palette, health),
                    const SizedBox(height: 20),
                    Text('Alerts',
                        style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 10),
                    if (health.alerts.isEmpty)
                      GroupCard(children: [
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Icon(Icons.check_circle_outline_rounded,
                                  color: palette.success),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('All systems healthy',
                                        style: TextStyle(
                                            fontWeight: FontWeight.w700)),
                                    Text(
                                      'No disk space warnings or offline shares detected.',
                                      style: TextStyle(
                                          color: palette.muted, fontSize: 13),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ])
                    else
                      GroupCard(
                        children: [
                          for (final alert in health.alerts)
                            Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(_statusIcon(alert.level),
                                      color:
                                          _statusColor(palette, alert.level)),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(alert.title,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w700)),
                                        if (alert.detail.isNotEmpty)
                                          Text(alert.detail,
                                              style: TextStyle(
                                                  color: palette.muted,
                                                  fontSize: 13)),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    fit: FlexFit.loose,
                                    child: StatusChip(
                                      label: alert.level,
                                      color: _statusColor(palette, alert.level),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    const SizedBox(height: 20),
                  ],
                  Text('Disks', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 10),
                  if (disks == null || disks.isEmpty)
                    const EmptyState(
                        kind: EmptyKind.folder,
                        message: 'No disks reported by the server.')
                  else
                    GroupCard(
                      children: [
                        for (final disk in disks) _diskRow(palette, disk),
                      ],
                    ),
                ],
              ),
      )),
    );
  }

  Widget _summaryCard(PocketNasPalette palette, HealthReport health) {
    final color = _statusColor(palette, health.status);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(PocketNasRadius.lg),
        border: Border.all(color: palette.line),
        boxShadow: palette.shadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(_statusIcon(health.status), color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  health.status == 'healthy'
                      ? 'Healthy'
                      : health.status == 'warning'
                          ? 'Needs attention'
                          : 'Critical',
                  style: TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w800, color: color),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 16,
            runSpacing: 10,
            children: [
              _metric(
                  'Disks online',
                  '${health.summary.disksOnline}/${health.summary.disksTotal}',
                  palette),
              _metric(
                  'Shares online',
                  '${health.summary.sharesOnline}/${health.summary.sharesTotal}',
                  palette),
              _metric('Trash', formatBytes(health.summary.trashBytes), palette),
              _metric(
                  'Snapshots', '${health.summary.versionSnapshots}', palette),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, String value, PocketNasPalette palette) {
    return SizedBox(
      width: 110,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: palette.muted, fontSize: 12)),
          const SizedBox(height: 2),
          Text(value,
              style:
                  const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        ],
      ),
    );
  }

  Widget _diskRow(PocketNasPalette palette, PocketNasDisk disk) {
    final used =
        disk.totalBytes > disk.freeBytes ? disk.totalBytes - disk.freeBytes : 0;
    final pct = disk.totalBytes > 0 ? used / disk.totalBytes : 0.0;
    final barColor = !disk.online
        ? palette.danger
        : pct >= 0.9
            ? palette.danger
            : pct >= 0.8
                ? const Color(0xFFD97706)
                : palette.accent;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.storage_rounded, color: palette.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(disk.name,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(disk.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.muted, fontSize: 12)),
                  ],
                ),
              ),
              StatusChip(
                label: disk.online ? 'Online' : 'Offline',
                color: disk.online ? palette.success : palette.danger,
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: disk.totalBytes > 0 ? pct.clamp(0.0, 1.0) : 0,
              minHeight: 8,
              backgroundColor: palette.line,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            !disk.online
                ? 'Disk is offline'
                : disk.totalBytes > 0
                    ? '${formatBytes(used)} used of ${formatBytes(disk.totalBytes)} · ${formatBytes(disk.freeBytes)} free'
                    : 'No size reported',
            style: TextStyle(color: palette.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
