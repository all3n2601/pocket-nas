import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/motion.dart';

/// Shows the beginning of a text or code file from the server's safe preview endpoint.
class TextPreviewScreen extends StatefulWidget {
  const TextPreviewScreen({
    super.key,
    required this.api,
    required this.shareId,
    required this.path,
    required this.name,
  });

  final PocketNasApi api;
  final int shareId;
  final String path;
  final String name;

  @override
  State<TextPreviewScreen> createState() => _TextPreviewScreenState();
}

class _TextPreviewScreenState extends State<TextPreviewScreen> {
  TextPreview? _preview;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _preview = null;
    });
    try {
      final preview = await widget.api
          .previewText(shareId: widget.shareId, path: widget.path);
      if (!mounted) return;
      setState(() {
        _preview = preview;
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

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return Scaffold(
      appBar: AppBar(
          title:
              Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: ContentFrame(child: _loading
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (var i = 0; i < 6; i++)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Skeleton(height: 18, radius: PocketNasRadius.sm),
                  ),
              ],
            )
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.error_outline_rounded,
                            color: palette.muted, size: 40),
                        const SizedBox(height: 12),
                        Text(_error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: palette.text)),
                        const SizedBox(height: 16),
                        OutlinedButton(
                            onPressed: _load, child: const Text('Try again')),
                      ],
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_preview!.truncated)
                      Container(
                        color: palette.accentSoft,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        child: Text(
                          'Showing the first 256 KB of this file.',
                          style: TextStyle(
                              color: palette.accent,
                              fontSize: 12,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        child: SelectableText(
                          _preview!.content,
                          style: TextStyle(
                              color: palette.text,
                              fontFamily: 'monospace',
                              fontSize: 13,
                              height: 1.45),
                        ),
                      ),
                    ),
                  ],
                )),
    );
  }
}
