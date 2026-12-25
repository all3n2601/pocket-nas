import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/format.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/empty_state.dart';
import '../widgets/motion.dart';
import 'home_screen.dart' show formatBytes;

class VersionsScreen extends StatefulWidget {
  const VersionsScreen({
    super.key,
    required this.api,
    required this.shareId,
    required this.shareName,
    required this.path,
    required this.canRestore,
  });

  final PocketNasApi api;
  final int shareId;
  final String shareName;
  final String path;
  final bool canRestore;

  @override
  State<VersionsScreen> createState() => _VersionsScreenState();
}

class _VersionsScreenState extends State<VersionsScreen> {
  List<FileVersion>? _versions;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final versions =
          await widget.api.listVersions(widget.shareId, widget.path);
      if (!mounted) return;
      setState(() {
        _versions = versions;
        _error = null;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _versions ??= [];
        _error = e.message;
      });
    }
  }

  void _say(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _restore(FileVersion version) async {
    final ok = await confirmAction(
      context,
      title: 'Restore this version',
      message:
          'Replace the current file with the snapshot from ${timeAgo(version.createdAt)}? The current contents will be overwritten.',
      confirmLabel: 'Restore',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.restoreVersion(version.id);
      if (!mounted) return;
      _say('Version restored.');
      await _load();
    } on PocketNasApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _fileName {
    final slash = widget.path.lastIndexOf('/');
    return slash < 0 ? widget.path : widget.path.substring(slash + 1);
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final versions = _versions;
    return Scaffold(
      appBar: AppBar(title: const Text('Versions')),
      body: ContentFrame(child: RefreshIndicator(
        onRefresh: _load,
        child: versions == null
            ? ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  for (var i = 0; i < 4; i++)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: Skeleton(height: 72, radius: PocketNasRadius.md),
                    ),
                ],
              )
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Text(_fileName,
                      style: const TextStyle(
                          fontSize: 20, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(
                    '${widget.shareName} / ${widget.path}',
                    style: TextStyle(color: palette.muted, fontSize: 13),
                  ),
                  const SizedBox(height: 14),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(_error!,
                          style: TextStyle(color: palette.danger)),
                    ),
                  if (versions.isEmpty && _error == null)
                    const EmptyState(
                      kind: EmptyKind.folder,
                      message:
                          'No snapshots yet. Save a snapshot from the file menu to keep a version you can restore later.',
                    )
                  else
                    for (var i = 0; i < versions.length; i++)
                      StaggerIn(
                        index: i < 8 ? i : 8,
                        child: _row(palette, versions[i]),
                      ),
                ],
              ),
      )),
    );
  }

  Widget _row(PocketNasPalette palette, FileVersion version) {
    final note = version.note.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(PocketNasRadius.md),
          border: Border.all(color: palette.line),
        ),
        child: Row(
          children: [
            Icon(Icons.history_rounded, color: palette.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    timeAgo(version.createdAt),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      formatBytes(version.size),
                      if (note.isNotEmpty) note else 'Snapshot',
                    ].join(' · '),
                    style: TextStyle(color: palette.muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed:
                  _busy || !widget.canRestore ? null : () => _restore(version),
              child: const Text('Restore'),
            ),
          ],
        ),
      ),
    );
  }
}
