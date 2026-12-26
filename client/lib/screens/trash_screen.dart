import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/format.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/empty_state.dart';
import '../widgets/file_thumb.dart';
import '../widgets/motion.dart';
import 'home_screen.dart' show formatBytes;

class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key, required this.api});

  final PocketNasApi api;

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  List<TrashItem>? _items;
  int _retention = 30;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final trash = await widget.api.listTrash();
      if (!mounted) return;
      setState(() {
        _items = trash.items;
        _retention = trash.retentionDays;
        _error = null;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _items ??= [];
        _error = e.message;
      });
    }
  }

  void _say(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _restore(TrashItem item) async {
    setState(() => _busy = true);
    try {
      final path = await widget.api.restoreTrash(item.id);
      if (!mounted) return;
      setState(() => _items = _items?.where((i) => i.id != item.id).toList());
      _say('Restored to $path');
    } on PocketNasApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteForever(TrashItem item) async {
    final ok = await confirmAction(
      context,
      title: 'Delete forever',
      message: 'Delete “${item.name}” forever?',
      confirmLabel: 'Delete forever',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.deleteTrashItem(item.id);
      if (mounted) setState(() => _items = _items?.where((i) => i.id != item.id).toList());
    } on PocketNasApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _empty() async {
    final ok = await confirmAction(
      context,
      title: 'Empty trash',
      message: 'Delete everything in the trash forever?',
      confirmLabel: 'Empty trash',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final count = await widget.api.emptyTrash();
      if (mounted) _say('Deleted $count ${count == 1 ? 'item' : 'items'} forever.');
      await _load();
    } on PocketNasApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _actions(TrashItem item) async {
    final palette = PocketNasScope.of(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Icon(kindIcon(fileKindOf(item.name, isDir: item.isDir)), color: kindColor(fileKindOf(item.name, isDir: item.isDir))),
                  const SizedBox(width: 12),
                  Expanded(child: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                ],
              ),
            ),
            ListTile(leading: const Icon(Icons.restore_from_trash_outlined), title: const Text('Restore'), onTap: () => Navigator.pop(ctx, 'restore')),
            ListTile(
              leading: Icon(Icons.delete_forever_outlined, color: palette.danger),
              title: Text('Delete forever', style: TextStyle(color: palette.danger)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (action == 'restore') {
      await _restore(item);
    } else if (action == 'delete') {
      await _deleteForever(item);
    }
  }

  String _where(TrashItem item) {
    final slash = item.originalPath.lastIndexOf('/');
    return slash > 0 ? '${item.shareName} / ${item.originalPath.substring(0, slash)}' : item.shareName;
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final items = _items;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Trash'),
        actions: [
          IconButton(
            tooltip: 'Empty trash',
            onPressed: _busy || items == null || items.isEmpty ? null : _empty,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: ContentFrame(child: RefreshIndicator(
        onRefresh: _load,
        child: items == null
            ? ListView(padding: const EdgeInsets.all(16), children: [for (var i = 0; i < 4; i++) const Padding(padding: EdgeInsets.only(bottom: 10), child: Skeleton(height: 64, radius: PocketNasRadius.md))])
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text('Items are deleted forever after $_retention days.', style: TextStyle(color: palette.muted)),
                  ),
                  if (_error != null)
                    Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!, style: TextStyle(color: palette.danger))),
                  if (items.isEmpty && _error == null)
                    EmptyState(kind: EmptyKind.folder, message: 'Trash is empty.', hint: 'Deleted files wait here for $_retention days, so you can bring them back.')
                  else
                    for (var i = 0; i < items.length; i++)
                      StaggerIn(index: i < 8 ? i : 8, child: _row(palette, items[i])),
                ],
              ),
      )),
    );
  }

  Widget _row(PocketNasPalette palette, TrashItem item) {
    final kind = fileKindOf(item.name, isDir: item.isDir);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Pressable(
        onTap: _busy ? null : () => _actions(item),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(PocketNasRadius.md),
            border: Border.all(color: palette.line),
          ),
          child: Row(
            children: [
              Icon(kindIcon(kind), color: kindColor(kind), size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(_where(item), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: palette.muted, fontSize: 13)),
                    Text(
                      '${formatBytes(item.size)} · ${daysLeft(item.expiresAt)} days left',
                      style: TextStyle(color: palette.muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
              Icon(Icons.more_horiz, color: palette.muted),
            ],
          ),
        ),
      ),
    );
  }
}
