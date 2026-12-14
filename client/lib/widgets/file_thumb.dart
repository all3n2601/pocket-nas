import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/hearth_api.dart';
import '../theme/hearth_theme.dart';

bool isImageName(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.png') ||
      lower.endsWith('.gif') ||
      lower.endsWith('.webp');
}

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

  final HearthApi api;
  final int shareId;
  final FileEntry entry;

  @override
  State<FileThumb> createState() => _FileThumbState();
}

class _FileThumbState extends State<FileThumb> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (!widget.entry.isDir && isImageName(widget.entry.name)) {
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final bytes = await widget.api.fetchPreview(
        shareId: widget.shareId,
        path: widget.entry.path,
      );
      if (mounted) {
        setState(() => _bytes = bytes);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _failed = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.entry.isDir) {
      return const ColoredBox(
        color: Color(0xFFE7F0FF),
        child: Center(child: Icon(Icons.folder_rounded, color: HearthColors.brass, size: 42)),
      );
    }
    if (isVideoName(widget.entry.name)) {
      return const ColoredBox(
        color: Color(0xFF243044),
        child: Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 42)),
      );
    }
    if (_bytes != null) {
      return Image.memory(_bytes!, fit: BoxFit.cover, gaplessPlayback: true);
    }
    if (!_failed && isImageName(widget.entry.name)) {
      return const ColoredBox(
        color: Color(0xFFE8EEF5),
        child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    return ColoredBox(
      color: const Color(0xFFE8EEF5),
      child: Center(
        child: Text(
          _extension(widget.entry.name),
          style: const TextStyle(color: HearthColors.brass, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  String _extension(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) {
      return 'FILE';
    }
    final ext = name.substring(dot + 1);
    return ext.length > 4 ? ext.substring(0, 4).toUpperCase() : ext.toUpperCase();
  }
}
