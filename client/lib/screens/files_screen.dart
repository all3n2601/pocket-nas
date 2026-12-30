import 'dart:io';
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../services/upload_plan.dart';
import '../services/video_backend.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/empty_state.dart';
import '../widgets/file_list_row.dart';
import '../widgets/file_thumb.dart';
import '../widgets/motion.dart';
import '../widgets/responsive.dart';
import '../widgets/tag_dot.dart';
import 'audio_player_screen.dart';
import 'collections_screen.dart';
import 'favorites_screen.dart';
import 'folder_picker_screen.dart';
import 'home_screen.dart' show formatBytes;
import 'housekeeping_screen.dart';
import 'space/space_map_screen.dart';
import 'search_screen.dart';
import 'share_links_screen.dart';
import 'text_preview_screen.dart';
import 'trash_screen.dart';
import 'versions_screen.dart';
import 'video_player_screen.dart';

/// Lets the shell (sidebar tools, keyboard shortcuts) drive a [FilesScreen] it does not own.
class FilesController {
  _FilesScreenState? _state;

  /// Reloads the folder that is showing.
  Future<void> refresh() async => _state?._loadFiles();

  /// Shows the folder [path] of share [shareId], if that share is known.
  Future<void> reveal(int shareId, String path) async =>
      _state?._reveal(shareId, path);
}

class FilesScreen extends StatefulWidget {
  const FilesScreen({
    super.key,
    required this.api,
    this.controller,
    this.videoBackendFactory,
    this.saveDirectory,
    this.writeBytes,
  });

  final PocketNasApi api;
  final FilesController? controller;

  /// Replaces the real video player in tests.
  final VideoBackendFactory? videoBackendFactory;

  /// Where downloads and zip archives are saved; defaults to the app documents folder.
  final Future<Directory> Function()? saveDirectory;

  /// Writes a zip archive to disk; replaced in tests so file IO runs with the test binding.
  final Future<void> Function(String path, List<int> bytes)? writeBytes;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  List<PocketNasShare> _shares = [];
  PocketNasShare? _share;
  String _path = '';
  List<FileEntry> _entries = [];
  Set<String> _favoritePaths = {};
  Map<String, List<ItemTag>> _itemTags = {};
  Set<String> _selected = {};
  bool _busy = false;
  bool _loading = true;
  String? _error;
  // Cards fade in once per listing; tiles scrolled in later must not replay it.
  bool _stagger = true;
  // Wide windows show a list by default; the toggle in the toolbar switches to the photo grid.
  bool _listMode = true;
  bool _videoTranscoding = false;
  Timer? _staggerTimer;

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
    _loadCapabilities();
    _loadShares();
  }

  @override
  void didUpdateWidget(FilesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller?._state == this) {
        oldWidget.controller?._state = null;
      }
      widget.controller?._state = this;
    }
  }

  Future<void> _reveal(int shareId, String path) async {
    final share = _shares.where((s) => s.id == shareId).firstOrNull;
    if (share == null || !mounted) return;
    setState(() {
      _share = share;
      _path = path;
    });
    await _loadFiles();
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
    if (widget.controller?._state == this) widget.controller?._state = null;
    _staggerTimer?.cancel();
    super.dispose();
  }

  /// Upload progress, shown above the file list while files are being sent.
  bool _uploading = false;
  int _uploadDone = 0;
  int _uploadTotal = 0;
  String _uploadName = '';

  /// Bytes sent of the file being uploaded now, so a big file shows it is moving.
  int _fileSent = 0;
  int _fileTotal = 0;

  /// True while files are being dragged over the window.
  bool _dragging = false;

  bool get _canMutate => _share != null && _share!.writable && _share!.online;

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
      _selected = {};
    });
    try {
      final result = await widget.api.listFiles(share.id, path: _path);
      FolderMeta? meta;
      try {
        meta = await widget.api.folderMeta(shareId: share.id, directory: _path);
      } catch (_) {
        // Older servers and tests without metadata still browse fine.
      }
      if (!mounted) return;
      setState(() {
        _entries = result.entries;
        _favoritePaths = meta?.favorites ?? {};
        _itemTags = meta?.itemTags ?? {};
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
        final bytes = await widget.api
            .fetchPreview(shareId: _share!.id, path: entry.path);
        if (!mounted) {
          return;
        }
        await showDialog<void>(
          context: context,
          builder: (ctx) => Dialog(
            backgroundColor: Colors.black,
            insetPadding: const EdgeInsets.all(16),
            // A picture deserves more room than a prompt: wider than the 560 px dialog cap.
            constraints: const BoxConstraints(maxWidth: 960),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.memory(bytes, fit: BoxFit.contain),
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Close')),
              ],
            ),
          ),
        );
      } on PocketNasApiException catch (e) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    final canPlay = isStreamableVideo(entry.name) ||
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
    if (isAudioName(entry.name)) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AudioPlayerScreen(
            api: widget.api,
            shareId: _share!.id,
            path: entry.path,
            name: entry.name,
            backendFactory: widget.videoBackendFactory,
            onDownload: () => _download(entry),
          ),
        ),
      );
      return;
    }
    if (isTextPreviewName(entry.name)) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TextPreviewScreen(
            api: widget.api,
            shareId: _share!.id,
            path: entry.path,
            name: entry.name,
          ),
        ),
      );
      return;
    }
    await _download(entry);
  }

  Future<void> _openSearch() async {
    final result = await Navigator.of(context).push<SearchResult>(
      MaterialPageRoute<SearchResult>(
          builder: (_) => SearchScreen(api: widget.api)),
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
    final crumbs = Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Wrap(
        spacing: 4,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _crumb(_share?.name ?? 'Files',
              current: _path.isEmpty, onTap: () => _openCrumb('')),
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
    // A phone keeps the trail centred as before; a wide window reads left to right.
    return context.isWideWindow
        ? Align(alignment: Alignment.centerLeft, child: crumbs)
        : crumbs;
  }

  Widget _crumb(String label,
      {required bool current, required VoidCallback onTap}) {
    final palette = PocketNasScope.of(context);
    return Material(
      color: current ? palette.accentSoft : palette.surface,
      shape: StadiumBorder(
          side: BorderSide(color: current ? Colors.transparent : palette.line)),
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
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  children: [
                    Icon(kindIcon(fileKindOf(entry.name, isDir: entry.isDir)),
                        color: kindColor(
                            fileKindOf(entry.name, isDir: entry.isDir))),
                    const SizedBox(width: 12),
                    Expanded(
                        child: Text(entry.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontWeight: FontWeight.w700))),
                  ],
                ),
              ),
              if (!entry.isDir)
                ListTile(
                    leading: const Icon(Icons.download_rounded),
                    title: const Text('Download'),
                    onTap: () => Navigator.pop(ctx, 'download')),
              ListTile(
                  leading: const Icon(Icons.folder_zip_outlined),
                  title: const Text('Download ZIP'),
                  onTap: () => Navigator.pop(ctx, 'zip')),
              ListTile(
                leading: Icon(_favoritePaths.contains(entry.path)
                    ? Icons.star_rounded
                    : Icons.star_border_rounded),
                title: Text(
                    _favoritePaths.contains(entry.path) ? 'Unstar' : 'Star'),
                onTap: () => Navigator.pop(ctx,
                    _favoritePaths.contains(entry.path) ? 'unstar' : 'star'),
              ),
              ListTile(
                leading: const Icon(Icons.sell_outlined),
                title: const Text('Tags'),
                onTap: () => Navigator.pop(ctx, 'tags'),
              ),
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: const Text('Share link'),
                onTap: () => Navigator.pop(ctx, 'link'),
              ),
              if (_canMutate)
                ListTile(
                    leading: const Icon(Icons.drive_file_move_outline),
                    title: const Text('Move'),
                    onTap: () => Navigator.pop(ctx, 'move')),
              if (_share?.online ?? false)
                ListTile(
                    leading: const Icon(Icons.copy_outlined),
                    title: const Text('Copy'),
                    onTap: () => Navigator.pop(ctx, 'copy')),
              if (_canMutate)
                ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('Rename'),
                    onTap: () => Navigator.pop(ctx, 'rename')),
              if (_canMutate)
                ListTile(
                  leading: Icon(Icons.delete_outline, color: palette.danger),
                  title:
                      Text('Delete', style: TextStyle(color: palette.danger)),
                  onTap: () => Navigator.pop(ctx, 'delete'),
                ),
              if (!entry.isDir)
                ListTile(
                    leading: const Icon(Icons.history_rounded),
                    title: const Text('Versions'),
                    onTap: () => Navigator.pop(ctx, 'versions')),
              if (!entry.isDir)
                ListTile(
                    leading: const Icon(Icons.photo_library_outlined),
                    title: const Text('Add to album'),
                    onTap: () => Navigator.pop(ctx, 'album')),
              if (!entry.isDir)
                ListTile(
                    leading: const Icon(Icons.queue_music_rounded),
                    title: const Text('Add to playlist'),
                    onTap: () => Navigator.pop(ctx, 'playlist')),
            ],
          ),
        ),
      ),
    );
    switch (action) {
      case 'download':
        await _download(entry);
      case 'zip':
        await _zipPaths([entry.path], baseName: entry.name);
      case 'star':
        await _setFavorite([entry.path], star: true);
      case 'unstar':
        await _setFavorite([entry.path], star: false);
      case 'tags':
        await _showTagPicker([entry.path]);
      case 'link':
        await _createShareLink(entry);
      case 'versions':
        await _openVersions(entry);
      case 'move':
        await _moveOrCopy(copy: false, paths: [entry.path]);
      case 'copy':
        await _moveOrCopy(copy: true, paths: [entry.path]);
      case 'rename':
        await _rename(entry);
      case 'delete':
        await _delete(entry);
      case 'album':
        await _addToCollection(paths: [entry.path], album: true);
      case 'playlist':
        await _addToCollection(paths: [entry.path], album: false);
    }
  }

  void _say(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Upload button, "Upload files": pick one or more files.
  Future<void> _upload() async {
    if (!_canMutate) {
      return;
    }
    final FilePickerResult? result;
    try {
      result = await FilePicker.pickFiles(
          allowMultiple: true, withReadStream: false);
    } catch (e) {
      _say('Could not open the file picker: $e');
      return;
    }
    if (result == null || result.files.isEmpty) {
      return;
    }
    final paths = [
      for (final file in result.files)
        if (file.path != null) file.path!,
    ];
    if (paths.isEmpty) {
      _say('Could not read the chosen files.');
      return;
    }
    await _uploadPaths(paths);
  }

  /// Upload button, "Upload folder": pick a folder and send it with everything inside it.
  Future<void> _uploadFolder() async {
    if (!_canMutate) {
      return;
    }
    final String? folder;
    try {
      folder = await FilePicker.getDirectoryPath();
    } catch (e) {
      _say('Could not open the folder picker: $e');
      return;
    }
    if (folder == null) {
      return;
    }
    await _uploadPaths([folder]);
  }

  /// Files or folders dropped on the window (macOS, Windows and Linux).
  Future<void> _onDropped(DropDoneDetails details) async {
    setState(() => _dragging = false);
    if (!_canMutate) {
      _say(_share == null
          ? 'Open a share before dropping files.'
          : 'This share is read-only or offline, so files cannot be added.');
      return;
    }
    // A sandboxed Mac app may only read dropped files while access to them is open.
    final bookmarks = <Uint8List>[];
    try {
      for (final item in details.files) {
        final bookmark = item.extraAppleBookmark;
        if (bookmark != null &&
            bookmark.isNotEmpty &&
            await DesktopDrop.instance
                .startAccessingSecurityScopedResource(bookmark: bookmark)) {
          bookmarks.add(bookmark);
        }
      }
      await _uploadPaths([for (final item in details.files) item.path]);
    } finally {
      for (final bookmark in bookmarks) {
        await DesktopDrop.instance
            .stopAccessingSecurityScopedResource(bookmark: bookmark);
      }
    }
  }

  /// Sends files and folders, one after the other, into the folder that is open now. Every
  /// problem is shown: nothing fails silently.
  Future<void> _uploadPaths(List<String> paths) async {
    final share = _share;
    if (share == null || !_canMutate) {
      return;
    }
    if (_uploading) {
      _say('Another upload is still running. Wait for it to finish.');
      return;
    }
    final base = _path;
    setState(() {
      _uploading = true;
      _uploadDone = 0;
      _uploadTotal = 0;
      _uploadName = 'Reading what you chose…';
    });
    final failures = <String>[];
    var sent = 0;
    try {
      final UploadPlan plan;
      try {
        plan = await planUpload(paths);
      } catch (e) {
        _say('Could not read what you chose: $e');
        return;
      }
      if (plan.isEmpty) {
        _say(
            'Nothing to upload. Choose a file or a folder that has files in it.');
        return;
      }
      if (mounted) {
        setState(() => _uploadTotal = plan.files.length);
      }
      for (final folder in plan.folders) {
        try {
          await widget.api.mkdir(share.id, joinRemote(base, folder));
        } on PocketNasApiException catch (e) {
          // The folder is already there: the files simply go into it.
          if (e.statusCode != 409) {
            failures.add('$folder: ${e.message}');
          }
        } catch (e) {
          failures.add('$folder: $e');
        }
      }
      for (final item in plan.files) {
        if (mounted) {
          setState(() {
            _uploadName = item.name;
            _fileSent = 0;
            _fileTotal = 0;
          });
        }
        void progress(int sent, int total) {
          if (mounted) {
            setState(() {
              _fileSent = sent;
              _fileTotal = total;
            });
          }
        }

        try {
          final directory = joinRemote(base, item.remoteDir);
          final length = await File(item.localPath).length();
          if (length > PocketNasApi.resumableThreshold) {
            await widget.api.uploadFileResumable(
              shareId: share.id,
              directory: directory,
              filePath: item.localPath,
              filename: item.name,
              totalSize: length,
              onProgress: progress,
            );
          } else {
            await widget.api.uploadFile(
              shareId: share.id,
              directory: directory,
              filePath: item.localPath,
              filename: item.name,
              onProgress: progress,
            );
          }
          sent++;
        } on PocketNasApiException catch (e) {
          failures.add('${item.name}: ${e.message}');
        } catch (e) {
          failures.add('${item.name}: $e');
        }
        if (mounted) {
          setState(() => _uploadDone++);
        }
      }
    } finally {
      if (mounted) {
        setState(() => _uploading = false);
      }
    }
    if (!mounted) {
      return;
    }
    if (failures.isEmpty) {
      _say(sent == 1 ? 'Uploaded 1 file' : 'Uploaded $sent files');
    } else {
      final first = failures.first;
      final more =
          failures.length > 1 ? ' (and ${failures.length - 1} more)' : '';
      _say('Uploaded $sent, could not upload ${failures.length}. $first$more');
    }
    await _loadFiles();
  }

  Future<Directory> _saveDirectory() async {
    final custom = widget.saveDirectory;
    return custom != null ? custom() : getApplicationDocumentsDirectory();
  }

  Future<void> _download(FileEntry entry) async {
    if (entry.isDir) {
      return;
    }
    final dir = await _saveDirectory();
    final savePath =
        p.join(dir.path, safeLocalFileName(entry.name, fallback: 'download'));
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

  Future<void> _zipPaths(List<String> paths, {required String baseName}) async {
    if (paths.isEmpty || _share == null) return;
    setState(() => _busy = true);
    try {
      final dir = await _saveDirectory();
      final cleaned = safeLocalFileName(baseName, fallback: 'pocket-nas-files');
      final filename =
          cleaned.toLowerCase().endsWith('.zip') ? cleaned : '$cleaned.zip';
      final savePath = p.join(dir.path, filename);
      if (!p.isWithin(dir.path, p.normalize(savePath))) {
        throw PocketNasApiException('Unsafe file name.');
      }
      final bytes = await widget.api
          .zipPayload(shareId: _share!.id, paths: paths, name: cleaned);
      final writer = widget.writeBytes ??
          (String path, List<int> data) =>
              File(path).writeAsBytes(data, flush: true);
      await writer(savePath, bytes);
      if (!mounted) return;
      setState(() => _selected = {});
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Saved zip to $savePath')));
    } on PocketNasApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _moveOrCopy(
      {required bool copy, required List<String> paths}) async {
    final share = _share;
    if (share == null || paths.isEmpty) return;
    if (!copy && !_canMutate) return;
    final picked = await Navigator.of(context).push<PickedFolder>(
      MaterialPageRoute<PickedFolder>(
        builder: (_) => FolderPickerScreen(
          api: widget.api,
          title: copy ? 'Copy to' : 'Move to',
          initialShareId: share.id,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final result = copy
          ? await widget.api.bulkCopy(share.id, paths,
              destShareId: picked.shareId, destDir: picked.path)
          : await widget.api.bulkMove(share.id, paths,
              destShareId: picked.shareId, destDir: picked.path);
      if (!mounted) return;
      final verb = copy ? 'Copied' : 'Moved';
      final count = result.succeeded.length;
      final failed = result.failed;
      final message = failed.isEmpty
          ? '$verb $count ${count == 1 ? 'item' : 'items'}.'
          : '$verb $count ${count == 1 ? 'item' : 'items'}; ${failed.length} failed: ${failed.first.error}';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      await _loadFiles();
    } on PocketNasApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _bulkDelete() async {
    if (!_canMutate || _selected.isEmpty) return;
    final paths = _selected.toList();
    final ok = await confirmAction(
      context,
      title: 'Delete',
      message:
          'Delete ${paths.length == 1 ? '“${paths.first}”' : '${paths.length} items'}?',
      confirmLabel: 'Delete',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final result = await widget.api.bulkDelete(_share!.id, paths);
      if (!mounted) return;
      final message = result.failed.isEmpty
          ? 'Moved ${result.trashed} ${result.trashed == 1 ? 'item' : 'items'} to trash.'
          : 'Moved ${result.trashed} to trash; ${result.failed.length} failed: ${result.failed.first.error}';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      await _loadFiles();
    } on PocketNasApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggleSelected(String path) {
    setState(() {
      _selected = {..._selected};
      if (!_selected.remove(path)) _selected.add(path);
    });
  }

  Future<void> _openFavorites() async {
    final result = await Navigator.of(context).push<FavoriteItem>(
      MaterialPageRoute<FavoriteItem>(
          builder: (_) => FavoritesScreen(api: widget.api)),
    );
    if (!mounted) return;
    if (result != null) {
      final share = _shares.where((s) => s.id == result.shareId).firstOrNull;
      if (share != null) {
        setState(() {
          _share = share;
          _path = result.isDir ? result.path : result.parentPath;
        });
      }
    }
    await _loadFiles();
  }

  Future<void> _openCollections() async {
    final result = await Navigator.of(context).push<CollectionTarget>(
      MaterialPageRoute<CollectionTarget>(
          builder: (_) => CollectionsScreen(api: widget.api)),
    );
    if (!mounted) return;
    if (result != null) {
      final share = _shares.where((s) => s.id == result.shareId).firstOrNull;
      if (share != null) {
        final slash = result.path.lastIndexOf('/');
        setState(() {
          _share = share;
          _path = slash < 0 ? '' : result.path.substring(0, slash);
        });
      }
    }
    await _loadFiles();
  }

  Future<void> _addToCollection(
      {required List<String> paths, required bool album}) async {
    final share = _share;
    if (share == null || paths.isEmpty) return;
    final palette = PocketNasScope.of(context);
    List<({int id, String name})> choices;
    try {
      if (album) {
        choices = (await widget.api.listAlbums())
            .map((a) => (id: a.id, name: a.name))
            .toList();
      } else {
        choices = (await widget.api.listPlaylists())
            .map((p) => (id: p.id, name: p.name))
            .toList();
      }
    } on PocketNasApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    if (!mounted) return;
    final chosen = await showModalBottomSheet<({int id, String name})>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  album ? 'Add to album' : 'Add to playlist',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: palette.text),
                ),
              ),
              if (choices.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  child: Text(
                    album
                        ? 'No albums yet. Create one in Collections.'
                        : 'No playlists yet. Create one in Collections.',
                    style: TextStyle(color: palette.muted),
                  ),
                )
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final choice in choices)
                        ListTile(
                          leading: Icon(album
                              ? Icons.photo_library_outlined
                              : Icons.queue_music_rounded),
                          title: Text(choice.name),
                          onTap: () => Navigator.pop(ctx, choice),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() => _busy = true);
    try {
      for (final path in paths) {
        if (album) {
          await widget.api.addAlbumItem(chosen.id, share.id, path);
        } else {
          await widget.api.addPlaylistItem(chosen.id, share.id, path);
        }
      }
      if (!mounted) return;
      final count = paths.length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Added $count ${count == 1 ? 'item' : 'items'} to “${chosen.name}”.')),
      );
    } on PocketNasApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setFavorite(List<String> paths, {required bool star}) async {
    final share = _share;
    if (share == null || paths.isEmpty) return;
    setState(() => _busy = true);
    try {
      for (final path in paths) {
        if (star) {
          await widget.api.addFavorite(share.id, path);
        } else {
          await widget.api.removeFavorite(share.id, path);
        }
      }
      if (!mounted) return;
      final count = paths.length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                '${star ? 'Starred' : 'Unstarred'} $count ${count == 1 ? 'item' : 'items'}.')),
      );
      await _loadFiles();
    } on PocketNasApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showTagPicker(List<String> paths) async {
    final share = _share;
    if (share == null || paths.isEmpty) return;
    final palette = PocketNasScope.of(context);
    List<Tag> tags;
    try {
      tags = await widget.api.listTags();
    } on PocketNasApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    if (!mounted) return;
    final chosen = await showModalBottomSheet<Tag>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text('Tags',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: palette.text)),
                ),
                if (tags.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    child: Text(
                      'No tags yet. Create one in Favorites & tags.',
                      style: TextStyle(color: palette.muted),
                    ),
                  )
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final tag in tags)
                          ListTile(
                            leading: TagDot(color: tag.color, size: 14),
                            title: Text(tag.name),
                            trailing: paths.every((p) =>
                                    (_itemTags[p] ?? const <ItemTag>[])
                                        .any((t) => t.id == tag.id))
                                ? const Icon(Icons.check_rounded)
                                : null,
                            onTap: () => Navigator.pop(ctx, tag),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (chosen == null || !mounted) return;
    final allTagged = paths.every((p) =>
        (_itemTags[p] ?? const <ItemTag>[]).any((t) => t.id == chosen.id));
    setState(() => _busy = true);
    try {
      for (final path in paths) {
        if (allTagged) {
          await widget.api.removeTagItem(chosen.id, share.id, path);
        } else {
          await widget.api.addTagItem(chosen.id, share.id, path);
        }
      }
      if (!mounted) return;
      final count = paths.length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            allTagged
                ? 'Removed tag “${chosen.name}” from $count ${count == 1 ? 'item' : 'items'}.'
                : 'Tagged $count ${count == 1 ? 'item' : 'items'} with “${chosen.name}”.',
          ),
        ),
      );
      await _loadFiles();
    } on PocketNasApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createShareLink(FileEntry entry) async {
    final share = _share;
    if (share == null) return;
    final initialMode = entry.isDir ? 'upload' : 'download';
    final password = TextEditingController();
    final hours = TextEditingController();
    var mode = initialMode;
    final result =
        await showDialog<({String mode, String password, String hours})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          return AlertDialog(
            title: const Text('Share link'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(entry.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                DropdownButton<String>(
                  value: mode,
                  isExpanded: true,
                  items: const [
                    DropdownMenuItem(
                        value: 'download', child: Text('Download link')),
                    DropdownMenuItem(
                        value: 'upload', child: Text('Upload drop link')),
                  ],
                  onChanged: (value) {
                    if (value != null) setLocal(() => mode = value);
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: password,
                  decoration:
                      const InputDecoration(hintText: 'Password (optional)'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: hours,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      hintText: 'Expires in hours (optional)'),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              TextButton(
                onPressed: () => Navigator.pop(ctx,
                    (mode: mode, password: password.text, hours: hours.text)),
                child: const Text('Create link'),
              ),
            ],
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    final hoursText = result.hours.trim();
    int? expiresInHours;
    if (hoursText.isNotEmpty) {
      expiresInHours = int.tryParse(hoursText);
      if (expiresInHours == null || expiresInHours <= 0) {
        // Never fall back to a link that does not expire when the field was filled in wrongly.
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Expiry must be a whole number of hours, like 24. No link was created.')));
        return;
      }
    }
    try {
      final link = await widget.api.createShareLink(
        shareId: share.id,
        path: entry.path,
        mode: result.mode,
        password: result.password,
        expiresInHours: expiresInHours,
      );
      if (!mounted) return;
      final expiry = expiresInHours == null
          ? 'does not expire'
          : 'expires in $expiresInHours ${expiresInHours == 1 ? 'hour' : 'hours'}';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Created ${link.mode} link for “${entry.name}” ($expiry).')),
      );
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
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
    final slash = entry.path.lastIndexOf('/');
    final parent = slash < 0 ? '' : entry.path.substring(0, slash);
    final to = parent.isEmpty ? newName.trim() : '$parent/${newName.trim()}';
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

  Future<void> _openVersions(FileEntry entry) async {
    final share = _share;
    if (share == null || entry.isDir) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VersionsScreen(
          api: widget.api,
          shareId: share.id,
          shareName: share.name,
          path: entry.path,
          canRestore: share.online && share.writable,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final share = _share;
    final page = Column(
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
                    side: BorderSide(
                        color: share?.id == s.id
                            ? Colors.transparent
                            : palette.line),
                    shape: const StadiumBorder(),
                    labelStyle: TextStyle(
                      color:
                          share?.id == s.id ? palette.onAccent : palette.text,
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
          // The icons sit at the right; on a narrow phone they scroll instead of overflowing.
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: box.maxWidth),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (context.isWideWindow)
                      IconButton(
                          tooltip: _listMode ? 'Show as grid' : 'Show as list',
                          visualDensity: VisualDensity.compact,
                          onPressed: () =>
                              setState(() => _listMode = !_listMode),
                          icon: Icon(_listMode
                              ? Icons.grid_view_rounded
                              : Icons.view_list_rounded)),
                    IconButton(
                        tooltip: 'Favorites',
                        visualDensity: VisualDensity.compact,
                        onPressed: _openFavorites,
                        icon: const Icon(Icons.star_border_rounded)),
                    IconButton(
                        tooltip: 'Collections',
                        visualDensity: VisualDensity.compact,
                        onPressed: _openCollections,
                        icon: const Icon(Icons.collections_bookmark_outlined)),
                    IconButton(
                        tooltip: 'Share links',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                                builder: (_) =>
                                    ShareLinksScreen(api: widget.api))),
                        icon: const Icon(Icons.link_rounded)),
                    IconButton(
                        tooltip: 'Search',
                        visualDensity: VisualDensity.compact,
                        onPressed: _openSearch,
                        icon: const Icon(Icons.search_rounded)),
                    IconButton(
                      tooltip: 'Tidy up',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) =>
                                  HousekeepingScreen(api: widget.api))),
                      icon: const Icon(Icons.cleaning_services_outlined),
                    ),
                    IconButton(
                      tooltip: 'Space map',
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                                builder: (_) =>
                                    SpaceMapScreen(api: widget.api)));
                        if (mounted) await _loadFiles();
                      },
                      icon: const Icon(Icons.bubble_chart_outlined),
                    ),
                    IconButton(
                      tooltip: 'Trash',
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                                builder: (_) => TrashScreen(api: widget.api)));
                        if (mounted) await _loadFiles();
                      },
                      icon: const Icon(Icons.delete_outline),
                    ),
                    if (_canMutate) ...[
                      PopupMenuButton<String>(
                        tooltip: 'Upload',
                        icon: const Icon(Icons.upload_file),
                        enabled: !_uploading,
                        onSelected: (choice) {
                          if (choice == 'folder') {
                            _uploadFolder();
                          } else {
                            _upload();
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                              value: 'files', child: Text('Upload files')),
                          PopupMenuItem(
                              value: 'folder', child: Text('Upload folder')),
                        ],
                      ),
                      IconButton(
                          tooltip: 'New folder',
                          visualDensity: VisualDensity.compact,
                          onPressed: _mkdir,
                          icon: const Icon(Icons.create_new_folder_outlined)),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        _folderCrumbs(),
        if (_uploading)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _uploadTotal == 0
                      ? _uploadName
                      : 'Uploading ${math.min(_uploadDone + 1, _uploadTotal)} of $_uploadTotal: $_uploadName'
                          '${_fileTotal > 8 * 1024 * 1024 ? ' (${formatBytes(_fileSent)} of ${formatBytes(_fileTotal)})' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.muted),
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: _uploadTotal == 0
                      ? null
                      : (_uploadDone +
                              (_fileTotal > 0 ? _fileSent / _fileTotal : 0)) /
                          _uploadTotal,
                ),
              ],
            ),
          ),
        if (share != null && !share.online)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('This share is offline. File changes are disabled.',
                style: TextStyle(color: palette.danger)),
          ),
        if (share != null && !share.writable)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('This share is read-only.',
                style: TextStyle(color: palette.muted)),
          ),
        Expanded(
          child: _loading
              ? _loadingGrid()
              : _error != null
                  ? Center(
                      child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(_error!, textAlign: TextAlign.center)))
                  : _shares.isEmpty
                      ? const Center(
                          child: SingleChildScrollView(
                              child: EmptyState(
                                  kind: EmptyKind.folder,
                                  message: 'No folders are shared yet.',
                                  hint:
                                      'Open Pocket NAS in a web browser on your computer, go to Home and add a folder, or try the sample files. They show up here right away.')))
                      : _entries.isEmpty
                          ? Center(
                              child: SingleChildScrollView(
                                  child: EmptyState(
                                      kind: EmptyKind.folder,
                                      message: 'This folder is empty.',
                                      hint: _canMutate
                                          ? 'Use Upload (or drag files and folders in) to add them, or New folder to start organizing.'
                                          : 'This share is read-only, so files can only be added on the disk itself.')))
                          : LayoutBuilder(
                              builder: (context, constraints) =>
                                  constraints.maxWidth >= Breakpoints.medium &&
                                          _listMode
                                      ? _entryList()
                                      : _entryGrid(),
                            ),
        ),
        if (_selected.isNotEmpty) _selectionBar(palette),
      ],
    );
    if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
      return page;
    }
    // On a computer, files and folders can be dragged in from Finder, Explorer or the file manager.
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _onDropped,
      child: Stack(
        children: [
          Positioned.fill(child: page),
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: palette.accent.withValues(alpha: 0.10),
                    border: Border.all(color: palette.accent, width: 2),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    _canMutate
                        ? 'Drop to upload to this folder'
                        : 'This share cannot take new files',
                    style: TextStyle(
                      color: palette.accent,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _entryGrid() {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 180,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.78,
      ),
      itemCount: _entries.length,
      itemBuilder: (context, i) => StaggerIn(
          index: math.min(i, 8), enabled: _stagger, child: _card(_entries[i])),
    );
  }

  /// Wide windows: a table-like list with aligned Name / Size / Modified columns.
  Widget _entryList() {
    final palette = PocketNasScope.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(PocketNasRadius.md),
          border: Border.all(color: palette.line),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(PocketNasRadius.md - 1),
          child: Column(
            children: [
              const FileListHeader(),
              Expanded(
                child: ListView.builder(
                  itemCount: _entries.length,
                  itemBuilder: (context, i) {
                    final entry = _entries[i];
                    return FileListRow(
                      key: ValueKey(entry.path),
                      entry: entry,
                      thumb: FileThumb(
                          api: widget.api, shareId: _share!.id, entry: entry),
                      selected: _selected.contains(entry.path),
                      starred: _favoritePaths.contains(entry.path),
                      tags: _itemTags[entry.path] ?? const <ItemTag>[],
                      sizeText: formatBytes(entry.size),
                      onOpen: () => _openEntry(entry),
                      onToggleSelected: () => _toggleSelected(entry.path),
                      onActions: () => _showActions(entry),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _selectionBar(PocketNasPalette palette) {
    final count = _selected.length;
    final paths = _selected.toList();
    return Material(
      color: palette.surface,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$count selected',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton(
                    onPressed:
                        _busy ? null : () => setState(() => _selected = {}),
                    child: const Text('Clear'),
                  ),
                ],
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Download ZIP',
                      visualDensity: VisualDensity.compact,
                      onPressed: _busy
                          ? null
                          : () => _zipPaths(paths,
                              baseName: _share?.name ?? 'pocket-nas-files'),
                      icon: const Icon(Icons.folder_zip_outlined),
                    ),
                    IconButton(
                      tooltip: paths.every(_favoritePaths.contains)
                          ? 'Unstar selected'
                          : 'Star selected',
                      visualDensity: VisualDensity.compact,
                      onPressed: _busy
                          ? null
                          : () => _setFavorite(paths,
                              star: !paths.every(_favoritePaths.contains)),
                      icon: Icon(paths.every(_favoritePaths.contains)
                          ? Icons.star_rounded
                          : Icons.star_border_rounded),
                    ),
                    IconButton(
                      tooltip: 'Tag selected',
                      visualDensity: VisualDensity.compact,
                      onPressed: _busy ? null : () => _showTagPicker(paths),
                      icon: const Icon(Icons.sell_outlined),
                    ),
                    if (_canMutate)
                      IconButton(
                        tooltip: 'Move',
                        visualDensity: VisualDensity.compact,
                        onPressed: _busy
                            ? null
                            : () => _moveOrCopy(copy: false, paths: paths),
                        icon: const Icon(Icons.drive_file_move_outline),
                      ),
                    if (_share?.online ?? false)
                      IconButton(
                        tooltip: 'Copy',
                        visualDensity: VisualDensity.compact,
                        onPressed: _busy
                            ? null
                            : () => _moveOrCopy(copy: true, paths: paths),
                        icon: const Icon(Icons.copy_outlined),
                      ),
                    if (_canMutate)
                      IconButton(
                        tooltip: 'Delete selected',
                        visualDensity: VisualDensity.compact,
                        onPressed: _busy ? null : _bulkDelete,
                        color: palette.danger,
                        icon: const Icon(Icons.delete_outline),
                      ),
                    IconButton(
                      tooltip: 'Add to album',
                      visualDensity: VisualDensity.compact,
                      onPressed: _busy
                          ? null
                          : () => _addToCollection(paths: paths, album: true),
                      icon: const Icon(Icons.photo_library_outlined),
                    ),
                    IconButton(
                      tooltip: 'Add to playlist',
                      visualDensity: VisualDensity.compact,
                      onPressed: _busy
                          ? null
                          : () => _addToCollection(paths: paths, album: false),
                      icon: const Icon(Icons.queue_music_rounded),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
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
    final selected = _selected.contains(entry.path);
    return Stack(
      children: [
        Pressable(
          onTap: () => _openEntry(entry),
          child: Container(
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(PocketNasRadius.md),
              border: Border.all(
                  color: selected ? palette.accent : palette.line,
                  width: selected ? 1.5 : 1),
              boxShadow: palette.shadow,
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: FileThumb(
                      key: ValueKey(entry.path),
                      api: widget.api,
                      shareId: _share!.id,
                      entry: entry),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 0, 8),
                  child: Row(
                    children: [
                      Expanded(
                          child: Text(entry.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600))),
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
        ),
        Positioned(
          left: 2,
          top: 2,
          child: Tooltip(
            message: 'Select ${entry.name}',
            child: Container(
              decoration:
                  BoxDecoration(color: palette.surface, shape: BoxShape.circle),
              child: Checkbox(
                value: selected,
                onChanged: (_) => _toggleSelected(entry.path),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ),
        if (_favoritePaths.contains(entry.path))
          const Positioned(
            right: 6,
            top: 6,
            child: Tooltip(
              message: 'Starred',
              child:
                  Icon(Icons.star_rounded, size: 18, color: Color(0xFFF59E0B)),
            ),
          ),
        if ((_itemTags[entry.path] ?? const <ItemTag>[]).isNotEmpty)
          Positioned(
            right: 8,
            top: 30,
            child: Tooltip(
              message: (_itemTags[entry.path] ?? const <ItemTag>[])
                  .map((t) => t.name)
                  .join(', '),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final tag
                      in (_itemTags[entry.path] ?? const <ItemTag>[]).take(3))
                    Padding(
                      padding: const EdgeInsets.only(left: 3),
                      child: TagDot(color: tag.color, size: 8),
                    ),
                ],
              ),
            ),
          ),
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

/// A single, safe file name for saving on this device. The name can come from the server
/// (a share or file name), so path separators, control characters and `.`/`..` are removed
/// and it can never escape the folder it is joined to.
String safeLocalFileName(String name, {required String fallback}) {
  var cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  cleaned = cleaned.replaceAll(RegExp(r'^\.+'), '').trim();
  return cleaned.isEmpty ? fallback : cleaned;
}
