import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import '../services/hearth_api.dart';
import '../services/hearth_api_error.dart';
import '../theme/hearth_theme.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/file_thumb.dart';

class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key, required this.api});

  final HearthApi api;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  List<HearthShare> _shares = [];
  HearthShare? _share;
  String _path = '';
  List<FileEntry> _entries = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadShares();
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
      HearthShare? selected = _share;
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
    } on HearthApiException catch (e) {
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
      });
    } on HearthApiException catch (e) {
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
      } on HearthApiException catch (e) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    await _download(entry);
  }

  Future<void> _openCrumb(String path) async {
    setState(() => _path = path);
    await _loadFiles();
  }

  Widget _folderCrumbs() {
    final parts = _path.isEmpty ? <String>[] : _path.split('/');
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _crumb(
            _share?.name ?? 'Files',
            current: _path.isEmpty,
            onTap: () => _openCrumb(''),
          ),
          for (var i = 0; i < parts.length; i++) ...[
            const Text('›', style: TextStyle(color: HearthColors.muted, fontSize: 18)),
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
    final palette = HearthScope.of(context);
    return Material(
      color: current ? (palette.dark ? const Color(0xFF243656) : const Color(0xFFE8F0FF)) : palette.surface,
      borderRadius: BorderRadius.circular(99),
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              color: current ? palette.accent : palette.text,
              fontWeight: current ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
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
      if (length > HearthApi.resumableThreshold) {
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
    } on HearthApiException catch (e) {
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
    } on HearthApiException catch (e) {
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
    } on HearthApiException catch (e) {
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
    } on HearthApiException catch (e) {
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
    } on HearthApiException catch (e) {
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
    return Column(
      children: [
        SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            children: [
              for (final share in _shares)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(share.online ? share.name : '${share.name} offline'),
                    selected: _share?.id == share.id,
                    selectedColor: HearthColors.brass,
                    labelStyle: TextStyle(
                      color: _share?.id == share.id ? Colors.white : HearthColors.text,
                    ),
                    onSelected: (_) async {
                      setState(() {
                        _share = share;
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
              if (_canMutate) ...[
                IconButton(
                  tooltip: 'Upload',
                  onPressed: _upload,
                  icon: const Icon(Icons.upload_file),
                ),
                IconButton(
                  tooltip: 'New folder',
                  onPressed: _mkdir,
                  icon: const Icon(Icons.create_new_folder_outlined),
                ),
              ],
            ],
          ),
        ),
        _folderCrumbs(),
        if (_share != null && !_share!.online)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'This share is offline. File changes are disabled.',
              style: TextStyle(color: HearthColors.danger),
            ),
          ),
        if (_share != null && !_share!.writable)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'This share is read-only.',
              style: TextStyle(color: HearthColors.muted),
            ),
          ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Text(_error!))
                  : _entries.isEmpty
                      ? const Center(
                          child: Text(
                            'Empty folder',
                            style: TextStyle(color: HearthColors.muted),
                          ),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 180,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.78,
                          ),
                          itemCount: _entries.length,
                          itemBuilder: (context, i) {
                            final entry = _entries[i];
                            return Material(
                              color: HearthScope.of(context).card,
                              borderRadius: BorderRadius.circular(16),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: () => _openEntry(entry),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: ClipRRect(
                                        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                                        child: FileThumb(
                                          key: ValueKey(entry.path),
                                          api: widget.api,
                                          shareId: _share!.id,
                                          entry: entry,
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              entry.name,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (!entry.isDir || _canMutate)
                                            PopupMenuButton<String>(
                                              icon: const Icon(Icons.more_horiz),
                                              onSelected: (value) {
                                                if (value == 'download') {
                                                  _download(entry);
                                                } else if (value == 'rename') {
                                                  _rename(entry);
                                                } else if (value == 'delete') {
                                                  _delete(entry);
                                                }
                                              },
                                              itemBuilder: (context) => [
                                                if (!entry.isDir)
                                                  const PopupMenuItem(
                                                    value: 'download',
                                                    child: _MenuRow(icon: Icons.download_rounded, label: 'Download'),
                                                  ),
                                                if (_canMutate)
                                                  const PopupMenuItem(
                                                    value: 'rename',
                                                    child: _MenuRow(icon: Icons.edit_outlined, label: 'Rename'),
                                                  ),
                                                if (_canMutate)
                                                  const PopupMenuItem(
                                                    value: 'delete',
                                                    child: _MenuRow(
                                                      icon: Icons.delete_outline,
                                                      label: 'Delete',
                                                      danger: true,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
        ),
      ],
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label, this.danger = false});

  final IconData icon;
  final String label;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final palette = HearthScope.of(context);
    final color = danger ? palette.danger : palette.text;
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Text(label, style: TextStyle(color: color)),
      ],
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
      backgroundColor: HearthColors.surface,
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