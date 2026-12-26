import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../theme/pocket_nas_theme.dart';
import 'motion.dart';

bool isImageName(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.png') ||
      lower.endsWith('.gif') ||
      lower.endsWith('.webp');
}

/// Audio types the in-app player handles.
bool isAudioName(String name) {
  return RegExp(r'\.(mp3|m4a|wav|flac|ogg|aac)$', caseSensitive: false)
      .hasMatch(name);
}

/// Text and code types shown in the text preview screen.
bool isTextPreviewName(String name) {
  return RegExp(
          r'\.(txt|md|json|csv|log|rs|ts|tsx|js|jsx|py|toml|ya?ml|css|html|xml|sh|ini|cfg)$',
          caseSensitive: false)
      .hasMatch(name);
}

/// Video types the in-app player handles directly; other kinds (mkv, avi) need server conversion.
bool isStreamableVideo(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return false;
  return const {'mp4', 'mov', 'm4v', 'webm'}
      .contains(name.substring(dot + 1).toLowerCase());
}

/// Video types the server can convert to a playable MP4 when ffmpeg is available.
bool isConvertibleVideo(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return false;
  return const {'mkv', 'avi'}.contains(name.substring(dot + 1).toLowerCase());
}

enum FileKind { folder, image, video, audio, doc, sheet, archive, code, other }

FileKind fileKindOf(String name, {bool isDir = false}) {
  if (isDir) return FileKind.folder;
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return FileKind.other;
  const byExt = {
    'jpg': FileKind.image,
    'jpeg': FileKind.image,
    'png': FileKind.image,
    'gif': FileKind.image,
    'webp': FileKind.image,
    'heic': FileKind.image,
    'mp4': FileKind.video,
    'mov': FileKind.video,
    'm4v': FileKind.video,
    'webm': FileKind.video,
    'mkv': FileKind.video,
    'mp3': FileKind.audio,
    'wav': FileKind.audio,
    'flac': FileKind.audio,
    'm4a': FileKind.audio,
    'ogg': FileKind.audio,
    'pdf': FileKind.doc,
    'doc': FileKind.doc,
    'docx': FileKind.doc,
    'txt': FileKind.doc,
    'md': FileKind.doc,
    'rtf': FileKind.doc,
    'xls': FileKind.sheet,
    'xlsx': FileKind.sheet,
    'csv': FileKind.sheet,
    'numbers': FileKind.sheet,
    'zip': FileKind.archive,
    'rar': FileKind.archive,
    '7z': FileKind.archive,
    'tar': FileKind.archive,
    'gz': FileKind.archive,
    'rs': FileKind.code,
    'ts': FileKind.code,
    'js': FileKind.code,
    'py': FileKind.code,
    'dart': FileKind.code,
    'json': FileKind.code,
    'html': FileKind.code,
    'css': FileKind.code,
    'sh': FileKind.code,
    'yml': FileKind.code,
    'yaml': FileKind.code,
    'toml': FileKind.code,
  };
  return byExt[name.substring(dot + 1).toLowerCase()] ?? FileKind.other;
}

Color kindColor(FileKind kind) => switch (kind) {
      FileKind.folder => const Color(0xFF3B82F6),
      FileKind.image => const Color(0xFF0EA5E9),
      FileKind.video => const Color(0xFF8B5CF6),
      FileKind.audio => const Color(0xFFEC4899),
      FileKind.doc => const Color(0xFF64748B),
      FileKind.sheet => const Color(0xFF10B981),
      FileKind.archive => const Color(0xFF6366F1),
      FileKind.code => const Color(0xFF2563EB),
      FileKind.other => const Color(0xFF7A8394),
    };

IconData kindIcon(FileKind kind) => switch (kind) {
      FileKind.folder => Icons.folder_rounded,
      FileKind.image => Icons.image_outlined,
      FileKind.video => Icons.play_circle_outline_rounded,
      FileKind.audio => Icons.music_note_rounded,
      FileKind.doc => Icons.description_outlined,
      FileKind.sheet => Icons.table_chart_outlined,
      FileKind.archive => Icons.folder_zip_outlined,
      FileKind.code => Icons.code_rounded,
      FileKind.other => Icons.insert_drive_file_outlined,
    };

bool isVideoName(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.mp4') ||
      lower.endsWith('.mov') ||
      lower.endsWith('.m4v') ||
      lower.endsWith('.webm');
}

class FileThumb extends StatefulWidget {
  const FileThumb({
    super.key,
    required this.api,
    required this.shareId,
    required this.entry,
  });

  final PocketNasApi api;
  final int shareId;
  final FileEntry entry;

  @override
  State<FileThumb> createState() => _FileThumbState();
}

class _FileThumbState extends State<FileThumb> {
  Uint8List? _bytes;
  bool _failed = false;

  /// Thumbnail size the current [_bytes] (or the request in flight) is for.
  int? _size;

  /// Largest size, in logical pixels, a thumbnail is shown at when its box is unbounded.
  static const _fallbackBox = 200.0;

  bool get _isImage => !widget.entry.isDir && isImageName(widget.entry.name);

  /// Starts the download when the wanted [size] changes. Called while building, so it
  /// never calls `setState` before its first await.
  void _ensure(int size) {
    if (_failed || _size == size) return;
    _size = size;
    _load(size);
  }

  Future<void> _load(int size) async {
    try {
      final bytes = await widget.api.fetchThumb(
        shareId: widget.shareId,
        path: widget.entry.path,
        size: size,
        version: widget.entry.modifiedAt,
      );
      if (mounted && _size == size) {
        setState(() => _bytes = bytes);
      }
    } catch (_) {
      // HEIC, RAW, damaged files, an offline share: the type icon stands in.
      if (mounted && _size == size) {
        setState(() => _failed = true);
      }
    }
  }

  Widget _iconBox(PocketNasPalette palette) {
    final kind = fileKindOf(widget.entry.name, isDir: widget.entry.isDir);
    return ColoredBox(
      color: palette.raised,
      child: Center(
          child: Icon(kindIcon(kind),
              color: kindColor(kind), size: kind == FileKind.folder ? 52 : 44)),
    );
  }

  @override
  void didUpdateWidget(FileThumb old) {
    super.didUpdateWidget(old);
    if (old.entry.path != widget.entry.path ||
        old.entry.modifiedAt != widget.entry.modifiedAt ||
        old.shareId != widget.shareId) {
      _bytes = null;
      _failed = false;
      _size = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isImage) {
      return _iconBox(PocketNasScope.of(context));
    }
    return LayoutBuilder(builder: (context, constraints) {
      final box = constraints.biggest.longestSide.isFinite ? constraints.biggest.longestSide : _fallbackBox;
      final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
      _ensure(PocketNasApi.thumbSizeFor(box, ratio));
      return _content(context);
    });
  }

  Widget _content(BuildContext context) {
    final palette = PocketNasScope.of(context);
    if (_bytes != null) {
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: PocketNasMotion.reduced(context)
            ? Duration.zero
            : PocketNasMotion.medium,
        builder: (context, t, child) => Opacity(opacity: t, child: child),
        // Bytes that arrive but cannot be decoded (corrupt or unsupported) get the icon too.
        child: Image.memory(
          _bytes!,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (context, error, stack) => _iconBox(palette),
        ),
      );
    }
    final loading = !_failed &&
        fileKindOf(widget.entry.name, isDir: widget.entry.isDir) ==
            FileKind.image;
    if (loading) {
      return ColoredBox(
          color: palette.raised,
          child: const Skeleton(height: double.infinity, radius: 0));
    }
    return _iconBox(palette);
  }
}
