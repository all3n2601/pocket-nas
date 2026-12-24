import 'dart:io';
import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../services/video_backend.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/empty_state.dart';
import '../widgets/file_thumb.dart';
import '../widgets/motion.dart';
import 'housekeeping_screen.dart';
import 'search_screen.dart';
import 'trash_screen.dart';
import 'video_player_screen.dart';

class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key, required this.api, this.videoBackendFactory});

  final PocketNasApi api;

  /// Replaces the real video player in tests.
  final VideoBackendFactory? videoBackendFactory;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  List<PocketNasShare> _shares = [];
  PocketNasShare? _share;
  String _path = '';
  List<FileEntry> _entries = [];
  bool _loading = true;
  String? _error;
  // Cards fade in once per listing; tiles scrolled in later must not replay it.
  bool _stagger = true;
  bool _videoTranscoding = false;
  Timer? _staggerTimer;

  @override
  void initState() {
    super.initState();
    _loadCapabilities();
    _loadShares();
  }

  Future<void> _loadCapabilities() async {
    try {
      final caps = await widget.api.capabilities();
      if (!mounted) return;
      setState(() => _videoTranscoding = caps.videoTranscoding);
    } catch (_) {
      // Older server or network trouble: keep the download-only behavior.
    }
  }

  @override
  void dispose() {
    _staggerTimer?.cancel();
    super.dispose();
  }

  bool get _canMutate =>
      _share != null && _share!.writable && _share!.online;

  Future<void> _loadShares() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final shares = await widget.api.listShares();
      PocketNasShare? selected = _share;
      if (selected == null && shares.isNotEmpty) {
        selected = shares.first;
      }
      setState(() {
        _shares = shares;
        _share = selected;
      });
      if (selected != null) {
        await _loadFiles();
      } else {
        setState(() => _loading = false);
      }
    } on PocketNasApiException catch (e) {
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _loadFiles() async {
    final share = _share;
    if (share == null) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.api.listFiles(share.id, path: _path);
      setState(() {
        _entries = result.entries;
        _loading = false;
        _stagger = true;
      });
      _staggerTimer?.cancel();
      _staggerTimer = Timer(const Duration(milliseconds: 1200), () {
        if (mounted) setState(() => _stagger = false);
      });
    } on PocketNasApiException catch (e) {
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _openEntry(FileEntry entry) async {
    if (entry.isDir) {
      setState(() => _path = entry.path);
      await _loadFiles();
      return;
    }
    if (isImageName(entry.name)) {
      try {
        final bytes = await widget.api.fetchPreview(shareId: _share!.id, path: entry.path);
        if (!mounted) {
          return;
        }
        await showDialog<void>(
          context: context,
          builder: (ctx) => Dialog(
            backgroundColor: Colors.black,
            insetPadding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.memory(bytes, fit: BoxFit.contain),
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              ],
            ),
          ),
        );
      } on PocketNasApiException catch (e) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    final canPlay =
        isStreamableVideo(entry.name) ||
        (isConvertibleVideo(entry.name) && _videoTranscoding);
    if (canPlay) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerScreen(
            api: widget.api,
            shareId: _share!.id,
            path: entry.path,
            name: entry.name,
            transcodingAvailable: _videoTranscoding,
            backendFactory: widget.videoBackendFactory,
            onDownload: () => _download(entry),
          ),
        ),
      );
      return;
    }
    await _download(entry);
  }

  Future<void> _openSearch() async {
    final result = await Navigator.of(context).push<SearchResult>(
      MaterialPageRoute<SearchResult>(builder: (_) => SearchScreen(api: widget.api)),
    );
    if (result == null || !mounted) return;
    final share = _shares.where((s) => s.id == result.shareId).firstOrNull;
    if (share == null) return;
    setState(() {
      _share = share;
      _path = result.isDir ? result.path : result.parentPath;
    });
    await _loadFiles();
  }

  Future<void> _openCrumb(String path) async {
    setState(() => _path = path);
    await _loadFiles();
  }

  Widget _folderCrumbs() {
    final palette = PocketNasScope.of(context);
    final parts = _path.isEmpty ? <String>[] : _path.split('/');
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Wrap(
        spacing: 4,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _crumb(_share?.name ?? 'Files', current: _path.isEmpty, onTap: () => _openCrumb('')),
          for (var i = 0; i < parts.length; i++) ...[
            Icon(Icons.chevron_right_rounded, size: 18, color: palette.muted),
            _crumb(
              parts[i],
              current: i == parts.length - 1,
              onTap: () => _openCrumb(parts.sublist(0, i + 1).join('/')),
            ),
          ],
        ],
      ),
    );
  }

  Widget _crumb(String label, {required bool current, required VoidCallback onTap}) {
    final palette = PocketNasScope.of(context);
    return Material(
      color: current ? palette.accentSoft : palette.surface,
      shape: StadiumBorder(side: BorderSide(color: current ? Colors.transparent : palette.line)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: current ? palette.accent : palette.text,
                fontWeight: current ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showActions(FileEntry entry) async {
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
                  Icon(kindIcon(fileKindOf(entry.name, isDir: entry.isDir)), color: kindColor(fileKindOf(entry.name, isDir: entry.isDir))),
                  const SizedBox(width: 12),
                  Expanded(child: Text(entry.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                ],
              ),
            ),
            if (!entry.isDir)
              ListTile(leading: const Icon(Icons.download_rounded), title: const Text('Download'), onTap: () => Navigator.pop(ctx, 'download')),
            if (_canMutate)
              ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Rename'), onTap: () => Navigator.pop(ctx, 'rename')),
            if (_canMutate)
              ListTile(
                leading: Icon(Icons.delete_outline, color: palette.danger),
                title: Text('Delete', style: TextStyle(color: palette.danger)),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
          ],
        ),
      ),
    );
    switch (action) {
      case 'download':
        await _download(entry);
      case 'rename':
        await _rename(entry);
      case 'delete':
        await _delete(entry);
    }
  }

  Future<void> _upload() async {
    if (!_canMutate) {
      return;
    }
    final result = await FilePicker.platform.pickFiles(withReadStream: false);
    if (result == null || result.files.isEmpty) {
      return;
    }
    final file = result.files.single;
    final path = file.path;
    if (path == null) {
      return;
    }
    final share = _share!;
    final name = file.name;
    final length = file.size > 0 ? file.size : await File(path).length();
    try {
      if (length > PocketNasApi.resumableThreshold) {
        await widget.api.uploadFileResumable(
          shareId: share.id,
          directory: _path,
          filePath: path,
          filename: name,
          totalSize: length,
        );
      } else {
        await widget.api.uploadFile(
          shareId: share.id,
          directory: _path,
          filePath: path,
          filename: name,
        );
      }
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Uploaded $name')),
      );
      await _loadFiles();
    } on PocketNasApiException catch (e) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _download(FileEntry entry) async {
    if (entry.isDir) {
      return;
    }
    final dir = await getApplicationDocumentsDirectory();
  final savePath = p.join(dir.path, entry.name);
    try {
      await widget.api.downloadFile(
        shareId: _share!.id,
        path: entry.path,
        savePath: savePath,
      );
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved to $savePath')),
      );
    } on PocketNasApiException catch (e) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _mkdir() async {
    if (!_canMutate) {
      return;
    }
    final name = await _promptText(context, title: 'New folder', hint: 'Name');
    if (name == null || name.trim().isEmpty) {
      return;
    }
    final newPath = _path.isEmpty ? name.trim() : '$_path/${name.trim()}';
    try {
      await widget.api.mkdir(_share!.id, newPath);
      await _loadFiles();
    } on PocketNasApiException catch (e) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _rename(FileEntry entry) async {
    if (!_canMutate) {
      return;
    }
    final newName = await _promptText(
      context,
      title: 'Rename',
      hint: 'New name',
      initial: entry.name,
    );
    if (newName == null || newName.trim().isEmpty) {
      return;
    }
    final parent = entry.isDir
        ? (_path.isEmpty ? '' : p.dirname(entry.path))
        : p.dirname(entry.path);
    final to = parent.isEmpty
        ? newName.trim()
        : '$parent/${newName.trim()}';
    try {
      await widget.api.rename(_share!.id, entry.path, to);
      await _loadFiles();
    } on PocketNasApiException catch (e) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _delete(FileEntry entry) async {
    if (!_canMutate) {
      return;
    }
    final ok = await confirmAction(
      context,
      title: 'Delete',
      message: 'Delete “${entry.name}”?',
      confirmLabel: 'Delete',
    );
    if (!ok) {
      return;
    }
    try {
      await widget.api.deletePath(_share!.id, entry.path);
      await _loadFiles();
    } on PocketNasApiException catch (e) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final share = _share;
    return Column(
      children: [
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            children: [
              for (final s in _shares)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(s.online ? s.name : '${s.name} offline'),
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
                      setState(() {
                        _share = s;
                        _path = '';
                      });
                      await _loadFiles();
                    },
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Row(
            children: [
              const Spacer(),
              IconButton(tooltip: 'Search', onPressed: _openSearch, icon: const Icon(Icons.search_rounded)),
              IconButton(
                tooltip: 'Tidy up',
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => HousekeepingScreen(api: widget.api))),
                icon: const Icon(Icons.cleaning_services_outlined),
              ),
              IconButton(
                tooltip: 'Trash',
                onPressed: () async {
                  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TrashScreen(api: widget.api)));
                  if (mounted) await _loadFiles();
                },
                icon: const Icon(Icons.delete_outline),
              ),
              if (_canMutate) ...[
                IconButton(tooltip: 'Upload', onPressed: _upload, icon: const Icon(Icons.upload_file)),
                IconButton(tooltip: 'New folder', onPressed: _mkdir, icon: const Icon(Icons.create_new_folder_outlined)),
              ],
            ],
          ),
        ),
        _folderCrumbs(),
        if (share != null && !share.online)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('This share is offline. File changes are disabled.', style: TextStyle(color: palette.danger)),
          ),
        if (share != null && !share.writable)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('This share is read-only.', style: TextStyle(color: palette.muted)),
          ),
        Expanded(
          child: _loading
              ? _loadingGrid()
              : _error != null
                  ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
                  : _entries.isEmpty
                      ? const Center(child: SingleChildScrollView(child: EmptyState(kind: EmptyKind.folder, message: 'This folder is empty.')))
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 180,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.78,
                          ),
                          itemCount: _entries.length,
                          itemBuilder: (context, i) => StaggerIn(index: math.min(i, 8), enabled: _stagger, child: _card(_entries[i])),
                        ),
        ),
      ],
    );
  }

  Widget _loadingGrid() {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 180,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.78,
      ),
      itemCount: 6,
      itemBuilder: (context, i) => const Skeleton(radius: PocketNasRadius.md),
    );
  }

  Widget _card(FileEntry entry) {
    final palette = PocketNasScope.of(context);
    return Pressable(
      onTap: () => _openEntry(entry),
      child: Container(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(PocketNasRadius.md),
          border: Border.all(color: palette.line),
          boxShadow: palette.shadow,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: FileThumb(key: ValueKey(entry.path), api: widget.api, shareId: _share!.id, entry: entry),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 0, 8),
              child: Row(
                children: [
                  Expanded(child: Text(entry.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                  if (!entry.isDir || _canMutate)
                    IconButton(
                      tooltip: 'Actions for ${entry.name}',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.more_horiz, color: palette.muted),
                      onPressed: () => _showActions(entry),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<String?> _promptText(
  BuildContext context, {
  required String title,
  required String hint,
  String? initial,
}) {
  final controller = TextEditingController(text: initial ?? '');
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        decoration: InputDecoration(hintText: hint),
        autofocus: true,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}