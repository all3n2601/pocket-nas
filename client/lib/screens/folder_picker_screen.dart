import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/empty_state.dart';
import '../widgets/motion.dart';

class PickedFolder {
  const PickedFolder({required this.shareId, required this.shareName, required this.path});

  final int shareId;
  final String shareName;
  final String path;
}

/// Browses writable shares and folders, and returns the folder picked.
class FolderPickerScreen extends StatefulWidget {
  const FolderPickerScreen({
    super.key,
    required this.api,
    this.title = 'Choose a folder',
    this.writableOnly = true,
    this.initialShareId,
  });

  final PocketNasApi api;
  final String title;
  final bool writableOnly;
  final int? initialShareId;

  @override
  State<FolderPickerScreen> createState() => _FolderPickerScreenState();
}

class _FolderPickerScreenState extends State<FolderPickerScreen> {
  List<PocketNasShare>? _shares;
  PocketNasShare? _share;
  String _path = '';
  List<FileEntry> _folders = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadShares();
  }

  Future<void> _loadShares() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final all = await widget.api.listShares();
      final usable = [
        for (final s in all)
          if (s.online && (!widget.writableOnly || s.writable)) s,
      ];
      if (!mounted) return;
      PocketNasShare? selected;
      for (final s in usable) {
        if (s.id == widget.initialShareId) selected = s;
      }
      selected ??= usable.isEmpty ? null : usable.first;
      setState(() {
        _shares = usable;
        _share = selected;
      });
      if (selected != null) {
        await _loadFolders();
      } else {
        setState(() => _loading = false);
      }
    } on PocketNasApiException catch (e) {
      if (mounted) {
        setState(() {
          _shares = [];
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadFolders() async {
    final share = _share;
    if (share == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.api.listFiles(share.id, path: _path);
      if (!mounted) return;
      setState(() {
        _folders = result.entries.where((e) => e.isDir).toList();
        _loading = false;
      });
    } on PocketNasApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _folders = [];
          _loading = false;
        });
      }
    }
  }

  Future<void> _open(String path) async {
    setState(() => _path = path);
    await _loadFolders();
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final share = _share;
    final parts = _path.isEmpty ? <String>[] : _path.split('/');
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ContentFrame(child: Column(
        children: [
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              children: [
                for (final s in _shares ?? <PocketNasShare>[])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(s.name),
                      selected: share?.id == s.id,
                      showCheckmark: false,
                      selectedColor: palette.accent,
                      backgroundColor: palette.surface,
                      side: BorderSide(color: share?.id == s.id ? Colors.transparent : palette.line),
                      shape: const StadiumBorder(),
                      labelStyle: TextStyle(
                        color: share?.id == s.id ? palette.onAccent : palette.text,
                        fontWeight: FontWeight.w600,
                      ),
                      onSelected: (_) async {
                        if (share?.id == s.id) return;
                        setState(() {
                          _share = s;
                          _path = '';
                        });
                        await _loadFolders();
                      },
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ActionChip(
                          label: Text(share?.name ?? 'Files'),
                          onPressed: () => _open(''),
                        ),
                        for (var i = 0; i < parts.length; i++) ...[
                          Icon(Icons.chevron_right_rounded, size: 18, color: palette.muted),
                          ActionChip(
                            label: Text(parts[i]),
                            onPressed: i == parts.length - 1 ? null : () => _open(parts.sublist(0, i + 1).join('/')),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: share == null || _loading
                      ? null
                      : () => Navigator.of(context).pop(
                            PickedFolder(shareId: share.id, shareName: share.name, path: _path),
                          ),
                  child: const Text('Use this folder'),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? ListView(
                    padding: const EdgeInsets.all(12),
                    children: [
                      for (var i = 0; i < 4; i++)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 10),
                          child: Skeleton(height: 56, radius: PocketNasRadius.md),
                        ),
                    ],
                  )
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: palette.danger)),
                        ),
                      )
                    : _shares?.isEmpty ?? true
                        ? const Center(
                            child: SingleChildScrollView(
                              child: EmptyState(kind: EmptyKind.folder, message: 'No writable folders are available.'),
                            ),
                          )
                        : _folders.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    'No folders here. Use this folder to choose “${_path.isEmpty ? share?.name ?? 'this folder' : _path}”.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: palette.muted),
                                  ),
                                ),
                              )
                            : ListView.builder(
                                padding: const EdgeInsets.fromLTRB(12, 2, 12, 20),
                                itemCount: _folders.length,
                                itemBuilder: (context, i) {
                                  final folder = _folders[i];
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Material(
                                      color: palette.surface,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(PocketNasRadius.md),
                                        side: BorderSide(color: palette.line),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: ListTile(
                                        leading: Icon(Icons.folder_outlined, color: palette.accent),
                                        title: Text(folder.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                                        trailing: Icon(Icons.chevron_right_rounded, color: palette.muted),
                                        onTap: () => _open(folder.path),
                                      ),
                                    ),
                                  );
                                },
                              ),
          ),
        ],
      )),
    );
  }
}
