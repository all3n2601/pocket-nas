import 'dart:async';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/format.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/empty_state.dart';
import '../widgets/file_thumb.dart';
import '../widgets/motion.dart';
import 'home_screen.dart' show formatBytes;

const _kinds = <(String, String)>[
  ('all', 'All'),
  ('folder', 'Folders'),
  ('image', 'Images'),
  ('video', 'Videos'),
  ('audio', 'Audio'),
  ('doc', 'Docs'),
  ('sheet', 'Sheets'),
  ('archive', 'Archives'),
  ('code', 'Code'),
];

const _dates = <(String, String)>[
  ('any', 'Any time'),
  ('today', 'Today'),
  ('week', 'Past week'),
  ('month', 'Past month'),
  ('year', 'Past year'),
];

/// Search over names and text. Pops with the tapped [SearchResult]; the caller opens it.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, required this.api});

  final PocketNasApi api;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static const _debounce = Duration(milliseconds: 300);

  final _controller = TextEditingController();
  Timer? _timer;
  int _latest = 0;
  String _type = 'all';
  String _date = 'any';
  List<SearchResult>? _results;
  bool _hasMore = false;
  bool _loadingMore = false;
  String? _error;
  IndexStatus? _status;
  bool _rescanning = false;

  @override
  void initState() {
    super.initState();
    _run();
    widget.api.indexStatus().then((s) {
      if (mounted) setState(() => _status = s);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _soon() {
    _timer?.cancel();
    _timer = Timer(_debounce, _run);
  }

  Future<void> _run() async {
    final id = ++_latest;
    try {
      final page = await widget.api.search(q: _controller.text, type: _type, after: dateFilterToAfter(_date));
      if (!mounted || id != _latest) return;
      setState(() {
        _results = page.results;
        _hasMore = page.hasMore;
        _error = null;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted || id != _latest) return;
      setState(() {
        _results = [];
        _hasMore = false;
        _error = e.message;
      });
    }
  }

  Future<void> _more() async {
    final current = _results;
    if (current == null) return;
    // A newer search makes this page stale; `_latest` moves on with every new search.
    final id = _latest;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.api.search(q: _controller.text, type: _type, after: dateFilterToAfter(_date), offset: current.length);
      if (!mounted || id != _latest) return;
      setState(() {
        _results = [...current, ...page.results];
        _hasMore = page.hasMore;
      });
    } on PocketNasApiException catch (e) {
      if (mounted && id == _latest) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _rescan() async {
    setState(() => _rescanning = true);
    try {
      final status = await widget.api.rescanIndex();
      if (!mounted) return;
      setState(() => _status = status);
      await _run();
    } on PocketNasApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _rescanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final recent = _controller.text.trim().isEmpty;
    final results = _results;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(hintText: 'Search your files', border: InputBorder.none, filled: false),
          onChanged: (_) {
            setState(() {});
            _soon();
          },
          onSubmitted: (_) {
            _timer?.cancel();
            _run();
          },
        ),
      ),
      body: ContentFrame(child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(
              children: [
                for (final (value, label) in _kinds)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(label),
                      selected: _type == value,
                      onSelected: (_) {
                        setState(() => _type = value);
                        _soon();
                      },
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(
              children: [
                Text('Modified', style: TextStyle(color: palette.muted, fontSize: 13)),
                const SizedBox(width: 10),
                DropdownButton<String>(
                  value: _date,
                  underline: const SizedBox.shrink(),
                  items: [for (final (value, label) in _dates) DropdownMenuItem(value: value, child: Text(label))],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _date = value);
                    _soon();
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              key: const Key('results'),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                if (recent)
                  Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('Recent files', style: TextStyle(color: palette.muted))),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        Expanded(child: Text(_error!, style: TextStyle(color: palette.danger))),
                        TextButton(onPressed: _run, child: const Text('Retry')),
                      ],
                    ),
                  ),
                if (results == null)
                  for (var i = 0; i < 4; i++) const Padding(padding: EdgeInsets.only(bottom: 10), child: Skeleton(height: 64, radius: PocketNasRadius.md))
                else if (results.isEmpty && _error == null)
                  EmptyState(
                    kind: EmptyKind.folder,
                    message: recent ? 'Nothing here yet.' : 'No files match “${_controller.text.trim()}”.',
                    hint: recent
                        ? 'Recent files appear here once a folder is shared and scanned. Add a folder, or try the sample files, from Home in a web browser.'
                        : 'Try fewer or shorter words. Search finds names and the text inside notes.',
                  )
                else ...[
                  for (var i = 0; i < results.length; i++) _row(palette, results[i]),
                  if (_hasMore)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Center(child: OutlinedButton(onPressed: _loadingMore ? null : _more, child: const Text('Show more'))),
                    ),
                ],
                const SizedBox(height: 16),
                _footer(palette),
              ],
            ),
          ),
        ],
      )),
    );
  }

  Widget _footer(PocketNasPalette palette) {
    final status = _status;
    final text = status == null
        ? ''
        : 'Indexed ${groupDigits(status.files)} files${status.scannedAt == null ? ' · not scanned yet' : ' · updated ${timeAgo(status.scannedAt!)}'}';
    return Row(
      children: [
        Expanded(child: Text(text, style: TextStyle(color: palette.muted, fontSize: 13))),
        TextButton(onPressed: _rescanning || (status?.scanning ?? false) ? null : _rescan, child: Text(_rescanning ? 'Scanning…' : 'Rescan now')),
      ],
    );
  }

  Widget _row(PocketNasPalette palette, SearchResult r) {
    final kind = fileKindOf(r.name, isDir: r.isDir);
    final folder = r.parentPath;
    final where = folder.isEmpty ? r.shareName : '${r.shareName} / $folder';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Pressable(
        onTap: () => Navigator.of(context).pop(r),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(PocketNasRadius.md),
            border: Border.all(color: palette.line),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(kindIcon(kind), color: kindColor(kind), size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: palette.muted, fontSize: 13)),
                    if (r.snippet != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text.rich(
                          TextSpan(
                            children: [
                              for (final part in highlightParts(r.snippet!))
                                TextSpan(text: part.text, style: part.match ? TextStyle(fontWeight: FontWeight.w700, color: palette.accent) : null),
                            ],
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                    Text(
                      '${r.isDir ? 'Folder' : formatBytes(r.size)} · ${timeAgo(r.modifiedAt)}',
                      style: TextStyle(color: palette.muted, fontSize: 13),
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
}
